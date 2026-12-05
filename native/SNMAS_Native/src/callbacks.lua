-- Runs in every Lua mod's state right after SNMAS_Native registered the SNMAS_* functions and before that mod's
-- main.lua, so no mod needs an edit. Native puts `local SNMAS_MOD = "<mod name>"` in front of this text.
-- Each callback is wrapped to add its time and calls to a counter keyed by mod name and the line it starts on.
-- Once a second the counters go to SNMAS_ReportLoop, but only while SNMAS_IsProfiling() is true.
local MOD = SNMAS_MOD
-- KeyWatch.lua names its mod to the native key functions with this.
rawset(_G, "SNMAS_ModName", MOD)
if rawget(_G, "SNMAS_CallbacksWrapped") then return end
_G.SNMAS_CallbacksWrapped = true

local ok, err = pcall(function()
    local now, report, active = SNMAS_Now, SNMAS_ReportLoop, SNMAS_IsProfiling
    local getinfo, unpack, select, type = debug.getinfo, table.unpack, select, type
    local original = {}
    local entries, on, flushing = {}, false, false

    -- Must be the unwrapped function, or the flush would time itself.
    local function flush()
        local was = on
        on = active()
        if on then
            for key, e in pairs(entries) do
                if e.calls > 0 then
                    report(key, e.us, e.calls)
                    e.us, e.calls = 0, 0
                end
            end
        elseif was then
            for _, e in pairs(entries) do e.us, e.calls = 0, 0 end
        end
    end

    -- A mod that registers nothing never gets a timer.
    local function startFlush()
        if flushing then return end
        flushing = true
        local loop = original.LoopInGameThreadWithDelay
        if type(loop) == "function" then pcall(loop, 1000, flush) end
    end

    local function finish(e, t0, ...)
        e.us = e.us + (now() - t0)
        e.calls = e.calls + 1
        return ...
    end

    local function timed(fn)
        local info = getinfo(fn, "S")
        if info.what ~= "Lua" then return fn end
        local key = MOD .. " " .. info.short_src:match("[^/\\]*$") .. ":" .. info.linedefined
        local e = entries[key]
        if not e then e = { us = 0, calls = 0 } entries[key] = e end
        startFlush()
        return function(...)
            if not on then return fn(...) end
            local t0 = now()
            return finish(e, t0, fn(...))
        end
    end

    local names = {
        "LoopInGameThreadWithDelay", "LoopInGameThreadAfterFrames", "LoopAsync",
        "ExecuteWithDelay", "ExecuteAsync", "ExecuteInGameThread", "ExecuteInGameThreadWithDelay",
        "ExecuteInGameThreadAfterFrames", "RegisterHook", "RegisterKeyBind", "RegisterKeyBindAsync",
        "NotifyOnNewObject", "RegisterLoadMapPostHook", "RegisterConsoleCommandHandler",
        "RegisterConsoleCommandGlobalHandler",
    }
    for _, name in ipairs(names) do original[name] = rawget(_G, name) end

    -- A callback can sit at any argument position, so every function argument is wrapped.
    for name, orig in pairs(original) do
        if type(orig) == "function" then
            _G[name] = function(...)
                local n = select("#", ...)
                local args = { ... }
                for i = 1, n do
                    if type(args[i]) == "function" then args[i] = timed(args[i]) end
                end
                return orig(unpack(args, 1, n))
            end
        end
    end
end)
if not ok then print("[SNMAS_Native] callback timing is off: " .. tostring(err) .. "\n") end
