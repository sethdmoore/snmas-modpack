-- Reads and sets the game's clock on NewTimeManager_C. Config.TimeProperty names the variable that holds the
-- time and Config.TimeUnitsPerHour says how far one hour moves it. Setting the variable directly keeps the clock
-- running from the new value, so no time scale is touched. OnRep_Time is called by hand because solo play never
-- gets the replication call.
return function(d, cfg)
    local T = {}
    local KEY = "PerfProbe.time"

    function T.Manager()
        local m = d.try(FindFirstOf, "NewTimeManager_C")
        if m and m:IsValid() then return m end
    end

    function T.Get()
        local m = T.Manager()
        if not (m and cfg.TimeProperty) then return nil end
        local v = d.try(function() return m[cfg.TimeProperty] end)
        return type(v) == "number" and v or nil
    end

    local function Apply(v)
        local m = T.Manager()
        if not (m and cfg.TimeProperty) then return false end
        return pcall(function()
            m[cfg.TimeProperty] = v
            m:OnRep_Time()
        end)
    end

    -- The first change remembers the exact original, so a hot reload can still put it back.
    function T.Set(v)
        local cur = T.Get()
        if cur == nil then return false end
        if d.loadShared(KEY) == "" then d.saveShared(KEY, string.format("%.17g", cur)) end
        return Apply(v)
    end

    function T.Restore()
        local saved = tonumber(d.loadShared(KEY))
        if saved and Apply(saved) then
            d.saveShared(KEY, "")
            d.log("time of day restored to %.4f", saved)
        end
    end

    return T
end
