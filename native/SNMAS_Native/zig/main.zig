// SNMAS_Native: a DLL that UE4SS loads as a C++ mod. It needs no MSVC headers and no Unreal headers.
// The base class is built by calling UE4SS's own exported constructor, and the virtual slots we override are
// checked against the exports. If anything is missing the mod declines to load and the Lua mods carry on.
//
// Build: ReleaseSafe, so slices, integer overflow and optionals are checked. See CONTRIBUTING.md for what a panic does.
const std = @import("std");
const win = @import("win.zig");
const mem = @import("mem.zig");
const log = @import("log.zig");
const prof = @import("profiler.zig");
const update = @import("update.zig");

const MemberFn = *const fn (obj: usize) callconv(.c) void;

const SYM_CTOR = "??0CppUserModBase@RC@@QEAA@XZ";
const SYM_DTOR = "??1CppUserModBase@RC@@UEAA@XZ";
const SYM_ON_UPDATE = "?on_update@CppUserModBase@RC@@UEAAXXZ";
const SYM_SEND = "?send@Output@RC@@YAXV?$basic_string_view@_WU?$char_traits@_W@std@@@std@@@Z";

// A vector and five wstrings after the vptr is 192 bytes.
const MOD_OBJECT_BYTES = 512;
const VTABLE_SLOTS = 32;

var g_ue4ss: win.Module = null;
var g_self: win.Module = null;
var g_vtable_copy: [VTABLE_SLOTS]usize = undefined;
var g_object: [MOD_OBJECT_BYTES]u8 align(16) = undefined;
var g_dtor: ?MemberFn = null;
var g_done = false;
var g_tries: u32 = 0;

// A Zig panic handler must not return, so a panic on the game thread ends the process with a log line and a crash
// report, which tools/game.sh watch reports. A panic on the update check thread ends only that thread.
pub const panic = std.debug.FullPanic(onPanic);

var panicking = std.atomic.Value(bool).init(false);

fn onPanic(msg: []const u8, first_trace_addr: ?usize) noreturn {
    _ = first_trace_addr;
    log.disabled.store(true, .release);
    if (!panicking.swap(true, .acq_rel)) {
        var buf: [600]u8 = undefined;
        const line = std.fmt.bufPrint(&buf, "[SNMAS_Native] PANIC: {s}. The module is disabled.", .{msg}) catch "[SNMAS_Native] PANIC. The module is disabled.";
        log.emit(line);
    }
    if (win.GetCurrentThreadId() == update.thread_id.load(.acquire)) {
        panicking.store(false, .release);
        win.ExitThread(1);
    }
    @trap();
}

// No libc and no thread local storage, so the module needs no startup code. Zig's own entry would add a TLS directory.
pub fn DllMainCRTStartup(_: ?*anyopaque, _: u32, _: ?*anyopaque) callconv(.winapi) i32 {
    return 1;
}

comptime {
    @export(&DllMainCRTStartup, .{ .name = "DllMainCRTStartup", .visibility = .hidden });
}

fn onUpdate(_: usize) callconv(.c) void {
    if (log.disabled.load(.acquire)) return;
    if (g_done) {
        prof.frame();
        return;
    }
    g_tries +|= 1;
    if (g_tries > 600) return;
    g_done = prof.install(g_ue4ss, g_self);
}

fn procOf(comptime T: type, sym: [*:0]const u8) ?T {
    const p = win.GetProcAddress(g_ue4ss, sym) orelse return null;
    return @ptrCast(p);
}

// The linker folds UE4SS's empty virtuals into one address, so a lookup by address finds the first of several
// slots. Slots follow declaration order: destructor, on_update, on_unreal_init. Each is checked against its export.
fn slotOf(sym: [*:0]const u8, expected: usize) ?usize {
    const fn_addr = @intFromPtr(win.GetProcAddress(g_ue4ss, sym));
    return if (fn_addr != 0 and g_vtable_copy[expected] == fn_addr) expected else null;
}

pub export fn start_mod() callconv(.c) ?*anyopaque {
    g_ue4ss = win.GetModuleHandleA("UE4SS.dll");
    if (g_ue4ss == null) return null;
    _ = win.GetModuleHandleExA(win.GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, @intFromPtr(&start_mod), &g_self);
    log.send = procOf(log.SendFn, SYM_SEND);
    const ctor = procOf(MemberFn, SYM_CTOR);
    g_dtor = procOf(MemberFn, SYM_DTOR);
    if (ctor == null or g_dtor == null) {
        log.print("[SNMAS_Native] base class exports missing, not loading", .{});
        return null;
    }

    // The vtable symbol is not exported, but the constructor writes the vptr, so read it from the object.
    @memset(&g_object, 0);
    ctor.?(@intFromPtr(&g_object));
    const base_vt = std.mem.readInt(usize, g_object[0..8], .little);
    if (!mem.readSlice(usize, base_vt, &g_vtable_copy)) {
        log.print("[SNMAS_Native] base class vtable not readable, not loading", .{});
        return null;
    }
    const s_update = slotOf(SYM_ON_UPDATE, 1) orelse {
        g_dtor.?(@intFromPtr(&g_object));
        log.print("[SNMAS_Native] on_update slot not found, not loading", .{});
        return null;
    };
    g_vtable_copy[s_update] = @intFromPtr(&onUpdate);

    std.mem.writeInt(usize, g_object[0..8], @intFromPtr(&g_vtable_copy), .little);
    log.print("[SNMAS_Native] loaded", .{});
    update.start(g_self);
    return &g_object;
}

pub export fn uninstall_mod(mod: ?*anyopaque) callconv(.c) void {
    prof.shutdown();
    if (mod == null) return;
    if (g_dtor) |d| d(@intFromPtr(mod));
    log.print("[SNMAS_Native] unloaded", .{});
}
