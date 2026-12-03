// Runs native/SNMAS_Native/src/scan.h against the game exe on Linux and prints the addresses it finds.
// Usage: gcc -O2 -o scan_test tools/scan_test.c && ./scan_test SNMAS-Win64-Shipping.exe
// Exit status 0 only when all four thread time globals and GFrameCounter are found.
#include <stdio.h>
#include <stdlib.h>
#include "../native/SNMAS_Native/src/scan.h"

static uint32_t U32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint16_t U16(const uint8_t *p) { uint16_t v; memcpy(&v, p, 2); return v; }

int main(int argc, char **argv)
{
    if (argc < 2) { fprintf(stderr, "usage: scan_test <exe>\n"); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *file = malloc((size_t)n);
    if (fread(file, 1, (size_t)n, f) != (size_t)n) return 2;
    fclose(f);
    uint32_t pe = U32(file + 0x3C);
    uint16_t nsec = U16(file + pe + 6), optsz = U16(file + pe + 20);
    uint32_t image = U32(file + pe + 24 + 56);
    const uint8_t *sec = file + pe + 24 + optsz;
    uint8_t *img = calloc(1, image);
    const uint8_t *text_lo = NULL, *text_hi = NULL;
    for (int i = 0; i < nsec; i++, sec += 40) {
        uint32_t vsize = U32(sec + 8), rva = U32(sec + 12), rsize = U32(sec + 16), raw = U32(sec + 20);
        memcpy(img + rva, file + raw, rsize < vsize ? rsize : vsize);
        if (!memcmp(sec, ".text", 5)) { text_lo = img + rva; text_hi = img + rva + vsize; }
    }
    if (argc < 3) { fprintf(stderr, "pass the RVA of the GetFrameCount exec thunk as argv[2], in hex\n"); return 2; }
    const uint8_t *thunk = img + strtoul(argv[2], NULL, 16);
    const uint8_t *gfc = Scan_FrameCounter(thunk, text_lo, text_hi);
    ThreadTimeAddrs a;
    int ok = gfc && Scan_ThreadTimes(text_lo, text_hi, gfc, &a);
    printf("GFrameCounter     rva 0x%lx\n", gfc ? (unsigned long)(gfc - img) : 0);
    if (ok) {
        printf("GGameThreadTime   rva 0x%lx\nGRenderThreadTime rva 0x%lx\nGRHIThreadTime    rva 0x%lx\nGGPUFrameTime     rva 0x%lx\n",
            (unsigned long)(a.game - img), (unsigned long)(a.render - img), (unsigned long)(a.rhi - img), a.gpu ? (unsigned long)(a.gpu - img) : 0UL);
    }
    return ok && a.gpu ? 0 : 1;
}
