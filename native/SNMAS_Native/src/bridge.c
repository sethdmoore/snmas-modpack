// Direct calls between this DLL and the Lua mods. UE4SS gives a C++ mod an on_lua_start event for every Lua mod,
// before that mod's main.lua runs. There we register the SNMAS_* functions in the mod's Lua state and run
// callbacks.lua, which times every callback the mod registers.
//
// The Lua class is called through its exports, which were built by MSVC. A C++ member function takes this in rcx.
// A class bigger than 8 bytes is passed by pointer to a copy. One returned in memory takes its buffer pointer in rdx,
// after this. Both were checked against UE4SS.dll (get_string stores through rdx, set_number jumps to lua_pushnumber).
// The std::string passed to register_function is built by hand in the MSVC release layout.
#include <stdio.h>
#include <string.h>
#include <wchar.h>
#include "snmas.h"

typedef struct { const wchar_t *data; size_t size; } CStringView;
typedef struct { const char *data; size_t size; } StrView;
typedef struct { union { char buf[16]; char *ptr; } u; size_t size, cap; } MsString;
typedef int (*LuaFn)(const void *lua);

typedef void (*OnLuaStartFn)(void *self, const CStringView *mod, void *lua, void *main_lua, void *async_lua, void *hook_lua);
typedef void (*RegisterOnLuaStartFn)(void *self, OnLuaStartFn cb);
typedef void (*RegisterOnLuaStopFn)(void *self, OnLuaStartFn cb);
typedef void (*RegisterFunctionFn)(const void *lua, const MsString *name, const LuaFn *fn);
typedef void (*ExecuteStringFn)(const void *lua, const StrView *code);
typedef void (*SetNumberFn)(const void *lua, double v);
typedef void (*SetBoolFn)(const void *lua, unsigned char v);
typedef void (*SetStringFn)(const void *lua, const char *s, size_t len);
typedef unsigned char (*GetBoolFn)(const void *lua, int index);
typedef double (*GetNumberFn)(const void *lua, int index);
typedef StrView *(*GetStringFn)(const void *lua, StrView *ret, int index);

static RegisterOnLuaStopFn g_register_stop_fn;
static int g_register_stop;
static RegisterFunctionFn g_register_function;
static ExecuteStringFn g_execute_string;
static SetNumberFn g_set_number;
static SetBoolFn g_set_bool;
static SetStringFn g_set_string;
static GetBoolFn g_get_bool;
static GetNumberFn g_get_number;
static GetStringFn g_get_string;
static LARGE_INTEGER g_freq;

// The Lua state of each mod, from on_lua_start until on_lua_stop. Key edges are delivered through these.
#define MODS_MAX 32
typedef struct { char name[64]; void *lua; } ModState;
static ModState g_mods[MODS_MAX];
static int g_mod_count;
static SRWLOCK g_mods_lock = SRWLOCK_INIT;

static const char kCallbacks[] = {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wc23-extensions"
#embed "callbacks.lua"
#pragma clang diagnostic pop
    , 0
};

#define STATS_MAX 12288

static int LuaNow(const void *lua)
{
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    g_set_number(lua, (double)t.QuadPart * 1e6 / (double)g_freq.QuadPart);
    return 1;
}

static int LuaIsProfiling(const void *lua)
{
    g_set_bool(lua, (unsigned char)Prof_Active());
    return 1;
}

static int LuaSetProfiling(const void *lua)
{
    unsigned char on = g_get_bool(lua, 1);
    g_set_bool(lua, (unsigned char)Prof_SetProfiling(on));
    return 1;
}

static int LuaProfilerStats(const void *lua)
{
    static char buf[STATS_MAX];
    size_t n = Prof_CopyStats(buf, sizeof buf);
    g_set_string(lua, buf, n);
    return 1;
}

static int LuaReportLoop(const void *lua)
{
    StrView k = { 0 };
    g_get_string(lua, &k, 1);
    char key[LOOP_KEY];
    size_t n = k.data ? k.size : 0;
    if (n >= sizeof key) n = sizeof key - 1;
    if (n) memcpy(key, k.data, n);
    key[n] = 0;
    double us = g_get_number(lua, 1);
    double calls = g_get_number(lua, 1);
    Loop_Report(key, us, calls);
    return 0;
}

static void ArgString(const void *lua, char *out, size_t cap)
{
    StrView k = { 0 };
    g_get_string(lua, &k, 1);
    size_t n = k.data ? k.size : 0;
    if (n >= cap) n = cap - 1;
    if (n) memcpy(out, k.data, n);
    out[n] = 0;
}

// SNMAS_KeyWatch(mod, key, flags) returns a handle, or 0 when native cannot watch that key.
static int LuaKeyWatch(const void *lua)
{
    char mod[64], key[48];
    ArgString(lua, mod, sizeof mod);
    ArgString(lua, key, sizeof key);
    int flags = (int)g_get_number(lua, 1);
    g_set_number(lua, Keys_Watch(mod, key, flags));
    return 1;
}

static int LuaKeyUnwatch(const void *lua)
{
    char mod[64];
    ArgString(lua, mod, sizeof mod);
    Keys_Unwatch(mod, (int)g_get_number(lua, 1));
    return 0;
}

static int LuaKeyForce(const void *lua)
{
    char list[256];
    ArgString(lua, list, sizeof list);
    Keys_Force(list);
    return 0;
}

// The throttle pass in perfstep.c. Addresses travel as numbers, which hold a 47 bit pointer exactly.
static uintptr_t ArgAddr(const void *lua) { return (uintptr_t)(uint64_t)g_get_number(lua, 1); }

static int LuaPerfReady(const void *lua) { g_set_bool(lua, (unsigned char)Perf_Ready()); return 1; }

static int LuaPerfProbeTick(const void *lua)
{
    uintptr_t a = ArgAddr(lua);
    g_set_number(lua, Perf_ProbeTick(a, (int)g_get_number(lua, 1)));
    return 1;
}

static int LuaPerfProbeState(const void *lua)
{
    uintptr_t a = ArgAddr(lua);
    g_set_number(lua, Perf_ProbeState(a, (int)g_get_number(lua, 1)));
    return 1;
}

static int LuaPerfCalibrate(const void *lua)
{
    uintptr_t a = ArgAddr(lua);
    double x = g_get_number(lua, 1), y = g_get_number(lua, 1), z = g_get_number(lua, 1);
    g_set_bool(lua, (unsigned char)Perf_Calibrate(a, x, y, z));
    return 1;
}

static int LuaPerfConfig(const void *lua)
{
    char s[1024];
    ArgString(lua, s, sizeof s);
    Perf_Config(s);
    return 0;
}

static int LuaPerfRule(const void *lua)
{
    int id = (int)g_get_number(lua, 1);
    char s[256];
    ArgString(lua, s, sizeof s);
    Perf_Rule(id, s);
    return 0;
}

static int LuaPerfReset(const void *lua) { (void)lua; Perf_Reset(); return 0; }

static int LuaPerfAdd(const void *lua)
{
    uintptr_t owner = ArgAddr(lua), obj = ArgAddr(lua);
    int kind = (int)g_get_number(lua, 1), rule = (int)g_get_number(lua, 1);
    double orig = g_get_number(lua, 1), cur = g_get_number(lua, 1);
    int off = (int)g_get_number(lua, 1);
    g_set_number(lua, Perf_Add(owner, obj, kind, rule, orig, cur, off));
    return 1;
}

static int LuaPerfForget(const void *lua)
{
    int h = (int)g_get_number(lua, 1);
    g_set_number(lua, Perf_Forget(h, (int)g_get_number(lua, 1)));
    return 1;
}

static int LuaPerfFree(const void *lua) { Perf_Free((int)g_get_number(lua, 1)); return 0; }

static int LuaPerfSet(const void *lua)
{
    int on = (int)g_get_number(lua, 1);
    Perf_Set(on, (int)g_get_number(lua, 1));
    return 0;
}

static int LuaPerfPause(const void *lua) { Perf_Pause((int)g_get_number(lua, 1)); return 0; }
static int LuaPerfPawn(const void *lua) { Perf_Pawn(ArgAddr(lua)); return 0; }

static int LuaPerfPlayers(const void *lua)
{
    char s[256];
    ArgString(lua, s, sizeof s);
    Perf_Players(s);
    return 0;
}

static int LuaPerfDrain(const void *lua)
{
    static char buf[4096];
    int max = (int)g_get_number(lua, 1);
    size_t n = Perf_Drain(buf, sizeof buf, max, (int)g_get_number(lua, 1));
    g_set_string(lua, buf, n);
    return 1;
}

static int LuaPerfRendered(const void *lua)
{
    static char s[4096];
    ArgString(lua, s, sizeof s);
    Perf_Rendered(s);
    return 0;
}

static int LuaPerfStats(const void *lua)
{
    static char buf[2048];
    size_t n = Perf_Stats(buf, sizeof buf);
    g_set_string(lua, buf, n);
    return 1;
}

int Bridge_Exec(const char *mod, const char *code)
{
    void *lua = NULL;
    AcquireSRWLockShared(&g_mods_lock);
    for (int i = 0; i < g_mod_count; i++) if (!strcmp(g_mods[i].name, mod)) lua = g_mods[i].lua;
    ReleaseSRWLockShared(&g_mods_lock);
    if (!lua) return 0;
    StrView sv = { code, strlen(code) };
    __try {
        g_execute_string(lua, &sv);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        Log(L"[SNMAS_Native] key callback failed in mod %hs, code %lx, its keys are dropped", mod, (unsigned long)GetExceptionCode());
        return 0;
    }
    return 1;
}

// SNMAS_PulseAdd(mod, widget, setter, period, lo, hi): numbers are object addresses and seconds. Returns 1 or 0.
static int LuaPulseAdd(const void *lua)
{
    char mod[64];
    ArgString(lua, mod, sizeof mod);
    uintptr_t widget = (uintptr_t)g_get_number(lua, 1);
    uintptr_t fn = (uintptr_t)g_get_number(lua, 1);
    double period = g_get_number(lua, 1), lo = g_get_number(lua, 1), hi = g_get_number(lua, 1);
    g_set_number(lua, Pulse_Add(mod, widget, fn, period, lo, hi));
    return 1;
}

static int LuaPulseClear(const void *lua)
{
    char mod[64];
    ArgString(lua, mod, sizeof mod);
    Pulse_DropMod(mod);
    return 0;
}

static void ForgetMod(const char *name)
{
    AcquireSRWLockExclusive(&g_mods_lock);
    for (int i = 0; i < g_mod_count; i++) if (!strcmp(g_mods[i].name, name)) { g_mods[i] = g_mods[--g_mod_count]; break; }
    ReleaseSRWLockExclusive(&g_mods_lock);
    Keys_DropMod(name);
    Pulse_DropMod(name);
}

static void OnLuaStop(void *self, const CStringView *mod, void *lua, void *main_lua, void *async_lua, void *hook_lua)
{
    (void)self; (void)lua; (void)main_lua; (void)async_lua; (void)hook_lua;
    char name[64] = "";
    if (mod && mod->data) WideCharToMultiByte(CP_UTF8, 0, mod->data, (int)mod->size, name, sizeof name - 1, NULL, NULL);
    ForgetMod(name);
}

// A name over 15 characters points at the literal, which register_function reads and never frees or writes.
static void Register(const void *lua, const char *name, LuaFn fn)
{
    MsString s;
    size_t n = strlen(name);
    memset(&s, 0, sizeof s);
    if (n <= 15) { memcpy(s.u.buf, name, n + 1); s.cap = 15; }
    else { s.u.ptr = (char *)name; s.cap = n; }
    s.size = n;
    g_register_function(lua, &s, &fn);
}

// Escapes the name as the inside of a Lua double quoted string.
static void Quote(char *out, size_t cap, const char *in)
{
    size_t o = 0;
    for (; *in && o + 5 < cap; in++) {
        unsigned char c = (unsigned char)*in;
        if (c == '"' || c == '\\') { out[o++] = '\\'; out[o++] = (char)c; }
        else if (c < 32) o += (size_t)snprintf(out + o, cap - o, "\\%03d", c);
        else out[o++] = (char)c;
    }
    out[o] = 0;
}

static void OnLuaStart(void *self, const CStringView *mod, void *lua, void *main_lua, void *async_lua, void *hook_lua)
{
    (void)self; (void)main_lua; (void)async_lua; (void)hook_lua;
    char name[256] = "", quoted[1100], head[1200];
    if (mod && mod->data) WideCharToMultiByte(CP_UTF8, 0, mod->data, (int)mod->size, name, sizeof name - 1, NULL, NULL);
    Quote(quoted, sizeof quoted, name);
    if (g_register_stop && name[0]) {
        ForgetMod(name);
        AcquireSRWLockExclusive(&g_mods_lock);
        if (g_mod_count < MODS_MAX) {
            snprintf(g_mods[g_mod_count].name, sizeof g_mods[0].name, "%s", name);
            g_mods[g_mod_count++].lua = lua;
        }
        ReleaseSRWLockExclusive(&g_mods_lock);
    }
    char code[sizeof head + sizeof kCallbacks];
    int n = snprintf(head, sizeof head, "local SNMAS_MOD = \"%s\"\n", quoted);
    memcpy(code, head, (size_t)n);
    memcpy(code + n, kCallbacks, sizeof kCallbacks);
    StrView sv = { code, (size_t)n + sizeof kCallbacks - 1 };
    __try {
        Register(lua, "SNMAS_Now", LuaNow);
        Register(lua, "SNMAS_IsProfiling", LuaIsProfiling);
        Register(lua, "SNMAS_SetProfiling", LuaSetProfiling);
        Register(lua, "SNMAS_ProfilerStats", LuaProfilerStats);
        Register(lua, "SNMAS_ReportLoop", LuaReportLoop);
        Register(lua, "SNMAS_PerfReady", LuaPerfReady);
        Register(lua, "SNMAS_PerfProbeTick", LuaPerfProbeTick);
        Register(lua, "SNMAS_PerfProbeState", LuaPerfProbeState);
        Register(lua, "SNMAS_PerfCalibrate", LuaPerfCalibrate);
        Register(lua, "SNMAS_PerfConfig", LuaPerfConfig);
        Register(lua, "SNMAS_PerfRule", LuaPerfRule);
        Register(lua, "SNMAS_PerfReset", LuaPerfReset);
        Register(lua, "SNMAS_PerfAdd", LuaPerfAdd);
        Register(lua, "SNMAS_PerfForget", LuaPerfForget);
        Register(lua, "SNMAS_PerfFree", LuaPerfFree);
        Register(lua, "SNMAS_PerfSet", LuaPerfSet);
        Register(lua, "SNMAS_PerfPause", LuaPerfPause);
        Register(lua, "SNMAS_PerfPawn", LuaPerfPawn);
        Register(lua, "SNMAS_PerfPlayers", LuaPerfPlayers);
        Register(lua, "SNMAS_PerfDrain", LuaPerfDrain);
        Register(lua, "SNMAS_PerfRendered", LuaPerfRendered);
        Register(lua, "SNMAS_PerfStats", LuaPerfStats);
        // Key watching needs the stop event, or a reloaded mod would leave a dead state to call.
        if (g_register_stop) {
            Register(lua, "SNMAS_KeyWatch", LuaKeyWatch);
            Register(lua, "SNMAS_KeyUnwatch", LuaKeyUnwatch);
            Register(lua, "SNMAS_KeyForce", LuaKeyForce);
            Register(lua, "SNMAS_PulseAdd", LuaPulseAdd);
            Register(lua, "SNMAS_PulseClear", LuaPulseClear);
        }
        g_execute_string(lua, &sv);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        Log(L"[SNMAS_Native] lua bridge failed for mod %hs, code %lx", name, (unsigned long)GetExceptionCode());
    }
}

int Bridge_Install(HMODULE ue4ss, void *mod_object)
{
    RegisterOnLuaStartFn reg = (RegisterOnLuaStartFn)GetProcAddress(ue4ss,
        "?register_on_lua_start@CppUserModBase@RC@@IEAAXP6AXPEAV12@UCStringView@2@AEAVLua@LuaMadeSimple@2@22PEAV452@@Z@Z");
    g_register_function = (RegisterFunctionFn)GetProcAddress(ue4ss,
        "?register_function@Lua@LuaMadeSimple@RC@@QEBAXAEBV?$basic_string@DU?$char_traits@D@std@@V?$allocator@D@2@@std@@AEBQ6AHAEBV123@@Z@Z");
    g_execute_string = (ExecuteStringFn)GetProcAddress(ue4ss,
        "?execute_string@Lua@LuaMadeSimple@RC@@QEBAXV?$basic_string_view@DU?$char_traits@D@std@@@std@@@Z");
    g_set_number = (SetNumberFn)GetProcAddress(ue4ss, "?set_number@Lua@LuaMadeSimple@RC@@QEBAXN@Z");
    g_set_bool = (SetBoolFn)GetProcAddress(ue4ss, "?set_bool@Lua@LuaMadeSimple@RC@@QEBAX_N@Z");
    g_set_string = (SetStringFn)GetProcAddress(ue4ss, "?set_string@Lua@LuaMadeSimple@RC@@QEBAXPEBD_K@Z");
    g_get_bool = (GetBoolFn)GetProcAddress(ue4ss, "?get_bool@Lua@LuaMadeSimple@RC@@QEBA_NH@Z");
    g_get_number = (GetNumberFn)GetProcAddress(ue4ss, "?get_number@Lua@LuaMadeSimple@RC@@QEBANH@Z");
    g_get_string = (GetStringFn)GetProcAddress(ue4ss,
        "?get_string@Lua@LuaMadeSimple@RC@@QEBA?AV?$basic_string_view@DU?$char_traits@D@std@@@std@@H@Z");
    if (!reg || !g_register_function || !g_execute_string || !g_set_number || !g_set_bool || !g_set_string || !g_get_bool ||
        !g_get_number || !g_get_string)
        return 0;
    QueryPerformanceFrequency(&g_freq);
    g_register_stop_fn = (RegisterOnLuaStopFn)GetProcAddress(ue4ss,
        "?register_on_lua_stop@CppUserModBase@RC@@IEAAXP6AXPEAV12@UCStringView@2@AEAVLua@LuaMadeSimple@2@22PEAV452@@Z@Z");
    if (g_register_stop_fn) { g_register_stop = 1; g_register_stop_fn(mod_object, OnLuaStop); }
    reg(mod_object, OnLuaStart);
    return 1;
}
