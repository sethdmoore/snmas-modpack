// SNMAS_Native: a plain C DLL that UE4SS loads as a C++ mod. It needs no MSVC headers and no Unreal headers.
// The base class is built by calling UE4SS's own exported constructor, and the virtual slots we override are
// checked against the exports. If anything is missing the mod declines to load and the Lua mods carry on.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "snmas.h"

typedef struct { const wchar_t *data; size_t size; } WStringView;
typedef void (*SendFn)(const WStringView *);
typedef void (*MemberFn)(void *);

#define SYM_CTOR "??0CppUserModBase@RC@@QEAA@XZ"
#define SYM_DTOR "??1CppUserModBase@RC@@UEAA@XZ"
#define SYM_ON_UPDATE "?on_update@CppUserModBase@RC@@UEAAXXZ"
#define SYM_ON_INIT "?on_unreal_init@CppUserModBase@RC@@UEAAXXZ"
#define SYM_SEND "?send@Output@RC@@YAXV?$basic_string_view@_WU?$char_traits@_W@std@@@std@@@Z"

// A vector and five wstrings after the vptr is 192 bytes.
#define MOD_OBJECT_BYTES 512
#define VTABLE_SLOTS 32

static HMODULE g_ue4ss, g_self;
static SendFn g_send;
static void *g_vtable_copy[VTABLE_SLOTS];
static MemberFn g_dtor;
static int g_done, g_tries;

void Log(const wchar_t *fmt, ...)
{
    wchar_t buf[768];
    va_list ap;
    va_start(ap, fmt);
    int n = _vsnwprintf(buf, 760, fmt, ap);
    va_end(ap);
    if (n < 0 || n > 760) n = 760;
    buf[n] = L'\n';
    buf[n + 1] = 0;
    if (g_send) {
        WStringView v = { buf, (size_t)n + 1 };
        g_send(&v);
    } else {
        OutputDebugStringW(buf);
    }
}

static void OnUpdate(void *self)
{
    (void)self;
    Keys_Frame();
    Pulse_Frame();
    if (g_done) { Prof_Frame(); PerfStep_Frame(); return; }
    if (++g_tries > 600) return;
    g_done = Prof_Install(g_ue4ss, g_self);
}

// The linker folds UE4SS's empty virtuals into one address, so a lookup by address finds the first of several
// slots. Slots follow declaration order: destructor, on_update, on_unreal_init. Each is checked against its export.
static int SlotOf(void **vt, const char *sym, int expected)
{
    void *fn = (void *)GetProcAddress(g_ue4ss, sym);
    return fn && vt[expected] == fn ? expected : -1;
}

__declspec(dllexport) void *start_mod(void)
{
    g_ue4ss = GetModuleHandleA("UE4SS.dll");
    if (!g_ue4ss) return NULL;
    GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (LPCSTR)&start_mod, &g_self);
    g_send = (SendFn)GetProcAddress(g_ue4ss, SYM_SEND);
    MemberFn ctor = (MemberFn)GetProcAddress(g_ue4ss, SYM_CTOR);
    g_dtor = (MemberFn)GetProcAddress(g_ue4ss, SYM_DTOR);
    if (!ctor || !g_dtor) { Log(L"[SNMAS_Native] base class exports missing, not loading"); return NULL; }

    // The vtable symbol is not exported, but the constructor writes the vptr, so read it from the object.
    void **obj = (void **)calloc(1, MOD_OBJECT_BYTES);
    if (!obj) return NULL;
    ctor(obj);
    void **base_vt = (void **)obj[0];
    memcpy(g_vtable_copy, base_vt, sizeof g_vtable_copy);
    int s_update = SlotOf(base_vt, SYM_ON_UPDATE, 1);
    if (s_update < 0) { g_dtor(obj); free(obj); Log(L"[SNMAS_Native] on_update slot not found, not loading"); return NULL; }
    g_vtable_copy[s_update] = (void *)OnUpdate;

    obj[0] = g_vtable_copy;
    if (!Bridge_Install(g_ue4ss, obj)) Log(L"[SNMAS_Native] lua bridge exports missing, the overlay keeps using files");
    Log(L"[SNMAS_Native] loaded");
    Update_Start(g_self);
    return obj;
}

__declspec(dllexport) void uninstall_mod(void *mod)
{
    Prof_Shutdown();
    if (!mod) return;
    g_dtor(mod);
    free(mod);
    Log(L"[SNMAS_Native] unloaded");
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID r)
{
    (void)h; (void)reason; (void)r;
    return TRUE;
}
