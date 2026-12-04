// Profiler: times every FActorTickFunction and FActorComponentTickFunction ExecuteTick, every
// UObject::ProcessEvent and every Blueprint function run through ProcessInternal, and logs the top entries by
// exclusive time on a fixed interval. Everything is resolved at runtime through UE4SS exports and reflection.
// Engine layouts used here were checked against UE 4.26 source (FTickFunction, UObjectBase, FFrame).
//
// Each hook installs independently. A hook that cannot be set up logs why and stays off, and a hook that
// faults while running switches itself off. All timing is taken on the game thread only.
//
// Crash fixed here (2026-12-03): the UFunction scan read 0x120 bytes past the end of each UFunction (the object is
// 0xC0 bytes in UE 4.26, the scan ran to +0x180). On the object at the end of an allocator block that read hit an
// unmapped page (0x19cc0000) and the SEH handler did not stop it under Proton. Now every walk reads only inside
// the object, bounded by the class's PropertiesSize, and checks with VirtualQuery before it reads. SEH stays as
// a second net only. Nothing is patched unless the target address was verified first.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "snmas.h"
#include "scan.h"

enum { K_ACTOR_TICK, K_COMP_TICK, K_PROCESS_EVENT, K_BP_FUNCTION, K_COUNT };
static const wchar_t *const kKindName[K_COUNT] = { L"ActorTick", L"CompTick", L"ProcessEvent", L"BPFunction" };
static const char *const kKindNarrow[K_COUNT] = { "ActorTick", "CompTick", "ProcessEvent", "BPFunction" };
static const wchar_t *const kHookName[K_COUNT] = { L"hook_actor_tick", L"hook_component_tick", L"hook_process_event", L"hook_process_internal" };

// UObjectBase: vptr, flags, index, ClassPrivate, NamePrivate, OuterPrivate.
#define OFF_CLASS 0x10
#define OFF_OUTER 0x20
// UStruct::PropertiesSize in this build is 0x58 (UE4SS log: UStruct::PropertiesSize = 0x58). UField ends at 0x30, FStructBaseChain adds 16 bytes.
#define OFF_PROPERTIES_SIZE 0x58
#define UFUNCTION_MIN_SIZE 0xC8
#define UFUNCTION_MAX_SIZE 0x200
#define OFF_UFUNCTION_FIRST 0xB0
// FTickFunction is 40 bytes with a vptr, so the Target of the actor and component variants follows it.
#define OFF_TICK_TARGET 0x28
// FFrame derives from FOutputDevice (vptr and two bools), then Node.
#define OFF_FRAME_NODE 0x10
// vtable of FTickFunction: destructor, ExecuteTick, DiagnosticMessage, DiagnosticContext.
#define SLOT_EXECUTE_TICK 1
#define VTABLE_SCAN 200
#define MAX_ENTRIES 8192
#define NAME_CHARS 96

// MSVC std::wstring: 16 byte union (inline buffer or pointer), size, capacity.
typedef struct { union { wchar_t buf[8]; wchar_t *ptr; } u; size_t size, cap; } WStr;

typedef WStr *(*GetNameFn)(void *obj, WStr *out);
typedef void *(*FindPropertyFn)(void *ustruct, uint64_t fname);
typedef void (*FNameCtorFn)(void *self, const wchar_t *name, int find, void *unused);
typedef int *(*GetOffsetFn)(void *prop);
typedef void *(*GetFuncPtrFn)(void *ufunction);
typedef void *(*FindObjectFn)(void *cls, void *outer, const wchar_t *path, char exact, void *searcher);
typedef void (*ExecuteTickFn)(void *self, float dt, int tick_type, int thread, void *graph_event);
typedef void (*ProcessEventFn)(void *self, void *fn, void *parms);
typedef void (*ProcessInternalFn)(void *ctx, void *frame, void *result);

static HMODULE g_ue4ss;
static GetNameFn g_getname;
static FindObjectFn g_findobject;
static volatile LONG g_on[K_COUNT];
static volatile LONG g_tid;
static LARGE_INTEGER g_freq;
static uint64_t g_next_report, g_next_sweep, g_window_start;
static int g_report_seconds = 10, g_top = 30;

static ExecuteTickFn g_orig_actor_tick, g_orig_comp_tick;
static ProcessEventFn g_orig_pe;
static ProcessInternalFn g_orig_pi;
static void *g_ufunction_class;
static int g_func_offset = -1;
static int g_uf_size;
static int g_bp_delay_seconds = 15, g_sweep_seconds = 5;
static uint64_t g_bp_ready_at;
static uint8_t *g_text_lo, *g_text_hi;
static ProcessEventFn g_orig_pe_actor;
static long g_pe_patched, g_pe_patched_actor;
static uint64_t g_pi_address;
static void **g_object_array;
static long g_patched_functions;

typedef struct { uintptr_t key; int kind; uint64_t calls, incl, self; wchar_t name[NAME_CHARS]; } Entry;
static Entry g_tab[MAX_ENTRIES];
static long g_dropped;
static uint64_t g_child;

// Overlay mode (native.cfg overlay = 1). The hooks stay installed, but time nothing until SNMAS_ProfilerOverlay
// turns profiling on. A current overlay calls SNMAS_SetProfiling and reads SNMAS_ProfilerStats, both direct calls
// into this DLL. An older overlay creates profile.on and reads stats.txt, which stay as the fallback: the files are
// used until the first SNMAS_SetProfiling call. Every second the numbers go to the stats text.
static int g_overlay;
static volatile LONG g_active, g_want_bridge, g_bridge_used;
static SRWLOCK g_snap_lock = SRWLOCK_INIT;
static char g_snap[12288];
static size_t g_snap_len;
static uint64_t g_next_loop_log;
#define LOOP_ROWS 8
#define LOOP_LOG_ROWS 10
#define LOOP_LOG_SECONDS 10
static char g_flag_path[MAX_PATH], g_stats_path[MAX_PATH], g_stats_tmp[MAX_PATH];
static uint64_t g_over_ticks, g_over_calls, g_qpc_cost, g_frame_cost_ticks;
static uint64_t g_frame_last, g_win_start, g_next_second, g_seq;
static double g_frame_worst_ms;
static uint64_t g_frames, g_updates, g_gfc_last, g_gfc_seen;
static ThreadTimeAddrs g_tt;
static const volatile uint64_t *g_gfc;
typedef struct { double sum, max; uint64_t n; } Stat;
static Stat g_stat_game, g_stat_render, g_stat_gpu, g_stat_rhi;

static inline uint64_t Now(void)
{
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return (uint64_t)t.QuadPart;
}

// True when [p, p+n) is committed, readable memory. The last region is cached so a walk over neighbours is cheap.
static int Readable(const void *p, size_t n)
{
    static uintptr_t lo, hi;
    uintptr_t a = (uintptr_t)p, e = a + n;
    if (a < 0x10000 || e < a) return 0;
    if (a >= lo && e <= hi) return 1;
    while (a < e) {
        MEMORY_BASIC_INFORMATION mbi;
        if (!VirtualQuery((void *)a, &mbi, sizeof mbi) || mbi.State != MEM_COMMIT) return 0;
        if (mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD)) return 0;
        if (!(mbi.Protect & (PAGE_READONLY | PAGE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY))) return 0;
        uintptr_t rend = (uintptr_t)mbi.BaseAddress + mbi.RegionSize;
        if (rend <= a) return 0;
        lo = (uintptr_t)mbi.BaseAddress;
        hi = rend;
        a = rend;
    }
    return 1;
}

static void CopyName(void *obj, wchar_t *dst, size_t cap)
{
    if (!Readable(obj, 0x30)) { wcscpy(dst, L"(unreadable)"); return; }
    WStr s;
    memset(&s, 0, sizeof s);
    g_getname(obj, &s);
    const wchar_t *p = s.cap > 7 ? s.u.ptr : s.u.buf;
    size_t n = s.size < cap - 1 ? s.size : cap - 1;
    if (p) memcpy(dst, p, n * sizeof(wchar_t));
    dst[n] = 0;
}

static void ResolveName(Entry *e)
{
    e->name[0] = 0;
    __try {
        if (!e->key) { wcscpy(e->name, L"(unknown)"); return; }
        if (e->kind == K_PROCESS_EVENT || e->kind == K_BP_FUNCTION) {
            wchar_t outer[NAME_CHARS / 2];
            outer[0] = 0;
            void *o = Readable((void *)e->key, 0x30) ? *(void **)(e->key + OFF_OUTER) : NULL;
            if (o) CopyName(o, outer, NAME_CHARS / 2);
            wchar_t fn[NAME_CHARS / 2];
            CopyName((void *)e->key, fn, NAME_CHARS / 2);
            _snwprintf(e->name, NAME_CHARS - 1, L"%ls.%ls", outer, fn);
        } else {
            CopyName((void *)e->key, e->name, NAME_CHARS);
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        wcscpy(e->name, L"(name fault)");
    }
    e->name[NAME_CHARS - 1] = 0;
}

static Entry *Lookup(int kind, uintptr_t key)
{
    uint64_t h = ((uint64_t)key >> 3) * 0x9E3779B97F4A7C15ull + (uint64_t)kind;
    size_t i = (size_t)(h >> 40) & (MAX_ENTRIES - 1);
    for (int probe = 0; probe < 64; probe++, i = (i + 1) & (MAX_ENTRIES - 1)) {
        Entry *e = &g_tab[i];
        if (e->calls == 0 && e->key == 0 && e->name[0] == 0) {
            e->key = key;
            e->kind = kind;
            ResolveName(e);
            if (e->name[0] == 0) wcscpy(e->name, L"(empty)");
            return e;
        }
        if (e->key == key && e->kind == kind) return e;
    }
    g_dropped++;
    return NULL;
}

static void Report(uint64_t now);
static void SweepFunctions(void);
static void *ObjectAt(int32_t index, int32_t *num_out);
static int Readable(const void *p, size_t n);
static uint8_t *AsUFunction(int32_t i);
static int InExe(void *p);
static int InText(uint64_t v);

static inline void Record(int kind, uintptr_t key, uint64_t t0, uint64_t saved_child)
{
    uint64_t t1 = Now();
    uint64_t incl = t1 - t0;
    uint64_t self = incl > g_child ? incl - g_child : 0;
    g_child = saved_child + incl;
    Entry *e = Lookup(kind, key);
    if (e) { e->calls++; e->incl += incl; e->self += self; }
    g_over_ticks += Now() - t1;
    g_over_calls++;
}

static inline int OnGameThread(int kind)
{
    if (!g_on[kind] || !g_active) return 0;
    DWORD tid = GetCurrentThreadId();
    if (!g_tid && kind == K_ACTOR_TICK) InterlockedCompareExchange(&g_tid, (LONG)tid, 0);
    return (DWORD)g_tid == tid;
}

static volatile LONG g_bp_pending;

static void SetupBlueprintHook(void)
{
    // Blueprint functions all share one Func pointer, ProcessInternal. Find its field offset in UFunction and the
    // address by counting: the pair that repeats across most functions is it. UE4SS's own address must agree.
    HMODULE ue4ss = g_ue4ss;
    uint64_t *pi_info = (uint64_t *)GetProcAddress(ue4ss, "?ProcessInternalInternal@UObject@Unreal@RC@@2V?$Function@$$A6AXPEAVUObject@Unreal@RC@@AEAUFFrame@23@PEAX@Z@3@A");
    GetFuncPtrFn get_func = (GetFuncPtrFn)GetProcAddress(ue4ss, "?GetFuncPtr@UFunction@Unreal@RC@@QEAAP6AXPEAVUObject@23@AEAUFFrame@23@PEAX@ZXZ");
    if (!g_ufunction_class || !get_func || !pi_info) {
        Log(L"[SNMAS_Native] hook_process_internal off: missing UFunction class or exports");
        return;
    }
    if (!Readable(g_ufunction_class, OFF_PROPERTIES_SIZE + 4)) {
        Log(L"[SNMAS_Native] hook_process_internal off: UFunction class not readable");
        return;
    }
    g_uf_size = *(int32_t *)((uint8_t *)g_ufunction_class + OFF_PROPERTIES_SIZE);
    if (g_uf_size < UFUNCTION_MIN_SIZE || g_uf_size > UFUNCTION_MAX_SIZE) {
        Log(L"[SNMAS_Native] hook_process_internal off: UFunction size %d is outside the expected range, nothing scanned", g_uf_size);
        g_uf_size = 0;
        return;
    }
    int32_t num = 0;
    ObjectAt(0, &num);
    Log(L"[SNMAS_Native] scanning %d objects for UFunction, size 0x%x", num, g_uf_size);
    enum { MAX_CAND = 64 };
    uint64_t cand_val[MAX_CAND] = { 0 };
    int cand_off[MAX_CAND] = { 0 }, cand_n[MAX_CAND] = { 0 };
    int cands = 0;
    __try {
        for (int32_t i = 0; i < num; i++) {
            uint8_t *obj = AsUFunction(i);
            if (!obj) continue;
            uint64_t fp = (uint64_t)(uintptr_t)get_func(obj);
            if (!fp || !InExe((void *)fp)) continue;
            for (int off = OFF_UFUNCTION_FIRST; off + 8 <= g_uf_size; off += 8) {
                if (*(uint64_t *)(obj + off) != fp) continue;
                int c = 0;
                for (; c < cands; c++) if (cand_val[c] == fp && cand_off[c] == off) break;
                if (c == cands && cands < MAX_CAND) { cand_val[c] = fp; cand_off[c] = off; cands++; }
                if (c < cands) cand_n[c]++;
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        Log(L"[SNMAS_Native] hook_process_internal off: object walk faulted");
        cands = 0;
    }
    int best = -1;
    for (int c = 0; c < cands; c++) if (best < 0 || cand_n[c] > cand_n[best]) best = c;
    if (best < 0 || cand_n[best] < 20) {
        Log(L"[SNMAS_Native] hook_process_internal off: no repeated Func pointer found (%d candidates)", cands);
    } else if (cand_val[best] != pi_info[0] && cand_val[best] != pi_info[1] && cand_val[best] != pi_info[2]) {
        Log(L"[SNMAS_Native] hook_process_internal off: Func pointer %p does not match UE4SS's ProcessInternal", (void *)(uintptr_t)cand_val[best]);
    } else {
        g_func_offset = cand_off[best];
        g_pi_address = cand_val[best];
        g_orig_pi = (ProcessInternalFn)(uintptr_t)g_pi_address;
        g_on[K_BP_FUNCTION] = 1;
        if (g_func_offset + 8 != g_uf_size) Log(L"[SNMAS_Native] note: Func at +0x%x is not the last UFunction member (size 0x%x)", g_func_offset, g_uf_size);
        Log(L"[SNMAS_Native] BPFunction on, UFunction::Func at +0x%x, ProcessInternal %p, %d functions share it", g_func_offset, (void *)g_orig_pi, cand_n[best]);
    }
}

static uintptr_t TickClass(void *self, int kind)
{
    uintptr_t cls = 0;
    __try {
        uintptr_t target = *(uintptr_t *)((char *)self + OFF_TICK_TARGET);
        if (target > 0x10000 && target < 0x800000000000ull && !(target & 7)) cls = *(uintptr_t *)(target + OFF_CLASS);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        InterlockedExchange(&g_on[kind], 0);
    }
    return cls;
}

static void HookActorTick(void *self, float dt, int tt, int th, void *ev)
{
    if (!OnGameThread(K_ACTOR_TICK)) { g_orig_actor_tick(self, dt, tt, th, ev); return; }
    uintptr_t cls = TickClass(self, K_ACTOR_TICK);
    uint64_t saved = g_child;
    g_child = 0;
    uint64_t t0 = Now();
    g_orig_actor_tick(self, dt, tt, th, ev);
    Record(K_ACTOR_TICK, cls, t0, saved);
    uint64_t now = Now();
    if (now >= g_next_sweep) {
        if (g_bp_pending && now >= g_bp_ready_at) { g_bp_pending = 0; SetupBlueprintHook(); }
        SweepFunctions();
        g_next_sweep = now + (uint64_t)g_freq.QuadPart * (uint64_t)g_sweep_seconds;
    }
    if (!g_overlay && now >= g_next_report) Report(now);
}

static void HookCompTick(void *self, float dt, int tt, int th, void *ev)
{
    if (!OnGameThread(K_COMP_TICK)) { g_orig_comp_tick(self, dt, tt, th, ev); return; }
    uintptr_t cls = TickClass(self, K_COMP_TICK);
    uint64_t saved = g_child;
    g_child = 0;
    uint64_t t0 = Now();
    g_orig_comp_tick(self, dt, tt, th, ev);
    Record(K_COMP_TICK, cls, t0, saved);
}

static inline void TimedProcessEvent(ProcessEventFn orig, void *self, void *fn, void *parms)
{
    if (!OnGameThread(K_PROCESS_EVENT)) { orig(self, fn, parms); return; }
    uint64_t saved = g_child;
    g_child = 0;
    uint64_t t0 = Now();
    orig(self, fn, parms);
    Record(K_PROCESS_EVENT, (uintptr_t)fn, t0, saved);
}

static void HookProcessEvent(void *self, void *fn, void *parms) { TimedProcessEvent(g_orig_pe, self, fn, parms); }
// AActor overrides ProcessEvent and calls the UObject one directly, so it needs its own wrapper.
static void HookProcessEventActor(void *self, void *fn, void *parms) { TimedProcessEvent(g_orig_pe_actor, self, fn, parms); }

static void HookProcessInternal(void *ctx, void *frame, void *result)
{
    if (!OnGameThread(K_BP_FUNCTION)) { g_orig_pi(ctx, frame, result); return; }
    uintptr_t node = 0;
    __try {
        node = *(uintptr_t *)((char *)frame + OFF_FRAME_NODE);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        InterlockedExchange(&g_on[K_BP_FUNCTION], 0);
    }
    uint64_t saved = g_child;
    g_child = 0;
    uint64_t t0 = Now();
    g_orig_pi(ctx, frame, result);
    Record(K_BP_FUNCTION, node, t0, saved);
}

static int Cmp(const void *a, const void *b)
{
    const Entry *x = *(const Entry *const *)a, *y = *(const Entry *const *)b;
    return x->self < y->self ? 1 : x->self > y->self ? -1 : 0;
}

static void Report(uint64_t now)
{
    double to_ms = 1000.0 / (double)g_freq.QuadPart;
    double window = (double)(now - g_window_start) / (double)g_freq.QuadPart;
    if (window <= 0) window = 1;
    static Entry *sorted[MAX_ENTRIES];
    size_t n = 0;
    double total[K_COUNT] = { 0 };
    for (size_t i = 0; i < MAX_ENTRIES; i++) {
        if (g_tab[i].calls == 0) continue;
        sorted[n++] = &g_tab[i];
        total[g_tab[i].kind] += (double)g_tab[i].self * to_ms;
    }
    qsort(sorted, n, sizeof sorted[0], Cmp);
    Log(L"[SNMAS_Native] prof window %.1f s, game thread %lu, exclusive ms per second: actor %.2f, component %.2f, event %.2f, blueprint %.2f, entries %zu, dropped %ld, patched functions %ld",
        window, (unsigned long)g_tid, total[0] / window, total[1] / window, total[2] / window, total[3] / window, n, g_dropped, g_patched_functions);
    for (size_t i = 0; i < n && i < (size_t)g_top; i++) {
        Entry *e = sorted[i];
        double self_ms = (double)e->self * to_ms, incl_ms = (double)e->incl * to_ms;
        Log(L"[SNMAS_Native] prof %2zu %-12ls %-60ls calls/s %8.1f self ms/s %7.3f incl ms/s %7.3f avg us %7.2f",
            i + 1, kKindName[e->kind], e->name, (double)e->calls / window, self_ms / window, incl_ms / window,
            incl_ms * 1000.0 / (double)e->calls);
    }
    for (size_t i = 0; i < MAX_ENTRIES; i++) { g_tab[i].calls = g_tab[i].incl = g_tab[i].self = 0; }
    g_window_start = now;
    g_next_report = now + (uint64_t)g_freq.QuadPart * (uint64_t)g_report_seconds;
}

// FUObjectArray in UE 4.26: three int32, a bool, then the chunked array at 0x10. Each chunk holds 65536
// FUObjectItem of 24 bytes, the object pointer first.
static void *ObjectAt(int32_t index, int32_t *num_out)
{
    uint8_t *arr = (uint8_t *)g_object_array;
    if (num_out) *num_out = 0;
    if (!Readable(arr, 0x30)) return NULL;
    int32_t num = *(int32_t *)(arr + 0x24);
    int32_t max = *(int32_t *)(arr + 0x20);
    if (num < 0 || num > max || max > (1 << 24)) return NULL;
    if (num_out) *num_out = num;
    if (index < 0 || index >= num) return NULL;
    uint8_t **chunks = *(uint8_t ***)(arr + 0x10);
    if (!Readable(chunks + (index >> 16), sizeof(void *))) return NULL;
    uint8_t *chunk = chunks[index >> 16];
    uint8_t *item = chunk + (size_t)(index & 0xFFFF) * 24;
    if (!chunk || !Readable(item, 8)) return NULL;
    return *(void **)item;
}

// A UFunction candidate: object pointer aligned, readable over its whole size, class is UFunction.
static uint8_t *AsUFunction(int32_t i)
{
    uint8_t *obj = (uint8_t *)ObjectAt(i, NULL);
    if (!obj || ((uintptr_t)obj & 7)) return NULL;
    if (!Readable(obj, (size_t)g_uf_size)) return NULL;
    if (*(void **)(obj + OFF_CLASS) != g_ufunction_class) return NULL;
    return obj;
}

static void SweepFunctions(void)
{
    if (!g_on[K_BP_FUNCTION] || !g_ufunction_class || g_uf_size <= 0) return;
    GetFuncPtrFn get_func = (GetFuncPtrFn)GetProcAddress(g_ue4ss, "?GetFuncPtr@UFunction@Unreal@RC@@QEAAP6AXPEAVUObject@23@AEAUFFrame@23@PEAX@ZXZ");
    if (!get_func) return;
    int32_t num = 0;
    ObjectAt(0, &num);
    long before = g_patched_functions;
    __try {
        for (int32_t i = 0; i < num; i++) {
            uint8_t *obj = AsUFunction(i);
            if (!obj) continue;
            uint64_t *slot = (uint64_t *)(obj + g_func_offset);
            if (*slot != g_pi_address) continue;
            if ((void *)*slot != get_func(obj)) continue;
            *slot = (uint64_t)(uintptr_t)HookProcessInternal;
            g_patched_functions++;
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        InterlockedExchange(&g_on[K_BP_FUNCTION], 0);
        Log(L"[SNMAS_Native] blueprint function sweep faulted, hook_process_internal off");
    }
    if (g_patched_functions != before) Log(L"[SNMAS_Native] sweep patched %ld UFunctions (%ld total)", g_patched_functions - before, g_patched_functions);
}

static int PatchSlot(void **vt, int slot, void *fn, void **orig)
{
    DWORD old;
    if (!VirtualProtect(&vt[slot], sizeof(void *), PAGE_READWRITE, &old)) return 0;
    *orig = vt[slot];
    vt[slot] = fn;
    VirtualProtect(&vt[slot], sizeof(void *), old, &old);
    return 1;
}

static int InExe(void *p)
{
    HMODULE exe = GetModuleHandleA(NULL);
    uint8_t *base = (uint8_t *)exe;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    return (uint8_t *)p >= base && (uint8_t *)p < base + nt->OptionalHeader.SizeOfImage;
}

static int InText(uint64_t v)
{
    return g_text_lo && (uint8_t *)(uintptr_t)v >= g_text_lo && (uint8_t *)(uintptr_t)v < g_text_hi;
}

// Patches every vtable in the exe's .rdata that holds `target` at slot `slot`. A slot counts as a vtable entry only
// when exactly `slot` code pointers sit before it, so a stray copy of the address elsewhere is left alone.
static long PatchVtables(uint64_t target, int slot, void *hook)
{
    uint8_t *base = (uint8_t *)GetModuleHandleA(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_SECTION_HEADER *sec = IMAGE_FIRST_SECTION(nt);
    long patched = 0;
    for (int s = 0; s < nt->FileHeader.NumberOfSections; s++) {
        if (memcmp(sec[s].Name, ".rdata", 6) != 0) continue;
        uint64_t *lo = (uint64_t *)(base + sec[s].VirtualAddress), *hi = lo + sec[s].Misc.VirtualSize / 8;
        if (!Readable(lo, (size_t)(hi - lo) * 8)) { Log(L"[SNMAS_Native] .rdata not readable, no vtables patched"); return 0; }
        for (uint64_t *p = lo + slot + 1; p < hi; p++) {
            if (*p != target || InText(p[-slot - 1])) continue;
            int ok = 1;
            for (int k = 1; k <= slot && ok; k++) ok = InText(p[-k]);
            if (!ok) continue;
            DWORD old;
            if (!VirtualProtect(p, 8, PAGE_READWRITE, &old)) continue;
            *p = (uint64_t)(uintptr_t)hook;
            VirtualProtect(p, 8, old, &old);
            patched++;
        }
    }
    return patched;
}

static void LoadConfig(HMODULE self, int enabled[K_COUNT])
{
    char path[MAX_PATH];
    if (!GetModuleFileNameA(self, path, MAX_PATH)) return;
    char *slash = strrchr(path, '\\');
    if (!slash) return;
    strcpy(slash, "\\..\\native.cfg");
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[256];
    while (fgets(line, sizeof line, f)) {
        char key[128];
        int v;
        if (sscanf(line, "%127[a-z_] = %d", key, &v) != 2) continue;
        if (!strcmp(key, "overlay")) g_overlay = v != 0;
        else if (!strcmp(key, "report_seconds") && v > 0) g_report_seconds = v;
        else if (!strcmp(key, "bp_start_delay_seconds") && v >= 0) g_bp_delay_seconds = v;
        else if (!strcmp(key, "sweep_interval_seconds") && v > 0) g_sweep_seconds = v;
        else if (!strcmp(key, "top") && v > 0) g_top = v;
        else for (int k = 0; k < K_COUNT; k++) {
            wchar_t wk[64];
            swprintf(wk, 64, L"%hs", key);
            if (!wcscmp(wk, kHookName[k])) enabled[k] = v != 0;
        }
    }
    fclose(f);
    Log(L"[SNMAS_Native] config read from %hs", path);
}


// Overlay support ---------------------------------------------------------------------------------------------

#define OVERLAY_ROWS 8

static double TicksToMs(uint64_t t) { return (double)t * 1000.0 / (double)g_freq.QuadPart; }

static void Accumulate(Stat *s, const volatile uint32_t *p)
{
    if (!p) return;
    double ms = TicksToMs(*p);
    // A value above a second is a stale or wrong address, not a frame time.
    if (ms > 1000.0) return;
    s->sum += ms;
    if (ms > s->max) s->max = ms;
    s->n++;
}

static void FindThreadTimes(void)
{
    __try {
        void *fn = g_findobject(NULL, NULL, L"/Script/Engine.KismetSystemLibrary:GetFrameCount", 0, NULL);
        GetFuncPtrFn get_func = (GetFuncPtrFn)GetProcAddress(g_ue4ss, "?GetFuncPtr@UFunction@Unreal@RC@@QEAAP6AXPEAVUObject@23@AEAUFFrame@23@PEAX@ZXZ");
        if (!fn || !get_func) { Log(L"[SNMAS_Native] overlay: GetFrameCount not found, no thread times"); return; }
        const uint8_t *thunk = (const uint8_t *)get_func(fn);
        if (!thunk || !InText((uint64_t)(uintptr_t)thunk)) { Log(L"[SNMAS_Native] overlay: GetFrameCount thunk is not in .text, no thread times"); return; }
        const uint8_t *gfc = Scan_FrameCounter(thunk, g_text_lo, g_text_hi);
        if (!gfc) { Log(L"[SNMAS_Native] overlay: GFrameCounter not found behind the thunk, no thread times"); return; }
        g_gfc = (const volatile uint64_t *)gfc;
        uint64_t t0 = Now();
        int ok = Scan_ThreadTimes(g_text_lo, g_text_hi, gfc, &g_tt);
        Log(L"[SNMAS_Native] overlay: GFrameCounter %p, scan %.0f ms, game %p render %p rhi %p gpu %p%ls", gfc,
            TicksToMs(Now() - t0), g_tt.game, g_tt.render, g_tt.rhi, g_tt.gpu, ok ? L"" : L" (not found)");
        if (!ok) memset(&g_tt, 0, sizeof g_tt);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        Log(L"[SNMAS_Native] overlay: thread time scan faulted");
        memset(&g_tt, 0, sizeof g_tt);
        g_gfc = NULL;
    }
}

static void ResetWindow(uint64_t now)
{
    for (size_t i = 0; i < MAX_ENTRIES; i++) g_tab[i].calls = g_tab[i].incl = g_tab[i].self = 0;
    Stat z = { 0 };
    g_stat_game = g_stat_render = g_stat_gpu = g_stat_rhi = z;
    g_over_ticks = g_over_calls = g_frame_cost_ticks = 0;
    g_frames = g_updates = 0;
    g_frame_worst_ms = 0;
    g_win_start = now;
    g_gfc_last = g_gfc ? *g_gfc : 0;
}

static void Put(char *buf, size_t cap, size_t *len, const char *fmt, ...)
{
    if (*len >= cap) return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf + *len, cap - *len, fmt, ap);
    va_end(ap);
    if (n < 0 || (size_t)n >= cap - *len) { buf[*len] = 0; *len = cap; return; }
    *len += (size_t)n;
}

static void Clean(char *s)
{
    for (; *s; s++) if (*s == '\t' || *s == '\n' || *s == '\r') *s = ' ';
}

static void WriteStats(uint64_t now)
{
    double window = (double)(now - g_win_start) / (double)g_freq.QuadPart;
    if (window <= 0.01) return;
    double to_ms = 1000.0 / (double)g_freq.QuadPart;
    Entry *top[OVERLAY_ROWS] = { 0 };
    int nt = 0;
    long entries = 0;
    for (size_t i = 0; i < MAX_ENTRIES; i++) {
        Entry *e = &g_tab[i];
        if (e->calls == 0) continue;
        entries++;
        int at = nt;
        while (at > 0 && top[at - 1]->self < e->self) at--;
        if (at >= OVERLAY_ROWS) continue;
        int last = nt < OVERLAY_ROWS ? nt : OVERLAY_ROWS - 1;
        for (int j = last; j > at; j--) top[j] = top[j - 1];
        top[at] = e;
        if (nt < OVERLAY_ROWS) nt++;
    }
    uint64_t frames = g_gfc ? (*g_gfc - g_gfc_last) : g_updates;
    double fps = frames / window;
    double over_ms = TicksToMs(g_over_ticks + g_over_calls * g_qpc_cost + g_frame_cost_ticks);
    static char text[sizeof g_snap];
    size_t len = 0;
    const size_t cap = sizeof text;
    Put(text, cap, &len, "v=1\nseq=%llu\nwindow=%.3f\nfps=%.2f\nframes=%llu\nupdates=%llu\nframe_avg_ms=%.3f\nframe_worst_ms=%.3f\n",
        (unsigned long long)++g_seq, window, fps, (unsigned long long)frames, (unsigned long long)g_updates,
        frames ? window * 1000.0 / (double)frames : 0.0, g_frame_worst_ms);
    const struct { const char *n; Stat *s; const void *addr; } th[4] = {
        { "game", &g_stat_game, g_tt.game }, { "render", &g_stat_render, g_tt.render },
        { "gpu", &g_stat_gpu, g_tt.gpu }, { "rhi", &g_stat_rhi, g_tt.rhi } };
    for (int i = 0; i < 4; i++) {
        if (th[i].addr && th[i].s->n) Put(text, cap, &len, "%s_ms=%.3f\n%s_max_ms=%.3f\n", th[i].n, th[i].s->sum / (double)th[i].s->n, th[i].n, th[i].s->max);
    }
    Put(text, cap, &len, "cost_ms_s=%.3f\nentries=%ld\ndropped=%ld\nhooks=%d%d%d%d\n", over_ms / window, entries, g_dropped,
        (int)g_on[K_ACTOR_TICK], (int)g_on[K_COMP_TICK], (int)g_on[K_PROCESS_EVENT], (int)g_on[K_BP_FUNCTION]);
    for (int i = 0; i < nt; i++) {
        char name[NAME_CHARS * 3];
        WideCharToMultiByte(CP_UTF8, 0, top[i]->name, -1, name, sizeof name, NULL, NULL);
        Clean(name);
        Put(text, cap, &len, "row\t%s\t%s\t%.3f\t%.1f\n", kKindNarrow[top[i]->kind], name, (double)top[i]->self * to_ms / window,
            (double)top[i]->calls / window);
    }
    LoopRow loops[LOOP_ROWS];
    int nl = Loop_Top(loops, LOOP_ROWS);
    for (int i = 0; i < nl; i++) {
        Clean(loops[i].key);
        Put(text, cap, &len, "loop\t%s\t%.3f\t%.1f\n", loops[i].key, loops[i].ms_s, loops[i].calls_s);
    }
    if (len >= cap) len = strlen(text);
    AcquireSRWLockExclusive(&g_snap_lock);
    memcpy(g_snap, text, len);
    g_snap_len = len;
    ReleaseSRWLockExclusive(&g_snap_lock);
    if (g_bridge_used) return;
    FILE *f = fopen(g_stats_tmp, "wb");
    if (!f) return;
    fwrite(text, 1, len, f);
    fclose(f);
    MoveFileExA(g_stats_tmp, g_stats_path, MOVEFILE_REPLACE_EXISTING);
}

int Prof_SetProfiling(int on)
{
    InterlockedExchange(&g_want_bridge, on != 0);
    InterlockedExchange(&g_bridge_used, 1);
    return g_overlay;
}

int Prof_Active(void) { return (int)g_active; }

size_t Prof_CopyStats(char *out, size_t cap)
{
    AcquireSRWLockShared(&g_snap_lock);
    size_t n = g_active && g_snap_len < cap ? g_snap_len : 0;
    memcpy(out, g_snap, n);
    ReleaseSRWLockShared(&g_snap_lock);
    return n;
}

// Called once per frame from UE4SS's on_update, on the game thread.
void Prof_Frame(void)
{
    if (!g_overlay) return;
    uint64_t now = Now();
    // on_update can run more than once per rendered frame, so a frame is only counted when GFrameCounter moved.
    uint64_t gfc = g_gfc ? *g_gfc : 0;
    int new_frame = !g_gfc || gfc != g_gfc_seen;
    if (g_gfc) g_gfc_seen = gfc;
    if (g_active) {
        g_updates++;
        if (g_frame_last && new_frame) {
            double ms = TicksToMs(now - g_frame_last);
            if (ms > g_frame_worst_ms) g_frame_worst_ms = ms;
            Accumulate(&g_stat_game, g_tt.game ? (const volatile uint32_t *)g_tt.game : NULL);
            Accumulate(&g_stat_render, g_tt.render ? (const volatile uint32_t *)g_tt.render : NULL);
            Accumulate(&g_stat_gpu, g_tt.gpu ? (const volatile uint32_t *)g_tt.gpu : NULL);
            Accumulate(&g_stat_rhi, g_tt.rhi ? (const volatile uint32_t *)g_tt.rhi : NULL);
        }
    }
    if (new_frame) g_frame_last = now;
    if (now < g_next_second) return;
    g_next_second = now + (uint64_t)g_freq.QuadPart;
    int want = g_bridge_used ? g_want_bridge != 0 : GetFileAttributesA(g_flag_path) != INVALID_FILE_ATTRIBUTES;
    if (want && !g_active) {
        ResetWindow(now);
        Loop_Reset();
        g_next_loop_log = now + (uint64_t)g_freq.QuadPart * LOOP_LOG_SECONDS;
        g_frame_last = 0;
        InterlockedExchange(&g_active, 1);
        Log(L"[SNMAS_Native] overlay on (%hs), profiler timing starts", g_bridge_used ? "direct call" : "profile.on");
    } else if (!want && g_active) {
        InterlockedExchange(&g_active, 0);
        AcquireSRWLockExclusive(&g_snap_lock);
        g_snap_len = 0;
        ReleaseSRWLockExclusive(&g_snap_lock);
        DeleteFileA(g_stats_path);
        Log(L"[SNMAS_Native] overlay off, profiler timing stopped");
    }
    if (!g_active) return;
    WriteStats(now);
    if (now >= g_next_loop_log) {
        Loop_LogTop(LOOP_LOG_ROWS);
        g_next_loop_log = now + (uint64_t)g_freq.QuadPart * LOOP_LOG_SECONDS;
    }
    uint64_t end = Now();
    ResetWindow(end);
    g_frame_cost_ticks = end - now;
}

static void SetupOverlay(HMODULE self)
{
    char dir[MAX_PATH];
    if (!GetModuleFileNameA(self, dir, MAX_PATH)) { g_overlay = 0; return; }
    char *slash = strrchr(dir, '\\');
    if (!slash) { g_overlay = 0; return; }
    // dlls\main.dll sits in Mods\SNMAS_Native, so the overlay mod is two levels up and across.
    strcpy(slash, "\\..\\..\\SNMAS_ProfilerOverlay\\");
    snprintf(g_flag_path, MAX_PATH, "%sprofile.on", dir);
    snprintf(g_stats_path, MAX_PATH, "%sstats.txt", dir);
    snprintf(g_stats_tmp, MAX_PATH, "%sstats.tmp", dir);
    DeleteFileA(g_flag_path);
    DeleteFileA(g_stats_path);
    // A QueryPerformanceCounter call is inside every timed span, so its cost is added to the overhead estimate.
    uint64_t a = Now(), b = a;
    for (int i = 0; i < 2000; i++) b = Now();
    g_qpc_cost = (b - a) / 2000;
    FindThreadTimes();
    Log(L"[SNMAS_Native] overlay mode: hooks time nothing until %hs exists, QPC call %.0f ns", g_flag_path, TicksToMs(g_qpc_cost) * 1e6);
}

static void *FindFn(const char *sym, const wchar_t *what)
{
    void *p = (void *)GetProcAddress(g_ue4ss, sym);
    if (!p) Log(L"[SNMAS_Native] export missing: %ls", what);
    return p;
}

int Prof_Install(HMODULE ue4ss, HMODULE self)
{
    g_ue4ss = ue4ss;
    void **slot = (void **)GetProcAddress(ue4ss, "?GUObjectArray@Unreal@RC@@3PEAVFUObjectArray@12@EA");
    if (!slot || !*slot) return 0;
    g_object_array = (void **)*slot;

    g_getname = (GetNameFn)FindFn("?GetName@UObject@Unreal@RC@@QEBA?AV?$basic_string@_WU?$char_traits@_W@std@@V?$allocator@_W@2@@std@@XZ", L"UObject::GetName");
    g_findobject = (FindObjectFn)FindFn("?FindObject@UObjectGlobals@Unreal@RC@@YAPEAVUObject@23@PEAVUClass@23@PEAV423@PEB_W_NPEAUObjectSearcher@23@@Z", L"UObjectGlobals::FindObject");
    FindPropertyFn find_prop = (FindPropertyFn)FindFn("?FindProperty@UStruct@Unreal@RC@@QEAAPEAVFProperty@23@VFName@23@@Z", L"UStruct::FindProperty");
    FNameCtorFn fname_ctor = (FNameCtorFn)FindFn("??0FName@Unreal@RC@@QEAA@PEB_WW4EFindName@12@PEAX@Z", L"FName constructor");
    GetOffsetFn get_offset = (GetOffsetFn)FindFn("?GetOffset_Internal@FProperty@Unreal@RC@@QEAAAEAHXZ", L"FProperty::GetOffset_Internal");
    if (!g_getname || !g_findobject || !find_prop || !fname_ctor || !get_offset) {
        Log(L"[SNMAS_Native] profiler needs reflection exports that are missing, all hooks off");
        return 1;
    }
    if (!g_findobject(NULL, NULL, L"/Script/Engine.Actor", 0, NULL)) return 0;

    int enabled[K_COUNT] = { 1, 1, 1, 1 };
    LoadConfig(self, enabled);
    QueryPerformanceFrequency(&g_freq);
    InterlockedExchange(&g_active, g_overlay ? 0 : 1);
    {
        uint8_t *base = (uint8_t *)GetModuleHandleA(NULL);
        IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
        IMAGE_SECTION_HEADER *sec = IMAGE_FIRST_SECTION(nt);
        for (int i = 0; i < nt->FileHeader.NumberOfSections; i++)
            if (!memcmp(sec[i].Name, ".text", 5)) { g_text_lo = base + sec[i].VirtualAddress; g_text_hi = g_text_lo + sec[i].Misc.VirtualSize; }
        if (!g_text_lo) Log(L"[SNMAS_Native] exe .text section not found, tick and ProcessEvent hooks off");
    }
    HMODULE pin;
    GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCSTR)&Prof_Install, &pin);

    void *actor_class = g_findobject(NULL, NULL, L"/Script/Engine.Actor", 0, NULL);
    void *comp_class = g_findobject(NULL, NULL, L"/Script/Engine.ActorComponent", 0, NULL);
    void *actor_cdo = g_findobject(NULL, NULL, L"/Script/Engine.Default__Actor", 0, NULL);
    void *comp_cdo = g_findobject(NULL, NULL, L"/Script/Engine.Default__ActorComponent", 0, NULL);
    g_ufunction_class = g_findobject(NULL, NULL, L"/Script/CoreUObject.Function", 0, NULL);

    uint64_t fname = 0;
    void **actor_vt = NULL, **comp_vt = NULL;
    __try {
        fname = 0;
        fname_ctor(&fname, L"PrimaryActorTick", 0, NULL);
        void *prop = actor_class && actor_cdo ? find_prop(actor_class, fname) : NULL;
        if (prop) actor_vt = *(void ***)((char *)actor_cdo + *get_offset(prop));
        fname = 0;
        fname_ctor(&fname, L"PrimaryComponentTick", 0, NULL);
        prop = comp_class && comp_cdo ? find_prop(comp_class, fname) : NULL;
        if (prop) comp_vt = *(void ***)((char *)comp_cdo + *get_offset(prop));
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        Log(L"[SNMAS_Native] reflection of tick functions faulted");
        actor_vt = comp_vt = NULL;
    }

    for (int pass = 0; pass < 2; pass++) {
        void **vt = pass ? comp_vt : actor_vt;
        int kind = pass ? K_COMP_TICK : K_ACTOR_TICK;
        if (!enabled[kind]) { Log(L"[SNMAS_Native] %ls disabled by config", kHookName[kind]); continue; }
        if (!vt || !Readable(vt, 4 * sizeof(void *)) || !InText((uint64_t)(uintptr_t)vt[SLOT_EXECUTE_TICK]) || vt[SLOT_EXECUTE_TICK] == vt[0] || (actor_vt && comp_vt && actor_vt[SLOT_EXECUTE_TICK] == comp_vt[SLOT_EXECUTE_TICK])) {
            Log(L"[SNMAS_Native] %ls off: tick function vtable not recognised", kHookName[kind]);
            continue;
        }
        if (PatchSlot(vt, SLOT_EXECUTE_TICK, pass ? (void *)HookCompTick : (void *)HookActorTick, pass ? (void **)&g_orig_comp_tick : (void **)&g_orig_actor_tick)) {
            g_on[kind] = 1;
            Log(L"[SNMAS_Native] %ls on, ExecuteTick %p", kKindName[kind], pass ? (void *)g_orig_comp_tick : (void *)g_orig_actor_tick);
        } else {
            Log(L"[SNMAS_Native] %ls off: could not patch the vtable", kHookName[kind]);
        }
    }

    // ProcessEvent is virtual on UObject, but every class has its own vtable copy. The slot index comes from
    // Default__Object's vtable, then each vtable in the exe that holds the same address at that slot is patched.
    uint64_t *pe_info = (uint64_t *)GetProcAddress(ue4ss, "?ProcessEventInternal@UObject@Unreal@RC@@2V?$Function@$$A6AXPEAVUObject@Unreal@RC@@PEAVUFunction@23@PEAX@Z@3@A");
    void *obj_cdo = g_findobject(NULL, NULL, L"/Script/CoreUObject.Default__Object", 0, NULL);
    void **obj_vt = NULL;
    if (obj_cdo && Readable(obj_cdo, 8)) obj_vt = *(void ***)obj_cdo;
    if (obj_vt && !Readable(obj_vt, VTABLE_SCAN * sizeof(void *))) obj_vt = NULL;
    if (!enabled[K_PROCESS_EVENT]) {
        Log(L"[SNMAS_Native] %ls disabled by config", kHookName[K_PROCESS_EVENT]);
    } else if (!pe_info || !obj_vt) {
        Log(L"[SNMAS_Native] hook_process_event off: no ProcessEvent address or Default__Object vtable");
    } else {
        int slot_found = -1;
        for (int i = 0; i < VTABLE_SCAN && slot_found < 0; i++) {
            for (int j = 0; j < 3; j++) if (pe_info[j] && (uint64_t)(uintptr_t)obj_vt[i] == pe_info[j]) { slot_found = i; break; }
        }
        if (slot_found < 0 || !InText((uint64_t)(uintptr_t)obj_vt[slot_found])) {
            Log(L"[SNMAS_Native] hook_process_event off: ProcessEvent %p is not among the first %d slots of Default__Object", (void *)(uintptr_t)pe_info[2], VTABLE_SCAN);
        } else {
            uint64_t pe_obj = (uint64_t)(uintptr_t)obj_vt[slot_found];
            uint64_t pe_actor = 0;
            void **act_vt = (actor_cdo && Readable(actor_cdo, 8)) ? *(void ***)actor_cdo : NULL;
            if (act_vt && Readable(act_vt, VTABLE_SCAN * sizeof(void *))) pe_actor = (uint64_t)(uintptr_t)act_vt[slot_found];
            g_orig_pe = (ProcessEventFn)(uintptr_t)pe_obj;
            g_pe_patched = PatchVtables(pe_obj, slot_found, (void *)HookProcessEvent);
            if (pe_actor && pe_actor != pe_obj && InText(pe_actor)) {
                g_orig_pe_actor = (ProcessEventFn)(uintptr_t)pe_actor;
                g_pe_patched_actor = PatchVtables(pe_actor, slot_found, (void *)HookProcessEventActor);
            }
            if (g_pe_patched + g_pe_patched_actor > 0) {
                g_on[K_PROCESS_EVENT] = 1;
                Log(L"[SNMAS_Native] ProcessEvent on, slot %d, UObject %p in %ld vtables, AActor %p in %ld vtables", slot_found, (void *)g_orig_pe, g_pe_patched, (void *)g_orig_pe_actor, g_pe_patched_actor);
            } else {
                Log(L"[SNMAS_Native] hook_process_event off: no vtable held ProcessEvent at slot %d", slot_found);
            }
        }
    }

    // The Blueprint setup walks every object, so it runs later on the game thread, where objects are not being
    // created or destroyed under it.
    if (!enabled[K_BP_FUNCTION]) Log(L"[SNMAS_Native] %ls disabled by config", kHookName[K_BP_FUNCTION]);
    else g_bp_pending = 1;

    if (g_overlay) SetupOverlay(self);
    uint64_t now = Now();
    g_win_start = g_next_second = now;
    g_window_start = now;
    g_next_report = now + (uint64_t)g_freq.QuadPart * (uint64_t)g_report_seconds;
    g_next_sweep = now + (uint64_t)g_freq.QuadPart * 3;
    g_bp_ready_at = now + (uint64_t)g_freq.QuadPart * (uint64_t)g_bp_delay_seconds;
    return 1;
}

void Prof_Shutdown(void)
{
    // The DLL is pinned, so the wrappers stay valid. They forward to the originals once switched off.
    for (int k = 0; k < K_COUNT; k++) InterlockedExchange(&g_on[k], 0);
}
