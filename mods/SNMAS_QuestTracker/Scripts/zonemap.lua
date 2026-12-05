-- Extra zone map quest markers.
return function(S)
    local C, Config, N = S.C, S.Config, S.N
    local log, try, valid = S.log, S.try, S.valid
    local HIDDEN = S.HIDDEN
    local IsRuntimeInstance, TrackedQuests, PlayerComponentFor = S.IsRuntimeInstance, S.TrackedQuests, S.PlayerComponentFor
    local Invalidate, AssignColors, ColorOf, QuestTarget = S.Invalidate, S.AssignColors, S.ColorOf, S.QuestTarget

    -- Zone map quest markers ---------------------------------------------------------------------------------
    -- WBP_ZoneMap.InitQuestMarker loops over its QuestMarkers array and shows marker i for tracked quest i, with
    -- QuestCircles[i] as that quest's location circle. Construct fills both arrays from 3 designer widgets
    -- (QuestMarker, QuestMarker_1, QuestMarker_2 and 3 Image_QuestLocationCircle), so only 3 quests got a marker.
    -- Extra markers and circles are cloned from the last designer pair, appended to the arrays, and InitQuestMarker
    -- runs again to place them.

    local HookZoneMap
    local zoneAppendFailed = false
    local function GrowZoneMap(zone)
        if zoneAppendFailed or not valid(zone) or not IsRuntimeInstance(zone) then return false end
        local comp = PlayerComponentFor(zone)
        if not valid(comp) then return false end
        local want = #TrackedQuests(comp)
        if Config.MaxTrackedQuests > 0 then want = math.min(want, Config.MaxTrackedQuests) end
        local markers = try(function() return zone[N("ZoneQuestMarkers")] end)
        local circles = try(function() return zone[N("ZoneQuestCircles")] end)
        local haveM = markers and try(function() return markers:GetArrayNum() end) or 0
        local haveC = circles and try(function() return circles:GetArrayNum() end) or 0
        if haveM == 0 or haveC == 0 or (haveM >= want and haveC >= want) then return false end
        local tm, tc = markers[haveM], circles[haveC]
        local wbl = StaticFindObject(N("WidgetBlueprintLibrary"))
        local imageClass = StaticFindObject(N("ImageClass"))
        local pc = try(function() return zone:GetOwningPlayer() end)
        if not (valid(tm) and valid(tc) and valid(wbl) and valid(imageClass)) then return false end
        local grew = false
        for n = math.max(haveM, haveC) + 1, want do
            local marker = try(function() return wbl:Create(zone, tm:GetClass(), pc) end)
            local circle = try(function() return StaticConstructObject(imageClass, zone.WidgetTree) end)
            if not (valid(marker) and valid(circle)) then log("could not create zone map marker %d", n) break end
            for _, prop in ipairs({ "Brush", "ColorAndOpacity", "RenderTransform", "RenderTransformPivot", "Visibility" }) do
                pcall(function() circle[prop] = tc[prop] end)
            end
            pcall(function() marker:SetVisibility(HIDDEN) end)
            if not (C.Widgets.AddBeside(tm, marker) and C.Widgets.AddBeside(tc, circle)) then log("could not place zone map marker %d", n) break end
            pcall(function() markers[n] = marker end)
            pcall(function() circles[n] = circle end)
            if (try(function() return markers:GetArrayNum() end) or 0) < n then
                zoneAppendFailed = true
                log("the zone map's marker array cannot grow, extra quests get no map marker")
                break
            end
            grew = true
        end
        if grew then log("zone map markers grown to %d", try(function() return markers:GetArrayNum() end) or 0) end
        return grew
    end

    -- InitQuestMarker shows marker i for tracked quest i, in quest log order, and tints its Icon by position.
    local function ColorZoneMarkers(zone)
        if not valid(zone) or not IsRuntimeInstance(zone) then return end
        local comp = PlayerComponentFor(zone)
        local markers = try(function() return zone[N("ZoneQuestMarkers")] end)
        if not valid(comp) or not markers then return end
        local tracked = TrackedQuests(comp)
        AssignColors(tracked)
        for i, q in ipairs(tracked) do
            local marker = try(function() return markers[i] end)
            local icon = valid(marker) and try(function() return marker[N("MarkerIcon")] end)
            local color = ColorOf(q.id)
            -- A quest waiting for its turn-in has no map data in the game, so its marker stays collapsed.
            if valid(marker) and Config.MarkerFallback and try(function() return marker:GetVisibility() end) == S.COLLAPSED then
                local target = QuestTarget(comp, q)
                if target then
                    pcall(function() marker[N("MarkerQuest")] = q.quest end)
                    pcall(function() marker[N("MarkerPartLocation")] = target end)
                    pcall(function() marker[N("MarkerNpcPosition")] = target end)
                    pcall(function() marker:SetVisibility(4) end)
                end
            end
            -- The designer set the chalice brush on the 3 built-in markers only. A created marker has a blank brush and draws a square.
            local first = i > 1 and try(function() return markers[1][N("MarkerIcon")] end)
            if valid(icon) and valid(first) and not valid(try(function() return icon.Brush.ResourceObject end)) then
                pcall(function() icon.Brush = first.Brush end)
            end
            if valid(icon) and color and Config.QuestColors then
                pcall(function() icon[N("SetColorAndOpacity")](icon, color) end)
                Invalidate(icon)
            end
        end
    end

    local pendingZone = {}
    local function ScheduleZoneFill(zone)
        if not valid(zone) then return end
        local key = zone:GetAddress()
        if pendingZone[key] then return end
        pendingZone[key] = true
        ExecuteInGameThreadWithDelay(50, function()
            pendingZone[key] = nil
            if not valid(zone) then return end
            local ok, grew = pcall(GrowZoneMap, zone)
            if not ok then log("error: %s", tostring(grew)) return end
            -- Only a grown array needs another pass, so this does not loop.
            if grew then pcall(function() zone[N("InitQuestMarker")](zone) end) end
            C.Guard(ColorZoneMarkers)(zone)
        end)
    end

    local zoneHooked = false
    function HookZoneMap()
        if zoneHooked then return end
        local function cb(ctx) ScheduleZoneFill(try(function() return ctx:get() end)) end
        zoneHooked = pcall(function() RegisterHook(N("ZoneMapClassPath") .. ":" .. N("InitQuestMarker"), cb, cb) end)
        if zoneHooked then log("zone map hook registered") end
    end

    S.HookZoneMap = HookZoneMap
end
