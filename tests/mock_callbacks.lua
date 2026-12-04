-- Mock test for native/SNMAS_Native/src/callbacks.lua, the Lua that SNMAS_Native runs in every mod state.
-- Run from the repo root: lua5.4 tests/mock_callbacks.lua
local checks, fails = 0, 0
local function check(cond, msg) checks = checks + 1 print((cond and "ok   " or "FAIL ") .. msg) if not cond then fails = fails + 1 end end
local f = assert(io.open(os.getenv("CALLBACKS_LUA") or "native/SNMAS_Native/src/callbacks.lua", "rb"))
local CODE = f:read("a")
f:close()

local clock, profiling, reports, loops = 0, false, {}, {}
local pristine = {}
local function reset(modName)
    for k in pairs(_G) do if k:find("^SNMAS_") then _G[k] = nil end end
    clock, profiling, reports, loops = 0, false, {}, {}
    SNMAS_Now = function() return clock end
    SNMAS_IsProfiling = function() return profiling end
    SNMAS_ReportLoop = function(key, us, calls)
        reports[#reports + 1] = { key = key, us = us, calls = calls }
    end
    local seen = {}
    function ExecuteInGameThread(fn) seen.game = fn return fn end
    function LoopInGameThreadWithDelay(ms, fn) loops[#loops + 1] = { ms = ms, fn = fn } return 7 end
    function RegisterHook(path, pre, post) seen.hook = { path = path, pre = pre, post = post } return 11, 12 end
    function RegisterKeyBind(key, mods, fn) seen.key = { key = key, mods = mods, fn = fn } end
    function NotifyOnNewObject(class, fn) seen.new = fn end
    function ExecuteWithDelay(ms, fn) seen.delay = { ms = ms, fn = fn } end
    LoopInGameThreadAfterFrames = nil
    for _, n in ipairs({ "ExecuteInGameThread", "LoopInGameThreadWithDelay", "RegisterHook", "RegisterKeyBind", "NotifyOnNewObject", "ExecuteWithDelay" }) do
        pristine[n] = _G[n]
    end
    assert(load(string.format("local SNMAS_MOD = %q\n", modName) .. CODE, "=callbacks"))()
    return seen
end
local function flush() for _, l in ipairs(loops) do if l.ms == 1000 then l.fn() end end end
local function find(key) for _, r in ipairs(reports) do if r.key == key then return r end end end

local seen = reset("Mod One")
local function work() clock = clock + 250 end
local line = debug.getinfo(work, "S").linedefined
local KEY = "Mod One mock_callbacks.lua:" .. line

-- Registration passes arguments, results and order through.
local w = LoopInGameThreadWithDelay(500, work)
check(w == 7 and loops[2].ms == 500, "a wrapped registration keeps its arguments and its result")
local a, b = RegisterHook("/Script/X.Y:Z", work, function() return "post" end)
check(a == 11 and b == 12, "RegisterHook keeps both returned ids")
check(seen.hook.path == "/Script/X.Y:Z" and type(seen.hook.pre) == "function" and seen.hook.pre ~= work, "both hook callbacks are wrapped")
RegisterKeyBind("F1", { "CONTROL" }, work)
check(seen.key.key == "F1" and seen.key.mods[1] == "CONTROL" and type(seen.key.fn) == "function", "a table argument is left alone, the callback after it is wrapped")
check(#loops == 2, "the first wrapped registration starts one flush timer, and only one")
check(loops[1].ms == 1000, "the flush timer runs every second and was registered before the callback")
ExecuteInGameThread(print)
check(seen.game == print, "a C function is passed through unwrapped")

-- Not profiling: nothing counted, nothing reported.
seen.key.fn()
flush()
check(#reports == 0, "nothing is reported while profiling is off")

-- Profiling on: the flush notices, then calls are timed.
profiling = true
flush()
seen.key.fn() seen.key.fn() seen.hook.pre()
flush()
local r = find(KEY)
check(r and r.calls == 3 and r.us == 750, "calls and microseconds add up per source line, shared by callbacks on one line")
check(#reports == 1, "one report per key")
flush()
check(#reports == 1, "a counter is cleared after it is reported")

-- Arguments and several results pass through a timed callback.
local function multi(x, y, z) clock = clock + 10 return z, nil, x end
ExecuteWithDelay(5, multi)
local m1, m2, m3 = seen.delay.fn(1, 2, 3)
check(m1 == 3 and m2 == nil and m3 == 1 and seen.delay.ms == 5, "arguments and results, including nil, pass through")

-- A callback that raises gives the error to the caller and is not counted.
local function boom() error("boom", 0) end
NotifyOnNewObject("/Script/A", boom)
local ok, err = pcall(seen.new)
check(not ok and err == "boom", "an error passes through unchanged")

-- Switching off clears partial counts, so they are not reported later.
seen.key.fn()
profiling = false
flush()
profiling = true
flush()
local n = #reports
flush()
check(#reports == n, "counts from before profiling went off are dropped")

-- A second run in the same state does nothing.
local before = RegisterKeyBind
assert(load('local SNMAS_MOD = "Mod One"\n' .. CODE, "=callbacks"))()
check(RegisterKeyBind == before, "running the wrapper twice does not wrap twice")

-- A mod name is part of the key.
seen = reset('Other "Mod"')
local function other() clock = clock + 1 end
ExecuteWithDelay(1, other)
profiling = true
flush()
seen.delay.fn()
flush()
check(find('Other "Mod" mock_callbacks.lua:' .. debug.getinfo(other, "S").linedefined) ~= nil, "the key starts with the mod name")

-- A missing flush function or missing globals do not break the mod.
for k in pairs(_G) do if k:find("^SNMAS_") then _G[k] = nil end end
LoopInGameThreadWithDelay = nil
ExecuteWithDelay = pristine.ExecuteWithDelay
RegisterHook = nil
local ran = pcall(function()
    assert(load('local SNMAS_MOD = "X"\n' .. CODE, "=callbacks"))()
end)
check(ran, "a state without the native functions loads without an error")

print(string.format("%d checks passed", checks - fails))
if fails > 0 then os.exit(1) end
