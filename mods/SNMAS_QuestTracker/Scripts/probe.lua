-- Read-only probe of the quest system, written to quest-probe-<time>.txt.
return function(S)
    local Config, N, Prefix = S.Config, S.N, S.Prefix
    local log, try, valid, name = S.log, S.try, S.valid, S.name
    local IsRuntimeInstance, PropList = S.IsRuntimeInstance, S.PropList
    local ROOT, TRACKER_CLASS = S.ROOT, S.TRACKER_CLASS

    local function ValueString(obj, prop)
        local key = name(prop)
        local v = try(function() return obj[key] end)
        if v == nil then return "nil" end
        if prop:IsA(PropertyTypes.BoolProperty) or prop:IsA(PropertyTypes.IntProperty)
            or prop:IsA(PropertyTypes.FloatProperty) or prop:IsA(PropertyTypes.ByteProperty) then
            return tostring(v)
        elseif prop:IsA(PropertyTypes.NameProperty) or prop:IsA(PropertyTypes.StrProperty) or prop:IsA(PropertyTypes.TextProperty) then
            return try(function() return v:ToString() end) or "?"
        elseif prop:IsA(PropertyTypes.EnumProperty) then
            return try(function() return prop:GetEnum():GetNameByValue(v):ToString() end) or tostring(v)
        elseif prop:IsA(PropertyTypes.ArrayProperty) then
            return string.format("array[%s]", tostring(try(function() return v:GetArrayNum() end)))
        elseif prop:IsA(PropertyTypes.ObjectProperty) then
            return valid(v) and (try(function() return v:GetFullName() end) or "?") or "None"
        end
        return "(" .. name(prop:GetClass()) .. ")"
    end

    local function Signature(path)
        local fn = StaticFindObject(path)
        if not valid(fn) then return path .. ": not found" end
        local parts = {}
        for _, p in ipairs(PropList(fn)) do parts[#parts + 1] = name(p) .. ":" .. name(p:GetClass()) end
        return path .. "(" .. table.concat(parts, ", ") .. ")"
    end

    local function WalkWidget(w, depth, out)
        if not valid(w) or depth > 8 then return end
        local pad = string.rep("  ", depth)
        local cls = name(w:GetClass())
        local extra = ""
        if cls == "SizeBox" then
            extra = string.format(" HeightOverride=%s(%s) MaxDesiredHeight=%s(%s)",
                tostring(try(function() return w.HeightOverride end)), tostring(try(function() return w.bOverride_HeightOverride end)),
                tostring(try(function() return w.MaxDesiredHeight end)), tostring(try(function() return w.bOverride_MaxDesiredHeight end)))
        elseif cls == "TextBlock" then
            extra = " FontSize=" .. tostring(try(function() return w.Font.Size end))
        elseif cls == "RichTextBlock" then
            extra = " StyleFontSize=" .. tostring(try(function() return w[N("DefaultTextStyleOverride")].Font.Size end))
        end
        out[#out + 1] = string.format("%s%s (%s)%s", pad, name(w), cls, extra)
        local tree = try(function() return w.WidgetTree end)
        if valid(tree) then
            WalkWidget(try(function() return tree.RootWidget end), depth + 1, out)
            return
        end
        local count = try(function() return w:GetChildrenCount() end)
        if count then
            for i = 0, count - 1 do WalkWidget(try(function() return w:GetChildAt(i) end), depth + 1, out) end
        else
            local content = try(function() return w:GetContent() end)
            if valid(content) then WalkWidget(content, depth + 1, out) end
        end
    end

    local function Probe()
        local out = {}
        local function add(s) out[#out + 1] = s end

        add("== function signatures")
        for _, f in ipairs({ "SetTrackedQuest", "GetTrackedQuest", "RemoveTrackedQuest", "StartQuest", "AdvanceQuest" }) do
            add(Signature(N("ComponentClassPath") .. ":" .. N(f)))
        end
        add(Signature(N("SlotClassPath") .. ":" .. N("TrackQuestCheckbox")))
        add(Signature(N("SlotClassPath") .. ":" .. N("SetTrackerCheckedState")))
        add(Signature(TRACKER_CLASS .. ":" .. N("InitTracker")))
        add(Signature(N("EntryClassPath") .. ":" .. N("InitTrackerParts")))

        add("== " .. N("ComponentClass") .. " instances")
        for _, c in ipairs(FindAllOf(N("ComponentClass")) or {}) do
            if valid(c) and IsRuntimeInstance(c) then
                local owner = try(function() return c:GetOwner() end)
                add(string.format("%s owner=%s replicated=%s", try(function() return c:GetFullName() end) or "?",
                    valid(owner) and (try(function() return owner:GetFullName() end) or "?") or "None",
                    tostring(try(function() return c:GetIsReplicated() end))))
                local cls = c:GetClass()
                for _, p in ipairs(PropList(cls)) do
                    local pn = name(p):lower()
                    if pn:find("quest", 1, true) or pn:find("track", 1, true) then
                        add(string.format("  %s %s = %s", name(p:GetClass()), name(p), ValueString(c, p)))
                        if p:IsA(PropertyTypes.ArrayProperty) then
                            local inner = try(function() return p:GetInner() end)
                            local st = inner and try(function() return inner:GetStruct() end)
                            if valid(st) then
                                local fields = PropList(st)
                                local fnames = {}
                                for _, fp in ipairs(fields) do fnames[#fnames + 1] = name(fp) .. ":" .. name(fp:GetClass()) end
                                add("    struct " .. name(st) .. " { " .. table.concat(fnames, ", ") .. " }")
                                local arr = try(function() return c[name(p)] end)
                                local n = arr and try(function() return arr:GetArrayNum() end) or 0
                                for i = 1, math.min(n, 60) do
                                    local elem = try(function() return arr[i] end)
                                    if elem then
                                        local vals = {}
                                        for _, fp in ipairs(fields) do
                                            if fp:IsA(PropertyTypes.BoolProperty) or fp:IsA(PropertyTypes.IntProperty)
                                                or fp:IsA(PropertyTypes.NameProperty) then
                                                vals[#vals + 1] = name(fp) .. "=" .. ValueString(elem, fp)
                                            end
                                        end
                                        local tagNames = {}
                                        for _, fp in ipairs(fields) do
                                            if fp:IsA(PropertyTypes.StructProperty) and name(fp):find(Prefix("QuestLogTagsField")) then
                                                local ts = try(function() return elem[name(fp)][N("GameplayTags")] end)
                                                for t = 1, ts and try(function() return ts:GetArrayNum() end) or 0 do
                                                    tagNames[#tagNames + 1] = try(function() return ts[t][N("TagName")]:ToString() end) or "?"
                                                end
                                            end
                                        end
                                        vals[#vals + 1] = "tags=" .. table.concat(tagNames, "|")
                                        add(string.format("    [%d] %s", i - 1, table.concat(vals, " ")))
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        add("== " .. N("TrackerClass") .. " widget trees")
        for _, w in ipairs(FindAllOf(N("TrackerClass")) or {}) do
            if valid(w) and IsRuntimeInstance(w) then
                add(try(function() return w:GetFullName() end) or "?")
                add("  RenderScale applied: " .. tostring(Config.TrackerScale))
                WalkWidget(w, 1, out)
            end
        end

        local path = string.format("%s/quest-probe-%d.txt", ROOT, os.time())
        local f = io.open(path, "w")
        if not f then log("cannot write %s", path) return end
        f:write(table.concat(out, "\n"), "\n")
        f:close()
        log("probe written to %s (%d lines)", path, #out)
    end

    S.Probe = Probe
end
