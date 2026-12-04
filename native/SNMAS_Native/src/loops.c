// Totals of the Lua callback times that every mod state reports once a second through SNMAS_ReportLoop.
// Totals only grow. A rate is the growth over the last few samples, because each state reports on its own
// clock and a single one second window would miss or double a report.
#include <stdio.h>
#include <string.h>
#include "snmas.h"

#define LOOP_MAX 512
#define RING 5

typedef struct { char key[LOOP_KEY]; double us, calls; } Total;
typedef struct { double t; int n; double us[LOOP_MAX], calls[LOOP_MAX]; } Sample;

static SRWLOCK g_lock = SRWLOCK_INIT;
static Total g_tot[LOOP_MAX];
static int g_n;
static long g_dropped;
static Sample g_ring[RING];
static int g_ring_count, g_ring_next;
static Sample g_log_base;
static LARGE_INTEGER g_freq;

static double Seconds(void)
{
    LARGE_INTEGER t;
    if (!g_freq.QuadPart) QueryPerformanceFrequency(&g_freq);
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart / (double)g_freq.QuadPart;
}

static void Take(Sample *s)
{
    s->t = Seconds();
    s->n = g_n;
    for (int i = 0; i < g_n; i++) { s->us[i] = g_tot[i].us; s->calls[i] = g_tot[i].calls; }
}

void Loop_Reset(void)
{
    AcquireSRWLockExclusive(&g_lock);
    g_n = 0;
    g_dropped = 0;
    g_ring_count = g_ring_next = 0;
    memset(&g_log_base, 0, sizeof g_log_base);
    g_log_base.t = Seconds();
    ReleaseSRWLockExclusive(&g_lock);
}

void Loop_Report(const char *key, double us, double calls)
{
    if (!key || !*key || us < 0 || calls < 0) return;
    AcquireSRWLockExclusive(&g_lock);
    int i = 0;
    while (i < g_n && strcmp(g_tot[i].key, key) != 0) i++;
    if (i == g_n) {
        if (g_n == LOOP_MAX) { g_dropped++; ReleaseSRWLockExclusive(&g_lock); return; }
        snprintf(g_tot[i].key, LOOP_KEY, "%s", key);
        g_n++;
    }
    g_tot[i].us += us;
    g_tot[i].calls += calls;
    ReleaseSRWLockExclusive(&g_lock);
}

// Fills rows with the entries that cost the most, from the growth since base. An entry newer than base counts from zero.
static int Top(const Sample *base, double elapsed, LoopRow *rows, int max)
{
    static int order[LOOP_MAX];
    int n = 0;
    if (elapsed <= 0) return 0;
    double us[LOOP_MAX], calls[LOOP_MAX];
    for (int i = 0; i < g_n; i++) {
        double bu = i < base->n ? base->us[i] : 0, bc = i < base->n ? base->calls[i] : 0;
        us[i] = g_tot[i].us - bu;
        calls[i] = g_tot[i].calls - bc;
        if (calls[i] > 0) order[n++] = i;
    }
    int out = 0;
    for (; out < max && out < n; out++) {
        int best = out;
        for (int j = out + 1; j < n; j++) if (us[order[j]] > us[order[best]]) best = j;
        int t = order[out]; order[out] = order[best]; order[best] = t;
        int i = order[out];
        snprintf(rows[out].key, LOOP_KEY, "%s", g_tot[i].key);
        rows[out].ms_s = us[i] / 1000.0 / elapsed;
        rows[out].calls_s = calls[i] / elapsed;
    }
    return out;
}

int Loop_Top(LoopRow *rows, int max)
{
    AcquireSRWLockExclusive(&g_lock);
    Sample *cur = &g_ring[g_ring_next];
    Take(cur);
    g_ring_next = (g_ring_next + 1) % RING;
    if (g_ring_count < RING) g_ring_count++;
    // With one sample the base is empty and the window runs from the reset.
    int oldest_at = (g_ring_next + RING - g_ring_count) % RING;
    const Sample *oldest = &g_ring[oldest_at];
    int out;
    if (g_ring_count == 1) out = Top(&g_log_base, cur->t - g_log_base.t, rows, max);
    else out = Top(oldest, cur->t - oldest->t, rows, max);
    ReleaseSRWLockExclusive(&g_lock);
    return out;
}

void Loop_LogTop(int max)
{
    LoopRow rows[16];
    if (max > 16) max = 16;
    AcquireSRWLockExclusive(&g_lock);
    Sample cur;
    Take(&cur);
    int n = Top(&g_log_base, cur.t - g_log_base.t, rows, max);
    long dropped = g_dropped;
    int tracked = g_n;
    double window = cur.t - g_log_base.t;
    g_log_base = cur;
    ReleaseSRWLockExclusive(&g_lock);
    Log(L"[SNMAS_Native] lua callbacks, window %.1f s, entries %d, dropped %ld", window, tracked, dropped);
    for (int i = 0; i < n; i++) {
        Log(L"[SNMAS_Native] lua %2d %-60hs calls/s %8.1f ms/s %7.3f avg us %7.2f", i + 1, rows[i].key, rows[i].calls_s, rows[i].ms_s,
            rows[i].calls_s > 0 ? rows[i].ms_s * 1000.0 / rows[i].calls_s : 0.0);
    }
}
