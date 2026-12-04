// Update check: one thread fetches the releases list over HTTPS with WinHTTP and writes it to
// SNMAS_ModManager/update-check.json. Lua has no HTTP client, and a child process such as curl.exe flashes a console.
// The file appears only after a complete download, by temp file and rename, so Lua never reads half of it.
const std = @import("std");
const win = @import("win.zig");
const cfg = @import("cfg.zig");
const log = @import("log.zig");

const MAX_BODY = 64 * 1024;
const TOTAL_MS = 15000;
const URL_CHARS = 512;
const PATH_CHARS = win.MAX_PATH + 16;

var g_url: [URL_CHARS]u8 = undefined;
var g_url_len: usize = 0;
var g_out: [PATH_CHARS:0]u16 = std.mem.zeroes([PATH_CHARS:0]u16);
var g_tmp: [PATH_CHARS:0]u16 = std.mem.zeroes([PATH_CHARS:0]u16);
var g_req = std.atomic.Value(usize).init(0);
var g_body: [MAX_BODY]u8 = undefined;
/// The id of the update thread. The panic handler ends only this thread when a panic happens on it.
pub var thread_id = std.atomic.Value(u32).init(0);

fn w16(comptime s: []const u8) [*:0]const u16 {
    return std.unicode.utf8ToUtf16LeStringLiteral(s);
}

fn enabled(self_mod: win.Module) bool {
    const text = cfg.load(self_mod) orelse return false;
    var on = false;
    var lines = cfg.Lines.init(text);
    while (lines.next()) |kv| {
        if (std.mem.eql(u8, kv.key, "update_check")) {
            if (cfg.int(kv.val)) |v| on = v != 0;
        } else if (std.mem.eql(u8, kv.key, "update_url")) {
            const w = cfg.word(kv.val);
            const n = @min(w.len, URL_CHARS - 1);
            @memcpy(g_url[0..n], w[0..n]);
            g_url_len = n;
        }
    }
    return on;
}

// Paths sit next to the other mods, built from this DLL's location: Mods/SNMAS_Native/dlls/main.dll.
fn buildPaths(self_mod: win.Module) bool {
    var dll: [win.MAX_PATH:0]u16 = undefined;
    const n = win.GetModuleFileNameW(self_mod, &dll, win.MAX_PATH);
    if (n == 0 or n >= win.MAX_PATH) return false;
    var len: usize = n;
    var up: usize = 0;
    while (up < 3) : (up += 1) {
        len = std.mem.lastIndexOfScalar(u16, dll[0..len], '\\') orelse return false;
    }
    const tail = w16("\\SNMAS_ModManager\\update-check.json");
    const tl = std.mem.len(tail);
    if (len + tl >= PATH_CHARS or len + tl + 4 >= PATH_CHARS) return false;
    @memcpy(g_out[0..len], dll[0..len]);
    @memcpy(g_out[len..][0..tl], tail[0..tl]);
    g_out[len + tl] = 0;
    @memcpy(g_tmp[0 .. len + tl], g_out[0 .. len + tl]);
    const ext = w16(".tmp");
    @memcpy(g_tmp[len + tl ..][0..4], ext[0..4]);
    g_tmp[len + tl + 4] = 0;
    return true;
}

fn abortRequest(_: ?*anyopaque, _: u8) callconv(.winapi) void {
    const r = g_req.swap(0, .acq_rel);
    if (r != 0) _ = win.WinHttpCloseHandle(@ptrFromInt(r));
}

fn writeAtomic(body: []const u8) bool {
    const h = win.CreateFileW(&g_tmp, win.GENERIC_WRITE, 0, null, win.CREATE_ALWAYS, win.FILE_ATTRIBUTE_NORMAL, null);
    if (h == null or @intFromPtr(h) == win.INVALID_HANDLE) return false;
    var wrote: u32 = 0;
    var ok = win.WriteFile(h, body.ptr, @intCast(body.len), &wrote, null) != 0 and wrote == body.len and win.FlushFileBuffers(h) != 0;
    _ = win.CloseHandle(h);
    if (ok) ok = win.MoveFileExW(&g_tmp, &g_out, win.MOVEFILE_REPLACE_EXISTING) != 0;
    if (!ok) _ = win.DeleteFileW(&g_tmp);
    return ok;
}

fn failAt(why: []const u8) ?[]const u8 {
    log.print("[SNMAS_Native] update check failed at {s}, error {d}, nothing written", .{ why, win.GetLastError() });
    return null;
}

/// Returns null after logging why, or the body, which lives in a static buffer.
fn fetch() ?[]const u8 {
    var wurl: [URL_CHARS:0]u16 = undefined;
    const wn = std.unicode.utf8ToUtf16Le(wurl[0 .. URL_CHARS - 1], g_url[0..g_url_len]) catch {
        log.print("[SNMAS_Native] update check: bad url", .{});
        return null;
    };
    wurl[wn] = 0;
    var host: [256:0]u16 = undefined;
    var path: [URL_CHARS:0]u16 = undefined;
    var uc = std.mem.zeroes(win.UrlComponents);
    uc.dwStructSize = @sizeOf(win.UrlComponents);
    uc.lpszHostName = &host;
    uc.dwHostNameLength = 256;
    uc.lpszUrlPath = &path;
    uc.dwUrlPathLength = URL_CHARS;
    uc.dwSchemeLength = std.math.maxInt(u32);
    uc.dwExtraInfoLength = std.math.maxInt(u32);
    if (win.WinHttpCrackUrl(&wurl, 0, 0, &uc) == 0 or uc.nScheme != win.INTERNET_SCHEME_HTTPS) {
        log.print("[SNMAS_Native] update check: update_url must be a valid https url", .{});
        return null;
    }
    if (uc.dwHostNameLength >= host.len or uc.dwUrlPathLength >= path.len) {
        log.print("[SNMAS_Native] update check: update_url must be a valid https url", .{});
        return null;
    }
    host[uc.dwHostNameLength] = 0;
    // The path and query are split by the cracker. The request wants both. The query points into wurl, so it is
    // checked to lie inside it before it is copied.
    var target: [URL_CHARS:0]u16 = undefined;
    @memcpy(target[0..uc.dwUrlPathLength], path[0..uc.dwUrlPathLength]);
    var tn: usize = uc.dwUrlPathLength;
    if (uc.lpszExtraInfo) |extra| {
        const qs = (@intFromPtr(extra) -% @intFromPtr(&wurl)) / 2;
        if (@intFromPtr(extra) >= @intFromPtr(&wurl) and qs <= wn and qs + uc.dwExtraInfoLength <= wn and tn + uc.dwExtraInfoLength < URL_CHARS) {
            @memcpy(target[tn..][0..uc.dwExtraInfoLength], wurl[qs..][0..uc.dwExtraInfoLength]);
            tn += uc.dwExtraInfoLength;
        }
    }
    target[tn] = 0;

    const ses = win.WinHttpOpen(w16("snmas-modpack-update-check"), win.WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, null, null, 0) orelse return failAt("WinHttpOpen");
    defer _ = win.WinHttpCloseHandle(ses);
    _ = win.WinHttpSetTimeouts(ses, TOTAL_MS, TOTAL_MS, TOTAL_MS, TOTAL_MS);
    const con = win.WinHttpConnect(ses, &host, uc.nPort, 0) orelse return failAt("WinHttpConnect");
    defer _ = win.WinHttpCloseHandle(con);
    const req = win.WinHttpOpenRequest(con, w16("GET"), &target, null, null, null, win.WINHTTP_FLAG_SECURE) orelse return failAt("WinHttpOpenRequest");
    const policy: u32 = win.WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP;
    _ = win.WinHttpSetOption(req, win.WINHTTP_OPTION_REDIRECT_POLICY, &policy, @sizeOf(u32));

    // WinHTTP has no total timeout, so a timer closes the request when the budget is spent.
    g_req.store(@intFromPtr(req), .release);
    var timer: win.Handle = null;
    _ = win.CreateTimerQueueTimer(&timer, null, &abortRequest, null, TOTAL_MS, 0, win.WT_EXECUTEONLYONCE);
    defer {
        if (timer != null) _ = win.DeleteTimerQueueTimer(null, timer, @ptrFromInt(win.INVALID_HANDLE));
        abortRequest(null, 0);
    }

    if (win.WinHttpSendRequest(req, w16("Accept: application/vnd.github+json\r\n"), std.math.maxInt(u32), null, 0, 0, 0) == 0) return failAt("send");
    if (win.WinHttpReceiveResponse(req, null) == 0) return failAt("receive");
    var status: u32 = 0;
    var sl: u32 = @sizeOf(u32);
    if (win.WinHttpQueryHeaders(req, win.WINHTTP_QUERY_STATUS_CODE | win.WINHTTP_QUERY_FLAG_NUMBER, null, &status, &sl, null) == 0) return failAt("status");
    if (status != 200) {
        log.print("[SNMAS_Native] update check: HTTP {d}, nothing written", .{status});
        return null;
    }
    var total: usize = 0;
    while (true) {
        if (total >= MAX_BODY) {
            var probe: u32 = 0;
            var c: u8 = 0;
            if (win.WinHttpReadData(req, @ptrCast(&c), 1, &probe) != 0 and probe == 0) break;
            log.print("[SNMAS_Native] update check: body over {d} bytes, nothing written", .{MAX_BODY});
            return null;
        }
        var got: u32 = 0;
        if (win.WinHttpReadData(req, g_body[total..].ptr, @intCast(MAX_BODY - total), &got) == 0) return failAt("read");
        if (got == 0) break;
        total += got;
    }
    return g_body[0..total];
}

fn run(_: ?*anyopaque) callconv(.winapi) u32 {
    thread_id.store(win.GetCurrentThreadId(), .release);
    const body = fetch() orelse return 0;
    if (writeAtomic(body)) {
        log.print("[SNMAS_Native] update check: wrote {d} bytes", .{body.len});
    } else {
        log.print("[SNMAS_Native] update check: could not write update-check.json, error {d}", .{win.GetLastError()});
    }
    return 0;
}

pub fn start(self_mod: win.Module) void {
    const on = enabled(self_mod);
    // An old result must not be read as a new one, so it goes first. Native mods start before Lua mods, so Lua never sees it.
    const have_paths = buildPaths(self_mod);
    if (have_paths) _ = win.DeleteFileW(&g_out);
    if (!on) return;
    if (g_url_len == 0) {
        log.print("[SNMAS_Native] update check: update_url is not set", .{});
        return;
    }
    if (!have_paths) {
        log.print("[SNMAS_Native] update check: cannot locate the mods folder", .{});
        return;
    }
    // The thread outlives uninstall_mod, so the DLL stays mapped.
    var pin: win.Module = null;
    _ = win.GetModuleHandleExA(win.GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | win.GET_MODULE_HANDLE_EX_FLAG_PIN, @intFromPtr(&start), &pin);
    const t = win.CreateThread(null, 0, &run, null, 0, null);
    if (t != null) {
        _ = win.CloseHandle(t);
    } else {
        log.print("[SNMAS_Native] update check: could not start the thread", .{});
    }
}
