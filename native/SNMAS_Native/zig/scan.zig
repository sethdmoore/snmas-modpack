// Finds the engine's per-frame time globals in the exe's machine code. It works on a byte slice and an assumed
// load address, with no Windows types, so `zig test` runs it against the exe file on Linux.
//
// UE 4.26 keeps four uint32 globals in cycles: GGameThreadTime (written once per frame in FViewport::Draw),
// GRenderThreadTime and GRHIThreadTime (written by the render and RHI threads), and GGPUFrameTime (written from
// the GPU timestamp queries). The Shipping exe has no symbols, so each one is found from a code shape that the
// UE 4.26 source fixes. Source: Engine/Private/UnrealClient.cpp (FViewport::Draw, FStatUnitData::DrawStat) and
// Engine/Private/ChartCreation.cpp (the Max over the four times). Layout checked on the 2025-11-29 build.
const std = @import("std");

/// The bytes of a code section and the address they are loaded at.
pub const Text = struct {
    bytes: []const u8,
    base: usize,

    pub fn contains(self: Text, addr: usize) bool {
        return addr >= self.base and addr - self.base < self.bytes.len;
    }
};

pub const ThreadTimeAddrs = struct { game: usize = 0, render: usize = 0, rhi: usize = 0, gpu: usize = 0 };

fn i32At(b: []const u8, i: usize) ?i32 {
    const end = std.math.add(usize, i, 4) catch return null;
    if (end > b.len) return null;
    return std.mem.readInt(i32, b[i..][0..4], .little);
}

/// Target of the RIP relative operand whose 4 byte displacement starts at index p, for an instruction that ends at p + 4 + tail.
fn rip(t: Text, p: usize, tail: usize) ?usize {
    const d = i32At(t.bytes, p) orelse return null;
    const next: i64 = @intCast(t.base + p + 4 + tail);
    return std.math.cast(usize, next + d);
}

/// UKismetSystemLibrary::GetFrameCount returns GFrameCounter, so the exec thunk calls a function that is
/// a "mov rax, [rip+d]" followed by "ret". Returns the address of GFrameCounter, or null.
pub fn frameCounter(t: Text, thunk: usize) ?usize {
    if (!t.contains(thunk)) return null;
    const ti = thunk - t.base;
    var i: usize = 0;
    while (i < 0x40 and ti + i < t.bytes.len) : (i += 1) {
        if (t.bytes[ti + i] != 0xE8) continue;
        const d = i32At(t.bytes, ti + i + 1) orelse continue;
        const callee_i: i64 = @as(i64, @intCast(ti + i + 5)) + d;
        if (callee_i < 0 or callee_i + 8 > t.bytes.len) continue;
        const ci: usize = @intCast(callee_i);
        const c = t.bytes[ci..][0..8];
        if (c[0] == 0x48 and c[1] == 0x8B and c[2] == 0x05 and c[7] == 0xC3) return rip(t, ci + 3, 0);
    }
    return null;
}

const Load = struct { target: usize, len: usize };

/// Operand of "[REX] mov r32, [rip+d]" at index p, or null when p is not that instruction.
fn load32(t: Text, p: usize) ?Load {
    if (p + 7 > t.bytes.len) return null;
    const rex: usize = @intFromBool((t.bytes[p] & 0xF0) == 0x40);
    const q = p + rex;
    if (t.bytes[q] != 0x8B or (t.bytes[q + 1] & 0xC7) != 0x05) return null;
    return .{ .target = rip(t, q + 2, 0) orelse return null, .len = rex + 6 };
}

/// FViewport::Draw: "cmp [GFrameCounter], rax", then later a "cmovbe r32, r32" followed by "mov [rip+d], r32" that stores
/// GGameThreadTime. Succeeds when exactly one store matches. Then GRenderThreadTime and GRHIThreadTime are the
/// uint32 slots just before it, and GGPUFrameTime is the third load after them in the function that takes the Max
/// of the four (render, RHI, then GPU, in that order). gpu is 0 when that load is not found.
pub fn threadTimes(t: Text, gfc: usize) ?ThreadTimeAddrs {
    const b = t.bytes;
    if (b.len < 0x91) return null;
    const last = b.len - 0x90;
    var out = ThreadTimeAddrs{};
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, b[0..last], p, &.{ 0x48, 0x39, 0x05 })) |at| : (p = at + 1) {
        if ((rip(t, at + 3, 0) orelse continue) != gfc) continue;
        var q = at + 7;
        while (q < at + 0x80) : (q += 1) {
            if (b[q] != 0x0F or (b[q + 1] != 0x46 and b[q + 1] != 0x47)) continue;
            const s = q + 3 + @intFromBool((b[q + 3] & 0xF0) == 0x40);
            if (b[s] != 0x89 or (b[s + 1] & 0xC7) != 0x05) continue;
            const target = rip(t, s + 2, 0) orelse continue;
            if (out.game == 0) out.game = target else if (out.game != target) return null;
            break;
        }
    }
    if (out.game == 0 or out.game < 8) return null;
    out.render = out.game - 8;
    out.rhi = out.game - 4;
    const last2 = b.len - 0x40;
    var gpu: usize = 0;
    p = 0;
    while (p < last2) : (p += 1) {
        const l1 = load32(t, p) orelse continue;
        if (l1.target != out.render) continue;
        const l2 = load32(t, p + l1.len) orelse continue;
        if (l2.target != out.rhi) continue;
        var t3: usize = 0;
        var skip: usize = 0;
        while (skip < 0x10 and t3 == 0) : (skip += 1) {
            const l = load32(t, p + l1.len + l2.len + skip) orelse continue;
            if (l.target != out.render and l.target != out.rhi and l.target != out.game) t3 = l.target;
        }
        if (t3 == 0) continue;
        if (gpu != 0 and gpu != t3) return null;
        gpu = t3;
    }
    out.gpu = gpu;
    return out;
}

// Synthetic code with the shapes above, at base 0x140000000.
const test_base: usize = 0x1_4000_0000;

fn put32(b: []u8, at: usize, target: usize, end: usize) void {
    const d: i64 = @as(i64, @intCast(target)) - @as(i64, @intCast(test_base + end));
    std.mem.writeInt(i32, b[at..][0..4], @intCast(d), .little);
}

fn buildImage(b: []u8, game_store_twice: ?usize) void {
    @memset(b, 0xCC);
    const gfc = test_base + 0x800;
    const game = test_base + 0x900;
    // The callee behind the thunk: mov rax, [rip+d], then ret.
    @memcpy(b[0x100..][0..3], &[_]u8{ 0x48, 0x8B, 0x05 });
    put32(b, 0x103, gfc, 0x107);
    b[0x107] = 0xC3;
    // The exec thunk: some bytes, then call 0x100.
    @memcpy(b[0x200..][0..4], &[_]u8{ 0x48, 0x83, 0xEC, 0x28 });
    b[0x204] = 0xE8;
    put32(b, 0x205, test_base + 0x100, 0x209);
    // FViewport::Draw: cmp [gfc], rax ... cmova edx, r9d ... mov [game], edx.
    @memcpy(b[0x300..][0..3], &[_]u8{ 0x48, 0x39, 0x05 });
    put32(b, 0x303, gfc, 0x307);
    @memcpy(b[0x324..][0..2], &[_]u8{ 0x0F, 0x47 });
    b[0x326] = 0xD1;
    b[0x327] = 0x89;
    b[0x328] = 0x15;
    put32(b, 0x329, game, 0x32D);
    if (game_store_twice) |other| {
        @memcpy(b[0x400..][0..3], &[_]u8{ 0x48, 0x39, 0x05 });
        put32(b, 0x403, gfc, 0x407);
        @memcpy(b[0x420..][0..3], &[_]u8{ 0x0F, 0x46, 0xD1 });
        b[0x423] = 0x89;
        b[0x424] = 0x15;
        put32(b, 0x425, other, 0x429);
    }
    // The Max function: load render, load rhi, a few bytes, then a REX load of gpu.
    @memcpy(b[0x600..][0..2], &[_]u8{ 0x8B, 0x05 });
    put32(b, 0x602, game - 8, 0x606);
    @memcpy(b[0x606..][0..2], &[_]u8{ 0x8B, 0x0D });
    put32(b, 0x608, game - 4, 0x60C);
    @memcpy(b[0x60C..][0..3], &[_]u8{ 0x90, 0x90, 0x90 });
    @memcpy(b[0x60F..][0..3], &[_]u8{ 0x44, 0x8B, 0x05 });
    put32(b, 0x612, test_base + 0xA00, 0x616);
}

test "frame counter is decoded from the exec thunk" {
    var b: [0x1000]u8 = undefined;
    buildImage(&b, null);
    const t = Text{ .bytes = &b, .base = test_base };
    try std.testing.expectEqual(@as(?usize, test_base + 0x800), frameCounter(t, test_base + 0x200));
    try std.testing.expectEqual(@as(?usize, null), frameCounter(t, test_base + 0x500));
    try std.testing.expectEqual(@as(?usize, null), frameCounter(t, test_base + 0x2000));
    try std.testing.expectEqual(@as(?usize, null), frameCounter(t, 0));
}

test "thread time globals are found from the draw and max shapes" {
    var b: [0x1000]u8 = undefined;
    buildImage(&b, null);
    const t = Text{ .bytes = &b, .base = test_base };
    const a = threadTimes(t, test_base + 0x800).?;
    try std.testing.expectEqual(test_base + 0x900, a.game);
    try std.testing.expectEqual(test_base + 0x8F8, a.render);
    try std.testing.expectEqual(test_base + 0x8FC, a.rhi);
    try std.testing.expectEqual(test_base + 0xA00, a.gpu);
}

test "a second store to a different address refuses, the same address is fine" {
    var b: [0x1000]u8 = undefined;
    buildImage(&b, test_base + 0x980);
    try std.testing.expectEqual(@as(?ThreadTimeAddrs, null), threadTimes(.{ .bytes = &b, .base = test_base }, test_base + 0x800));
    buildImage(&b, test_base + 0x900);
    try std.testing.expect(threadTimes(.{ .bytes = &b, .base = test_base }, test_base + 0x800) != null);
}

test "missing shapes give null or no gpu" {
    var b: [0x1000]u8 = undefined;
    buildImage(&b, null);
    const t = Text{ .bytes = &b, .base = test_base };
    try std.testing.expectEqual(@as(?ThreadTimeAddrs, null), threadTimes(t, test_base + 0x804));
    @memset(b[0x600..0x620], 0xCC);
    const a = threadTimes(t, test_base + 0x800).?;
    try std.testing.expectEqual(@as(usize, 0), a.gpu);
}

test "short and hostile buffers do not read out of range" {
    var b: [0x100]u8 = @splat(0x48);
    try std.testing.expectEqual(@as(?ThreadTimeAddrs, null), threadTimes(.{ .bytes = b[0..0x80], .base = test_base }, 1));
    try std.testing.expectEqual(@as(?ThreadTimeAddrs, null), threadTimes(.{ .bytes = &b, .base = test_base }, 1));
    @memset(&b, 0xE8);
    try std.testing.expectEqual(@as(?usize, null), frameCounter(.{ .bytes = &b, .base = test_base }, test_base + 0xF0));
    try std.testing.expectEqual(@as(?ThreadTimeAddrs, null), threadTimes(.{ .bytes = b[0..0], .base = test_base }, 1));
}

// Optional test against the game exe. SNMAS_EXE is the path and SNMAS_THUNK_RVA the RVA of the GetFrameCount exec
// thunk, in hex. On the 2025-11-29 build the thunk is 0x31bdd60. Skipped when SNMAS_EXE is not set.
test "game exe" {
    const io = std.testing.io;
    const path = std.testing.environ.getPosix("SNMAS_EXE") orelse return error.SkipZigTest;
    const rva_text = std.testing.environ.getPosix("SNMAS_THUNK_RVA") orelse return error.SkipZigTest;
    const thunk_rva = try std.fmt.parseInt(usize, rva_text, 16);
    const gpa = std.testing.allocator;
    const file = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 30));
    defer gpa.free(file);
    const pe = std.mem.readInt(u32, file[0x3C..][0..4], .little);
    const nsec = std.mem.readInt(u16, file[pe + 6 ..][0..2], .little);
    const optsz = std.mem.readInt(u16, file[pe + 20 ..][0..2], .little);
    const image = std.mem.readInt(u32, file[pe + 24 + 56 ..][0..4], .little);
    const img = try gpa.alloc(u8, image);
    defer gpa.free(img);
    @memset(img, 0);
    var text: ?Text = null;
    var i: usize = 0;
    while (i < nsec) : (i += 1) {
        const sec = file[pe + 24 + optsz + i * 40 ..][0..40];
        const vsize = std.mem.readInt(u32, sec[8..12], .little);
        const rva = std.mem.readInt(u32, sec[12..16], .little);
        const rsize = std.mem.readInt(u32, sec[16..20], .little);
        const raw = std.mem.readInt(u32, sec[20..24], .little);
        const n = @min(rsize, vsize);
        @memcpy(img[rva..][0..n], file[raw..][0..n]);
        if (std.mem.eql(u8, sec[0..5], ".text")) text = .{ .bytes = img[rva..][0..vsize], .base = test_base + rva };
    }
    const t = text.?;
    const gfc = frameCounter(t, test_base + thunk_rva).?;
    const a = threadTimes(t, gfc).?;
    std.debug.print("GFrameCounter rva 0x{x}\nGGameThreadTime rva 0x{x}\nGRenderThreadTime rva 0x{x}\nGRHIThreadTime rva 0x{x}\nGGPUFrameTime rva 0x{x}\n", .{ gfc - test_base, a.game - test_base, a.render - test_base, a.rhi - test_base, a.gpu - test_base });
    try std.testing.expect(a.gpu != 0);
    if (thunk_rva == 0x31bdd60) {
        try std.testing.expectEqual(@as(usize, 0x4e9fa48), gfc - test_base);
        try std.testing.expectEqual(@as(usize, 0x4fc3afc), a.game - test_base);
        try std.testing.expectEqual(@as(usize, 0x500d4d4), a.gpu - test_base);
    }
}
