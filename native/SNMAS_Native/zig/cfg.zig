// native.cfg parsing, shared by the profiler and the update check. A line is "key = value". The key is a run of
// lowercase letters and underscores at the start of the line, so comments and indented lines are ignored.
const std = @import("std");
const win = @import("win.zig");

pub const Pair = struct { key: []const u8, val: []const u8 };

pub const Lines = struct {
    it: std.mem.SplitIterator(u8, .scalar),

    pub fn init(text: []const u8) Lines {
        return .{ .it = std.mem.splitScalar(u8, text, '\n') };
    }

    pub fn next(self: *Lines) ?Pair {
        while (self.it.next()) |raw| {
            const line = std.mem.trimEnd(u8, raw, "\r");
            var k: usize = 0;
            while (k < line.len and (std.ascii.isLower(line[k]) or line[k] == '_')) k += 1;
            if (k == 0) continue;
            const rest = std.mem.trimStart(u8, line[k..], " \t");
            if (rest.len == 0 or rest[0] != '=') continue;
            return .{ .key = line[0..k], .val = std.mem.trimStart(u8, rest[1..], " \t") };
        }
        return null;
    }
};

/// The leading integer of a value, like sscanf "%d". Null when there is none.
pub fn int(val: []const u8) ?i64 {
    var i: usize = 0;
    if (i < val.len and (val[i] == '-' or val[i] == '+')) i += 1;
    const start = i;
    while (i < val.len and std.ascii.isDigit(val[i])) i += 1;
    if (i == start) return null;
    return std.fmt.parseInt(i64, val[0..i], 10) catch null;
}

/// The first whitespace separated word of a value.
pub fn word(val: []const u8) []const u8 {
    const end = std.mem.indexOfAny(u8, val, " \t\r\n") orelse val.len;
    return val[0..end];
}

/// The path of a file next to the module's folder: <dir of the dll>\..\<name>. Returns a slice of buf.
pub fn pathNextToDll(self: win.Module, name: []const u8, buf: *[win.MAX_PATH + 64:0]u8) ?[:0]const u8 {
    var dll: [win.MAX_PATH]u8 = undefined;
    const n = win.GetModuleFileNameA(self, &dll, win.MAX_PATH);
    if (n == 0 or n >= win.MAX_PATH) return null;
    const slash = std.mem.lastIndexOfScalar(u8, dll[0..n], '\\') orelse return null;
    return std.fmt.bufPrintSentinel(buf, "{s}\\..\\{s}", .{ dll[0..slash], name }, 0) catch null;
}

var text_buf: [8192]u8 = undefined;

/// Reads native.cfg into a static buffer. Null when it is missing. Not thread safe: callers read it once at start.
pub fn load(self: win.Module) ?[]const u8 {
    var pb: [win.MAX_PATH + 64:0]u8 = undefined;
    const path = pathNextToDll(self, "native.cfg", &pb) orelse return null;
    const h = win.CreateFileA(path, win.GENERIC_READ, win.FILE_SHARE_READ, null, win.OPEN_EXISTING, win.FILE_ATTRIBUTE_NORMAL, null);
    if (@intFromPtr(h) == win.INVALID_HANDLE or h == null) return null;
    defer _ = win.CloseHandle(h);
    var got: u32 = 0;
    if (win.ReadFile(h, &text_buf, text_buf.len, &got, null) == 0) return null;
    return text_buf[0..got];
}

test "lines follow the sscanf rules of the C parser" {
    var it = Lines.init("# comment\nreport_seconds = 10\r\n top = 5\nhook_actor_tick=1\nupdate_url = https://x/y?a=b  \nnoequals\nbad key = 1\n");
    var p = it.next().?;
    try std.testing.expectEqualStrings("report_seconds", p.key);
    try std.testing.expectEqual(@as(?i64, 10), int(p.val));
    p = it.next().?;
    try std.testing.expectEqualStrings("hook_actor_tick", p.key);
    try std.testing.expectEqual(@as(?i64, 1), int(p.val));
    p = it.next().?;
    try std.testing.expectEqualStrings("update_url", p.key);
    try std.testing.expectEqualStrings("https://x/y?a=b", word(p.val));
    try std.testing.expect(it.next() == null);
}

test "int takes a leading number only" {
    try std.testing.expectEqual(@as(?i64, 12), int("12 # note"));
    try std.testing.expectEqual(@as(?i64, -3), int("-3"));
    try std.testing.expectEqual(@as(?i64, null), int("https"));
    try std.testing.expectEqual(@as(?i64, null), int(""));
}
