// Gentle opacity pulse for UMG widgets, run from the frame hook so Lua does nothing per frame. A mod registers a
// widget (SNMAS_PulseAdd) with a period and an opacity range. Each frame this file works out the opacity and, when it
// moved enough to see, calls the widget's own SetRenderOpacity through UE4SS's ProcessEvent. A plain store to
// RenderOpacity would not do: UWidget::SetRenderOpacity also hands the value to the Slate widget (Widget.cpp:327,
// UE 4.26), and nothing else does after the widget is built.
// A widget is valid while its GUObjectArray slot holds the same pointer and serial and is not unreachable or pending
// kill, the check perfstep.c uses (memory and object array helpers from perfreflect.h), plus the class pointer it had when it was added. A widget that fails is dropped.
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "snmas.h"
// perfreflect.h also holds helpers pulse.c does not use.
#pragma GCC diagnostic ignored "-Wunused-function"
#include "perfreflect.h"

#define PULSE_MAX 4
#define MOD_NAME 64
#define OFF_CLASS 16
#define OFF_INDEX 12
#define ITEM_SERIAL 16
#define ITEM_FLAGS 8
#define ITEM_BYTES 24
#define CHUNK_ITEMS 65536
#define CHUNKS_MAX 64
#define IFLAG_BAD ((1 << 28) | (1 << 29))
// An opacity step below this is not visible, so the call is skipped.
#define MIN_STEP 0.01

typedef struct { uint8_t *p; int32_t idx, serial; void *cls; } Ref;
typedef struct { char mod[MOD_NAME]; Ref widget, fn; double period, lo, hi, last; } Pulse;

typedef void (*InvokeFn)(void *obj, void *fn, void *params);

static Pulse g_p[PULSE_MAX];
static int g_n, g_tried;
static InvokeFn g_invoke;
static LARGE_INTEGER g_freq, g_t0;

// The slot of object index idx in GUObjectArray, or NULL.
static uint8_t *ItemAt(int32_t idx)
{
    uint8_t *arr = (uint8_t *)Perf_ObjectArray();
    if (!arr || idx < 0 || !Perf_ReadableMem(arr, 0x30)) return NULL;
    int32_t num = *(int32_t *)(arr + 0x24), max = *(int32_t *)(arr + 0x20);
    if (num < 0 || num > max || idx >= num || (idx >> 16) >= CHUNKS_MAX) return NULL;
    uint8_t **table = *(uint8_t ***)(arr + 0x10);
    if (!table || !Perf_ReadableMem(table + (idx >> 16), sizeof(void *))) return NULL;
    uint8_t *chunk = table[idx >> 16];
    if (!chunk || !Perf_ReadableMem(chunk + (size_t)(idx & 0xFFFF) * ITEM_BYTES, ITEM_BYTES)) return NULL;
    return chunk + (size_t)(idx & 0xFFFF) * ITEM_BYTES;
}

static int RefMake(uintptr_t addr, Ref *r)
{
    uint8_t *p = (uint8_t *)addr;
    if (!p || ((uintptr_t)p & 7) || !Perf_ReadableMem(p, 0x20)) return 0;
    int32_t idx = *(int32_t *)(p + OFF_INDEX);
    uint8_t *item = ItemAt(idx);
    if (!item || *(uint8_t **)item != p) return 0;
    r->p = p;
    r->idx = idx;
    r->serial = *(int32_t *)(item + ITEM_SERIAL);
    r->cls = *(void **)(p + OFF_CLASS);
    return 1;
}

static int RefValid(const Ref *r)
{
    uint8_t *item = r->p ? ItemAt(r->idx) : NULL;
    return item && *(uint8_t **)item == r->p && *(int32_t *)(item + ITEM_SERIAL) == r->serial &&
           !(*(int32_t *)(item + ITEM_FLAGS) & IFLAG_BAD) && Perf_ReadableMem(r->p, 0x20) && *(void **)(r->p + OFF_CLASS) == r->cls;
}

// The detour free call runs no Lua hooks, so a call every frame costs the hooks nothing. UObject::ProcessEvent is
// the same call with the hooks, kept as the fallback. Both take (object, UFunction, params), which is how UE4SS itself
// reaches the engine, so there is no vtable index to guess.
static InvokeFn FindInvoke(void)
{
    HMODULE ue4ss = GetModuleHandleA("UE4SS.dll");
    if (!ue4ss) return NULL;
    InvokeFn f = (InvokeFn)GetProcAddress(ue4ss, "?InvokeProcessEventWithoutDetour@Hook@Unreal@RC@@YAXPEAVUObject@23@PEAVUFunction@23@PEAX@Z");
    if (!f) f = (InvokeFn)GetProcAddress(ue4ss, "?ProcessEvent@UObject@Unreal@RC@@QEAAXPEAVUFunction@23@PEAX@Z");
    return f;
}

double Pulse_Opacity(double t, double period, double lo, double hi)
{
    if (!(period > 0.05)) return hi;
    return lo + (hi - lo) * (0.5 - 0.5 * cos(6.283185307179586 * t / period));
}

static void DropAt(int i, const wchar_t *why)
{
    Log(L"[SNMAS_Native] pulse: widget of %hs dropped, %ls", g_p[i].mod, why);
    g_p[i] = g_p[--g_n];
}

void Pulse_DropMod(const char *mod)
{
    for (int i = g_n - 1; i >= 0; i--) if (!strcmp(g_p[i].mod, mod)) g_p[i] = g_p[--g_n];
}

// Lua passes the widget and the UFunction SetRenderOpacity as addresses. Returns 1 when the widget is registered.
int Pulse_Add(const char *mod, uintptr_t widget, uintptr_t fn, double period, double lo, double hi)
{
    if (!g_tried) {
        g_tried = 1;
        g_invoke = FindInvoke();
        QueryPerformanceFrequency(&g_freq);
        QueryPerformanceCounter(&g_t0);
        if (!g_invoke) Log(L"[SNMAS_Native] pulse: UE4SS exports no ProcessEvent call, pulses are off");
    }
    if (!g_invoke || !mod[0] || !(period > 0.05) || !(lo >= 0) || !(hi <= 1) || lo > hi) return 0;
    Ref w, f;
    int ok = 0;
    __try {
        ok = RefMake(widget, &w) && RefMake(fn, &f);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        ok = 0;
    }
    if (!ok) return 0;
    for (int i = 0; i < g_n; i++) {
        if (g_p[i].widget.p == w.p && !strcmp(g_p[i].mod, mod)) {
            g_p[i].widget = w; g_p[i].fn = f; g_p[i].period = period; g_p[i].lo = lo; g_p[i].hi = hi;
            return 1;
        }
    }
    if (g_n >= PULSE_MAX) return 0;
    Pulse *p = &g_p[g_n++];
    memset(p, 0, sizeof *p);
    snprintf(p->mod, sizeof p->mod, "%s", mod);
    p->widget = w; p->fn = f; p->period = period; p->lo = lo; p->hi = hi; p->last = -1;
    return 1;
}

// Once per frame on the game thread. A single float store of params is all the call needs: SetRenderOpacity takes one float.
void Pulse_Frame(void)
{
    if (!g_n) return;
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    double t = (double)(now.QuadPart - g_t0.QuadPart) / (double)g_freq.QuadPart;
    for (int i = g_n - 1; i >= 0; i--) {
        Pulse *p = &g_p[i];
        double v = Pulse_Opacity(t, p->period, p->lo, p->hi);
        int bad = 0;
        __try {
            if (!RefValid(&p->widget) || !RefValid(&p->fn)) {
                bad = 1;
            } else if (fabs(v - p->last) >= MIN_STEP) {
                float params[4] = { (float)v, 0, 0, 0 };
                g_invoke(p->widget.p, p->fn.p, params);
                p->last = v;
            }
        } __except (EXCEPTION_EXECUTE_HANDLER) {
            bad = 2;
        }
        if (bad) DropAt(i, bad == 1 ? L"it was freed" : L"the call faulted");
    }
}
