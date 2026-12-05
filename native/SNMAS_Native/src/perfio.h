// Text formats between Lua and perfstep.c: the config and rule strings in, the drain tokens, render answers and stats out.
// Included at the end of perfstep.c, which holds the state these functions use.
#pragma once

// The interval stored in the object, or -1 when the object is not valid. For Lua to compare against what it wrote.
double Perf_ProbeTick(uintptr_t addr, int kind)
{
    Ref r;
    if (!InitLayout() || !RefMake(addr, &r)) return -1;
    float v = 0;
    TRY_BEGIN
        memcpy(&v, TickPtr(&r, kind), sizeof v);
    TRY_CATCH
        return -1;
    TRY_END
    return v;
}

// Finds the translation of ComponentToWorld in the root component of the actor at addr, where Lua read (x, y, z).
// The tick state byte (0 disabled, 1 enabled, 2 cooling down) stored just before TickInterval, or -1. Lua proves it by
// switching ticking off and on through the engine and reading the byte after each.
double Perf_ProbeState(uintptr_t addr, int kind)
{
    Ref r;
    if (!InitLayout() || !RefMake(addr, &r)) return -1;
    uint8_t v = 0;
    TRY_BEGIN
        v = *(TickPtr(&r, kind) - 1);
    TRY_CATCH
        return -1;
    TRY_END
    return v;
}

int Perf_Calibrate(uintptr_t addr, double x, double y, double z)
{
    if (g_c2w >= 0) return 1;
    Ref r;
    if (!Perf_Ready() || !RefMake(addr, &r) || fabs(x) + fabs(y) + fabs(z) < 1.0) return 0;
    int found = -1, count = 0;
    TRY_BEGIN
        uint8_t *root = *(uint8_t **)(r.p + g_off_root);
        if (!root || !Perf_ReadableMem(root, SCAN_TO)) return 0;
        for (int b = SCAN_FROM; b + 48 <= SCAN_TO; b += 16) {
            float q[4], t[3], s[3];
            memcpy(q, root + b, 16);
            memcpy(t, root + b + 16, 12);
            memcpy(s, root + b + 32, 12);
            double len2 = (double)q[0] * q[0] + (double)q[1] * q[1] + (double)q[2] * q[2] + (double)q[3] * q[3];
            if (!(len2 > 0.98 && len2 < 1.02)) continue;
            if (!(fabs(t[0] - x) < 0.5 && fabs(t[1] - y) < 0.5 && fabs(t[2] - z) < 0.5)) continue;
            if (!(s[0] > 0.001 && s[0] < 1000 && s[1] > 0.001 && s[1] < 1000 && s[2] > 0.001 && s[2] < 1000)) continue;
            found = b + 16;
            count++;
        }
    TRY_CATCH
        return 0;
    TRY_END
    if (count != 1) {
        Log(L"[SNMAS_Native] perf step: %d places fit ComponentToWorld, Lua keeps the throttle", count);
        return 0;
    }
    g_c2w = found;
    Log(L"[SNMAS_Native] perf step: ComponentToWorld translation at root component +0x%x", found);
    return 1;
}

static const char *Num(const char *s, double *out)
{
    char *end;
    *out = strtod(s, &end);
    return end;
}

// "key=value;" pairs, bands as "bands=from:interval,from:interval".
void Perf_Config(const char *s)
{
    g_cfg.nbands = 0;
    for (const char *p = s; *p;) {
        size_t klen = strcspn(p, "=");
        char key[24] = "";
        if (klen >= sizeof key || !p[klen]) break;
        memcpy(key, p, klen);
        p += klen + 1;
        if (!strcmp(key, "bands")) {
            g_cfg.nbands = 0;
            while (*p && *p != ';' && g_cfg.nbands < BANDS_MAX) {
                p = Num(p, &g_cfg.bands[g_cfg.nbands][0]);
                if (*p == ':') p++;
                p = Num(p, &g_cfg.bands[g_cfg.nbands][1]);
                g_cfg.nbands++;
                if (*p == ',') p++;
            }
        } else {
            double v;
            p = Num(p, &v);
            if (!strcmp(key, "near")) g_cfg.near_d = v;
            else if (!strcmp(key, "stateOk0")) g_state_ok[0] = v != 0;
            else if (!strcmp(key, "stateOk1")) g_state_ok[1] = v != 0;
            else if (!strcmp(key, "floor")) g_cfg.floor_iv = v;
            else if (!strcmp(key, "coopNear")) g_cfg.coop_near = v;
            else if (!strcmp(key, "coopHyst")) g_cfg.coop_hyst = v;
            else if (!strcmp(key, "coopMax")) g_cfg.coop_max = v;
            else if (!strcmp(key, "remoteRate")) g_cfg.remote_rate = v;
            else if (!strcmp(key, "remoteDist")) g_cfg.remote_dist = v;
            else if (!strcmp(key, "hitchMs")) g_cfg.hitch_ms = v;
            else if (!strcmp(key, "hbFar")) g_cfg.hb_far = v;
            else if (!strcmp(key, "hbHyst")) g_cfg.hb_hyst = v;
            else if (!strcmp(key, "perFrame")) g_cfg.max_per_frame = (int)v;
            else if (!strcmp(key, "recheck")) g_cfg.static_recheck = (int)v;
            else if (!strcmp(key, "reassert")) g_cfg.reassert = (int)v;
        }
        if (*p == ';') p++;
    }
}

// "cap=0.5;offDist=6000;visInt=0.1;maxVis=20000;local=1;exempt=1;health=1". A missing key means none.
void Perf_Rule(int id, const char *s)
{
    if (id < 0 || id >= RULES_MAX) return;
    Rule *r = &g_rules[id];
    memset(r, 0, sizeof *r);
    r->cap = -1;
    r->used = 1;
    for (const char *p = s; *p;) {
        size_t klen = strcspn(p, "=");
        char key[16] = "";
        if (klen >= sizeof key || !p[klen]) break;
        memcpy(key, p, klen);
        p += klen + 1;
        double v;
        p = Num(p, &v);
        if (!strcmp(key, "cap")) r->cap = v;
        else if (!strcmp(key, "offDist")) { r->off_dist = v; r->has_off = 1; }
        else if (!strcmp(key, "visInt")) r->vis_int = v;
        else if (!strcmp(key, "maxVis")) r->max_vis = v;
        else if (!strcmp(key, "local")) r->local_only = v != 0;
        else if (!strcmp(key, "exempt")) r->exempt = v != 0;
        else if (!strcmp(key, "health")) r->health = v != 0;
        if (*p == ';') p++;
    }
}

static void Emit(char **w, char *end, const char *fmt, int a, int b)
{
    if (*w >= end - 32) return;
    *w += snprintf(*w, (size_t)(end - *w), fmt, a, b);
}

// "P<pass count>;" when the pass count changed since the last call, then one token per queued item:
//   a<handle>:<bits>;  apply (B_ bits)       d<handle>;  the object is gone        o<handle>;  its actor is gone
//   r<handle>;         ask WasRecentlyRendered and answer with Perf_Rendered
// At most max items. scanned tells native that Lua ran FindAllOf this frame, for the count of slow frames after a scan.
size_t Perf_Drain(char *out, size_t cap, int max, int scanned)
{
    char *w = out, *end = out + cap;
    if (scanned) g_scanned = 1;
    if (g_passes != g_pass_signalled) {
        g_pass_signalled = g_passes;
        Emit(&w, end, "P%d;", g_passes, 0);
    }
    int n = 0;
    while (g_qhead != g_qtail && n < max && w < end - 64) {
        int h = g_q[g_qhead];
        Item *it = &g_items[h];
        g_qhead = (g_qhead + 1) % (ITEMS_MAX + 1);
        it->queued = 0;
        if (it->state == S_FREE) continue;
        uint8_t pend = it->pend;
        if (pend & Q_DEAD) Emit(&w, end, "d%d;", h + 1, 0);
        if (pend & Q_OWNER) Emit(&w, end, "o%d;", h + 1, 0);
        if (pend & Q_RENDER) Emit(&w, end, "r%d;", h + 1, 0);
        if (pend & Q_APPLY) {
            int bits = (it->off ? B_OFF : 0) | (it->slow ? B_SLOW : 0) | (it->apply & (B_APPLY_OFF | B_APPLY_HB));
            Emit(&w, end, "a%d:%d;", h + 1, bits);
            it->apply = 0;
        }
        // A render request stays pending until Perf_Rendered answers, so the pass does not ask twice.
        it->pend = (uint8_t)(pend & Q_RENDER);
        n++;
    }
    *w = 0;
    return (size_t)(w - out);
}

// "<handle>:<0 or 1>;" answers to the r tokens. An answer for an item that went near or was dropped meanwhile is ignored.
void Perf_Rendered(const char *list)
{
    for (const char *p = list; *p;) {
        char *end;
        long h = strtol(p, &end, 10) - 1;
        if (end == p || *end != ':') break;
        int seen = end[1] == '1';
        p = end + 2;
        if (*p == ';') p++;
        if (h < 0 || h >= g_item_high) continue;
        Item *it = &g_items[h];
        if (it->state != S_ACTIVE || !(it->pend & Q_RENDER)) continue;
        it->pend &= (uint8_t)~Q_RENDER;
        if (!RefValid(&it->ref)) continue;
        TRY_BEGIN
            if (seen) FarSeen((int)h);
            else FarHidden((int)h);
        TRY_CATCH
            g_faults++;
        TRY_END
    }
}

// Counts for the 10 second log line, then the window restarts. hist lists how many items sit at each interval.
size_t Perf_Stats(char *out, size_t cap)
{
    char keys[HIST_MAX][8];
    int counts[HIST_MAX], nk = 0;
    for (int h = 0; h < g_item_high; h++) {
        Item *it = &g_items[h];
        if (it->state != S_ACTIVE) continue;
        char k[8];
        if (it->off) snprintf(k, sizeof k, "off");
        else snprintf(k, sizeof k, "%.3f", it->cur);
        int i = 0;
        while (i < nk && strcmp(keys[i], k)) i++;
        if (i == nk) {
            if (nk >= HIST_MAX) continue;
            memcpy(keys[nk], k, sizeof k);
            counts[nk++] = 0;
        }
        counts[i]++;
    }
    int n = snprintf(out, cap, "passes=%d hitches=%ld after=%ld owners=%d items=%d frames=%llu us=%.1f worst=%.0f faults=%d hist=",
                     g_passes, g_hitches, g_hitches_after_scan, g_nown, g_live_items, (unsigned long long)g_frames,
                     g_frames ? g_us_sum / (double)g_frames : 0.0, g_us_worst, g_faults);
    for (int i = 0; i < nk && n < (int)cap - 24; i++) n += snprintf(out + n, cap - (size_t)n, "%s:%d,", keys[i], counts[i]);
    g_hitches = g_hitches_after_scan = 0;
    g_frames = 0;
    g_us_sum = g_us_worst = 0;
    return (size_t)n;
}
