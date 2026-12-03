-- SNMAS_QuestTracker: scales the on-screen quest tracker, shows tracked quests past the tracker's 3 built-in
-- entries, and probes the quest system read-only. The 3-quest limit itself is a literal in Blueprint bytecode,
-- which SNMAS_QuestLimit_P.pak raises (see pak/).

local UEHelpers = require("UEHelpers")

local function ModRoot()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
end
local ROOT = ModRoot()
local Config = dofile(ROOT .. "/Scripts/config.lua")
-- Every game name this mod depends on. `just verify` checks them against an installed game.
local Names = dofile(ROOT .. "/Scripts/names.lua")
local function N(key) return Names[key].name end
local function Prefix(key) return "^" .. N(key):gsub("%p", "%%%0") end

local TRACKER_CLASS = N("TrackerClassPath")

local function log(fmt, ...) print(string.format("[QuestTracker] " .. fmt .. "\n", ...)) end
local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local function valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
local function name(o) return try(function() return o:GetFName():ToString() end) or "?" end

-- Class defaults, component templates, and widgets inside a Blueprint class's WidgetTree are not live objects.
-- Live actors sit under /Game/Maps, so the /Game/ test applies only together with :WidgetTree.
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

-- Extra tracker entries -----------------------------------------------------------------------------------
-- InitTracker fills the tracker's 3 built-in QuestTrackerEntry widgets from the quest log. Quests tracked past
-- those get entries this mod adds to VerticalBox_79, filled the same way through InitTrackerParts.

local VISIBLE, COLLAPSED, HIDDEN = 0, 1, 2
local extras = {}
local fields = nil

local function FindChild(w, wanted, depth)
    if not valid(w) or (depth or 0) > 6 then return nil end
    if name(w) == wanted then return w end
    local count = try(function() return w:GetChildrenCount() end)
    if count then
        for i = 0, count - 1 do
            local hit = FindChild(try(function() return w:GetChildAt(i) end), wanted, (depth or 0) + 1)
            if hit then return hit end
        end
        return nil
    end
    return FindChild(try(function() return w:GetContent() end), wanted, (depth or 0) + 1)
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

-- Scrolling: VerticalBox_79 moves into a ScrollBox under SizeBox_73, whose MaxDesiredHeight caps the tracker.
-- The entries stay in VerticalBox_79, so InitTracker and the extra entries keep working unchanged.

-- The game's styled scroll box widget holds a plain ScrollBox template with the game's scrollbar look.
local function GameScrollStyle()
    local function find()
        local marker = N("ScrollStylePackage"):match("[^/]+$")
        for _, s in ipairs(FindAllOf(N("ScrollBoxClass"):match("[^.]+$")) or {}) do
            if valid(s) and (try(function() return s:GetFullName() end) or ""):find(marker, 1, true) then return s end
        end
    end
    local s = find()
    if not s then
        pcall(function() LoadAsset(N("ScrollStylePackage")) end)
        s = find()
    end
    return s
end

local function StyleScroll(scroll)
    local tmpl = GameScrollStyle()
    if tmpl then
        for _, key in ipairs({ "ScrollWidgetStyle", "ScrollBarStyle", "ScrollbarPadding" }) do
            local prop = N(key)
            local ok = pcall(function() scroll[prop] = tmpl[prop] end)
            if not ok then log("could not copy %s from the game's scroll box", prop) end
        end
    else
        log("game scroll box style not found, using the engine default")
    end
    pcall(function() scroll:SetScrollbarThickness({ X = Config.ScrollbarThickness, Y = Config.ScrollbarThickness }) end)
    pcall(function() scroll:SetAlwaysShowScrollbar(false) end)
    pcall(function() scroll:SetVisibility(VISIBLE) end)
end

-- Layout after wrapping: SizeBox_73 > VerticalBox > [ SizeBox (cap) > ScrollBox > VerticalBox_79, hint TextBlock ].
-- The cap's MaxDesiredHeight is measured from the entries, and the hint sits under the scroll area.
local layouts = {}
local restyled = {}
local HALIGN_RIGHT, JUSTIFY_RIGHT, HIT_TEST_INVISIBLE = 3, 2, 3
local BUILTIN_ENTRIES = 3

local function Construct(classPath, outer)
    local cls = StaticFindObject(classPath)
    if not valid(cls) then log("%s not found", classPath) return nil end
    local o = try(function() return StaticConstructObject(cls, outer) end)
    if not valid(o) then log("could not create %s", classPath) return nil end
    return o
end

local function EntryInfo(box)
    local entry = try(function() return box:GetChildAt(0) end)
    return valid(entry) and FindChild(try(function() return entry.WidgetTree.RootWidget end), N("EntryInfo")) or nil
end

-- The hint is a RichTextBlock that copies the entries' Info block (text style table, decorators and default
-- style), so it renders at the objective lines' size. A plain TextBlock came out about a quarter smaller on screen
-- at the same Font.Size. If the Info block is not found the hint falls back to a TextBlock with the style copied.
local function NewHint(tree, box)
    local info = EntryInfo(box)
    local hint = info and Construct(N("RichTextBlockClass"), tree)
    if hint then
        for _, key in ipairs({ "TextStyleSet", "DecoratorClasses", "DefaultTextStyleOverride", "OverrideDefaultStyle" }) do
            local prop = N(key)
            if not pcall(function() hint[prop] = info[prop] end) then log("could not copy %s to the hint", prop) end
        end
    else
        hint = Construct(N("TextBlockClass"), tree)
        if not hint then return nil end
        local style = info and try(function() return info[N("DefaultTextStyleOverride")] end)
        if style then
            for _, f in ipairs({ "Font", "ColorAndOpacity", "ShadowOffset", "ShadowColorAndOpacity" }) do
                if not pcall(function() hint[f] = style[f] end) then log("could not copy %s to the hint", f) end
            end
            pcall(function() hint:SetFont(hint.Font) end)
        else
            log("tracker text style not found, hint uses the default font")
        end
        pcall(function() hint:SetColorAndOpacity({ SpecifiedColor = Config.HintColor, ColorUseRule = 0 }) end)
    end
    pcall(function() hint:SetRenderOpacity(1) end)
    pcall(function() hint:SetJustification(JUSTIFY_RIGHT) end)
    pcall(function() hint:SetVisibility(COLLAPSED) end)
    return hint
end

local function IsOurOuter(w)
    if not valid(w) or name(w:GetClass()) ~= N("VerticalBoxClass"):match("[^.]+$") then return false end
    local cap = try(function() return w:GetChildAt(0) end)
    local inner = valid(cap) and try(function() return cap:GetContent() end)
    return valid(inner) and name(inner:GetClass()) == N("ScrollBoxClass"):match("[^.]+$")
end

local function EnsureLayout(tracker, box)
    local root = try(function() return tracker.WidgetTree.RootWidget end)
    if not valid(root) then return nil end
    local key = tracker:GetAddress()
    local content = try(function() return root:GetContent() end)
    if IsOurOuter(content) then
        local cap = content:GetChildAt(0)
        local l = { outer = content, cap = cap, scroll = cap:GetContent(), hint = try(function() return content:GetChildAt(1) end) }
        layouts[key] = l
        -- A hint from an earlier version is a TextBlock, which renders smaller, so swap it once per load.
        if not restyled[key] and valid(l.hint) and name(l.hint:GetClass()) ~= N("RichTextBlockClass"):match("[^.]+$") then
            restyled[key] = true
            local fresh = NewHint(tracker.WidgetTree, box)
            if fresh then
                pcall(function() l.hint:RemoveFromParent() end)
                local slot = try(function() return content:AddChildToVerticalBox(fresh) end)
                if slot then pcall(function() slot:SetHorizontalAlignment(HALIGN_RIGHT) end) end
                l.hint = fresh
                log("replaced the hint line")
            end
        end
        return l
    end

    local tree = tracker.WidgetTree
    -- An earlier version put the ScrollBox straight into SizeBox_73 with a fixed cap. Reuse it.
    local scroll = valid(content) and name(content:GetClass()) == N("ScrollBoxClass"):match("[^.]+$") and content or nil
    if scroll then pcall(function() root:ClearMaxDesiredHeight() end) end
    scroll = scroll or Construct(N("ScrollBoxClass"), tree)
    local outer = Construct(N("VerticalBoxClass"), tree)
    local cap = Construct(N("SizeBoxClass"), tree)
    local hint = NewHint(tree, box)
    if not (scroll and outer and cap and hint) then return nil end
    StyleScroll(scroll)
    -- AddChild takes a widget out of its old parent first, so VerticalBox_79 and the old ScrollBox move cleanly.
    pcall(function() scroll:AddChild(box) end)
    pcall(function() cap:SetContent(scroll) end)
    pcall(function() outer:AddChild(cap) end)
    local hintSlot = try(function() return outer:AddChildToVerticalBox(hint) end)
    if hintSlot then pcall(function() hintSlot:SetHorizontalAlignment(HALIGN_RIGHT) end) end
    pcall(function() root:SetContent(outer) end)
    local l = { outer = outer, cap = cap, scroll = scroll, hint = hint }
    layouts[key] = l
    log("tracker wrapped in a scroll area with a hint line")
    return l
end

-- Sums the measured height of the first VisibleEntries shown entries, so exactly that many fit and
-- scrolling starts at the next one. Render scale shrinks the cap and the entries alike, so layout units work.
local function FitHeight(l, box, trackedCount)
    if not (l and valid(l.cap) and valid(box)) then return end
    pcall(function() box:ForceLayoutPrepass() end)
    local shown, height = 0, 0
    for i = 0, (try(function() return box:GetChildrenCount() end) or 0) - 1 do
        local c = try(function() return box:GetChildAt(i) end)
        local vis = valid(c) and try(function() return c:GetVisibility() end)
        if vis ~= nil and vis ~= COLLAPSED and vis ~= HIDDEN then
            shown = shown + 1
            if shown <= Config.VisibleEntries then
                local size = try(function() return c:GetDesiredSize() end)
                local pad = try(function() return c.Slot.Padding end)
                height = height + (size and size.Y or 0) + (pad and (pad.Top + pad.Bottom) or 0)
            end
        end
    end
    local overflow = shown > Config.VisibleEntries and height > 0
    if overflow then
        pcall(function() l.cap:SetMaxDesiredHeight(height) end)
    else
        pcall(function() l.cap:ClearMaxDesiredHeight() end)
    end
    if valid(l.hint) then
        local text = string.format(Config.HintCountText, trackedCount)
        local show = overflow or (Config.ShowTrackedCount and trackedCount > BUILTIN_ENTRIES)
        pcall(function() l.hint:SetText(FText(text)) end)
        pcall(function() l.hint:SetVisibility(show and HIT_TEST_INVISIBLE or COLLAPSED) end)
    end
    return shown, height, overflow
end

local function ScrollTrackers(direction)
    for key, l in pairs(layouts) do
        local s = l.scroll
        if valid(s) then
            local now = try(function() return s:GetScrollOffset() end) or 0
            local stop = try(function() return s:GetScrollOffsetOfEnd() end) or 0
            local target = math.max(0, math.min(stop, now + direction * Config.ScrollStep))
            pcall(function() s:SetScrollOffset(target) end)
        else
            layouts[key] = nil
        end
    end
end

-- Slate global invalidation (PerfProbe turns it on) repaints a widget only when it is invalidated. Entries
-- added at runtime, and a SetVisibility that does not change the value, do not invalidate anything, so the
-- tracker showed stale entries until the next full rebuild.
local function Invalidate(...)
    for _, w in ipairs({ ... }) do
        if valid(w) then pcall(function() w:InvalidateLayoutAndVolatility() end) end
    end
end

-- Quest colors --------------------------------------------------------------------------------------------
-- The game tints the tracker trophy (QuestTrackerEntry.ChaliceIcon, SetBrushTintColor in InitTracker) and the
-- zone map marker (QuestMarkers[i].Icon, SetColorAndOpacity in InitQuestMarker) from a switch on the position i:
-- 0 red, 1 orange, 2 blue, anything else the default. The mod gives each quest a slot instead, so a quest keeps
-- its color while other quests come and go. Slots 1 to 3 are the game's colors, 4 to 6 are bright, and 7 and up
-- step the hue by the golden angle at a lower value, so any count works.

local GOLDEN_ANGLE = 137.508
local FIXED_COLORS = {
    { 1.0, 0.1222, 0.0824 }, { 1.0, 0.6679, 0.0662 }, { 0.1456, 0.3592, 1.0 },
    { 0.2, 0.9, 0.25 }, { 0.75, 0.3, 1.0 }, { 0.1, 0.85, 0.9 },
}

local function HsvToRgb(h, s, v)
    local c = v * s
    local hp = (h % 360) / 60
    local x = c * (1 - math.abs(hp % 2 - 1))
    local sector = math.floor(hp)
    local r, g, b = 0, 0, 0
    if sector == 0 then r, g = c, x
    elseif sector == 1 then r, g = x, c
    elseif sector == 2 then g, b = c, x
    elseif sector == 3 then g, b = x, c
    elseif sector == 4 then r, b = x, c
    else r, b = c, x end
    local m = v - c
    return r + m, g + m, b + m
end

local function SlotColor(slot)
    local fixed = FIXED_COLORS[slot]
    if fixed then return { R = fixed[1], G = fixed[2], B = fixed[3], A = 1.0 } end
    local r, g, b = HsvToRgb(330 + (slot - #FIXED_COLORS - 1) * GOLDEN_ANGLE, 0.9, Config.DarkColorValue)
    return { R = r, G = g, B = b, A = 1.0 }
end

local slotOf, holder = {}, {}

-- A tracked quest keeps its slot for as long as it stays tracked. A quest tracked again later asks for its old
-- slot first and takes the lowest free one if another quest holds it.
local function AssignColors(list)
    local current = {}
    for _, q in ipairs(list) do current[q.id] = true end
    for slot, id in pairs(holder) do
        if not current[id] then holder[slot] = nil end
    end
    for _, q in ipairs(list) do
        if holder[slotOf[q.id] or 0] ~= q.id then
            local s = slotOf[q.id]
            if not (s and holder[s] == nil) then
                s = 1
                while holder[s] do s = s + 1 end
            end
            slotOf[q.id] = s
            holder[s] = q.id
        end
    end
end

local function ColorOf(id)
    local slot = id and slotOf[id]
    return slot and SlotColor(slot) or nil
end

local function TintTrophy(entry, id)
    local color = Config.QuestColors and ColorOf(id)
    if not color then return end
    local icon = try(function() return entry[N("ChaliceIcon")] end)
    if not valid(icon) then icon = FindChild(try(function() return entry.WidgetTree.RootWidget end), N("ChaliceIcon")) end
    if valid(icon) then
        pcall(function() icon[N("SetBrushTintColor")](icon, { SpecifiedColor = color, ColorUseRule = 0 }) end)
        Invalidate(icon)
    end
end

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
            if valid(tracker) then
                local ok, err = pcall(FillExtras, tracker, true)
                if not ok then log("error: %s", tostring(err)) end
            end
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
        local ok, err = pcall(FillExtras, tracker)
        if not ok then log("error: %s", tostring(err)) end
    end)
end

-- The save fills QuestLog after the map loads, and the game does not call InitTracker for that. A tracker built
-- before the fill kept showing no quests, so the tracked quests are compared on a timer. A change the game
-- reports through InitTracker has already updated the stored signature by the time this looks.
local HookZoneMap
local function WatchQuestLog()
    -- The zone map class is loaded when the map is first built, so its hook is retried here.
    if Config.ZoneMapMarkers then HookZoneMap() end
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

-- Zone map quest markers ---------------------------------------------------------------------------------
-- WBP_ZoneMap.InitQuestMarker loops over its QuestMarkers array and shows marker i for tracked quest i, with
-- QuestCircles[i] as that quest's location circle. Construct fills both arrays from 3 designer widgets
-- (QuestMarker, QuestMarker_1, QuestMarker_2 and 3 Image_QuestLocationCircle), so only 3 quests got a marker.
-- Extra markers and circles are cloned from the last designer pair, appended to the arrays, and InitQuestMarker
-- runs again to place them.

local zoneAppendFailed = false
local function CloneIntoParent(template, clone)
    local parent = try(function() return template:GetParent() end)
    if not valid(parent) then return false end
    local slot = try(function() return parent:AddChildToOverlay(clone) end)
    local from = try(function() return template.Slot end)
    if slot and valid(from) then
        for _, prop in ipairs({ "HorizontalAlignment", "VerticalAlignment", "Padding" }) do
            pcall(function() slot[prop] = from[prop] end)
        end
    end
    return slot ~= nil
end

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
        if not (CloneIntoParent(tm, marker) and CloneIntoParent(tc, circle)) then log("could not place zone map marker %d", n) break end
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
    if not Config.QuestColors or not valid(zone) or not IsRuntimeInstance(zone) then return end
    local comp = PlayerComponentFor(zone)
    local markers = try(function() return zone[N("ZoneQuestMarkers")] end)
    if not valid(comp) or not markers then return end
    local tracked = TrackedQuests(comp)
    AssignColors(tracked)
    for i, q in ipairs(tracked) do
        local marker = try(function() return markers[i] end)
        local icon = valid(marker) and try(function() return marker[N("MarkerIcon")] end)
        local color = ColorOf(q.id)
        -- The designer set the chalice brush on the 3 built-in markers only. A created marker has a blank brush and draws a square.
        local first = i > 1 and try(function() return markers[1][N("MarkerIcon")] end)
        if valid(icon) and valid(first) and not valid(try(function() return icon.Brush.ResourceObject end)) then
            pcall(function() icon.Brush = first.Brush end)
        end
        if valid(icon) and color then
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
        local painted, err = pcall(ColorZoneMarkers, zone)
        if not painted then log("error: %s", tostring(err)) end
    end)
end

local zoneHooked = false
function HookZoneMap()
    if zoneHooked then return end
    local function cb(ctx) ScheduleZoneFill(try(function() return ctx:get() end)) end
    zoneHooked = pcall(function() RegisterHook(N("ZoneMapClassPath") .. ":" .. N("InitQuestMarker"), cb, cb) end)
    if zoneHooked then log("zone map hook registered") end
end

local function FillAllTrackers()
    for _, w in ipairs(FindAllOf(N("TrackerClass")) or {}) do
        if valid(w) and IsRuntimeInstance(w) then ScheduleFill(w) end
    end
end

-- Read-only probe -----------------------------------------------------------------------------------------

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

-- Scroll keys ---------------------------------------------------------------------------------------------

local scrollActions = {
    { dir = -1, action = Config.ScrollUpAction, label = Config.ScrollUpLabel, default = Config.ScrollUpKey },
    { dir = 1, action = Config.ScrollDownAction, label = Config.ScrollDownLabel, default = Config.ScrollDownKey },
}
-- Each action holds a list of chords, { key = "LeftBracket", shift = false, ctrl = false, alt = false }.
local scrollKeys = {}
for _, a in ipairs(scrollActions) do scrollKeys[a.action] = { { key = a.default, shift = false, ctrl = false, alt = false } } end
local keysReadAt, keySource = -math.huge, nil

local function RegisterActions()
    local settings = StaticFindObject(N("InputSettings"))
    if not valid(settings) then log("InputSettings not found") return end
    for _, a in ipairs(scrollActions) do
        local ok, err = pcall(function()
            settings:AddActionMapping({ ActionName = FName(a.action), bShift = false, bCtrl = false, bAlt = false, bCmd = false,
                Key = { KeyName = FName(a.default) } }, true)
        end)
        if not ok then log("action %s failed: %s", a.action, tostring(err)) end
    end
end

-- AutoSettings stores a rebind in InputSettings.ActionMappings. PlayerInput.ActionMappings is not readable in this build.
local function ReadKeys()
    local pc = UEHelpers.GetPlayerController()
    local settings = StaticFindObject(N("InputSettings"))
    local pi = valid(pc) and try(function() return pc.PlayerInput end)
    for _, src in ipairs({
        { "InputSettings", valid(settings) and try(function() return settings.ActionMappings end) },
        { "PlayerInput", valid(pi) and try(function() return pi.ActionMappings end) },
    }) do
        local arr = src[2]
        if arr and type(try(function() return arr.ForEach end)) == "function" then
            local found = {}
            pcall(function()
                arr:ForEach(function(_, elem)
                    local m = elem:get()
                    local action = try(function() return m.ActionName:ToString() end)
                    local key = try(function() return m.Key.KeyName:ToString() end)
                    if scrollKeys[action] and key then
                        local list = found[action] or {}
                        found[action] = list
                        list[#list + 1] = { key = key, shift = try(function() return m.bShift end) == true,
                            ctrl = try(function() return m.bCtrl end) == true, alt = try(function() return m.bAlt end) == true }
                    end
                end)
            end)
            if keySource ~= src[1] then keySource = src[1] log("scroll keys read from %s", src[1]) end
            for action, list in pairs(found) do scrollKeys[action] = list end
            return
        end
    end
    if keySource ~= "none" then keySource = "none" log("no readable action mapping list, keeping the default scroll keys") end
end

-- True when the real key is down, or the test driver holds it down.
local function KeyDown(pc, keyName)
    if try(function() return pc:IsInputKeyDown({ KeyName = FName(keyName) }) end) then return true end
    local held = try(function() return ModRef:GetSharedVariable("SNMAS.test.keys") end)
    for k in tostring(held or ""):gmatch("[^,]+") do
        if k == keyName then return true end
    end
    return false
end

-- Shift, Ctrl and Alt must match exactly, so a rebind to a plain key does not also fire with a modifier held.
local function ChordDown(pc, chord)
    if not KeyDown(pc, chord.key) then return false end
    local function mod(a, b) return KeyDown(pc, a) or KeyDown(pc, b) end
    return mod("LeftShift", "RightShift") == chord.shift and mod("LeftControl", "RightControl") == chord.ctrl
        and mod("LeftAlt", "RightAlt") == chord.alt
end

local wasDown = {}
local function PollKeys()
    local pc = UEHelpers.GetPlayerController()
    if not valid(pc) then return end
    local now = os.clock()
    if now - keysReadAt > Config.KeyRefreshSeconds then
        keysReadAt = now
        ReadKeys()
    end
    for _, a in ipairs(scrollActions) do
        local down = false
        for _, chord in ipairs(scrollKeys[a.action]) do
            if ChordDown(pc, chord) then down = true break end
        end
        if down and not wasDown[a.action] then pcall(ScrollTrackers, a.dir) end
        wasDown[a.action] = down
    end
end

-- Options > Input rows: a copy of the page's own rebind row and StyledActionMapping control, as SNMAS_LoadoutWheel does.
local function FindWidget(w, pred, depth)
    if depth > 14 or not valid(w) then return nil end
    if depth > 0 and pred(w) then return w end
    local tree = try(function() return w.WidgetTree end)
    local inner = valid(tree) and try(function() return tree.RootWidget end)
    if valid(inner) then return FindWidget(inner, pred, depth + 1) end
    for i = 0, (try(function() return w:GetChildrenCount() end) or 0) - 1 do
        local found = FindWidget(try(function() return w:GetChildAt(i) end), pred, depth + 1)
        if found then return found end
    end
    return nil
end

local function ClassIs(wanted) return function(w) return name(try(function() return w:GetClass() end)) == wanted end end

local function AddInputRow(page, action, label)
    local wbl = StaticFindObject(N("WidgetBlueprintLibrary"))
    local sample = FindWidget(page, ClassIs(N("ActionMappingClass")), 0)
    local sampleRow = sample and FindWidget(page, function(w)
        return name(try(function() return w:GetClass() end)) == N("InputRowClass")
            and FindWidget(w, function(x) return x:GetAddress() == sample:GetAddress() end, 0) ~= nil
    end, 0)
    if not (valid(wbl) and sample and sampleRow) then log("input page has no rebind row to copy yet") return false end
    if FindWidget(page, function(w) return try(function() return w.ActionName:ToString() end) == action end, 0) then return true end
    local parent = try(function() return sampleRow:GetParent() end)
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    local row = try(function() return wbl:Create(world, sampleRow:GetClass(), pc) end)
    local ctl = try(function() return wbl:Create(world, sample:GetClass(), pc) end)
    if not (valid(parent) and valid(row) and valid(ctl)) then log("could not create the %s row", action) return false end
    pcall(function() row[N("RowLabelVariable")] = FText(label) end)
    local tb = FindWidget(row, function(w) return name(w) == N("RowLabelText") end, 0)
    if tb then pcall(function() tb:SetText(FText(label)) end) end
    pcall(function() ctl.ActionName = FName(action) end)
    pcall(function() ctl.MappingGroup = sample.MappingGroup end)
    pcall(function() ctl.KeyGroup = sample.KeyGroup end)
    local slotOk = pcall(function() row.Content1:SetContent(ctl) end)
    if not slotOk then
        local ns = FindWidget(row, ClassIs("NamedSlot"), 0)
        slotOk = ns and pcall(function() ns:SetContent(ctl) end)
    end
    pcall(function() parent:AddChild(row) end)
    pcall(function() ctl:UpdateLabel() end)
    -- The row's PreConstruct copies its Label variable over the text when it is first drawn.
    ExecuteInGameThreadAfterFrames(2, function()
        if tb and valid(tb) then pcall(function() tb:SetText(FText(label)) end) end
        if valid(ctl) then pcall(function() ctl:UpdateLabel() end) end
    end)
    log("added input row %s (%s)", label, slotOk and "ok" or "no slot")
    return true
end

-- Returns true once the rows are on a live Input page. The settings UI may not exist yet at startup.
local function AddInputRows()
    local done = false
    for _, page in ipairs(FindAllOf(N("InputPageClass")) or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        if valid(page) and path:find("/Engine/Transient", 1, true) then
            local all = true
            for _, a in ipairs(scrollActions) do all = AddInputRow(page, a.action, a.label) and all end
            done = done or all
        end
    end
    return done
end

-- Wiring --------------------------------------------------------------------------------------------------

local function Delayed(f)
    ExecuteInGameThreadWithDelay(Config.ApplyDelayMs, function()
        local ok, err = pcall(f)
        if not ok then log("error: %s", tostring(err)) end
    end)
end

local hooked = false
local function HookNewTrackers()
    if hooked then return end
    local ok = pcall(function()
        NotifyOnNewObject(TRACKER_CLASS, function(w)
            -- May run outside the game thread, so only schedule work here.
            Delayed(function() ScaleTracker(w) end)
        end)
    end)
    hooked = ok
    log("new-tracker hook %s", ok and "registered" or "failed, relying on map loads")
end

local started = false
LoopInGameThreadWithDelay(2000, function()
    if started then return end
    local found = false
    for _, c in ipairs(FindAllOf(N("ComponentClass")) or {}) do
        if valid(c) and IsRuntimeInstance(c) then found = true break end
    end
    if not found then return end
    started = true
    HookNewTrackers()
    HookInitTracker()
    ScaleAllTrackers()
    FillAllTrackers()
    if Config.ProbeOnStart then pcall(Probe) end
end)

LoopInGameThreadWithDelay(Config.WatchMs, function()
    local ok, err = pcall(WatchQuestLog)
    if not ok then log("error: %s", tostring(err)) end
end)

pcall(function()
    RegisterLoadMapPostHook(function()
        Delayed(function() HookNewTrackers() HookInitTracker() ScaleAllTrackers() FillAllTrackers() end)
    end)
end)

-- The mouse wheel only reaches the tracker while the cursor is shown. These keys scroll it during play.
-- They are actions on the game's Options > Input page, read by polling so a rebind applies without a restart.
LoopInGameThreadWithDelay(Config.KeyPollMs, function() pcall(PollKeys) end)
local rowTries = 0
local rowLoop
rowLoop = LoopInGameThreadWithDelay(Config.InputRowRetryMs, function()
    rowTries = rowTries + 1
    local ok, done = pcall(AddInputRows)
    if (ok and done) or rowTries >= 60 then CancelDelayedAction(rowLoop) end
end)
ExecuteInGameThread(function() pcall(RegisterActions) end)

if Config.ProbeKeyCtrlF1 then
    RegisterKeyBind(Key.F1, { ModifierKey.CONTROL }, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(Probe)
            if not ok then log("probe error: %s", tostring(err)) end
        end)
    end)
end

log("loaded (scale %.2f%s)", Config.TrackerScale, Config.ProbeKeyCtrlF1 and ", Ctrl+F1 probe" or "")
