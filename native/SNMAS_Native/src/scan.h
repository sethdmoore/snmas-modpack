// Finds the engine's per-frame time globals in the exe's machine code. Plain C with no Windows types, so
// tools/scan_test.c runs the same code against the exe file on Linux.
//
// UE 4.26 keeps four uint32 globals in cycles: GGameThreadTime (written once per frame in FViewport::Draw),
// GRenderThreadTime and GRHIThreadTime (written by the render and RHI threads), and GGPUFrameTime (written from
// the GPU timestamp queries). The Shipping exe has no symbols, so each one is found from a code shape that the
// UE 4.26 source fixes. Source: Engine/Private/UnrealClient.cpp (FViewport::Draw, FStatUnitData::DrawStat) and
// Engine/Private/ChartCreation.cpp (the Max over the four times). Layout checked on the 2025-11-29 build.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef struct { const uint8_t *game, *render, *rhi, *gpu; } ThreadTimeAddrs;

static inline int32_t Scan_I32(const uint8_t *p) { int32_t v; memcpy(&v, p, 4); return v; }

// Target of the RIP relative operand whose 4 byte displacement starts at p, for an instruction that ends at p + 4 + tail.
static inline const uint8_t *Scan_Rip(const uint8_t *p, int tail) { return p + 4 + tail + Scan_I32(p); }

// UKismetSystemLibrary::GetFrameCount returns GFrameCounter, so the exec thunk calls a function that is
// a "mov rax, [rip+d]" followed by "ret". Returns the address of GFrameCounter, or NULL.
static inline const uint8_t *Scan_FrameCounter(const uint8_t *thunk, const uint8_t *lo, const uint8_t *hi)
{
    for (int i = 0; i < 0x40; i++) {
        if (thunk[i] != 0xE8) continue;
        const uint8_t *callee = thunk + i + 5 + Scan_I32(thunk + i + 1);
        if (callee < lo || callee + 8 > hi) continue;
        if (callee[0] == 0x48 && callee[1] == 0x8B && callee[2] == 0x05 && callee[7] == 0xC3) return Scan_Rip(callee + 3, 0);
    }
    return NULL;
}

// Operand of "[REX] mov r32, [rip+d]" at p, or NULL when p is not that instruction.
static inline const uint8_t *Scan_Load32(const uint8_t *p, int *len)
{
    int rex = (p[0] & 0xF0) == 0x40;
    const uint8_t *q = p + rex;
    if (q[0] != 0x8B || (q[1] & 0xC7) != 0x05) return NULL;
    *len = rex + 6;
    return Scan_Rip(q + 2, 0);
}

// FViewport::Draw: "cmp [GFrameCounter], rax", then later a "cmovbe r32, r32" followed by "mov [rip+d], r32" that stores
// GGameThreadTime. Returns 1 and fills out->game when exactly one store matches. Then GRenderThreadTime and
// GRHIThreadTime are the uint32 slots just before it, and GGPUFrameTime is the third load after them in the
// function that takes the Max of the four (render, RHI, then GPU, in that order).
static inline int Scan_ThreadTimes(const uint8_t *lo, const uint8_t *hi, const uint8_t *gfc, ThreadTimeAddrs *out)
{
    memset(out, 0, sizeof *out);
    int found = 0;
    for (const uint8_t *p = lo; p + 0x90 < hi; p++) {
        if (p[0] != 0x48 || p[1] != 0x39 || p[2] != 0x05 || Scan_Rip(p + 3, 0) != gfc) continue;
        for (const uint8_t *q = p + 7; q < p + 0x80; q++) {
            if (!((q[0] == 0x0F && q[1] == 0x46) || (q[0] == 0x0F && q[1] == 0x47))) continue;
            const uint8_t *s = q + 3 + ((q[3] & 0xF0) == 0x40);
            if (s[0] != 0x89 || (s[1] & 0xC7) != 0x05) continue;
            const uint8_t *target = Scan_Rip(s + 2, 0);
            if (!out->game) { out->game = target; found = 1; }
            else if (out->game != target) return 0;
            break;
        }
    }
    if (!found) return 0;
    out->render = out->game - 8;
    out->rhi = out->game - 4;
    const uint8_t *gpu = NULL;
    for (const uint8_t *p = lo; p + 0x40 < hi; p++) {
        int l1, l2;
        const uint8_t *t1 = Scan_Load32(p, &l1);
        if (t1 != out->render) continue;
        const uint8_t *t2 = Scan_Load32(p + l1, &l2);
        if (t2 != out->rhi) continue;
        const uint8_t *t3 = NULL;
        for (int skip = 0; skip < 0x10 && !t3; skip++) {
            int l;
            const uint8_t *t = Scan_Load32(p + l1 + l2 + skip, &l);
            if (t && t != out->render && t != out->rhi && t != out->game) t3 = t;
        }
        if (!t3) continue;
        if (gpu && gpu != t3) return 0;
        gpu = t3;
    }
    out->gpu = gpu;
    return 1;
}
