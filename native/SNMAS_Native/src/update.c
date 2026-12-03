// Update check: one thread fetches the releases list over HTTPS with WinHTTP and writes it to
// SNMAS_ModManager/update-check.json. Lua has no HTTP client, and a child process such as curl.exe flashes a console.
// The file appears only after a complete download, by temp file and rename, so Lua never reads half of it.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "snmas.h"
#include <winhttp.h>

#define MAX_BODY (64 * 1024)
#define TOTAL_MS 15000
#define URL_CHARS 512

static char g_url[URL_CHARS];
static wchar_t g_out[MAX_PATH + 16], g_tmp[MAX_PATH + 16];
static HINTERNET g_req;

static int Enabled(HMODULE self)
{
    char path[MAX_PATH];
    if (!GetModuleFileNameA(self, path, MAX_PATH)) return 0;
    char *slash = strrchr(path, '\\');
    if (!slash) return 0;
    strcpy(slash, "\\..\\native.cfg");
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    int on = 0;
    char line[URL_CHARS + 32];
    while (fgets(line, sizeof line, f)) {
        int v;
        char key[64], val[URL_CHARS];
        if (sscanf(line, "%63[a-z_] = %511s", key, val) != 2) continue;
        if (!strcmp(key, "update_check") && sscanf(val, "%d", &v) == 1) on = v != 0;
        else if (!strcmp(key, "update_url")) strcpy(g_url, val);
    }
    fclose(f);
    return on;
}

// A path next to the other mods, built from this DLL's location: Mods/SNMAS_Native/dlls/main.dll.
static int BuildPaths(HMODULE self)
{
    wchar_t dll[MAX_PATH];
    if (!GetModuleFileNameW(self, dll, MAX_PATH)) return 0;
    for (int up = 0; up < 3; up++) {
        wchar_t *s = wcsrchr(dll, L'\\');
        if (!s) return 0;
        *s = 0;
    }
    if (_snwprintf(g_out, MAX_PATH + 15, L"%ls\\SNMAS_ModManager\\update-check.json", dll) < 0) return 0;
    if (_snwprintf(g_tmp, MAX_PATH + 15, L"%ls.tmp", g_out) < 0) return 0;
    return 1;
}

static VOID CALLBACK Abort(PVOID arg, BOOLEAN fired)
{
    (void)arg; (void)fired;
    HINTERNET r = (HINTERNET)InterlockedExchangePointer((PVOID volatile *)&g_req, NULL);
    if (r) WinHttpCloseHandle(r);
}

static int WriteAtomic(const char *body, DWORD n)
{
    HANDLE h = CreateFileW(g_tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    DWORD w = 0;
    int ok = WriteFile(h, body, n, &w, NULL) && w == n && FlushFileBuffers(h);
    CloseHandle(h);
    if (ok) ok = MoveFileExW(g_tmp, g_out, MOVEFILE_REPLACE_EXISTING);
    if (!ok) DeleteFileW(g_tmp);
    return ok;
}

// Returns NULL after logging why, or the body (caller frees) and its size.
static char *Fetch(DWORD *size)
{
    wchar_t wurl[URL_CHARS];
    if (!MultiByteToWideChar(CP_UTF8, 0, g_url, -1, wurl, URL_CHARS)) { Log(L"[SNMAS_Native] update check: bad url"); return NULL; }
    wchar_t host[256], path[URL_CHARS];
    URL_COMPONENTS uc;
    memset(&uc, 0, sizeof uc);
    uc.dwStructSize = sizeof uc;
    uc.lpszHostName = host; uc.dwHostNameLength = 256;
    uc.lpszUrlPath = path; uc.dwUrlPathLength = URL_CHARS;
    uc.dwSchemeLength = (DWORD)-1; uc.dwExtraInfoLength = (DWORD)-1;
    if (!WinHttpCrackUrl(wurl, 0, 0, &uc) || uc.nScheme != INTERNET_SCHEME_HTTPS) {
        Log(L"[SNMAS_Native] update check: update_url must be a valid https url");
        return NULL;
    }
    // The path and query are split by the cracker. The request wants both.
    wchar_t target[URL_CHARS];
    _snwprintf(target, URL_CHARS - 1, L"%ls%ls", path, uc.lpszExtraInfo ? uc.lpszExtraInfo : L"");
    target[URL_CHARS - 1] = 0;

    char *buf = NULL;
    HINTERNET ses = NULL, con = NULL, req = NULL;
    HANDLE timer = NULL;
    const wchar_t *why = L"";
    ses = WinHttpOpen(L"snmas-modpack-update-check", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, NULL, NULL, 0);
    if (!ses) { why = L"WinHttpOpen"; goto fail; }
    WinHttpSetTimeouts(ses, TOTAL_MS, TOTAL_MS, TOTAL_MS, TOTAL_MS);
    con = WinHttpConnect(ses, host, uc.nPort, 0);
    if (!con) { why = L"WinHttpConnect"; goto fail; }
    req = WinHttpOpenRequest(con, L"GET", target, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
    if (!req) { why = L"WinHttpOpenRequest"; goto fail; }
    DWORD policy = WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP;
    WinHttpSetOption(req, WINHTTP_OPTION_REDIRECT_POLICY, &policy, sizeof policy);

    // WinHTTP has no total timeout, so a timer closes the request when the budget is spent.
    InterlockedExchangePointer((PVOID volatile *)&g_req, req);
    CreateTimerQueueTimer(&timer, NULL, Abort, NULL, TOTAL_MS, 0, WT_EXECUTEONLYONCE);

    if (!WinHttpSendRequest(req, L"Accept: application/vnd.github+json\r\n", (DWORD)-1L, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)) { why = L"send"; goto fail; }
    if (!WinHttpReceiveResponse(req, NULL)) { why = L"receive"; goto fail; }
    DWORD status = 0, sl = sizeof status;
    if (!WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, NULL, &status, &sl, NULL)) { why = L"status"; goto fail; }
    if (status != 200) { Log(L"[SNMAS_Native] update check: HTTP %lu, nothing written", (unsigned long)status); goto done; }

    buf = (char *)malloc(MAX_BODY + 1);
    if (!buf) { why = L"memory"; goto fail; }
    DWORD total = 0;
    for (;;) {
        DWORD got = 0;
        if (total >= MAX_BODY) {
            DWORD probe = 0;
            char c;
            if (WinHttpReadData(req, &c, 1, &probe) && probe == 0) break;
            Log(L"[SNMAS_Native] update check: body over %d bytes, nothing written", MAX_BODY);
            free(buf); buf = NULL;
            goto done;
        }
        if (!WinHttpReadData(req, buf + total, MAX_BODY - total, &got)) { why = L"read"; goto fail; }
        if (got == 0) break;
        total += got;
    }
    *size = total;
    goto done;

fail:
    Log(L"[SNMAS_Native] update check failed at %ls, error %lu, nothing written", why, GetLastError());
    free(buf); buf = NULL;
done:
    if (timer) DeleteTimerQueueTimer(NULL, timer, INVALID_HANDLE_VALUE);
    HINTERNET r = (HINTERNET)InterlockedExchangePointer((PVOID volatile *)&g_req, NULL);
    if (r) WinHttpCloseHandle(r);
    if (con) WinHttpCloseHandle(con);
    if (ses) WinHttpCloseHandle(ses);
    return buf;
}

static DWORD WINAPI Run(LPVOID arg)
{
    (void)arg;
    DWORD n = 0;
    char *body = Fetch(&n);
    if (!body) return 0;
    if (WriteAtomic(body, n)) Log(L"[SNMAS_Native] update check: wrote %lu bytes", (unsigned long)n);
    else Log(L"[SNMAS_Native] update check: could not write update-check.json, error %lu", GetLastError());
    free(body);
    return 0;
}

void Update_Start(HMODULE self)
{
    int on = Enabled(self);
    // An old result must not be read as a new one, so it goes first. Native mods start before Lua mods, so Lua never sees it.
    if (BuildPaths(self)) DeleteFileW(g_out);
    if (!on) return;
    if (!g_url[0]) { Log(L"[SNMAS_Native] update check: update_url is not set"); return; }
    if (!g_out[0]) { Log(L"[SNMAS_Native] update check: cannot locate the mods folder"); return; }
    // The thread outlives uninstall_mod, so the DLL stays mapped.
    HMODULE pin;
    GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCSTR)&Update_Start, &pin);
    HANDLE t = CreateThread(NULL, 0, Run, NULL, 0, NULL);
    if (t) CloseHandle(t);
    else Log(L"[SNMAS_Native] update check: could not start the thread");
}
