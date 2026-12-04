// Win32 declarations the module needs. Zig's std has few of them and no WinHTTP, so they are declared here.
// Every pointer parameter that takes game or foreign memory is a plain integer or an opaque pointer.
pub const Handle = ?*anyopaque;
pub const Hinternet = ?*anyopaque;
pub const Module = ?*anyopaque;

pub const MemoryBasicInformation = extern struct {
    BaseAddress: usize,
    AllocationBase: usize,
    AllocationProtect: u32,
    PartitionId: u16,
    RegionSize: usize,
    State: u32,
    Protect: u32,
    Type: u32,
};

pub const MEM_COMMIT: u32 = 0x1000;
pub const PAGE_NOACCESS: u32 = 0x01;
pub const PAGE_READONLY: u32 = 0x02;
pub const PAGE_READWRITE: u32 = 0x04;
pub const PAGE_WRITECOPY: u32 = 0x08;
pub const PAGE_EXECUTE_READ: u32 = 0x20;
pub const PAGE_EXECUTE_READWRITE: u32 = 0x40;
pub const PAGE_EXECUTE_WRITECOPY: u32 = 0x80;
pub const PAGE_GUARD: u32 = 0x100;

pub const GET_MODULE_HANDLE_EX_FLAG_PIN: u32 = 1;
pub const GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS: u32 = 4;
pub const GENERIC_WRITE: u32 = 0x40000000;
pub const GENERIC_READ: u32 = 0x80000000;
pub const FILE_SHARE_READ: u32 = 1;
pub const CREATE_ALWAYS: u32 = 2;
pub const OPEN_EXISTING: u32 = 3;
pub const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
pub const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;
pub const MOVEFILE_REPLACE_EXISTING: u32 = 1;
pub const WT_EXECUTEONLYONCE: u32 = 8;
pub const MAX_PATH = 260;

pub const INVALID_HANDLE: usize = ~@as(usize, 0);

pub extern "kernel32" fn VirtualQuery(addr: usize, info: *MemoryBasicInformation, len: usize) callconv(.winapi) usize;
pub extern "kernel32" fn VirtualProtect(addr: usize, size: usize, new: u32, old: *u32) callconv(.winapi) i32;
pub extern "kernel32" fn QueryPerformanceCounter(out: *i64) callconv(.winapi) i32;
pub extern "kernel32" fn QueryPerformanceFrequency(out: *i64) callconv(.winapi) i32;
pub extern "kernel32" fn GetModuleHandleA(name: ?[*:0]const u8) callconv(.winapi) Module;
pub extern "kernel32" fn GetModuleHandleExA(flags: u32, addr: usize, out: *Module) callconv(.winapi) i32;
pub extern "kernel32" fn GetProcAddress(module: Module, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
pub extern "kernel32" fn GetModuleFileNameA(module: Module, buf: [*]u8, size: u32) callconv(.winapi) u32;
pub extern "kernel32" fn GetModuleFileNameW(module: Module, buf: [*]u16, size: u32) callconv(.winapi) u32;
pub extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
pub extern "kernel32" fn ExitThread(code: u32) callconv(.winapi) noreturn;
pub extern "kernel32" fn GetLastError() callconv(.winapi) u32;
pub extern "kernel32" fn OutputDebugStringW(s: [*:0]const u16) callconv(.winapi) void;
pub extern "kernel32" fn CreateFileA(name: [*:0]const u8, access: u32, share: u32, sec: ?*anyopaque, disp: u32, flags: u32, tmpl: Handle) callconv(.winapi) Handle;
pub extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sec: ?*anyopaque, disp: u32, flags: u32, tmpl: Handle) callconv(.winapi) Handle;
pub extern "kernel32" fn ReadFile(h: Handle, buf: [*]u8, n: u32, got: *u32, ov: ?*anyopaque) callconv(.winapi) i32;
pub extern "kernel32" fn WriteFile(h: Handle, buf: [*]const u8, n: u32, wrote: *u32, ov: ?*anyopaque) callconv(.winapi) i32;
pub extern "kernel32" fn FlushFileBuffers(h: Handle) callconv(.winapi) i32;
pub extern "kernel32" fn CloseHandle(h: Handle) callconv(.winapi) i32;
pub extern "kernel32" fn GetFileAttributesA(name: [*:0]const u8) callconv(.winapi) u32;
pub extern "kernel32" fn DeleteFileA(name: [*:0]const u8) callconv(.winapi) i32;
pub extern "kernel32" fn DeleteFileW(name: [*:0]const u16) callconv(.winapi) i32;
pub extern "kernel32" fn MoveFileExA(from: [*:0]const u8, to: [*:0]const u8, flags: u32) callconv(.winapi) i32;
pub extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
pub extern "kernel32" fn MultiByteToWideChar(cp: u32, flags: u32, s: [*]const u8, n: i32, out: [*]u16, out_n: i32) callconv(.winapi) i32;
pub extern "kernel32" fn CreateThread(attrs: ?*anyopaque, stack: usize, start: *const fn (?*anyopaque) callconv(.winapi) u32, param: ?*anyopaque, flags: u32, id: ?*u32) callconv(.winapi) Handle;
pub extern "kernel32" fn CreateTimerQueueTimer(out: *Handle, queue: Handle, cb: *const fn (?*anyopaque, u8) callconv(.winapi) void, param: ?*anyopaque, due_ms: u32, period_ms: u32, flags: u32) callconv(.winapi) i32;
pub extern "kernel32" fn DeleteTimerQueueTimer(queue: Handle, timer: Handle, event: Handle) callconv(.winapi) i32;

pub const UrlComponents = extern struct {
    dwStructSize: u32,
    lpszScheme: ?[*]u16,
    dwSchemeLength: u32,
    nScheme: i32,
    lpszHostName: ?[*]u16,
    dwHostNameLength: u32,
    nPort: u16,
    lpszUserName: ?[*]u16,
    dwUserNameLength: u32,
    lpszPassword: ?[*]u16,
    dwPasswordLength: u32,
    lpszUrlPath: ?[*]u16,
    dwUrlPathLength: u32,
    lpszExtraInfo: ?[*]u16,
    dwExtraInfoLength: u32,
};

pub const INTERNET_SCHEME_HTTPS: i32 = 2;
pub const WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY: u32 = 4;
pub const WINHTTP_FLAG_SECURE: u32 = 0x00800000;
pub const WINHTTP_OPTION_REDIRECT_POLICY: u32 = 88;
pub const WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP: u32 = 1;
pub const WINHTTP_QUERY_STATUS_CODE: u32 = 19;
pub const WINHTTP_QUERY_FLAG_NUMBER: u32 = 0x20000000;

pub extern "winhttp" fn WinHttpCrackUrl(url: [*]const u16, len: u32, flags: u32, uc: *UrlComponents) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpOpen(agent: [*:0]const u16, access: u32, proxy: ?[*:0]const u16, bypass: ?[*:0]const u16, flags: u32) callconv(.winapi) Hinternet;
pub extern "winhttp" fn WinHttpSetTimeouts(h: Hinternet, resolve: i32, connect: i32, send: i32, receive: i32) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpConnect(ses: Hinternet, host: [*:0]const u16, port: u16, reserved: u32) callconv(.winapi) Hinternet;
pub extern "winhttp" fn WinHttpOpenRequest(con: Hinternet, verb: [*:0]const u16, target: [*:0]const u16, version: ?[*:0]const u16, referer: ?[*:0]const u16, accept: ?*anyopaque, flags: u32) callconv(.winapi) Hinternet;
pub extern "winhttp" fn WinHttpSetOption(h: Hinternet, option: u32, buf: *const anyopaque, len: u32) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpSendRequest(req: Hinternet, headers: [*:0]const u16, hlen: u32, data: ?*anyopaque, dlen: u32, total: u32, ctx: usize) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpReceiveResponse(req: Hinternet, reserved: ?*anyopaque) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpQueryHeaders(req: Hinternet, level: u32, name: ?[*:0]const u16, buf: *anyopaque, len: *u32, index: ?*u32) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpReadData(req: Hinternet, buf: [*]u8, n: u32, got: *u32) callconv(.winapi) i32;
pub extern "winhttp" fn WinHttpCloseHandle(h: Hinternet) callconv(.winapi) i32;
