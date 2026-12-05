-- Compass chalices for every tracked quest.
return function(S)
    local C, Config, N = S.C, S.Config, S.N
    local log, try, valid = S.log, S.try, S.valid
    local HIDDEN = S.HIDDEN
    local IsRuntimeInstance, TrackedQuests, PlayerComponentFor = S.IsRuntimeInstance, S.TrackedQuests, S.PlayerComponentFor
    local AssignColors, ColorOf, QuestTarget = S.AssignColors, S.ColorOf, S.QuestTarget

    -- Widget_Compass keeps 3 marker widgets in QuestMarkers and its own functions loop over that array, so extra
    -- markers cloned into it get the game's location lookup and per frame turning for free. The lookup finds a
    -- turn-in NPC with GetAllActorsOfClass, and a client has few NPC actors, so a marker that came out without a
    -- position is filled from the quest data.

    local growFailed = false

    local function Grow(compass, want)
        local markers = try(function() return compass[N("CompassMarkers")] end)
        local have = markers and try(function() return markers:GetArrayNum() end) or 0
        if growFailed or have == 0 or have >= want then return false end
        local template = markers[have]
        local wbl = StaticFindObject(N("WidgetBlueprintLibrary"))
        local pc = try(function() return compass:GetOwningPlayer() end)
        if not (valid(template) and valid(wbl)) then return false end
        local grew = false
        for n = have + 1, want do
            local marker = try(function() return wbl:Create(compass, template:GetClass(), pc) end)
            if not valid(marker) then break end
            pcall(function() marker:SetVisibility(HIDDEN) end)
            if not C.Widgets.AddBeside(template, marker) then log("could not place compass marker %d", n) break end
            pcall(function() markers[n] = marker end)
            if (try(function() return markers:GetArrayNum() end) or 0) < n then
                growFailed = true
                log("the compass marker array cannot grow, extra quests get no compass marker")
                break
            end
            grew = true
        end
        if grew then log("compass markers grown to %d", try(function() return markers:GetArrayNum() end) or 0) end
        return grew
    end

    local function Refresh(compass)
        if not valid(compass) or not IsRuntimeInstance(compass) then return end
        local comp = PlayerComponentFor(compass)
        if not valid(comp) then return end
        local tracked = TrackedQuests(comp)
        if Config.MaxTrackedQuests > 0 and #tracked > Config.MaxTrackedQuests then
            for i = #tracked, Config.MaxTrackedQuests + 1, -1 do tracked[i] = nil end
        end
        AssignColors(tracked)
        if Grow(compass, #tracked) then pcall(function() compass[N("UpdateQuestIconLocations")](compass) end) end
        local markers = try(function() return compass[N("CompassMarkers")] end)
        local locs = try(function() return compass[N("CompassLocations")] end)
        local actors = try(function() return compass[N("CompassActors")] end)
        if not (markers and locs) then return end
        for i, q in ipairs(tracked) do
            local marker = try(function() return markers[i] end)
            if valid(marker) then
                local icon = try(function() return marker[N("CompassChalice")] end)
                local color = Config.QuestColors and ColorOf(q.id)
                if valid(icon) and color then pcall(function() icon[N("SetColorAndOpacity")](icon, color) end) end
                local at = try(function() return locs[i] end)
                local empty = not at or (at.X == 0 and at.Y == 0 and at.Z == 0)
                local target = empty and Config.MarkerFallback and QuestTarget(comp, q)
                if target then
                    pcall(function() locs[i] = target end)
                    if actors then pcall(function() actors[i] = nil end) end
                    pcall(function() marker:SetVisibility(S.VISIBLE) end)
                end
            end
        end
    end

    local pending = {}
    local function Schedule(compass)
        if not valid(compass) then return end
        local key = compass:GetAddress()
        if pending[key] then return end
        pending[key] = true
        ExecuteInGameThreadWithDelay(50, function()
            pending[key] = nil
            C.Guard(Refresh)(compass)
        end)
    end

    local hooked = false
    local function Hook()
        if hooked then return end
        local function cb(ctx) Schedule(try(function() return ctx:get() end)) end
        hooked = pcall(function() RegisterHook(N("CompassClassPath") .. ":" .. N("UpdateQuestMarkers"), cb, cb) end)
        if hooked then log("compass hook registered") end
    end

    local function RefreshAll()
        for _, w in ipairs(FindAllOf(N("CompassClass")) or {}) do Schedule(w) end
    end

    S.HookCompass, S.RefreshCompasses = Hook, RefreshAll
end
