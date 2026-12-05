// Native port of the SNMAS_Perf throttle pass (mods/SNMAS_Perf/Scripts/throttle.lua is the Lua twin and the fallback).
// Lua still finds objects (Track) and owns every engine call. This file holds the tracked objects in flat arrays and,
// once per frame from the native frame hook, visits MaxActorsPerFrame owners, reads their position, picks the tick
// interval and writes it with one float store. What needs an engine call goes in a queue that Lua drains:
//   apply: turn ticking off or on (SetActorTickEnabled), re-arm a health bar timer
//   render: WasRecentlyRendered for far particles, Lua answers through Perf_Rendered
//   dead and owner dead: the object or its actor was freed, Lua drops it or restores its siblings
//
// Memory facts, all from the UE 4.26 source and checked at startup, with Lua as the judge where the source is not
// enough:
//   - TickInterval is a UPROPERTY of FTickFunction, so its offset is reflected. SetActorTickInterval and
//     SetComponentTickInterval are plain stores to it (Actor.cpp:980, ActorComponent.cpp:1082).
//   - ComponentToWorld is not a UPROPERTY. Perf_Calibrate finds it in the player's root component by its shape (a unit
//     quaternion, then the position Lua read, then a scale) and refuses to run unless exactly one place fits.
//   - Perf_ProbeTick lets Lua write a test interval through the engine and read it back from here before any native write.
//   - An object is valid while its GUObjectArray slot holds the same pointer and serial and is not unreachable or
//     pending kill. The game thread runs both the garbage collector and this code.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef PERF_TEST
#include "snmas.h"
#include "perfreflect.h"
#define TRY_BEGIN __try {
#define TRY_CATCH } __except (EXCEPTION_EXECUTE_HANDLER) {
#define TRY_END }
static uint64_t PerfNow(void) { LARGE_INTEGER t; QueryPerformanceCounter(&t); return (uint64_t)t.QuadPart; }
static uint64_t PerfFreq(void) { LARGE_INTEGER f; QueryPerformanceFrequency(&f); return (uint64_t)f.QuadPart; }
#endif

#define ITEMS_MAX 65536
#define OWNERS_MAX 32768
#define HASH_SIZE 65536
#define RULES_MAX 128
#define PLAYERS_MAX 8
#define BANDS_MAX 16
#define HIST_MAX 48
#define OFF_INDEX 12
#define ITEM_SERIAL 16
#define ITEM_FLAGS 8
#define ITEM_BYTES 24
#define CHUNK_ITEMS 65536
#define CHUNKS_MAX 64
#define IFLAG_BAD ((1 << 28) | (1 << 29))
#define SCAN_FROM 0x40
#define SCAN_TO 0x400
#define FAULTS_MAX 200

enum { S_FREE, S_ACTIVE, S_DEAD, S_OWNER_DEAD };
enum { Q_APPLY = 1, Q_DEAD = 2, Q_OWNER = 4, Q_RENDER = 8 };
// Bits of an apply token, also the bits Perf_Forget returns.
enum { B_OFF = 1, B_SLOW = 2, B_APPLY_OFF = 4, B_APPLY_HB = 8 };

typedef struct { uint8_t *p; int32_t idx, serial; } Ref;

typedef struct {
    Ref ref;
    double orig, cur;
    int next, rule, off_pass, hb_pass;
    uint8_t kind, state, pend, queued, off, slow, near_coop, near_remote, apply;
    uint8_t *tick;
    void *cls;
} Item;

typedef struct { Ref ref; int first, loc_pass; float loc[3]; uint8_t has_loc, moving, dead; } Owner;

typedef struct { double cap, off_dist, vis_int, max_vis; uint8_t used, local_only, exempt, health, has_off; } Rule;

typedef struct {
    double near_d, floor_iv, coop_near, coop_hyst, coop_max, remote_rate, remote_dist, hitch_ms, hb_far, hb_hyst;
    int max_per_frame, static_recheck, reassert, nbands;
    double bands[BANDS_MAX][2];
} Cfg;

static int g_ready, g_inited, g_refused, g_bad_target, g_state_ok[2];
static int g_off_root = -1, g_off_actor_tick = -1, g_off_comp_tick = -1, g_off_interval = -1, g_c2w = -1;
static Cfg g_cfg = { 3000, 0, 10000, 1000, -1, 0, 0, 10, 4000, 500, 25, 8, 4, 0, { { 0 } } };
static Rule g_rules[RULES_MAX];
static Item g_items[ITEMS_MAX];
static Owner g_own[OWNERS_MAX];
static int g_hash[HASH_SIZE];
static int g_nown, g_item_high, g_free_head = -1, g_live_items;
static int g_q[ITEMS_MAX + 1], g_qhead, g_qtail;
static int g_cursor, g_passes;
static volatile int g_paused;
static int g_on, g_coop, g_faults, g_scanned, g_scanned_prev, g_pass_signalled;
static Ref g_pawn, g_others[PLAYERS_MAX];
static int g_pawn_set, g_nothers;
static long g_hitches, g_hitches_after_scan;
static uint64_t g_frames, g_last, g_freq;
static double g_us_sum, g_us_worst;
static uint8_t *g_chunks[CHUNKS_MAX];
static int g_array_num;

static int Finite(double v) { return v == v && v < 1e300 && v > -1e300; }

// Items of GUObjectArray. The chunk table is checked for readability now and then, not on every lookup.
static void RefreshChunks(void)
{
    uint8_t *arr = (uint8_t *)Perf_ObjectArray();
    g_array_num = 0;
    if (!arr || !Perf_ReadableMem(arr, 0x30)) return;
    int32_t num = *(int32_t *)(arr + 0x24), max = *(int32_t *)(arr + 0x20);
    if (num < 0 || num > max || max > (1 << 24)) return;
    uint8_t **table = *(uint8_t ***)(arr + 0x10);
    int n = (num + CHUNK_ITEMS - 1) / CHUNK_ITEMS;
    if (n > CHUNKS_MAX || !table || !Perf_ReadableMem(table, (size_t)n * sizeof(void *))) return;
    for (int i = 0; i < n; i++) {
        g_chunks[i] = table[i];
        size_t bytes = (i == n - 1) ? (size_t)(num - i * CHUNK_ITEMS) * ITEM_BYTES : (size_t)CHUNK_ITEMS * ITEM_BYTES;
        if (!g_chunks[i] || !Perf_ReadableMem(g_chunks[i], bytes)) return;
    }
    g_array_num = num;
}

static uint8_t *ItemAt(int32_t idx)
{
    if (idx < 0) return NULL;
    if (idx >= g_array_num) RefreshChunks();
    if (idx >= g_array_num) return NULL;
    return g_chunks[idx >> 16] + (size_t)(idx & 0xFFFF) * ITEM_BYTES;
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
    return 1;
}

static int RefValid(const Ref *r)
{
    uint8_t *item = r->p ? ItemAt(r->idx) : NULL;
    return item && *(uint8_t **)item == r->p && *(int32_t *)(item + ITEM_SERIAL) == r->serial && !(*(int32_t *)(item + ITEM_FLAGS) & IFLAG_BAD);
}

static int InitLayout(void)
{
    if (g_inited) return g_ready;
    g_off_root = Perf_PropOffset(L"/Script/Engine.Actor", L"RootComponent");
    g_off_actor_tick = Perf_PropOffset(L"/Script/Engine.Actor", L"PrimaryActorTick");
    g_off_comp_tick = Perf_PropOffset(L"/Script/Engine.ActorComponent", L"PrimaryComponentTick");
    g_off_interval = Perf_PropOffset(L"/Script/Engine.TickFunction", L"TickInterval");
    if (!Perf_ObjectArray() || g_off_root < 0) return 0;
    g_inited = 1;
    g_ready = g_off_root >= 8 && g_off_root < 0x400 && g_off_actor_tick >= 8 && g_off_actor_tick < 0x1000 &&
              g_off_comp_tick >= 8 && g_off_comp_tick < 0x1000 && g_off_interval >= 8 && g_off_interval < 0x40 && Perf_ObjectArray() != NULL;
    Log(L"[SNMAS_Native] perf step layout: root %d, actor tick %d, component tick %d, interval %d, %ls", g_off_root, g_off_actor_tick,
        g_off_comp_tick, g_off_interval, g_ready ? L"ready" : L"not ready, Lua keeps the throttle");
    return g_ready;
}

int Perf_Ready(void) { return InitLayout(); }

static const uint8_t *TickPtr(const Ref *r, int kind)
{
    return r->p + (kind ? g_off_actor_tick : g_off_comp_tick) + g_off_interval;
}

static int ReadLoc(const Ref *r, float out[3])
{
    if (!RefValid(r)) return -1;
    int rc = -1;
    TRY_BEGIN
        uint8_t *root = *(uint8_t **)(r->p + g_off_root);
        uint8_t *slot = root ? ItemAt(*(int32_t *)(root + OFF_INDEX)) : NULL;
        if (root && !(slot && *(uint8_t **)slot == root && !(*(int32_t *)(slot + ITEM_FLAGS) & IFLAG_BAD))) {
            rc = -1;
        } else if (!root) {
            out[0] = out[1] = out[2] = 0;
            rc = 0;
        } else {
            memcpy(out, root + g_c2w, 12);
            rc = (Finite(out[0]) && Finite(out[1]) && Finite(out[2]) && fabs(out[0]) < 1e8 && fabs(out[1]) < 1e8 && fabs(out[2]) < 1e8) ? 0 : -1;
        }
    TRY_CATCH
        g_faults++;
        rc = -1;
    TRY_END
    return rc;
}

static void Push(int h)
{
    Item *it = &g_items[h];
    if (it->queued) return;
    it->queued = 1;
    g_q[g_qtail] = h;
    g_qtail = (g_qtail + 1) % (ITEMS_MAX + 1);
}

static unsigned HashOf(const uint8_t *p) { return (unsigned)(((uintptr_t)p >> 4) * 2654435761u) & (HASH_SIZE - 1); }

static void HashInsert(int idx)
{
    unsigned h = HashOf(g_own[idx].ref.p);
    while (g_hash[h]) h = (h + 1) & (HASH_SIZE - 1);
    g_hash[h] = idx + 1;
}

static int FindOwner(const Ref *r)
{
    for (unsigned h = HashOf(r->p); g_hash[h]; h = (h + 1) & (HASH_SIZE - 1)) {
        Owner *o = &g_own[g_hash[h] - 1];
        if (o->ref.p == r->p && o->ref.serial == r->serial && o->ref.idx == r->idx) return g_hash[h] - 1;
    }
    return -1;
}

void Perf_Reset(void)
{
    memset(g_hash, 0, sizeof g_hash);
    g_nown = g_item_high = g_live_items = 0;
    g_free_head = -1;
    g_qhead = g_qtail = 0;
    g_cursor = 0;
    g_passes = 0;
    g_pass_signalled = 0;
    memset(g_items, 0, sizeof g_items);
}

// Returns a handle (above 0), or 0 when the object, its owner or the table is not usable. cur is what Lua read from the
// object. A cur that differs from the stored interval refuses that one object and leaves it alone. The offset itself is
// proved by Lua's write and read back before the first Add of a kind, so one odd object is not a wrong layout.
int Perf_Add(uintptr_t owner, uintptr_t obj, int kind, int rule, double orig, double cur, int off)
{
    if (!Perf_Ready() || rule < 0 || rule >= RULES_MAX || !g_rules[rule].used) return 0;
    Ref orf, iref;
    if (!RefMake(owner, &orf) || !RefMake(obj, &iref)) return 0;
    float stored = 0;
    TRY_BEGIN
        memcpy(&stored, TickPtr(&iref, kind), sizeof stored);
    TRY_CATCH
        return 0;
    TRY_END
    if (fabs((double)stored - cur) > 1e-4 || !(stored >= 0 && stored < 100)) {
        if (g_refused++ < 5) Log(L"[SNMAS_Native] perf step: interval in memory is %g, Lua read %g, object left alone", (double)stored, cur);
        return 0;
    }
    int oi = FindOwner(&orf);
    if (oi < 0) {
        if (g_nown >= OWNERS_MAX) return 0;
        oi = g_nown++;
        memset(&g_own[oi], 0, sizeof g_own[oi]);
        g_own[oi].ref = orf;
        g_own[oi].first = -1;
        HashInsert(oi);
    }
    int h;
    if (g_free_head >= 0) { h = g_free_head; g_free_head = g_items[h].next; }
    else if (g_item_high < ITEMS_MAX) h = g_item_high++;
    else return 0;
    Item *it = &g_items[h];
    memset(it, 0, sizeof *it);
    it->ref = iref;
    it->orig = orig;
    it->cur = cur;
    it->rule = rule;
    it->kind = (uint8_t)kind;
    it->state = S_ACTIVE;
    it->off = off != 0;
    it->tick = (uint8_t *)TickPtr(&iref, kind);
    it->cls = *(void **)(iref.p + 0x10);
    it->next = g_own[oi].first;
    g_own[oi].first = h;
    g_live_items++;
    return h + 1;
}

// Stops managing an item. With restore, puts its original interval back (when the object is still valid) and returns
// the bits Lua must undo: B_OFF if ticking is off, B_SLOW if the health bar timer is slow.
static int StoreOk(Item *it);
int Perf_Forget(int handle, int restore)
{
    int h = handle - 1;
    if (h < 0 || h >= g_item_high || g_items[h].state == S_FREE) return 0;
    Item *it = &g_items[h];
    int bits = (it->off ? B_OFF : 0) | (it->slow ? B_SLOW : 0);
    if (restore && StoreOk(it)) {
        TRY_BEGIN
            *(float *)it->tick = (float)it->orig;
        TRY_CATCH
            g_faults++;
        TRY_END
    }
    it->cur = it->orig;
    it->off = it->slow = 0;
    it->pend = it->apply = 0;
    if (it->state != S_FREE) g_live_items--;
    it->state = S_FREE;
    return bits;
}

// Lua dropped a dead item. The slot is recycled when the pass next walks its owner.
void Perf_Free(int handle)
{
    int h = handle - 1;
    if (h < 0 || h >= g_item_high || g_items[h].state == S_FREE) return;
    Perf_Forget(handle, 0);
}

void Perf_Set(int on, int coop)
{
    g_on = on != 0;
    g_coop = coop != 0;
}

void Perf_Pause(int p) { g_paused = p != 0; }

void Perf_Pawn(uintptr_t addr)
{
    g_pawn_set = RefMake(addr, &g_pawn);
}

void Perf_Players(const char *list)
{
    g_nothers = 0;
    for (const char *p = list; *p && g_nothers < PLAYERS_MAX;) {
        char *end;
        unsigned long long v = strtoull(p, &end, 10);
        if (end == p) break;
        if (RefMake((uintptr_t)v, &g_others[g_nothers])) g_nothers++;
        p = end + (*end == ';' ? 1 : 0);
    }
}

static double IntervalFor(double dist, double cap)
{
    double iv = 0;
    for (int i = 0; i < g_cfg.nbands; i++) if (dist >= g_cfg.bands[i][0]) iv = g_cfg.bands[i][1];
    if (cap >= 0 && iv > cap) iv = cap;
    return iv;
}

static double Max2(double a, double b) { return a > b ? a : b; }
static double Min2(double a, double b) { return a < b ? a : b; }
// The only write into engine memory besides Forget. The object must be the same one (class pointer unchanged) and the
// float already there must look like an interval, or the target is stale and the item is dropped instead.
static int StoreOk(Item *it)
{
    float v = *(float *)it->tick;
    return RefValid(&it->ref) && *(void **)(it->ref.p + 0x10) == it->cls && v >= 0 && v < 100;
}

static void SetInterval(Item *it, double want)
{
    if (!StoreOk(it)) {
        g_bad_target++;
        it->state = S_DEAD;
        it->pend |= Q_DEAD;
        Push((int)(it - g_items));
        return;
    }
    *(float *)it->tick = (float)want;
    it->cur = want;
}

static void SetOffWant(int h, int off, int force)
{
    Item *it = &g_items[h];
    if (it->off == off && !force) return;
    it->off = (uint8_t)off;
    it->apply |= B_APPLY_OFF;
    it->pend |= Q_APPLY;
    Push(h);
}

// The far branch for an item that is not drawn: stop ticking, and say so again every reassert passes.
static void FarHidden(int h)
{
    Item *it = &g_items[h];
    int again;
    // The game turns ticking back on when it reactivates an effect. Where the tick state byte is proved, native reads it
    // and asks again only then. Otherwise it asks every reassert passes.
    if (!it->off) again = 1;
    else if (g_state_ok[it->kind]) again = *(it->tick - 1) != 0;
    else again = g_passes - it->off_pass >= g_cfg.reassert;
    if (again) {
        SetOffWant(h, 1, 1);
        it->off_pass = g_passes;
    }
}

static void FarSeen(int h)
{
    Item *it = &g_items[h];
    const Rule *r = &g_rules[it->rule];
    if (it->off) SetOffWant(h, 0, 0);
    double want = Max2(it->orig, r->vis_int);
    if (want != it->cur) SetInterval(it, want);
}

static void Near(int h, double d, double dh, double dr, int coop)
{
    Item *it = &g_items[h];
    const Rule *r = &g_rules[it->rule];
    if (it->off) SetOffWant(h, 0, 0);
    double nearv = g_cfg.near_d, cap = r->cap;
    int is_near, in_remote = 0;
    int zone = coop && !r->local_only && g_cfg.remote_rate > 0 && !r->exempt;
    if (coop && !r->local_only) {
        nearv = g_cfg.coop_near;
        if (g_cfg.coop_max >= 0) cap = Min2(cap >= 0 ? cap : g_cfg.coop_max, g_cfg.coop_max);
        double dd = zone ? dh : d;
        is_near = dd < nearv || (it->near_coop && dd < nearv + g_cfg.coop_hyst);
        it->near_coop = (uint8_t)is_near;
        if (zone && !is_near) {
            double rn = g_cfg.remote_dist > 0 ? g_cfg.remote_dist : g_cfg.coop_near;
            in_remote = dr < rn || (it->near_remote && dr < rn + g_cfg.coop_hyst);
            it->near_remote = (uint8_t)in_remote;
        }
    } else {
        is_near = d < nearv;
    }
    double want;
    if (is_near) want = Max2(it->orig, g_cfg.floor_iv);
    else if (in_remote) want = Max2(Max2(it->orig, g_cfg.floor_iv), 1.0 / g_cfg.remote_rate);
    else want = Max2(Max2(it->orig, g_cfg.floor_iv), IntervalFor(d, cap));
    if (want != it->cur) SetInterval(it, want);
    if (r->health) {
        int farv = d >= g_cfg.hb_far || (it->slow && d >= g_cfg.hb_far - g_cfg.hb_hyst);
        if (farv != (it->slow != 0) || (farv && g_passes - it->hb_pass >= g_cfg.reassert)) {
            it->hb_pass = g_passes;
            it->slow = (uint8_t)farv;
            it->apply |= B_APPLY_HB;
            it->pend |= Q_APPLY;
            Push(h);
        }
    }
}

static void OwnerDead(Owner *o)
{
    o->dead = 1;
    for (int h = o->first; h >= 0; h = g_items[h].next) {
        Item *it = &g_items[h];
        if (it->state != S_ACTIVE) continue;
        it->state = S_OWNER_DEAD;
        it->pend |= Q_OWNER;
        Push(h);
    }
}

static double Dist(const float a[3], const float b[3])
{
    double x = (double)a[0] - b[0], y = (double)a[1] - b[1], z = (double)a[2] - b[2];
    return sqrt(x * x + y * y + z * z);
}

static void VisitOwner(Owner *o, const float pl[3], const float ol[][3], int nol)
{
    if (o->dead) return;
    int ok = RefValid(&o->ref);
    if (ok && (!o->has_loc || o->moving || g_passes - o->loc_pass >= g_cfg.static_recheck)) {
        float l[3];
        if (ReadLoc(&o->ref, l) == 0) {
            if (o->has_loc) o->moving = fabs((double)l[0] - o->loc[0]) + fabs((double)l[1] - o->loc[1]) + fabs((double)l[2] - o->loc[2]) > 10;
            memcpy(o->loc, l, sizeof l);
            o->has_loc = 1;
            o->loc_pass = g_passes;
        } else {
            ok = 0;
        }
    }
    if (!ok) { OwnerDead(o); return; }
    double dh = Dist(o->loc, pl), dn = dh, dr = 1e300;
    for (int i = 0; i < nol; i++) {
        double dl = Dist(o->loc, ol[i]);
        dn = Min2(dn, dl);
        dr = Min2(dr, dl);
    }
    for (int h = o->first; h >= 0; h = g_items[h].next) {
        Item *it = &g_items[h];
        if (it->state != S_ACTIVE) continue;
        const Rule *r = &g_rules[it->rule];
        double d = r->local_only ? dh : dn;
        if (!RefValid(&it->ref)) {
            it->state = S_DEAD;
            it->pend |= Q_DEAD;
            Push(h);
        } else if (r->has_off && d >= r->off_dist) {
            if (r->vis_int > 0 && d < r->max_vis) {
                // Whether it is drawn needs an engine call. The answer comes back through Perf_Rendered.
                if (!(it->pend & Q_RENDER)) { it->pend |= Q_RENDER; Push(h); }
            } else {
                it->pend &= (uint8_t)~Q_RENDER;
                FarHidden(h);
            }
        } else {
            it->pend &= (uint8_t)~Q_RENDER;
            Near(h, d, dh, dr, g_coop);
        }
    }
}

// Drops freed items from every owner chain, then drops owners with no items. Runs once per pass.
static void Compact(void)
{
    int n = 0;
    memset(g_hash, 0, sizeof g_hash);
    for (int i = 0; i < g_nown; i++) {
        Owner *o = &g_own[i];
        int *link = &o->first;
        while (*link >= 0) {
            Item *it = &g_items[*link];
            if (it->state == S_FREE && !it->queued) {
                int dead = *link;
                *link = it->next;
                it->next = g_free_head;
                g_free_head = dead;
            } else {
                link = &it->next;
            }
        }
        if (o->first >= 0) {
            if (n != i) g_own[n] = *o;
            n++;
        }
    }
    g_nown = n;
    for (int i = 0; i < g_nown; i++) HashInsert(i);
}

// Time and count of the work for the 10 second report. Reset by Perf_Stats.
static void Finish(uint64_t t0)
{
    double us = (double)(PerfNow() - t0) * 1e6 / (double)g_freq;
    g_frames++;
    g_us_sum += us;
    if (us > g_us_worst) g_us_worst = us;
}

void PerfStep_Frame(void)
{
    if (!g_ready) return;
    if (!g_freq) g_freq = PerfFreq();
    uint64_t t0 = PerfNow();
    int active = g_on && !g_paused && g_c2w >= 0;
    if (g_last && active) {
        double ms = (double)(t0 - g_last) * 1000.0 / (double)g_freq;
        if (ms > g_cfg.hitch_ms) {
            g_hitches++;
            if (g_scanned_prev) g_hitches_after_scan++;
        }
    }
    g_last = t0;
    g_scanned_prev = g_scanned;
    g_scanned = 0;
    if (!active || !g_pawn_set || g_nown == 0 || g_faults > FAULTS_MAX) return;
    float pl[3], ol[PLAYERS_MAX][3];
    if (ReadLoc(&g_pawn, pl) != 0) return;
    int nol = 0;
    for (int i = 0; i < g_nothers; i++) if (ReadLoc(&g_others[i], ol[nol]) == 0) nol++;
    int limit = g_nown < g_cfg.max_per_frame ? g_nown : g_cfg.max_per_frame;
    for (int visited = 0; visited < limit; visited++) {
        if (g_cursor >= g_nown) {
            g_cursor = 0;
            g_passes++;
            Compact();
            if (g_nown == 0) break;
        }
        Owner *o = &g_own[g_cursor++];
        TRY_BEGIN
            VisitOwner(o, pl, (const float (*)[3])ol, nol);
        TRY_CATCH
            g_faults++;
        TRY_END
    }
    Finish(t0);
}

#include "perfio.h"
