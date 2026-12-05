-- Fills the tracker with the extra quest entries and keeps it in step with the quest log.
return function(S)
    local C, Config, N, Prefix = S.C, S.Config, S.N, S.Prefix
    local log, try, valid, name = S.log, S.try, S.valid, S.name
    local FindChild = S.FindChild
    local VISIBLE, COLLAPSED, HIDDEN = S.VISIBLE, S.COLLAPSED, S.HIDDEN
    local IsRuntimeInstance, TrackedQuests, QuestFields, PlayerComponentFor = S.IsRuntimeInstance, S.TrackedQuests, S.QuestFields, S.PlayerComponentFor
    local EnsureLayout, FitHeight, Invalidate = S.EnsureLayout, S.FitHeight, S.Invalidate
    local AssignColors, TintTrophy, HookZoneMap = S.AssignColors, S.TintTrophy, S.HookZoneMap
    local TRACKER_CLASS = S.TRACKER_CLASS
    local extras = {}

    local lastFill = {}
    -- Trackers seen by FillExtras with the tracked quests as of their last fill, for WatchQuestLog.
    local watched = {}
    local function TrackedSignature(list)
        local ids = {}
        for i, q in ipairs(list) do ids[i] = q.id end
        return table.concat(ids, ",")
    end

    local function FillExtras(tracker, secondPass)
        if not valid(tracker) or not IsRuntimeInstance(tracker) then return end
        local comp = PlayerComponentFor(tracker)
        local box = FindChild(try(function() return tracker.WidgetTree.RootWidget end), N("TrackerEntryBox"))
        if not valid(comp) or not valid(box) then log("tracker parts not found") return end
        local layout = EnsureLayout(tracker, box)

        local key = tracker:GetAddress()
        local mine = extras[key] or {}
        extras[key] = mine
        local isMine = {}
        for _, w in ipairs(mine) do if valid(w) then isMine[w:GetAddress()] = true end end
        -- Entries created at runtime are named QuestTrackerEntry_C_<n>, the 3 designer entries are not. After a hot
        -- reload this table is empty, so earlier runtime entries are adopted back into the pool instead of
        -- being counted as built-in and duplicated.
        for i = 0, (try(function() return box:GetChildrenCount() end) or 0) - 1 do
            local c = try(function() return box:GetChildAt(i) end)
            if valid(c) and not isMine[c:GetAddress()] and name(c):find(Prefix("EntryClass") .. "_") then
                mine[#mine + 1] = c
                isMine[c:GetAddress()] = true
            end
        end

        -- Quests the built-in entries already show, read from their QuestID when it is readable.
        local base, shown, readable = {}, {}, true
        for i = 0, (try(function() return box:GetChildrenCount() end) or 0) - 1 do
            local c = try(function() return box:GetChildAt(i) end)
            if valid(c) and not isMine[c:GetAddress()] and name(c:GetClass()) == N("EntryClass") then
                base[#base + 1] = c
                -- A collapsed entry can still hold the QuestID of a quest it showed earlier.
                local vis = try(function() return c:GetVisibility() end)
                if vis ~= COLLAPSED and vis ~= HIDDEN then
                    local id = try(function() return c[N("EntryQuestID")]:ToString() end)
                    if id then shown[id] = true else readable = false end
                end
            end
        end

        local rest = {}
        local tracked = TrackedQuests(comp)
        watched[key] = { tracker = tracker, comp = comp, sig = TrackedSignature(tracked) }
        if Config.CompassMarkers and not secondPass then S.RefreshCompasses() end
        for i, q in ipairs(tracked) do
            local skip = readable and shown[q.id] or (not readable and i <= #base)
            if not skip then rest[#rest + 1] = q end
        end
        local cap = Config.MaxTrackedQuests > 0 and math.max(0, Config.MaxTrackedQuests - #base) or #rest
        local want = math.min(#rest, cap)
        local ids = {}
        for i = 1, want do ids[i] = rest[i].id end
        local signature = #base .. ":" .. table.concat(ids, ",")
        AssignColors(tracked)
        -- InitTracker recolors the built-in entries by position each time it runs, so every pass paints them again.
        local function paint()
            for i, c in ipairs(base) do
                local vis = try(function() return c:GetVisibility() end)
                if vis ~= COLLAPSED and vis ~= HIDDEN then
                    local id = readable and try(function() return c[N("EntryQuestID")]:ToString() end) or (tracked[i] and tracked[i].id)
                    TintTrophy(c, id)
                end
            end
            for i = 1, want do
                if valid(mine[i]) then TintTrophy(mine[i], rest[i].id) end
            end
        end
        if secondPass and lastFill[key] == signature then
            paint()
            FitHeight(layout, box, #tracked)
            Invalidate(box, layout and layout.scroll, layout and layout.cap, layout and layout.outer, tracker)
            return
        end
        lastFill[key] = signature

        local cls = StaticFindObject(N("EntryClassPath"))
        local wbl = StaticFindObject(N("WidgetBlueprintLibrary"))
        for i = 1, want do
            local w = mine[i]
            if not valid(w) then
                if not (valid(cls) and valid(wbl)) then log("entry class not found") return end
                w = wbl:Create(tracker, cls, try(function() return tracker:GetOwningPlayer() end))
                local slot = valid(w) and try(function() return box:AddChildToVerticalBox(w) end)
                local padding = base[1] and try(function() return base[1].Slot.Padding end)
                if slot and padding then pcall(function() slot:SetPadding(padding) end) end
                mine[i] = w
            end
            local ok, err = pcall(function() w[N("InitTrackerParts")](w, rest[i].quest, rest[i].part) end)
            if not ok then log("InitTrackerParts failed: %s", tostring(err)) end
            pcall(function() w:SetVisibility(VISIBLE) end)
            Invalidate(w)
        end
        for i = want + 1, #mine do
            if valid(mine[i]) then pcall(function() mine[i]:SetVisibility(COLLAPSED) end) end
        end
        paint()
        Invalidate(box, layout and layout.scroll, layout and layout.cap, layout and layout.outer, tracker)
        local shown, height, overflow = FitHeight(layout, box, #tracked)
        -- A second full pass after the next layout: wrapped text gets its final height, and any change that
        -- landed after InitTracker is picked up from the live quest log.
        if not secondPass then
            ExecuteInGameThreadWithDelay(Config.MeasureDelayMs, function()
                if valid(tracker) then C.Guard(FillExtras)(tracker, true) end
            end)
        end
        if not secondPass then
            log("tracker shows %d built-in + %d extra quest(s) [%s] of %d tracked, %s visible, scroll %s", #base, want,
                table.concat(ids, ","), #tracked, tostring(shown), overflow and string.format("from entry %d at height %.0f", Config.VisibleEntries + 1, height) or "off")
        end
    end

    local pendingFill = {}
    local function ScheduleFill(tracker)
        if not valid(tracker) then return end
        local key = tracker:GetAddress()
        if pendingFill[key] then return end
        pendingFill[key] = true
        -- Runs after InitTracker returns, whether UE4SS called the pre or the post hook.
        ExecuteInGameThreadWithDelay(50, function()
            pendingFill[key] = nil
            C.Guard(FillExtras)(tracker)
        end)
    end

    -- The save fills QuestLog after the map loads, and the game does not call InitTracker for that. A tracker built
    -- before the fill kept showing no quests, so the tracked quests are compared on a timer. A change the game
    -- reports through InitTracker has already updated the stored signature by the time this looks.
    local function WatchQuestLog()
        -- The zone map class is loaded when the map is first built, so its hook is retried here.
        if Config.ZoneMapMarkers then HookZoneMap() end
        if Config.CompassMarkers then S.HookCompass() end
        for key, w in pairs(watched) do
            if not valid(w.tracker) then
                watched[key] = nil
            else
                if not valid(w.comp) then w.comp = PlayerComponentFor(w.tracker) end
                if valid(w.comp) and QuestFields(w.comp) then
                    local sig = TrackedSignature(TrackedQuests(w.comp))
                    if sig ~= w.sig then
                        w.sig = sig
                        log("tracked quests changed without InitTracker, refreshing")
                        pcall(function() w.tracker[N("InitTracker")](w.tracker) end)
                        ScheduleFill(w.tracker)
                        if Config.CompassMarkers then S.RefreshCompasses() end
                    end
                end
            end
        end
    end

    local initHooked = false
    local function HookInitTracker()
        if initHooked then return end
        local function cb(ctx) ScheduleFill(try(function() return ctx:get() end)) end
        local ok, err = pcall(function() RegisterHook(TRACKER_CLASS .. ":" .. N("InitTracker"), cb, cb) end)
        initHooked = ok
        log("InitTracker hook %s", ok and "registered" or ("failed: " .. tostring(err)))
    end

    local function FillAllTrackers()
        for _, w in ipairs(FindAllOf(N("TrackerClass")) or {}) do
            if valid(w) and IsRuntimeInstance(w) then ScheduleFill(w) end
        end
    end

    S.HookInitTracker, S.WatchQuestLog, S.FillAllTrackers = HookInitTracker, WatchQuestLog, FillAllTrackers
end
