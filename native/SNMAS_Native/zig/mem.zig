// The one reader for game memory. Every read of an address that the game or UE4SS supplied goes through here.
// A range is accepted only when VirtualQuery says every page in it is committed and readable, with no guard page.
//
// Remaining risks, by design:
// - Time of check to time of use. A page can be freed between the query and the copy. There is no SEH in Zig.
// - Known good ranges are cached and the cache is dropped once a second (invalidate), so a range freed inside
//   that window is still trusted. The cache is not locked, only the game thread may call in.
// The unchecked pointer arithmetic is the @ptrFromInt in copyOut, view and store, each behind a check.
const std = @import("std");
const builtin = @import("builtin");
const win = @import("win.zig");

const is_windows = builtin.os.tag == .windows;
// Off Windows (zig test on Linux) the region table below stands in for VirtualQuery.
var fake_regions: []const win.MemoryBasicInformation = &.{};

fn query(addr: usize, mbi: *win.MemoryBasicInformation) usize {
    if (is_windows) return win.VirtualQuery(addr, mbi, @sizeOf(win.MemoryBasicInformation));
    for (fake_regions) |r| {
        if (addr >= r.BaseAddress and addr - r.BaseAddress < r.RegionSize) {
            mbi.* = r;
            return @sizeOf(win.MemoryBasicInformation);
        }
    }
    return 0;
}

fn protectPage(addr: usize, new: u32, old: *u32) bool {
    if (!is_windows) return true;
    return win.VirtualProtect(addr, 8, new, old) != 0;
}

const user_limit: usize = 0x7FFF_FFFF_0000;
const min_addr: usize = 0x10000;
const read_mask = win.PAGE_READONLY | win.PAGE_READWRITE | win.PAGE_WRITECOPY | win.PAGE_EXECUTE_READ | win.PAGE_EXECUTE_READWRITE | win.PAGE_EXECUTE_WRITECOPY;
const write_mask = win.PAGE_READWRITE | win.PAGE_WRITECOPY | win.PAGE_EXECUTE_READWRITE | win.PAGE_EXECUTE_WRITECOPY;

const Range = struct { lo: usize = 0, hi: usize = 0 };
var cache: [8]Range = @splat(.{});
var cache_next: usize = 0;
var queries: u64 = 0;

pub fn invalidate() void {
    cache = @splat(.{});
}

pub fn queryCount() u64 {
    return queries;
}

const Region = struct { lo: usize, hi: usize, protect: u32 };

fn regionOf(addr: usize) ?Region {
    var mbi: win.MemoryBasicInformation = undefined;
    queries +%= 1;
    if (query(addr, &mbi) == 0) return null;
    if (mbi.State != win.MEM_COMMIT) return null;
    if (mbi.Protect & (win.PAGE_NOACCESS | win.PAGE_GUARD) != 0) return null;
    if (mbi.Protect & read_mask == 0) return null;
    const hi = std.math.add(usize, mbi.BaseAddress, mbi.RegionSize) catch return null;
    if (hi <= addr) return null;
    return .{ .lo = mbi.BaseAddress, .hi = hi, .protect = mbi.Protect };
}

fn cachedEnd(addr: usize) ?usize {
    for (cache) |r| {
        if (addr >= r.lo and addr < r.hi) return r.hi;
    }
    return null;
}

/// True when [addr, addr + len) is committed, readable memory.
pub fn readable(addr: usize, len: usize) bool {
    if (addr < min_addr) return false;
    const end = std.math.add(usize, addr, len) catch return false;
    if (end > user_limit) return false;
    var a = addr;
    while (a < end) {
        if (cachedEnd(a)) |hi| {
            a = hi;
            continue;
        }
        const r = regionOf(a) orelse return false;
        cache[cache_next] = .{ .lo = r.lo, .hi = r.hi };
        cache_next = (cache_next + 1) % cache.len;
        a = r.hi;
    }
    return true;
}

fn copyOut(addr: usize, dst: []u8) void {
    const src: [*]const u8 = @ptrFromInt(addr);
    @memcpy(dst, src[0..dst.len]);
}

/// Copies dst.len bytes from addr. Returns false and leaves dst alone when the range is not readable.
pub fn readInto(addr: usize, dst: []u8) bool {
    if (!readable(addr, dst.len)) return false;
    copyOut(addr, dst);
    return true;
}

pub fn read(comptime T: type, addr: usize) ?T {
    var v: T = undefined;
    if (!readInto(addr, std.mem.asBytes(&v))) return null;
    return v;
}

/// Copies dst.len elements of T from addr.
pub fn readSlice(comptime T: type, addr: usize, dst: []T) bool {
    return readInto(addr, std.mem.sliceAsBytes(dst));
}

/// A borrowed view of memory that stays mapped and unchanged, such as the exe's own sections. The caller must not
/// use it for heap memory. Alignment of addr must suit T.
pub fn view(comptime T: type, addr: usize, count: usize) ?[]const T {
    const bytes = std.math.mul(usize, count, @sizeOf(T)) catch return null;
    if (addr % @alignOf(T) != 0 or !readable(addr, bytes)) return null;
    const p: [*]const T = @ptrFromInt(addr);
    return p[0..count];
}

/// Stores one pointer sized value at an 8 aligned address in readable memory. A read only page, such as a vtable
/// in .rdata, is switched to read and write for the store and restored. Atomic, since other threads call through vtables.
pub fn writeU64(addr: usize, value: u64) bool {
    if (addr % 8 != 0) return false;
    const r = regionOf(addr) orelse return false;
    if (addr + 8 > r.hi) return false;
    var old: u32 = 0;
    const need = r.protect & write_mask == 0;
    if (need and !protectPage(addr, win.PAGE_READWRITE, &old)) return false;
    const p: *u64 = @ptrFromInt(addr);
    @atomicStore(u64, p, value, .release);
    if (need) _ = protectPage(addr, old, &old);
    return true;
}

pub const Section = struct { base: usize = 0, len: usize = 0 };

pub const Image = struct {
    base: usize,
    size: usize,
    text: Section = .{},
    rdata: Section = .{},

    pub fn contains(self: Image, addr: usize) bool {
        return addr >= self.base and addr - self.base < self.size;
    }
    pub fn inText(self: Image, addr: usize) bool {
        return self.text.len != 0 and addr >= self.text.base and addr - self.text.base < self.text.len;
    }
};

/// Parses the PE headers of the module at base through the checked reader.
pub fn imageAt(base: usize) ?Image {
    const lfanew = read(u32, base + 0x3C) orelse return null;
    const pe = base + lfanew;
    const sig = read(u32, pe) orelse return null;
    if (sig != 0x0000_4550) return null;
    const nsec = read(u16, pe + 6) orelse return null;
    const optsz = read(u16, pe + 20) orelse return null;
    const size = read(u32, pe + 24 + 56) orelse return null;
    var img = Image{ .base = base, .size = size };
    var i: usize = 0;
    while (i < nsec) : (i += 1) {
        const sec = pe + 24 + optsz + i * 40;
        var name: [8]u8 = undefined;
        if (!readInto(sec, &name)) return null;
        const vsize = read(u32, sec + 8) orelse return null;
        const va = read(u32, sec + 12) orelse return null;
        if (std.mem.eql(u8, name[0..5], ".text")) img.text = .{ .base = base + va, .len = vsize };
        if (std.mem.eql(u8, name[0..6], ".rdata")) img.rdata = .{ .base = base + va, .len = vsize };
    }
    return img;
}

fn fakeRegion(buf: []const u8, state: u32, protect: u32) win.MemoryBasicInformation {
    return .{ .BaseAddress = @intFromPtr(buf.ptr), .AllocationBase = @intFromPtr(buf.ptr), .AllocationProtect = protect, .PartitionId = 0, .RegionSize = buf.len, .State = state, .Protect = protect, .Type = 0 };
}

test "reads of low and wrapped addresses are refused" {
    try std.testing.expect(!readable(0, 1));
    try std.testing.expect(!readable(0xFFFF, 8));
    try std.testing.expect(!readable(std.math.maxInt(usize) - 3, 8));
    try std.testing.expect(read(u32, 0) == null);
}

test "a range must be committed, readable, unguarded and contiguous" {
    const A = struct {
        var good: [64]u8 align(16) = @as([64]u8, @splat(7));
        var next: [64]u8 align(16) = @as([64]u8, @splat(9));
        var guard: [64]u8 align(16) = undefined;
        var free: [64]u8 align(16) = undefined;
        var noaccess: [64]u8 align(16) = undefined;
    };
    const regs = [_]win.MemoryBasicInformation{
        fakeRegion(&A.good, win.MEM_COMMIT, win.PAGE_READWRITE),
        fakeRegion(&A.next, win.MEM_COMMIT, win.PAGE_READONLY),
        fakeRegion(&A.guard, win.MEM_COMMIT, win.PAGE_READWRITE | win.PAGE_GUARD),
        fakeRegion(&A.free, 0x2000, win.PAGE_READWRITE),
        fakeRegion(&A.noaccess, win.MEM_COMMIT, win.PAGE_NOACCESS),
    };
    fake_regions = &regs;
    defer fake_regions = &.{};
    invalidate();
    const g = @intFromPtr(&A.good);
    try std.testing.expectEqual(@as(?u8, 7), read(u8, g));
    try std.testing.expectEqual(@as(?u64, 0x0707070707070707), read(u64, g + 56));
    try std.testing.expect(read(u8, @intFromPtr(&A.guard)) == null);
    try std.testing.expect(read(u8, @intFromPtr(&A.free)) == null);
    try std.testing.expect(read(u8, @intFromPtr(&A.noaccess)) == null);
    var dst: [4]u8 = @as([4]u8, @splat(0));
    try std.testing.expect(!readInto(@intFromPtr(&A.guard), &dst));
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0, 0, 0, 0 }, &dst);
    try std.testing.expect(readInto(g, &dst));
    try std.testing.expectEqualSlices(u8, &[_]u8{ 7, 7, 7, 7 }, &dst);
    try std.testing.expect(!readable(g, 65 + 4096));
}

test "the cache answers a repeat without a second query" {
    const A = struct {
        var buf: [128]u8 align(16) = @as([128]u8, @splat(1));
    };
    const regs = [_]win.MemoryBasicInformation{fakeRegion(&A.buf, win.MEM_COMMIT, win.PAGE_READWRITE)};
    fake_regions = &regs;
    defer fake_regions = &.{};
    invalidate();
    const before = queryCount();
    _ = read(u32, @intFromPtr(&A.buf));
    _ = read(u32, @intFromPtr(&A.buf) + 64);
    try std.testing.expectEqual(before + 1, queryCount());
    invalidate();
    _ = read(u32, @intFromPtr(&A.buf));
    try std.testing.expectEqual(before + 2, queryCount());
}

test "writeU64 needs a writable aligned slot" {
    const A = struct {
        var slots: [4]u64 align(16) = @as([4]u64, @splat(0));
        var ro: [4]u64 align(16) = @as([4]u64, @splat(0));
    };
    const regs = [_]win.MemoryBasicInformation{
        fakeRegion(std.mem.asBytes(&A.slots), win.MEM_COMMIT, win.PAGE_READWRITE),
        fakeRegion(std.mem.asBytes(&A.ro), win.MEM_COMMIT, win.PAGE_READONLY),
    };
    fake_regions = &regs;
    defer fake_regions = &.{};
    const s = @intFromPtr(&A.slots);
    try std.testing.expect(writeU64(s + 8, 0xABCD));
    try std.testing.expectEqual(@as(u64, 0xABCD), A.slots[1]);
    try std.testing.expect(!writeU64(s + 4, 1));
    try std.testing.expect(!writeU64(s + 32, 1));
}
