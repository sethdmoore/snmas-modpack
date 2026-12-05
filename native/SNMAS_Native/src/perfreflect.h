// What perfstep.c needs from the engine, found through UE4SS's exports the way profiler.c does it: memory checks, the
// object array and the offset of a reflected property. Each answers 0, NULL or -1 until the engine has the class.
#pragma once
#include "snmas.h"

typedef void *(*PerfFindObjectFn)(void *cls, void *outer, const wchar_t *path, char exact, void *searcher);
typedef void *(*PerfFindPropertyFn)(void *ustruct, uint64_t fname);
typedef void (*PerfFNameFn)(void *self, const wchar_t *name, int find, void *unused);
typedef int *(*PerfGetOffsetFn)(void *prop);

static int Perf_ReadableMem(const void *p, size_t n)
{
    MEMORY_BASIC_INFORMATION mbi;
    uintptr_t a = (uintptr_t)p, e = a + n;
    if (a < 0x10000 || e < a) return 0;
    while (a < e) {
        if (!VirtualQuery((void *)a, &mbi, sizeof mbi) || mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD))) return 0;
        uintptr_t end = (uintptr_t)mbi.BaseAddress + mbi.RegionSize;
        if (end <= a) return 0;
        a = end;
    }
    return 1;
}

static void *Perf_ObjectArray(void)
{
    HMODULE ue4ss = GetModuleHandleA("UE4SS.dll");
    void **slot = ue4ss ? (void **)GetProcAddress(ue4ss, "?GUObjectArray@Unreal@RC@@3PEAVFUObjectArray@12@EA") : NULL;
    return slot ? *slot : NULL;
}

static int Perf_PropOffset(const wchar_t *struct_path, const wchar_t *prop)
{
    HMODULE ue4ss = GetModuleHandleA("UE4SS.dll");
    if (!ue4ss) return -1;
    PerfFindObjectFn find = (PerfFindObjectFn)GetProcAddress(ue4ss, "?FindObject@UObjectGlobals@Unreal@RC@@YAPEAVUObject@23@PEAVUClass@23@PEAV423@PEB_W_NPEAUObjectSearcher@23@@Z");
    PerfFindPropertyFn find_prop = (PerfFindPropertyFn)GetProcAddress(ue4ss, "?FindProperty@UStruct@Unreal@RC@@QEAAPEAVFProperty@23@VFName@23@@Z");
    PerfFNameFn fname_ctor = (PerfFNameFn)GetProcAddress(ue4ss, "??0FName@Unreal@RC@@QEAA@PEB_WW4EFindName@12@PEAX@Z");
    PerfGetOffsetFn get_offset = (PerfGetOffsetFn)GetProcAddress(ue4ss, "?GetOffset_Internal@FProperty@Unreal@RC@@QEAAAEAHXZ");
    if (!find || !find_prop || !fname_ctor || !get_offset) return -1;
    int off = -1;
    __try {
        void *st = find(NULL, NULL, struct_path, 0, NULL);
        uint64_t fname = 0;
        if (st) {
            fname_ctor(&fname, prop, 0, NULL);
            void *p = find_prop(st, fname);
            if (p) off = *get_offset(p);
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        off = -1;
    }
    return off;
}
