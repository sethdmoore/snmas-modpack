-- Reads and sets the game's weather. BP_WeatherManager holds CurrentWeather (Enum_Weather, replicated) and
-- OnRep_CurrentWeather, which makes the clients spawn the effects. Standalone play never gets the replication
-- call by itself, so Set calls it by hand.
return function(d)
    local W = { Names = { [0] = "Clear", "Rainy", "Stormy", "Snowy", "Blizzard" } }
    local KEY = "PerfProbe.weather"

    function W.Manager()
        local m = d.try(FindFirstOf, "BP_WeatherManager_C")
        if m and m:IsValid() then return m end
    end

    function W.Get()
        local m = W.Manager()
        if not m then return nil end
        return d.try(function() return m.CurrentWeather end)
    end

    function W.IndexOf(name)
        for i = 0, 4 do
            if W.Names[i]:lower() == tostring(name):lower() then return i end
        end
    end

    local function Apply(n)
        local m = W.Manager()
        if not m then return false end
        local ok = pcall(function()
            m.CurrentWeather = n
            m:OnRep_CurrentWeather()
        end)
        return ok
    end

    -- The first change remembers the original in a shared variable, so a hot reload can still put it back.
    function W.Set(n)
        local cur = W.Get()
        if cur == nil then return false end
        if d.loadShared(KEY) == "" then d.saveShared(KEY, tostring(cur)) end
        return Apply(n)
    end

    function W.Restore()
        local saved = tonumber(d.loadShared(KEY))
        if saved and Apply(saved) then
            d.saveShared(KEY, "")
            d.log("weather restored to %s", W.Names[saved] or tostring(saved))
        end
    end

    return W
end
