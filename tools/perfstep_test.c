// Runs native/SNMAS_Native/src/perfstep.c on Linux against fake engine memory: a GUObjectArray, actors with a root
// component and tick functions. Usage: cc -O1 -Wall -o perfstep_test tools/perfstep_test.c -lm && ./perfstep_test
// Exit status 0 only when every check passes. tests/run.sh builds and runs it when a C compiler exists.
#define PERF_TEST
#define _GNU_SOURCE
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>

#define TRY_BEGIN if (1) {
#define TRY_CATCH } else {
#define TRY_END }
static uint64_t PerfNow(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec; }
static uint64_t PerfFreq(void) { return 1000000000ull; }
void Log(const wchar_t *fmt, ...) { (void)fmt; }

#define OBJ_BYTES 0x800
#define OFF_CLASS_FOR_TEST 0x10
#define SLOTS 64
static uint8_t g_array[0x30];
static uint8_t *g_chunk_table[1];
static uint8_t g_chunk[SLOTS * 24] __attribute__((aligned(16)));
static int g_next_slot = 1;

static int Perf_ReadableMem(const void *p, size_t n) { (void)n; return p != NULL; }
static void *Perf_ObjectArray(void) { return g_array; }
static int Perf_PropOffset(const wchar_t *s, const wchar_t *p)
{
    (void)s;
    if (!wcscmp(p, L"RootComponent")) return 0x100;
    if (!wcscmp(p, L"PrimaryActorTick")) return 0x200;
    if (!wcscmp(p, L"PrimaryComponentTick")) return 0x80;
    if (!wcscmp(p, L"TickInterval")) return 12;
    return -1;
}

#include "../native/SNMAS_Native/src/perfstep.c"

static int g_fail;
#define CHECK(cond, what) do { if (cond) printf("ok    %s\n", what); else { printf("FAIL  %s\n", what); g_fail = 1; } } while (0)

static uint8_t *NewObj(void)
{
    uint8_t *o = aligned_alloc(16, OBJ_BYTES);
    memset(o, 0, OBJ_BYTES);
    int slot = g_next_slot++;
    *(int32_t *)(o + OFF_INDEX) = slot;
    *(uint8_t **)(g_chunk + slot * 24) = o;
    *(int32_t *)(g_chunk + slot * 24 + ITEM_SERIAL) = 100 + slot;
    *(int32_t *)(g_array + 0x24) = SLOTS;
    return o;
}

static void SetTransform(uint8_t *root, int at, float x, float y, float z)
{
    float t[12] = { 0, 0, 0, 1, x, y, z, 0, 1, 1, 1, 0 };
    memcpy(root + at, t, sizeof t);
}

static uint8_t *NewActor(float x, float y, float z, int c2w_at)
{
    uint8_t *a = NewObj(), *root = NewObj();
    *(uint8_t **)(a + 0x100) = root;
    SetTransform(root, c2w_at, x, y, z);
    return a;
}

static float Iv(uint8_t *o, int actor) { return *(float *)(o + (actor ? 0x200 : 0x80) + 12); }
static void Frames(int n) { for (int i = 0; i < n; i++) PerfStep_Frame(); }

int main(void)
{
    *(uint8_t ***)(g_array + 0x10) = g_chunk_table;
    g_chunk_table[0] = g_chunk;
    *(int32_t *)(g_array + 0x20) = SLOTS;
    *(int32_t *)(g_array + 0x24) = SLOTS;

    CHECK(Perf_Ready(), "layout ready from reflected offsets");

    uint8_t *twin = NewActor(300, 40, 9, 0x1C0);
    SetTransform(*(uint8_t **)(twin + 0x100), 0x240, 300, 40, 9);
    CHECK(!Perf_Calibrate((uintptr_t)twin, 300, 40, 9), "two places fit: refuses");
    CHECK(!Perf_Calibrate((uintptr_t)twin, 0, 0, 0), "player at the origin: refuses");
    uint8_t *pawn = NewActor(500, 200, 50, 0x1D0);
    CHECK(Perf_Calibrate((uintptr_t)pawn, 500, 200, 50) && g_c2w == 0x1E0, "translation found at +0x1e0");

    Perf_Config("bands=3000:0.033,6000:0.066,12000:0.15,25000:0.5;near=3000;floor=0.018867924528301886;coopNear=10000;"
                "coopHyst=1000;coopMax=-1;remoteRate=30;remoteDist=0;hitchMs=10;hbFar=4000;hbHyst=500;perFrame=25;recheck=8;reassert=4;");
    Perf_Rule(1, "cap=0.5;");
    Perf_Rule(2, "cap=0.5;offDist=6000;visInt=0.1;maxVis=20000;");
    Perf_Rule(3, "cap=0.5;local=1;health=1;");

    CHECK(Perf_ProbeTick((uintptr_t)pawn, 1) == 0, "probe reads the actor interval");
    *(float *)(pawn + 0x200 + 12) = 0.0123f;
    CHECK(Perf_ProbeTick((uintptr_t)pawn, 1) > 0.0122 && Perf_ProbeTick((uintptr_t)pawn, 1) < 0.0124, "probe reads a written interval");
    *(float *)(pawn + 0x200 + 12) = 0;

    uint8_t *own[4], *comp[4];
    float dist[4] = { 1000, 4000, 30000, 8000 };
    int h[4];
    for (int i = 0; i < 4; i++) {
        own[i] = NewActor(500 + dist[i], 200, 50, 0x1D0);
        comp[i] = NewObj();
        h[i] = Perf_Add((uintptr_t)own[i], (uintptr_t)comp[i], 0, i == 3 ? 2 : 1, 0, 0, 0);
    }
    CHECK(h[0] > 0 && h[3] > 0, "items added");
    CHECK(Perf_Add((uintptr_t)own[0], (uintptr_t)comp[0], 0, 9, 0, 0, 0) == 0, "unknown rule refused");
    Perf_Pawn((uintptr_t)pawn);
    Perf_Set(1, 0);
    Frames(3);
    CHECK(fabsf(Iv(comp[0], 0) - 0.0188679f) < 1e-5f, "10 m keeps the near tick rate");
    CHECK(fabsf(Iv(comp[1], 0) - 0.033f) < 1e-6f, "40 m gets the 30 m band");
    CHECK(fabsf(Iv(comp[2], 0) - 0.5f) < 1e-6f, "300 m gets the 250 m band");
    char buf[512];
    size_t n = Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "r4;") != NULL, "far particle asks whether it was drawn");
    Perf_Rendered("4:0;");
    n = Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "a4:5;") != NULL, "not drawn: ticking goes off");
    Perf_Rendered("4:1;");
    CHECK(Perf_Drain(buf, sizeof buf, 100, 0) == 0, "a stale answer is ignored");
    Frames(60);
    n = Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "r4;") != NULL, "the next pass asks again");
    Perf_Rendered("4:1;");
    n = Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "a4:4;") != NULL && fabsf(Iv(comp[3], 0) - 0.1f) < 1e-6f, "drawn: ticking on, 10 updates a second");
    (void)n;

    int bits = Perf_Forget(h[2], 1);
    CHECK(bits == 0 && Iv(comp[2], 0) == 0, "forget puts the original interval back");
    Perf_Free(h[2]);

    *(uint8_t **)(g_chunk + *(int32_t *)(comp[1] + OFF_INDEX) * 24) = NULL;
    Frames(60);
    Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "d2;") != NULL, "a freed component is reported dead");

    *(int32_t *)(g_chunk + *(int32_t *)(own[0] + OFF_INDEX) * 24 + ITEM_FLAGS) = 1 << 29;
    Frames(60);
    Perf_Drain(buf, sizeof buf, 100, 0);
    CHECK(strstr(buf, "o1;") != NULL, "a pending kill actor is reported dead");

    Perf_Pause(1);
    float before = Iv(comp[3], 0);
    *(uint8_t **)(g_chunk + *(int32_t *)(own[3] + OFF_INDEX) * 24) = own[3];
    Frames(10);
    CHECK(Iv(comp[3], 0) == before, "paused: nothing changes");
    Perf_Pause(0);


    uint8_t *odd = NewObj();
    *(float *)(odd + 0x80 + 12) = 0.1f;
    CHECK(Perf_Add((uintptr_t)own[1], (uintptr_t)odd, 0, 1, 0, 0, 0) == 0, "interval differs from what Lua read: that object is refused");
    CHECK(Perf_Ready(), "and the layout stays trusted");
    uint8_t *okc = NewObj();
    CHECK(Perf_Add((uintptr_t)own[1], (uintptr_t)okc, 0, 1, 0, 0, 0) > 0, "the next object is added");

    uint8_t *fo = NewActor(500 + 30000, 200, 50, 0x1D0), *fc = NewObj();
    int fh = Perf_Add((uintptr_t)fo, (uintptr_t)fc, 0, 2, 0, 0, 0);
    *(fc + 0x80 + 11) = 1;
    Perf_Config("stateOk0=1;");
    Frames(200);
    Perf_Drain(buf, sizeof buf, 100, 0);
    snprintf(buf + 200, 40, "a%d:5;", fh);
    CHECK(Perf_Drain(buf, sizeof buf, 100, 0) == 0, "state byte proved: a hidden item that stayed off is not asked again");
    *(fc + 0x80 + 11) = 2;
    Frames(200);
    n = Perf_Drain(buf, sizeof buf, 100, 0);
    char want[16];
    snprintf(want, sizeof want, "a%d:5;", fh);
    CHECK(strstr(buf, want) != NULL, "the game turned it back on: asked to switch it off again");

    uint8_t *re = NewObj();
    int rh = Perf_Add((uintptr_t)own[1], (uintptr_t)re, 0, 1, 0, 0, 0);
    *(void **)(re + OFF_CLASS_FOR_TEST) = (void *)0x1234;
    Frames(200);
    Perf_Drain(buf, sizeof buf, 100, 0);
    snprintf(want, sizeof want, "d%d;", rh);
    CHECK(strstr(buf, want) != NULL && Iv(re, 0) == 0, "a changed class pointer is never written through");

    Perf_Stats(buf, sizeof buf);
    CHECK(strstr(buf, "hist=") != NULL && strstr(buf, "faults=0") != NULL, "stats text");
    printf(g_fail ? "perfstep: FAILED\n" : "perfstep: all passed\n");
    return g_fail;
}
