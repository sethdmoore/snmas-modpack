-- Gentle opacity pulse for a widget that is on screen only now and then, such as the map's glow.
-- Only SNMAS_Native does it: its frame step (native/SNMAS_Native/src/pulse.c) calls UWidget::SetRenderOpacity through
-- ProcessEvent, so Lua runs nothing per frame and has no timer. Lua passes the widget and the setter's address:
--   SNMAS_PulseAdd(mod, widgetAddress, setterAddress, periodSeconds, lo, hi) returns 1 when registered.
--   SNMAS_PulseClear(mod) drops what a mod registered. At most 4 widgets are pulsed at once.
-- Without the native module (or the Zig build, which has no pulse) the widget keeps its steady look, with one log line.
-- The caller calls Stop when the widget goes off screen. Native drops a widget that has been freed.
return function(C)
    local M = {}
    local active = {}
    local warned = false

    function M.Available() return type(SNMAS_PulseAdd) == "function" end

    function M.Stop(key)
        if not active[key] then return end
        active[key] = nil
        if M.Available() then pcall(SNMAS_PulseClear, key) end
    end

    function M.Running(key) return active[key] == true end

    -- opts: period (seconds), lo, hi (opacity). The key is also the mod name native files the widget under.
    -- Returns true when native took the widget.
    function M.Start(key, widget, opts)
        M.Stop(key)
        if not M.Available() then
            if not warned then
                warned = true
                C.log("no native pulse (SNMAS_Native missing or Zig build), the glow stays steady")
            end
            return false
        end
        local address = C.try(function() return widget:GetAddress() end)
        local setter = StaticFindObject(C.Names.PulseSetter.name)
        if not address or not C.Valid(setter) then return false end
        local ok, took = pcall(SNMAS_PulseAdd, key, address, setter:GetAddress(), opts.period, opts.lo, opts.hi)
        active[key] = (ok and took == 1) or nil
        return active[key] == true
    end

    return M
end
