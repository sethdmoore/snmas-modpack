// Profiler: times every FActorTickFunction and FActorComponentTickFunction ExecuteTick, every
// UObject::ProcessEvent and every Blueprint function run through ProcessInternal, and logs the top entries by
// exclusive time on a fixed interval. Everything is resolved at runtime through UE4SS exports and reflection.
// Engine layouts used here were checked against UE 4.26 source (FTickFunction, UObjectBase, FFrame).
//
// Each hook installs independently. A hook that cannot be set up logs why and stays off, and a hook that
// reads bad memory while running switches itself off. All timing is taken on the game thread only.
//
// Game memory is never dereferenced here. Addresses are plain integers and every read goes through mem.zig.
// The calls into UE4SS (GetName, FindObject, GetFuncPtr) and the original engine functions are foreign code and
// cannot be checked. The hook entry points take integers too, so a wrong pointer from the engine cannot be
// dereferenced by accident.
//
// Crash fixed in the C version (2026-12-03): the UFunction scan read past the end of each UFunction. Every walk
// reads only inside the object, bounded by the class's PropertiesSize, and checks the range first.
const std = @import("std");
const win = @import("win.zig");
const mem = @import("mem.zig");
const scan = @import("scan.zig");
const cfg = @import("cfg.zig");
const log = @import("log.zig");

const fx = log.fx;
const fxw = log.fxw;

const K_ACTOR_TICK = 0;
const K_COMP_TICK = 1;
const K_PROCESS_EVENT = 2;
const K_BP_FUNCTION = 3;
const K_COUNT = 4;
const kind_name = [K_COUNT][]const u8{ "ActorTick", "CompTick", "ProcessEvent", "BPFunction" };
const hook_name = [K_COUNT][]const u8{ "hook_actor_tick", "hook_component_tick", "hook_process_event", "hook_process_internal" };

// UObjectBase: vptr, flags, index, ClassPrivate, NamePrivate, OuterPrivate.
const OFF_CLASS = 0x10;
const OFF_OUTER = 0x20;
// UStruct::PropertiesSize in this build is 0x58 (UE4SS log: UStruct::PropertiesSize = 0x58). UField ends at 0x30, FStructBaseChain adds 16 bytes.
const OFF_PROPERTIES_SIZE = 0x58;
const UFUNCTION_MIN_SIZE = 0xC8;
const UFUNCTION_MAX_SIZE = 0x200;
const OFF_UFUNCTION_FIRST = 0xB0;
// FTickFunction is 40 bytes with a vptr, so the Target of the actor and component variants follows it.
const OFF_TICK_TARGET = 0x28;
// FFrame derives from FOutputDevice (vptr and two bools), then Node.
const OFF_FRAME_NODE = 0x10;
// vtable of FTickFunction: destructor, ExecuteTick, DiagnosticMessage, DiagnosticContext.
const SLOT_EXECUTE_TICK = 1;
const VTABLE_SCAN = 200;
const MAX_ENTRIES = 8192;
const NAME_CHARS = 96;
const OVERLAY_ROWS = 8;

const sym_get_func = "?GetFuncPtr@UFunction@Unreal@RC@@QEAAP6AXPEAVUObject@23@AEAUFFrame@23@PEAX@ZXZ";

// MSVC std::wstring: 16 byte union (inline buffer or pointer), size, capacity.
const WStr = extern struct {
    u: extern union { buf: [8]u16, ptr: usize },
    size: usize,
    cap: usize,
};

const GetNameFn = *const fn (obj: usize, out: *WStr) callconv(.c) *WStr;
const FindPropertyFn = *const fn (ustruct: usize, fname: u64) callconv(.c) usize;
const FNameCtorFn = *const fn (self: *u64, name: [*:0]const u16, find: i32, unused: usize) callconv(.c) void;
const GetOffsetFn = *const fn (prop: usize) callconv(.c) usize;
const GetFuncPtrFn = *const fn (ufunction: usize) callconv(.c) usize;
const FindObjectFn = *const fn (cls: usize, outer: usize, path: [*:0]const u16, exact: u8, searcher: usize) callconv(.c) usize;
const ExecuteTickFn = *const fn (self: usize, dt: f32, tick_type: i32, thread: i32, graph_event: usize) callconv(.c) void;
const ProcessEventFn = *const fn (self: usize, func: usize, parms: usize) callconv(.c) void;
const ProcessInternalFn = *const fn (ctx: usize, frame: usize, result: usize) callconv(.c) void;

fn w16(comptime s: []const u8) [*:0]const u16 {
    return std.unicode.utf8ToUtf16LeStringLiteral(s);
}

var g_ue4ss: win.Module = null;
var g_getname: ?GetNameFn = null;
var g_findobject: ?FindObjectFn = null;
var g_get_func: ?GetFuncPtrFn = null;
var g_on: [K_COUNT]std.atomic.Value(u32) = @splat(.init(0));
var g_tid = std.atomic.Value(u32).init(0);
var g_freq: u64 = 1;
var g_next_report: u64 = 0;
var g_next_sweep: u64 = 0;
var g_window_start: u64 = 0;
var g_report_seconds: u64 = 10;
var g_top: usize = 30;

var g_orig_actor_tick: ?ExecuteTickFn = null;
var g_orig_comp_tick: ?ExecuteTickFn = null;
var g_orig_pe: ?ProcessEventFn = null;
var g_orig_pe_actor: ?ProcessEventFn = null;
var g_orig_pi: ?ProcessInternalFn = null;
var g_ufunction_class: usize = 0;
var g_func_offset: ?usize = null;
var g_uf_size: usize = 0;
var g_bp_delay_seconds: u64 = 15;
var g_sweep_seconds: u64 = 5;
var g_bp_ready_at: u64 = 0;
var g_img: mem.Image = .{ .base = 0, .size = 0 };
var g_pe_patched: usize = 0;
var g_pe_patched_actor: usize = 0;
var g_pi_address: u64 = 0;
var g_object_array: usize = 0;
var g_patched_functions: u64 = 0;
var g_bp_pending = std.atomic.Value(u32).init(0);

const Entry = struct {
    key: usize,
    kind: u32,
    calls: u64,
    incl: u64,
    self: u64,
    name: [NAME_CHARS]u16,
};
var g_tab = std.mem.zeroes([MAX_ENTRIES]Entry);
var g_sorted: [MAX_ENTRIES]*Entry = undefined;
var g_dropped: u64 = 0;
var g_child: u64 = 0;

// Overlay mode (native.cfg overlay = 1). The hooks stay installed, but time nothing until SNMAS_ProfilerOverlay
// creates profile.on. Every second the numbers go to stats.txt in that mod's folder, written to a temp file and renamed.
var g_overlay = false;
var g_active = std.atomic.Value(u32).init(0);
const PathBuf = [win.MAX_PATH + 64:0]u8;
var g_flag_path: PathBuf = undefined;
var g_stats_path: PathBuf = undefined;
var g_stats_tmp: PathBuf = undefined;
var g_over_ticks: u64 = 0;
var g_over_calls: u64 = 0;
var g_qpc_cost: u64 = 0;
var g_frame_cost_ticks: u64 = 0;
var g_frame_last: u64 = 0;
var g_win_start: u64 = 0;
var g_next_second: u64 = 0;
var g_seq: u64 = 0;
var g_frame_worst_ms: f64 = 0;
var g_frames: u64 = 0;
var g_updates: u64 = 0;
var g_gfc_last: u64 = 0;
var g_gfc_seen: u64 = 0;
var g_tt: scan.ThreadTimeAddrs = .{};
var g_gfc: usize = 0;
const Stat = struct { sum: f64 = 0, max: f64 = 0, n: u64 = 0 };
var g_stat_game = Stat{};
var g_stat_render = Stat{};
var g_stat_gpu = Stat{};
var g_stat_rhi = Stat{};

fn now() u64 {
    var t: i64 = 0;
    _ = win.QueryPerformanceCounter(&t);
    return @intCast(t);
}

fn exportFn(comptime T: type, name: [*:0]const u8) ?T {
    const p = win.GetProcAddress(g_ue4ss, name) orelse return null;
    return @ptrCast(p);
}

fn setLit(dst: []u16, comptime lit: []const u8) usize {
    for (lit, 0..) |c, i| dst[i] = c;
    dst[lit.len] = 0;
    return lit.len;
}

fn utf16Len(s: []const u16) usize {
    return std.mem.indexOfScalar(u16, s, 0) orelse s.len;
}

// GetName returns a std::wstring by value. A name over 7 characters lives on UE4SS's heap and is never freed
// here, because the free belongs to UE4SS's allocator. Entries resolve once each.
fn copyName(obj: usize, dst: []u16) usize {
    const getname = g_getname orelse return setLit(dst, "(unreadable)");
    if (!mem.readable(obj, 0x30)) return setLit(dst, "(unreadable)");
    var s = std.mem.zeroes(WStr);
    _ = getname(obj, &s);
    const n = @min(s.size, dst.len - 1);
    if (s.cap > 7) {
        if (s.u.ptr != 0 and !mem.readSlice(u16, s.u.ptr, dst[0..n])) return setLit(dst, "(name fault)");
    } else {
        const m = @min(n, s.u.buf.len);
        @memcpy(dst[0..m], s.u.buf[0..m]);
        dst[m] = 0;
        return m;
    }
    dst[n] = 0;
    return n;
}

fn resolveName(e: *Entry) void {
    e.name[0] = 0;
    if (e.key == 0) {
        _ = setLit(&e.name, "(unknown)");
        return;
    }
    if (e.kind == K_PROCESS_EVENT or e.kind == K_BP_FUNCTION) {
        var outer: [NAME_CHARS / 2]u16 = undefined;
        outer[0] = 0;
        var on: usize = 0;
        if (mem.read(usize, e.key +% OFF_OUTER)) |o| {
            if (o != 0) on = copyName(o, &outer);
        }
        var fnm: [NAME_CHARS / 2]u16 = undefined;
        const fnl = copyName(e.key, &fnm);
        var n: usize = 0;
        for (outer[0..on]) |c| {
            if (n >= NAME_CHARS - 1) break;
            e.name[n] = c;
            n += 1;
        }
        if (n < NAME_CHARS - 1) {
            e.name[n] = '.';
            n += 1;
        }
        for (fnm[0..fnl]) |c| {
            if (n >= NAME_CHARS - 1) break;
            e.name[n] = c;
            n += 1;
        }
        e.name[n] = 0;
    } else {
        _ = copyName(e.key, &e.name);
    }
    e.name[NAME_CHARS - 1] = 0;
}

fn lookup(kind: u32, key: usize) ?*Entry {
    const h = (@as(u64, key) >> 3) *% 0x9E3779B97F4A7C15 +% kind;
    var i: usize = @intCast((h >> 40) & (MAX_ENTRIES - 1));
    var probe: usize = 0;
    while (probe < 64) : (probe += 1) {
        const e = &g_tab[i];
        if (e.calls == 0 and e.key == 0 and e.name[0] == 0) {
            e.key = key;
            e.kind = kind;
            resolveName(e);
            if (e.name[0] == 0) _ = setLit(&e.name, "(empty)");
            return e;
        }
        if (e.key == key and e.kind == kind) return e;
        i = (i + 1) & (MAX_ENTRIES - 1);
    }
    g_dropped +%= 1;
    return null;
}

// The timing path uses wrapping arithmetic so a hook cannot panic on a counter that wraps.
inline fn record(kind: u32, key: usize, t0: u64, saved_child: u64) void {
    const t1 = now();
    const incl = t1 -% t0;
    const self_t = if (incl > g_child) incl - g_child else 0;
    g_child = saved_child +% incl;
    if (lookup(kind, key)) |e| {
        e.calls +%= 1;
        e.incl +%= incl;
        e.self +%= self_t;
    }
    g_over_ticks +%= now() -% t1;
    g_over_calls +%= 1;
}

fn onGameThread(kind: usize) bool {
    if (log.disabled.load(.acquire)) return false;
    if (g_on[kind].load(.acquire) == 0 or g_active.load(.acquire) == 0) return false;
    const tid = win.GetCurrentThreadId();
    if (g_tid.load(.acquire) == 0 and kind == K_ACTOR_TICK) _ = g_tid.cmpxchgStrong(0, tid, .acq_rel, .acquire);
    return g_tid.load(.acquire) == tid;
}

fn setupBlueprintHook() void {
    // Blueprint functions all share one Func pointer, ProcessInternal. Find its field offset in UFunction and the
    // address by counting: the pair that repeats across most functions is it. UE4SS's own address must agree.
    const pi_sym = "?ProcessInternalInternal@UObject@Unreal@RC@@2V?$Function@$$A6AXPEAVUObject@Unreal@RC@@AEAUFFrame@23@PEAX@Z@3@A";
    const pi_addr = @intFromPtr(win.GetProcAddress(g_ue4ss, pi_sym));
    const get_func = g_get_func orelse exportFn(GetFuncPtrFn, sym_get_func);
    if (g_ufunction_class == 0 or get_func == null or pi_addr == 0) {
        log.print("[SNMAS_Native] hook_process_internal off: missing UFunction class or exports", .{});
        return;
    }
    g_get_func = get_func;
    var pi_info: [3]u64 = undefined;
    if (!mem.readSlice(u64, pi_addr, &pi_info)) {
        log.print("[SNMAS_Native] hook_process_internal off: ProcessInternal info not readable", .{});
        return;
    }
    const size = mem.read(i32, g_ufunction_class +% OFF_PROPERTIES_SIZE) orelse {
        log.print("[SNMAS_Native] hook_process_internal off: UFunction class not readable", .{});
        return;
    };
    if (size < UFUNCTION_MIN_SIZE or size > UFUNCTION_MAX_SIZE) {
        log.print("[SNMAS_Native] hook_process_internal off: UFunction size {d} is outside the expected range, nothing scanned", .{size});
        return;
    }
    g_uf_size = @intCast(size);
    var num: i32 = 0;
    _ = objectAt(0, &num);
    log.print("[SNMAS_Native] scanning {d} objects for UFunction, size 0x{x}", .{ num, g_uf_size });
    const MAX_CAND = 64;
    var cand_val = std.mem.zeroes([MAX_CAND]u64);
    var cand_off = std.mem.zeroes([MAX_CAND]usize);
    var cand_n = std.mem.zeroes([MAX_CAND]u32);
    var cands: usize = 0;
    var i: i32 = 0;
    while (i < num) : (i += 1) {
        const obj = asUFunction(i) orelse continue;
        const fp = get_func.?(obj);
        if (fp == 0 or !g_img.contains(fp)) continue;
        var tail: [UFUNCTION_MAX_SIZE / 8]u64 = undefined;
        const words = (g_uf_size - OFF_UFUNCTION_FIRST) / 8;
        if (!mem.readSlice(u64, obj + OFF_UFUNCTION_FIRST, tail[0..words])) continue;
        for (tail[0..words], 0..) |v, w| {
            if (v != fp) continue;
            const off = OFF_UFUNCTION_FIRST + w * 8;
            var c: usize = 0;
            while (c < cands) : (c += 1) if (cand_val[c] == fp and cand_off[c] == off) break;
            if (c == cands and cands < MAX_CAND) {
                cand_val[c] = fp;
                cand_off[c] = off;
                cands += 1;
            }
            if (c < cands) cand_n[c] += 1;
        }
    }
    var best: ?usize = null;
    for (0..cands) |c| {
        if (best == null or cand_n[c] > cand_n[best.?]) best = c;
    }
    const b = best orelse {
        log.print("[SNMAS_Native] hook_process_internal off: no repeated Func pointer found ({d} candidates)", .{cands});
        return;
    };
    if (cand_n[b] < 20) {
        log.print("[SNMAS_Native] hook_process_internal off: no repeated Func pointer found ({d} candidates)", .{cands});
    } else if (cand_val[b] != pi_info[0] and cand_val[b] != pi_info[1] and cand_val[b] != pi_info[2]) {
        log.print("[SNMAS_Native] hook_process_internal off: Func pointer 0x{x} does not match UE4SS's ProcessInternal", .{cand_val[b]});
    } else {
        g_func_offset = cand_off[b];
        g_pi_address = cand_val[b];
        g_orig_pi = @ptrFromInt(g_pi_address);
        g_on[K_BP_FUNCTION].store(1, .release);
        if (cand_off[b] + 8 != g_uf_size) log.print("[SNMAS_Native] note: Func at +0x{x} is not the last UFunction member (size 0x{x})", .{ cand_off[b], g_uf_size });
        log.print("[SNMAS_Native] BPFunction on, UFunction::Func at +0x{x}, ProcessInternal 0x{x}, {d} functions share it", .{ cand_off[b], g_pi_address, cand_n[b] });
    }
}

fn tickClass(self_addr: usize, kind: usize) usize {
    const target = mem.read(usize, self_addr +% OFF_TICK_TARGET) orelse {
        g_on[kind].store(0, .release);
        return 0;
    };
    if (target > 0x10000 and target < 0x800000000000 and target & 7 == 0) {
        return mem.read(usize, target +% OFF_CLASS) orelse {
            g_on[kind].store(0, .release);
            return 0;
        };
    }
    return 0;
}

fn hookActorTick(self_addr: usize, dt: f32, tt: i32, th: i32, ev: usize) callconv(.c) void {
    const orig = g_orig_actor_tick orelse return;
    if (!onGameThread(K_ACTOR_TICK)) return orig(self_addr, dt, tt, th, ev);
    const cls = tickClass(self_addr, K_ACTOR_TICK);
    const saved = g_child;
    g_child = 0;
    const t0 = now();
    orig(self_addr, dt, tt, th, ev);
    record(K_ACTOR_TICK, cls, t0, saved);
    const t = now();
    if (t >= g_next_sweep) {
        mem.invalidate();
        if (g_bp_pending.load(.acquire) != 0 and t >= g_bp_ready_at) {
            g_bp_pending.store(0, .release);
            setupBlueprintHook();
        }
        sweepFunctions();
        g_next_sweep = t +% g_freq *% g_sweep_seconds;
    }
    if (!g_overlay and t >= g_next_report) report(t);
}

fn hookCompTick(self_addr: usize, dt: f32, tt: i32, th: i32, ev: usize) callconv(.c) void {
    const orig = g_orig_comp_tick orelse return;
    if (!onGameThread(K_COMP_TICK)) return orig(self_addr, dt, tt, th, ev);
    const cls = tickClass(self_addr, K_COMP_TICK);
    const saved = g_child;
    g_child = 0;
    const t0 = now();
    orig(self_addr, dt, tt, th, ev);
    record(K_COMP_TICK, cls, t0, saved);
}

inline fn timedProcessEvent(orig: ProcessEventFn, self_addr: usize, func: usize, parms: usize) void {
    if (!onGameThread(K_PROCESS_EVENT)) return orig(self_addr, func, parms);
    const saved = g_child;
    g_child = 0;
    const t0 = now();
    orig(self_addr, func, parms);
    record(K_PROCESS_EVENT, func, t0, saved);
}

fn hookProcessEvent(self_addr: usize, func: usize, parms: usize) callconv(.c) void {
    const orig = g_orig_pe orelse return;
    timedProcessEvent(orig, self_addr, func, parms);
}

// AActor overrides ProcessEvent and calls the UObject one directly, so it needs its own wrapper.
fn hookProcessEventActor(self_addr: usize, func: usize, parms: usize) callconv(.c) void {
    const orig = g_orig_pe_actor orelse return;
    timedProcessEvent(orig, self_addr, func, parms);
}

fn hookProcessInternal(ctx: usize, fr: usize, result: usize) callconv(.c) void {
    const orig = g_orig_pi orelse return;
    if (!onGameThread(K_BP_FUNCTION)) return orig(ctx, fr, result);
    const node = mem.read(usize, fr +% OFF_FRAME_NODE) orelse blk: {
        g_on[K_BP_FUNCTION].store(0, .release);
        break :blk 0;
    };
    const saved = g_child;
    g_child = 0;
    const t0 = now();
    orig(ctx, fr, result);
    record(K_BP_FUNCTION, node, t0, saved);
}

fn bySelfDesc(_: void, a: *Entry, b: *Entry) bool {
    return a.self > b.self;
}

fn nameUtf8(e: *const Entry, buf: []u8) []u8 {
    var w = std.Io.Writer.fixed(buf);
    w.print("{f}", .{std.unicode.fmtUtf16Le(e.name[0..utf16Len(&e.name)])}) catch {};
    return w.buffered();
}

fn toMs(t: u64) f64 {
    return @as(f64, @floatFromInt(t)) * 1000.0 / @as(f64, @floatFromInt(g_freq));
}

fn report(t: u64) void {
    const freq: f64 = @floatFromInt(g_freq);
    const to_ms = 1000.0 / freq;
    var window = @as(f64, @floatFromInt(t -% g_window_start)) / freq;
    if (window <= 0) window = 1;
    var n: usize = 0;
    var total: [K_COUNT]f64 = @splat(0);
    for (&g_tab) |*e| {
        if (e.calls == 0) continue;
        g_sorted[n] = e;
        n += 1;
        total[e.kind] += @as(f64, @floatFromInt(e.self)) * to_ms;
    }
    std.mem.sortUnstable(*Entry, g_sorted[0..n], {}, bySelfDesc);
    log.print("[SNMAS_Native] prof window {f} s, game thread {d}, exclusive ms per second: actor {f}, component {f}, event {f}, blueprint {f}, entries {d}, dropped {d}, patched functions {d}", .{
        fx(window, 1), g_tid.load(.acquire), fx(total[0] / window, 2), fx(total[1] / window, 2), fx(total[2] / window, 2), fx(total[3] / window, 2), n, g_dropped, g_patched_functions,
    });
    for (g_sorted[0..@min(n, g_top)], 1..) |e, rank| {
        const self_ms = @as(f64, @floatFromInt(e.self)) * to_ms;
        const incl_ms = @as(f64, @floatFromInt(e.incl)) * to_ms;
        var nb: [NAME_CHARS * 3]u8 = undefined;
        log.print("[SNMAS_Native] prof {d:>2} {s:<12} {s:<60} calls/s {f} self ms/s {f} incl ms/s {f} avg us {f}", .{
            rank,
            kind_name[e.kind],
            nameUtf8(e, &nb),
            fxw(@as(f64, @floatFromInt(e.calls)) / window, 1, 8),
            fxw(self_ms / window, 3, 7),
            fxw(incl_ms / window, 3, 7),
            fxw(incl_ms * 1000.0 / @as(f64, @floatFromInt(e.calls)), 2, 7),
        });
    }
    for (&g_tab) |*e| {
        e.calls = 0;
        e.incl = 0;
        e.self = 0;
    }
    g_window_start = t;
    g_next_report = t +% g_freq *% g_report_seconds;
}

// FUObjectArray in UE 4.26: three int32, a bool, then the chunked array at 0x10. Each chunk holds 65536
// FUObjectItem of 24 bytes, the object pointer first.
fn objectAt(index: i32, num_out: ?*i32) ?usize {
    const arr = g_object_array;
    if (num_out) |p| p.* = 0;
    if (!mem.readable(arr, 0x30)) return null;
    const num = mem.read(i32, arr +% 0x24) orelse return null;
    const max = mem.read(i32, arr +% 0x20) orelse return null;
    if (num < 0 or num > max or max > (1 << 24)) return null;
    if (num_out) |p| p.* = num;
    if (index < 0 or index >= num) return null;
    const chunks = mem.read(usize, arr +% 0x10) orelse return null;
    const idx: usize = @intCast(index);
    const chunk = mem.read(usize, chunks +% (idx >> 16) * 8) orelse return null;
    if (chunk == 0) return null;
    return mem.read(usize, chunk +% (idx & 0xFFFF) * 24);
}

// A UFunction candidate: object pointer aligned, readable over its whole size, class is UFunction.
fn asUFunction(i: i32) ?usize {
    const obj = objectAt(i, null) orelse return null;
    if (obj == 0 or obj & 7 != 0) return null;
    if (!mem.readable(obj, g_uf_size)) return null;
    const cls = mem.read(usize, obj + OFF_CLASS) orelse return null;
    if (cls != g_ufunction_class) return null;
    return obj;
}

fn sweepFunctions() void {
    const off = g_func_offset orelse return;
    if (g_on[K_BP_FUNCTION].load(.acquire) == 0 or g_ufunction_class == 0 or g_uf_size == 0) return;
    const get_func = g_get_func orelse return;
    var num: i32 = 0;
    _ = objectAt(0, &num);
    const before = g_patched_functions;
    const hook: u64 = @intFromPtr(&hookProcessInternal);
    var i: i32 = 0;
    while (i < num) : (i += 1) {
        const obj = asUFunction(i) orelse continue;
        const slot = obj + off;
        const cur = mem.read(u64, slot) orelse continue;
        if (cur != g_pi_address) continue;
        if (get_func(obj) != cur) continue;
        if (!mem.writeU64(slot, hook)) {
            g_on[K_BP_FUNCTION].store(0, .release);
            log.print("[SNMAS_Native] blueprint function sweep could not write a slot, hook_process_internal off", .{});
            return;
        }
        g_patched_functions += 1;
    }
    if (g_patched_functions != before) log.print("[SNMAS_Native] sweep patched {d} UFunctions ({d} total)", .{ g_patched_functions - before, g_patched_functions });
}

fn patchSlot(vt: usize, slot: usize, func: usize, orig: *usize) bool {
    const addr = vt +% slot * 8;
    const old = mem.read(usize, addr) orelse return false;
    if (!mem.writeU64(addr, func)) return false;
    orig.* = old;
    return true;
}

// Patches every vtable in the exe's .rdata that holds `target` at slot `slot`. A slot counts as a vtable entry only
// when exactly `slot` code pointers sit before it, so a stray copy of the address elsewhere is left alone.
fn patchVtables(target: u64, slot: usize, hook: usize) usize {
    const rd = g_img.rdata;
    const words = mem.view(u64, rd.base, rd.len / 8) orelse {
        log.print("[SNMAS_Native] .rdata not readable, no vtables patched", .{});
        return 0;
    };
    var patched: usize = 0;
    var p: usize = slot + 1;
    while (p < words.len) : (p += 1) {
        if (words[p] != target or g_img.inText(words[p - slot - 1])) continue;
        var ok = true;
        var k: usize = 1;
        while (k <= slot and ok) : (k += 1) ok = g_img.inText(words[p - k]);
        if (!ok) continue;
        if (!mem.writeU64(rd.base + p * 8, hook)) continue;
        patched += 1;
    }
    return patched;
}

fn loadConfig(self_mod: win.Module, enabled: *[K_COUNT]bool) void {
    const text = cfg.load(self_mod) orelse return;
    var lines = cfg.Lines.init(text);
    while (lines.next()) |kv| {
        const v = cfg.int(kv.val) orelse continue;
        if (std.mem.eql(u8, kv.key, "overlay")) {
            g_overlay = v != 0;
        } else if (std.mem.eql(u8, kv.key, "report_seconds")) {
            if (v > 0) g_report_seconds = @intCast(v);
        } else if (std.mem.eql(u8, kv.key, "bp_start_delay_seconds")) {
            if (v >= 0) g_bp_delay_seconds = @intCast(v);
        } else if (std.mem.eql(u8, kv.key, "sweep_interval_seconds")) {
            if (v > 0) g_sweep_seconds = @intCast(v);
        } else if (std.mem.eql(u8, kv.key, "top")) {
            if (v > 0) g_top = @intCast(v);
        } else {
            for (hook_name, 0..) |hn, k| {
                if (std.mem.eql(u8, kv.key, hn)) enabled[k] = v != 0;
            }
        }
    }
    var pb: [win.MAX_PATH + 64:0]u8 = undefined;
    log.print("[SNMAS_Native] config read from {s}", .{cfg.pathNextToDll(self_mod, "native.cfg", &pb) orelse "?"});
}

// Overlay support ---------------------------------------------------------------------------------------------

fn accumulate(s: *Stat, addr: usize) void {
    if (addr == 0) return;
    const ticks = mem.read(u32, addr) orelse return;
    const ms = toMs(ticks);
    // A value above a second is a stale or wrong address, not a frame time.
    if (ms > 1000.0) return;
    s.sum += ms;
    if (ms > s.max) s.max = ms;
    s.n += 1;
}

fn findThreadTimes() void {
    const find_fn = g_findobject orelse return;
    const fn_obj = find_fn(0, 0, w16("/Script/Engine.KismetSystemLibrary:GetFrameCount"), 0, 0);
    const get_func = g_get_func orelse exportFn(GetFuncPtrFn, sym_get_func);
    if (fn_obj == 0 or get_func == null) {
        log.print("[SNMAS_Native] overlay: GetFrameCount not found, no thread times", .{});
        return;
    }
    const thunk = get_func.?(fn_obj);
    if (thunk == 0 or !g_img.inText(thunk)) {
        log.print("[SNMAS_Native] overlay: GetFrameCount thunk is not in .text, no thread times", .{});
        return;
    }
    // The exe's own code section stays mapped and unchanged, so a borrowed view is safe here.
    const bytes = mem.view(u8, g_img.text.base, g_img.text.len) orelse {
        log.print("[SNMAS_Native] overlay: .text not readable, no thread times", .{});
        return;
    };
    const text = scan.Text{ .bytes = bytes, .base = g_img.text.base };
    const gfc = scan.frameCounter(text, thunk) orelse {
        log.print("[SNMAS_Native] overlay: GFrameCounter not found behind the thunk, no thread times", .{});
        return;
    };
    g_gfc = gfc;
    const t0 = now();
    const found = scan.threadTimes(text, gfc);
    const a = found orelse scan.ThreadTimeAddrs{};
    log.print("[SNMAS_Native] overlay: GFrameCounter 0x{x}, scan {f} ms, game 0x{x} render 0x{x} rhi 0x{x} gpu 0x{x}{s}", .{
        gfc, fx(toMs(now() -% t0), 0), a.game, a.render, a.rhi, a.gpu, if (found != null) "" else " (not found)",
    });
    g_tt = a;
}

fn readU64(addr: usize) u64 {
    if (addr == 0) return 0;
    return mem.read(u64, addr) orelse 0;
}

fn resetWindow(t: u64) void {
    for (&g_tab) |*e| {
        e.calls = 0;
        e.incl = 0;
        e.self = 0;
    }
    g_stat_game = .{};
    g_stat_render = .{};
    g_stat_gpu = .{};
    g_stat_rhi = .{};
    g_over_ticks = 0;
    g_over_calls = 0;
    g_frame_cost_ticks = 0;
    g_frames = 0;
    g_updates = 0;
    g_frame_worst_ms = 0;
    g_win_start = t;
    g_gfc_last = readU64(g_gfc);
}

fn writeFile(path: [*:0]const u8, tmp: [*:0]const u8, data: []const u8) void {
    const h = win.CreateFileA(tmp, win.GENERIC_WRITE, 0, null, win.CREATE_ALWAYS, win.FILE_ATTRIBUTE_NORMAL, null);
    if (h == null or @intFromPtr(h) == win.INVALID_HANDLE) return;
    var wrote: u32 = 0;
    const ok = win.WriteFile(h, data.ptr, @intCast(data.len), &wrote, null);
    _ = win.CloseHandle(h);
    if (ok == 0) return;
    _ = win.MoveFileExA(tmp, path, win.MOVEFILE_REPLACE_EXISTING);
}

fn writeStats(t: u64) void {
    const freq: f64 = @floatFromInt(g_freq);
    const window = @as(f64, @floatFromInt(t -% g_win_start)) / freq;
    if (window <= 0.01) return;
    const to_ms = 1000.0 / freq;
    var top: [OVERLAY_ROWS]*Entry = undefined;
    var nt: usize = 0;
    var entries: u64 = 0;
    for (&g_tab) |*e| {
        if (e.calls == 0) continue;
        entries += 1;
        var at = nt;
        while (at > 0 and top[at - 1].self < e.self) at -= 1;
        if (at >= OVERLAY_ROWS) continue;
        const last = if (nt < OVERLAY_ROWS) nt else OVERLAY_ROWS - 1;
        var j = last;
        while (j > at) : (j -= 1) top[j] = top[j - 1];
        top[at] = e;
        if (nt < OVERLAY_ROWS) nt += 1;
    }
    const gfc_now = readU64(g_gfc);
    const frames: u64 = if (g_gfc != 0) gfc_now -% g_gfc_last else g_updates;
    const frames_f: f64 = @floatFromInt(frames);
    const over_ms = toMs(g_over_ticks +% g_over_calls *% g_qpc_cost +% g_frame_cost_ticks);
    g_seq += 1;
    var out: [8192]u8 = undefined;
    var w = std.Io.Writer.fixed(&out);
    w.print("v=1\nseq={d}\nwindow={f}\nfps={f}\nframes={d}\nupdates={d}\nframe_avg_ms={f}\nframe_worst_ms={f}\n", .{
        g_seq, fx(window, 3), fx(frames_f / window, 2), frames, g_updates, fx(if (frames != 0) window * 1000.0 / frames_f else 0, 3), fx(g_frame_worst_ms, 3),
    }) catch {};
    const th = [4]struct { n: []const u8, s: *const Stat, addr: usize }{
        .{ .n = "game", .s = &g_stat_game, .addr = g_tt.game },
        .{ .n = "render", .s = &g_stat_render, .addr = g_tt.render },
        .{ .n = "gpu", .s = &g_stat_gpu, .addr = g_tt.gpu },
        .{ .n = "rhi", .s = &g_stat_rhi, .addr = g_tt.rhi },
    };
    for (th) |x| {
        if (x.addr != 0 and x.s.n != 0) w.print("{s}_ms={f}\n{s}_max_ms={f}\n", .{ x.n, fx(x.s.sum / @as(f64, @floatFromInt(x.s.n)), 3), x.n, fx(x.s.max, 3) }) catch {};
    }
    w.print("cost_ms_s={f}\nentries={d}\ndropped={d}\nhooks={d}{d}{d}{d}\n", .{
        fx(over_ms / window, 3), entries, g_dropped, g_on[0].load(.acquire), g_on[1].load(.acquire), g_on[2].load(.acquire), g_on[3].load(.acquire),
    }) catch {};
    for (top[0..nt]) |e| {
        var nb: [NAME_CHARS * 3]u8 = undefined;
        const name = nameUtf8(e, &nb);
        for (name) |*c| {
            if (c.* == '\t' or c.* == '\n' or c.* == '\r') c.* = ' ';
        }
        w.print("row\t{s}\t{s}\t{f}\t{f}\n", .{ kind_name[e.kind], name, fx(@as(f64, @floatFromInt(e.self)) * to_ms / window, 3), fx(@as(f64, @floatFromInt(e.calls)) / window, 1) }) catch {};
    }
    writeFile(&g_stats_path, &g_stats_tmp, w.buffered());
}

/// Called once per frame from UE4SS's on_update, on the game thread.
pub fn frame() void {
    if (!g_overlay) return;
    const t = now();
    // on_update can run more than once per rendered frame, so a frame is only counted when GFrameCounter moved.
    const gfc = readU64(g_gfc);
    const new_frame = g_gfc == 0 or gfc != g_gfc_seen;
    if (g_gfc != 0) g_gfc_seen = gfc;
    if (g_active.load(.acquire) != 0) {
        g_updates += 1;
        if (g_frame_last != 0 and new_frame) {
            const ms = toMs(t -% g_frame_last);
            if (ms > g_frame_worst_ms) g_frame_worst_ms = ms;
            accumulate(&g_stat_game, g_tt.game);
            accumulate(&g_stat_render, g_tt.render);
            accumulate(&g_stat_gpu, g_tt.gpu);
            accumulate(&g_stat_rhi, g_tt.rhi);
        }
    }
    if (new_frame) g_frame_last = t;
    if (t < g_next_second) return;
    g_next_second = t +% g_freq;
    mem.invalidate();
    const want = win.GetFileAttributesA(&g_flag_path) != win.INVALID_FILE_ATTRIBUTES;
    const active = g_active.load(.acquire) != 0;
    if (want and !active) {
        resetWindow(t);
        g_frame_last = 0;
        g_active.store(1, .release);
        log.print("[SNMAS_Native] overlay on, profiler timing starts", .{});
    } else if (!want and active) {
        g_active.store(0, .release);
        _ = win.DeleteFileA(&g_stats_path);
        log.print("[SNMAS_Native] overlay off, profiler timing stopped", .{});
    }
    if (g_active.load(.acquire) == 0) return;
    writeStats(t);
    const end = now();
    resetWindow(end);
    g_frame_cost_ticks = end -% t;
}

fn setupOverlay(self_mod: win.Module) void {
    var dll: [win.MAX_PATH]u8 = undefined;
    const n = win.GetModuleFileNameA(self_mod, &dll, win.MAX_PATH);
    const slash = if (n == 0 or n >= win.MAX_PATH) null else std.mem.lastIndexOfScalar(u8, dll[0..n], '\\');
    if (slash == null) {
        g_overlay = false;
        return;
    }
    // dlls\main.dll sits in Mods\SNMAS_Native, so the overlay mod is two levels up and across.
    const dir = dll[0..slash.?];
    const ok = std.fmt.bufPrintSentinel(&g_flag_path, "{s}\\..\\..\\SNMAS_ProfilerOverlay\\profile.on", .{dir}, 0) catch null;
    const ok2 = std.fmt.bufPrintSentinel(&g_stats_path, "{s}\\..\\..\\SNMAS_ProfilerOverlay\\stats.txt", .{dir}, 0) catch null;
    const ok3 = std.fmt.bufPrintSentinel(&g_stats_tmp, "{s}\\..\\..\\SNMAS_ProfilerOverlay\\stats.tmp", .{dir}, 0) catch null;
    if (ok == null or ok2 == null or ok3 == null) {
        g_overlay = false;
        return;
    }
    _ = win.DeleteFileA(&g_flag_path);
    _ = win.DeleteFileA(&g_stats_path);
    // A QueryPerformanceCounter call is inside every timed span, so its cost is added to the overhead estimate.
    const a = now();
    var b = a;
    for (0..2000) |_| b = now();
    g_qpc_cost = (b - a) / 2000;
    findThreadTimes();
    log.print("[SNMAS_Native] overlay mode: hooks time nothing until {s} exists, QPC call {f} ns", .{ std.mem.sliceTo(&g_flag_path, 0), fx(toMs(g_qpc_cost) * 1e6, 0) });
}

fn findFn(comptime T: type, sym: [*:0]const u8, what: []const u8) ?T {
    const p = exportFn(T, sym);
    if (p == null) log.print("[SNMAS_Native] export missing: {s}", .{what});
    return p;
}

fn find(comptime path: []const u8) usize {
    const f = g_findobject orelse return 0;
    return f(0, 0, w16(path), 0, 0);
}

fn slotAt(vt: usize, slot: usize) ?usize {
    return mem.read(usize, vt +% slot * 8);
}

fn fieldVtable(cdo: usize, class: usize, prop_name: [*:0]const u16, find_prop: FindPropertyFn, fname_ctor: FNameCtorFn, get_offset: GetOffsetFn) ?usize {
    if (class == 0 or cdo == 0) return null;
    var fname: u64 = 0;
    fname_ctor(&fname, prop_name, 0, 0);
    const prop = find_prop(class, fname);
    if (prop == 0) return null;
    const off_ptr = get_offset(prop);
    const off = mem.read(i32, off_ptr) orelse return null;
    if (off < 0) return null;
    return mem.read(usize, cdo +% @as(usize, @intCast(off)));
}

/// Returns false when the engine is not ready yet and the call should be retried, true when done or given up.
pub fn install(ue4ss: win.Module, self_mod: win.Module) bool {
    g_ue4ss = ue4ss;
    const slot = @intFromPtr(win.GetProcAddress(ue4ss, "?GUObjectArray@Unreal@RC@@3PEAVFUObjectArray@12@EA"));
    if (slot == 0) return false;
    g_object_array = mem.read(usize, slot) orelse return false;
    if (g_object_array == 0) return false;

    g_getname = findFn(GetNameFn, "?GetName@UObject@Unreal@RC@@QEBA?AV?$basic_string@_WU?$char_traits@_W@std@@V?$allocator@_W@2@@std@@XZ", "UObject::GetName");
    g_findobject = findFn(FindObjectFn, "?FindObject@UObjectGlobals@Unreal@RC@@YAPEAVUObject@23@PEAVUClass@23@PEAV423@PEB_W_NPEAUObjectSearcher@23@@Z", "UObjectGlobals::FindObject");
    const find_prop = findFn(FindPropertyFn, "?FindProperty@UStruct@Unreal@RC@@QEAAPEAVFProperty@23@VFName@23@@Z", "UStruct::FindProperty");
    const fname_ctor = findFn(FNameCtorFn, "??0FName@Unreal@RC@@QEAA@PEB_WW4EFindName@12@PEAX@Z", "FName constructor");
    const get_offset = findFn(GetOffsetFn, "?GetOffset_Internal@FProperty@Unreal@RC@@QEAAAEAHXZ", "FProperty::GetOffset_Internal");
    if (g_getname == null or g_findobject == null or find_prop == null or fname_ctor == null or get_offset == null) {
        log.print("[SNMAS_Native] profiler needs reflection exports that are missing, all hooks off", .{});
        return true;
    }
    if (find("/Script/Engine.Actor") == 0) return false;

    var enabled: [K_COUNT]bool = @splat(true);
    loadConfig(self_mod, &enabled);
    var freq: i64 = 1;
    _ = win.QueryPerformanceFrequency(&freq);
    g_freq = @intCast(@max(freq, 1));
    g_active.store(if (g_overlay) 0 else 1, .release);
    if (mem.imageAt(@intFromPtr(win.GetModuleHandleA(null)))) |img| g_img = img;
    if (g_img.text.len == 0) log.print("[SNMAS_Native] exe .text section not found, tick and ProcessEvent hooks off", .{});
    var pin: win.Module = null;
    _ = win.GetModuleHandleExA(win.GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | win.GET_MODULE_HANDLE_EX_FLAG_PIN, @intFromPtr(&install), &pin);

    const actor_class = find("/Script/Engine.Actor");
    const comp_class = find("/Script/Engine.ActorComponent");
    const actor_cdo = find("/Script/Engine.Default__Actor");
    const comp_cdo = find("/Script/Engine.Default__ActorComponent");
    g_ufunction_class = find("/Script/CoreUObject.Function");

    const actor_vt = fieldVtable(actor_cdo, actor_class, w16("PrimaryActorTick"), find_prop.?, fname_ctor.?, get_offset.?);
    const comp_vt = fieldVtable(comp_cdo, comp_class, w16("PrimaryComponentTick"), find_prop.?, fname_ctor.?, get_offset.?);

    for (0..2) |pass| {
        const vt = (if (pass == 1) comp_vt else actor_vt) orelse 0;
        const kind: usize = if (pass == 1) K_COMP_TICK else K_ACTOR_TICK;
        if (!enabled[kind]) {
            log.print("[SNMAS_Native] {s} disabled by config", .{hook_name[kind]});
            continue;
        }
        const exec = if (vt != 0) slotAt(vt, SLOT_EXECUTE_TICK) else null;
        const dtor = if (vt != 0) slotAt(vt, 0) else null;
        const other = if (actor_vt != null and comp_vt != null) blk: {
            const a = slotAt(actor_vt.?, SLOT_EXECUTE_TICK);
            const c = slotAt(comp_vt.?, SLOT_EXECUTE_TICK);
            break :blk a != null and c != null and a.? == c.?;
        } else false;
        if (exec == null or dtor == null or !mem.readable(vt, 4 * 8) or !g_img.inText(exec.?) or exec.? == dtor.? or other) {
            log.print("[SNMAS_Native] {s} off: tick function vtable not recognised", .{hook_name[kind]});
            continue;
        }
        var orig: usize = 0;
        const hook: usize = if (pass == 1) @intFromPtr(&hookCompTick) else @intFromPtr(&hookActorTick);
        if (patchSlot(vt, SLOT_EXECUTE_TICK, hook, &orig)) {
            if (pass == 1) g_orig_comp_tick = @ptrFromInt(orig) else g_orig_actor_tick = @ptrFromInt(orig);
            g_on[kind].store(1, .release);
            log.print("[SNMAS_Native] {s} on, ExecuteTick 0x{x}", .{ kind_name[kind], orig });
        } else {
            log.print("[SNMAS_Native] {s} off: could not patch the vtable", .{hook_name[kind]});
        }
    }

    installProcessEvent(ue4ss, enabled[K_PROCESS_EVENT], actor_cdo);

    // The Blueprint setup walks every object, so it runs later on the game thread, where objects are not being
    // created or destroyed under it.
    if (!enabled[K_BP_FUNCTION]) log.print("[SNMAS_Native] {s} disabled by config", .{hook_name[K_BP_FUNCTION]}) else g_bp_pending.store(1, .release);

    if (g_overlay) setupOverlay(self_mod);
    const t = now();
    g_win_start = t;
    g_next_second = t;
    g_window_start = t;
    g_next_report = t +% g_freq *% g_report_seconds;
    g_next_sweep = t +% g_freq *% 3;
    g_bp_ready_at = t +% g_freq *% g_bp_delay_seconds;
    return true;
}

// ProcessEvent is virtual on UObject, but every class has its own vtable copy. The slot index comes from
// Default__Object's vtable, then each vtable in the exe that holds the same address at that slot is patched.
fn installProcessEvent(ue4ss: win.Module, enabled: bool, actor_cdo: usize) void {
    const pe_sym = "?ProcessEventInternal@UObject@Unreal@RC@@2V?$Function@$$A6AXPEAVUObject@Unreal@RC@@PEAVUFunction@23@PEAX@Z@3@A";
    const pe_addr = @intFromPtr(win.GetProcAddress(ue4ss, pe_sym));
    var pe_info: [3]u64 = undefined;
    const have_info = pe_addr != 0 and mem.readSlice(u64, pe_addr, &pe_info);
    const obj_cdo = find("/Script/CoreUObject.Default__Object");
    var obj_vt: [VTABLE_SCAN]usize = undefined;
    const have_vt = obj_cdo != 0 and blk: {
        const vt = mem.read(usize, obj_cdo) orelse break :blk false;
        break :blk mem.readSlice(usize, vt, &obj_vt);
    };
    if (!enabled) {
        log.print("[SNMAS_Native] {s} disabled by config", .{hook_name[K_PROCESS_EVENT]});
        return;
    }
    if (!have_info or !have_vt) {
        log.print("[SNMAS_Native] hook_process_event off: no ProcessEvent address or Default__Object vtable", .{});
        return;
    }
    var slot_found: ?usize = null;
    for (obj_vt, 0..) |entry, i| {
        for (pe_info) |p| {
            if (p != 0 and entry == p) slot_found = i;
        }
        if (slot_found != null) break;
    }
    if (slot_found == null or !g_img.inText(obj_vt[slot_found.?])) {
        log.print("[SNMAS_Native] hook_process_event off: ProcessEvent 0x{x} is not among the first {d} slots of Default__Object", .{ pe_info[2], VTABLE_SCAN });
        return;
    }
    const slot = slot_found.?;
    const pe_obj = obj_vt[slot];
    var pe_actor: usize = 0;
    if (actor_cdo != 0) {
        var act_vt: [VTABLE_SCAN]usize = undefined;
        if (mem.read(usize, actor_cdo)) |vt| {
            if (mem.readSlice(usize, vt, &act_vt)) pe_actor = act_vt[slot];
        }
    }
    g_orig_pe = @ptrFromInt(pe_obj);
    g_pe_patched = patchVtables(pe_obj, slot, @intFromPtr(&hookProcessEvent));
    if (pe_actor != 0 and pe_actor != pe_obj and g_img.inText(pe_actor)) {
        g_orig_pe_actor = @ptrFromInt(pe_actor);
        g_pe_patched_actor = patchVtables(pe_actor, slot, @intFromPtr(&hookProcessEventActor));
    }
    if (g_pe_patched + g_pe_patched_actor > 0) {
        g_on[K_PROCESS_EVENT].store(1, .release);
        log.print("[SNMAS_Native] ProcessEvent on, slot {d}, UObject 0x{x} in {d} vtables, AActor 0x{x} in {d} vtables", .{ slot, pe_obj, g_pe_patched, pe_actor, g_pe_patched_actor });
    } else {
        log.print("[SNMAS_Native] hook_process_event off: no vtable held ProcessEvent at slot {d}", .{slot});
    }
}

pub fn shutdown() void {
    // The DLL is pinned, so the wrappers stay valid. They forward to the originals once switched off.
    for (&g_on) |*o| o.store(0, .release);
}
