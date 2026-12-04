// Log lines go to UE4SS through its exported Output::send, or to the debugger before it is known.
const std = @import("std");
const win = @import("win.zig");

pub const WStringView = extern struct { data: [*]const u16, size: usize };
pub const SendFn = *const fn (*const WStringView) callconv(.c) void;

pub var send: ?SendFn = null;
/// Set by the panic handler. The hooks then pass every call straight through.
pub var disabled = std.atomic.Value(bool).init(false);

const max_chars = 760;

/// Formats into utf8, then widens to utf16 and ends the line. Output over 760 characters is cut.
pub fn print(comptime fmt: []const u8, args: anytype) void {
    var text: [max_chars * 3]u8 = undefined;
    var w = std.Io.Writer.fixed(&text);
    w.print(fmt, args) catch {};
    emit(w.buffered());
}

/// Used by the panic handler, which cannot format with a second writer.
pub fn emit(utf8: []const u8) void {
    var wide: [max_chars + 2:0]u16 = undefined;
    var n = std.unicode.utf8ToUtf16Le(wide[0..max_chars], utf8) catch lossy(&wide, utf8);
    if (n > max_chars) n = max_chars;
    wide[n] = '\n';
    wide[n + 1] = 0;
    if (send) |s| {
        const v = WStringView{ .data = &wide, .size = n + 1 };
        s(&v);
    } else {
        win.OutputDebugStringW(&wide);
    }
}

// A cut can split a multi byte sequence, so anything that does not convert is widened byte by byte.
fn lossy(wide: *[max_chars + 2:0]u16, utf8: []const u8) usize {
    const n = @min(utf8.len, max_chars);
    for (utf8[0..n], 0..) |c, i| wide[i] = if (c < 0x80) c else '?';
    return n;
}

/// A fixed point number, because std's float printer adds a large table to the DLL.
pub const Fx = struct {
    v: f64,
    prec: u8,
    width: u8 = 0,

    pub fn format(self: Fx, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var buf: [40]u8 = undefined;
        const s = self.render(&buf);
        var pad: usize = if (s.len < self.width) self.width - s.len else 0;
        while (pad > 0) : (pad -= 1) try w.writeByte(' ');
        try w.writeAll(s);
    }

    fn render(self: Fx, buf: *[40]u8) []const u8 {
        if (std.math.isNan(self.v)) return "nan";
        if (std.math.isInf(self.v)) return if (self.v < 0) "-inf" else "inf";
        const neg = self.v < 0;
        var scale: f64 = 1;
        var scale_int: u64 = 1;
        var k: u8 = 0;
        while (k < self.prec and k < 6) : (k += 1) {
            scale *= 10;
            scale_int *= 10;
        }
        const scaled = @abs(self.v) * scale + 0.5;
        if (scaled >= 1e18) return if (neg) "-huge" else "huge";
        const u: u64 = @intFromFloat(scaled);
        var i: usize = buf.len;
        var frac = u % scale_int;
        var whole = u / scale_int;
        var d: u8 = 0;
        while (d < k) : (d += 1) {
            i -= 1;
            buf[i] = '0' + @as(u8, @intCast(frac % 10));
            frac /= 10;
        }
        if (k > 0) {
            i -= 1;
            buf[i] = '.';
        }
        while (true) {
            i -= 1;
            buf[i] = '0' + @as(u8, @intCast(whole % 10));
            whole /= 10;
            if (whole == 0) break;
        }
        if (neg and u != 0) {
            i -= 1;
            buf[i] = '-';
        }
        return buf[i..];
    }
};

pub fn fx(v: f64, prec: u8) Fx {
    return .{ .v = v, .prec = prec };
}

pub fn fxw(v: f64, prec: u8, width: u8) Fx {
    return .{ .v = v, .prec = prec, .width = width };
}

test "fixed point formats like printf" {
    const t = std.testing;
    try t.expectFmt("0.00", "{f}", .{fx(0, 2)});
    try t.expectFmt("1.50", "{f}", .{fx(1.5, 2)});
    try t.expectFmt("-2.3", "{f}", .{fx(-2.25, 1)});
    try t.expectFmt("   12.3", "{f}", .{fxw(12.34, 1, 7)});
    try t.expectFmt("10", "{f}", .{fx(9.6, 0)});
    try t.expectFmt("0.000", "{f}", .{fx(-0.0001, 3)});
    try t.expectFmt("1234567.891", "{f}", .{fx(1234567.8912, 3)});
    try t.expectFmt("nan", "{f}", .{fx(std.math.nan(f64), 2)});
    try t.expectFmt("huge", "{f}", .{fx(1e30, 2)});
}
