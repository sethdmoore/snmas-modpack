-- Tracker widgets, their scale, and the quest log read.
return function(S)
    local Config, N, Prefix = S.Config, S.N, S.Prefix
    local log, try, valid, name = S.log, S.try, S.valid, S.name

    local fields = nil

    local function IsRuntimeInstance(o)
        local full = try(function() return o:GetFullName() end) or ""
        if full:find("Default__", 1, true) or full:find("_GEN_VARIABLE", 1, true) then return false end
        return not (full:find(" /Game/", 1, true) and full:find(":WidgetTree.", 1, true))
    end

    local function ScaleTracker(w)
        if not valid(w) or not IsRuntimeInstance(w) then return false end
        local s = Config.TrackerScale
        local ok, err = pcall(function()
            w:SetRenderTransformPivot({ X = Config.TrackerPivot.X, Y = Config.TrackerPivot.Y })
            w:SetRenderScale({ X = s, Y = s })
        end)
        if not ok then log("scaling failed: %s", tostring(err)) return false end
        return true
    end

    local function ScaleAllTrackers()
        local n = 0
        for _, w in ipairs(FindAllOf(N("TrackerClass")) or {}) do
            if ScaleTracker(w) then n = n + 1 end
        end
        log("scaled %d tracker(s) to %.2f", n, Config.TrackerScale)
    end

    local function PropList(struct)
        local out = {}
        try(function()
            struct:ForEachProperty(function(p) out[#out + 1] = p end)
        end)
        return out
    end

    -- Struct members of user-defined structs carry a GUID suffix, so they are found by prefix.
    local function QuestFields(comp)
        if fields then return fields end
        local f = {}
        for _, p in ipairs(PropList(comp:GetClass())) do
            if name(p) == N("QuestLog") then
                local st = try(function() return p:GetInner():GetStruct() end)
                for _, fp in ipairs(valid(st) and PropList(st) or {}) do
                    local n = name(fp)
                    if n:find(Prefix("QuestLogQuestField")) then f.quest = n end
                    if n:find(Prefix("QuestLogPartField")) then f.part = n end
                    if n:find(Prefix("QuestLogTagsField")) then f.tags = n end
                end
            end
        end
        if f.quest and f.part and f.tags then fields = f end
        return fields
    end

    local function HasTag(container, tag)
        local tags = try(function() return container[N("GameplayTags")] end)
        local n = tags and try(function() return tags:GetArrayNum() end) or 0
        for i = 1, n do
            if try(function() return tags[i][N("TagName")]:ToString() end) == tag then return true end
        end
        return false
    end

    local function TrackedQuests(comp)
        local f = QuestFields(comp)
        if not f then log("quest log fields not found") return {} end
        local out = {}
        local log_ = try(function() return comp[N("QuestLog")] end)
        local n = log_ and try(function() return log_:GetArrayNum() end) or 0
        for i = 1, n do
            local e = try(function() return log_[i] end)
            if e and HasTag(try(function() return e[f.tags] end), Config.TrackedTag) then
                out[#out + 1] = { quest = e[f.quest], part = e[f.part], id = e[f.quest]:ToString() }
            end
        end
        return out
    end

    local function PlayerComponentFor(tracker)
        local pc = try(function() return tracker:GetOwningPlayer() end)
        for _, c in ipairs(FindAllOf(N("ComponentClass")) or {}) do
            if valid(c) and IsRuntimeInstance(c) then
                local owner = try(function() return c:GetOwner() end)
                if not valid(pc) or (valid(owner) and owner:GetAddress() == pc:GetAddress()) then return c end
            end
        end
        return nil
    end

    S.IsRuntimeInstance, S.ScaleTracker, S.ScaleAllTrackers, S.PropList = IsRuntimeInstance, ScaleTracker, ScaleAllTrackers, PropList
    S.QuestFields, S.TrackedQuests, S.PlayerComponentFor = QuestFields, TrackedQuests, PlayerComponentFor
end
