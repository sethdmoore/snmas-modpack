-- Offline test for mods/SNMAS_QuestTracker. Run: lua5.4 tests/mock_questtracker.lua mods/SNMAS_QuestTracker/Scripts/main.lua
local mainPath = arg[1]

local delayed, loops, binds, notify, maphook, hooks = {}, {}, {}, nil, nil, {}
Key = setmetatable({}, { __index = function(_, k) return k end })
ModifierKey = { CONTROL = "CONTROL" }
function RegisterKeyBind(k, a, b) binds[k] = b or a end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(ms, f) delayed[#delayed + 1] = f end
local loopMs, cancelled = {}, {}
function LoopInGameThreadWithDelay(ms, f) loops[#loops + 1] = f loopMs[f] = ms return #loops end
function CancelDelayedAction(h) cancelled[h] = true end
function ExecuteInGameThreadAfterFrames(_, f) f() end
local function loopAt(ms)
    for i = #loops, 1, -1 do if loopMs[loops[i]] == ms then return loops[i], i end end
end
local SHARED = {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function NotifyOnNewObject(path, f) notify = { path = path, f = f } end
function RegisterLoadMapPostHook(f) maphook = f end
function RegisterHook(path, pre, post) hooks[path] = { pre = pre, post = post } end
local function runDelayed()
    local d = delayed
    delayed = {}
    for _, f in ipairs(d) do f() end
end

local Types = {}
for _, t in ipairs({ "BoolProperty", "IntProperty", "FloatProperty", "ByteProperty", "NameProperty", "StrProperty",
    "TextProperty", "EnumProperty", "ArrayProperty", "ObjectProperty", "StructProperty" }) do Types[t] = t end
PropertyTypes = Types

function FName(s) return { ToString = function() return s end } end
local function Prop(n, t)
    return {
        IsA = function(_, x) return x == t end,
        GetFName = function() return FName(n) end,
        GetClass = function() return { GetFName = function() return FName(t) end } end,
    }
end
local function Class(n, props)
    return { IsValid = function() return true end, GetFName = function() return FName(n) end,
        ForEachProperty = function(_, cb) for _, p in ipairs(props or {}) do if cb(p) then break end end end }
end
local nextAddr = 1
local function Obj(cls, full, fields)
    local o = fields or {}
    o._valid = true
    o._addr = nextAddr
    nextAddr = nextAddr + 1
    o.IsValid = function(s) return s._valid end
    o.GetAddress = function(s) return s._addr end
    o.GetFullName = function() return full end
    o.GetClass = function() return cls end
    o.GetFName = function() return FName(full:match("[%.:]([^%.:]+)$") or full) end
    return o
end
local function TArray(t) return setmetatable({ GetArrayNum = function() return #t end }, { __index = function(_, k) return t[k] end }) end

-- Quest log, shaped like ST_QuestInventoryp in the live probe.
local QF, PF, TF = "Quest_26_6C0A", "Part_28_DDDC", "Tags_31_A1BA"
local questStruct = Class("ST_QuestInventoryp", { Prop(QF, "NameProperty"), Prop(PF, "NameProperty"), Prop("TimeStamp_11", "StructProperty"), Prop(TF, "StructProperty") })
local logProp = Prop("QuestLog", "ArrayProperty")
logProp.GetInner = function() return { GetStruct = function() return questStruct end } end
local quests = {}
local function Quest(id, part, tracked)
    local tags = {}
    if tracked then tags[1] = { TagName = FName("Quest.Tracked") } end
    tags[#tags + 1] = { TagName = FName("Quest.Other") }
    return { [QF] = FName(id), [PF] = FName(part), [TF] = { GameplayTags = TArray(tags) } }
end
local function SetQuests(tracked)
    for i = #quests, 1, -1 do quests[i] = nil end
    for i = 1, 8 do quests[i] = Quest("Q" .. i, "P" .. i, tracked[i] or false) end
end
SetQuests({ true, true, false, true, true, true, true, false })

local controller = Obj(Class("BP_PlayerController_C"), "BP_PlayerController_C /Game/Maps/Tirawyn.Tirawyn:PersistentLevel.BP_PlayerController_C_1")
local compClass = Class("C_PlayerComponent_C", { logProp, Prop("Health", "IntProperty") })
local comp = Obj(compClass, "C_PlayerComponent_C /Game/Maps/Tirawyn.Tirawyn:PersistentLevel.BP_PlayerController_C_1.C_PlayerComponent",
    { QuestLog = TArray(quests), GetOwner = function() return controller end, GetIsReplicated = function() return true end })
local otherComp = Obj(compClass, "C_PlayerComponent_C /Game/Maps/Tirawyn.Tirawyn:PersistentLevel.BP_PlayerController_C_9.C_PlayerComponent",
    { QuestLog = TArray({}), GetOwner = function() return Obj(Class("BP_PlayerController_C"), "other") end })

local entryClass = Class("QuestTrackerEntry_C")
local function Entry(full)
    local info = Obj(Class("RichTextBlock"), full .. ".Info", { DefaultTextStyleOverride = {
        Font = { Size = 16, Family = "chinese_rocks" }, ColorAndOpacity = "trackerColor", ShadowOffset = { X = 1, Y = 1 }, ShadowColorAndOpacity = "shadow" },
        TextStyleSet = "questStyles", DecoratorClasses = "questDecorators", OverrideDefaultStyle = true })
    local e = Obj(entryClass, full, { vis = 0, Slot = { Padding = { Top = 4, Bottom = 0 } }, height = 50,
        WidgetTree = { RootWidget = info } })
    e.ChaliceIcon = Obj(Class("Image"), full .. ".ChaliceIcon", {
        SetBrushTintColor = function(s, c) s.tint = c.SpecifiedColor end,
        InvalidateLayoutAndVolatility = function() end })
    e.GetDesiredSize = function(s) return { X = 300, Y = s.height } end
    e.GetVisibility = function(s) return s.vis end
    -- Slate global invalidation: a widget repaints only when it is invalidated, and SetVisibility only
    -- invalidates when the value changes.
    e.dirty = true
    e.SetVisibility = function(s, v) if s.vis ~= v then s.dirty = false end s.vis = v end
    e.InvalidateLayoutAndVolatility = function(s) s.dirty = false end
    e.InitTrackerParts = function(s, quest, part)
        s.dirty = true
        s.QuestID = quest
        s.shownPart = part:ToString()
        s.calls = (s.calls or 0) + 1
    end
    return e
end

local trackerClass = Class("QuestTracker_C")
local GameInitTracker
local function Tracker(full)
    local w = Obj(trackerClass, full)
    w.SetRenderScale = function(s, v) s.scale = v.X end
    w.SetRenderTransformPivot = function(s, v) s.pivot = v end
    w.GetOwningPlayer = function() return controller end
    w.InvalidateLayoutAndVolatility = function(s) s.invalidated = (s.invalidated or 0) + 1 end
    local children = {}
    for i = 1, 3 do children[i] = Entry(full .. ".QuestTrackerEntry_" .. i) end
    w.base = { children[1], children[2], children[3] }
    local box = Obj(Class("VerticalBox"), full .. ".VerticalBox_79", {
        GetChildrenCount = function() return #children end,
        GetChildAt = function(_, i) return children[i + 1] end,
        AddChildToVerticalBox = function(_, c)
            children[#children + 1] = c
            return { SetPadding = function(s, p) c.padding = p end }
        end,
        ForceLayoutPrepass = function() end,
        InvalidateLayoutAndVolatility = function() for _, c in ipairs(children) do c.dirty = false end end,
    })
    w.children = children
    w.box = box
    w.InitTracker = function(s) s.initCalls = (s.initCalls or 0) + 1 GameInitTracker(s) end
    local sizer = Obj(Class("SizeBox"), full .. ".SizeBox_73", { content = box })
    box.parent = sizer
    sizer.GetContent = function(s) return s.content end
    sizer.SetContent = function(s, c) s.content = c c.parent = s end
    sizer.SetMaxDesiredHeight = function(s, h) s.MaxDesiredHeight = h end
    sizer.ClearMaxDesiredHeight = function(s) s.MaxDesiredHeight = nil end
    sizer.GetChildrenCount = nil
    w.sizer = sizer
    w.WidgetTree = Obj(Class("WidgetTree"), full .. ".WidgetTree", { RootWidget = sizer })
    return w
end
-- What InitTracker does in the game: fill the 3 built-in entries in quest log order, collapse the rest.
function GameInitTracker(w)
    local n = 0
    for _, q in ipairs(quests) do
        local tracked = q[TF].GameplayTags[1].TagName:ToString() == "Quest.Tracked"
        if tracked and n < 3 then
            n = n + 1
            w.base[n]:InitTrackerParts(q[QF], q[PF])
            w.base[n].ChaliceIcon.tint = ({ { R = 1, G = 0.1222, B = 0.0824, A = 1 }, { R = 1, G = 0.6679, B = 0.0662, A = 1 },
                { R = 0.1456, G = 0.3592, B = 1, A = 1 } })[n]
            w.base[n].vis = 0
            w.base[n].dirty = false
        end
    end
    for i = n + 1, 3 do w.base[i].vis = 1 end
    local h = hooks["/Game/Moz/Journal/QuestLog/Tracker/QuestTracker.QuestTracker_C:InitTracker"]
    local ctx = { get = function() return w end }
    if h then h.pre(ctx) h.post(ctx) end
end

local live = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_0.WidgetTree.QuestTracker")
local template = Tracker("QuestTracker_C /Game/UI/HUD.HUD_C:WidgetTree.QuestTracker")
local trackers = { live, template }

local created = 0
local inputSettings, inputPage, MakeRow, NewMarker
local wbl = Obj(Class("WidgetBlueprintLibrary"), "WidgetBlueprintLibrary /Script/UMG.Default__WidgetBlueprintLibrary", {
    Create = function(_, ctx, cls, pc)
        if cls and cls.GetFName and cls:GetFName():ToString() == "MapMarker_C" then return NewMarker() end
        if cls and cls.GetFName and cls:GetFName():ToString() == "InputRow_C" then return MakeRow(nil) end
        if cls and cls.GetFName and cls:GetFName():ToString() == "StyledActionMapping_C" then
            return Obj(Class("StyledActionMapping_C"), "StyledActionMapping_C /Engine/Transient.ctl" .. nextAddr,
                { GetChildrenCount = function() return 0 end, UpdateLabel = function(s) s.updated = true end })
        end
        created = created + 1
        return Entry("QuestTrackerEntry_C /Engine/Transient.QuestTrackerEntry_C_" .. (2147466000 + created))
    end,
})
local scrollClass = Class("ScrollBox")
local classes = { ["/Script/UMG.ScrollBox"] = scrollClass, ["/Script/UMG.SizeBox"] = Class("SizeBox"),
    ["/Script/UMG.VerticalBox"] = Class("VerticalBox"), ["/Script/UMG.TextBlock"] = Class("TextBlock"),
    ["/Script/UMG.RichTextBlock"] = Class("RichTextBlock"), ["/Script/UMG.Image"] = Class("Image") }
local constructed = 0
local function Panel(o)
    local kids = {}
    o.AddChild = function(self, c)
        if c.parent then
            if c.parent.content == c then c.parent.content = nil end
            if c.parent.kids then for k, v in ipairs(c.parent.kids) do if v == c then table.remove(c.parent.kids, k) break end end end
        end
        kids[#kids + 1] = c
        c.parent = self
        return { SetHorizontalAlignment = function(sl, a) c.halign = a end }
    end
    o.AddChildToVerticalBox = o.AddChild
    o.kids = kids
    o.GetChildrenCount = function() return #kids end
    o.GetChildAt = function(_, i) return kids[i + 1] end
end
function FText(s) return { text = s } end
function StaticConstructObject(cls, outer)
    local n = cls:GetFName():ToString()
    if n == "ScrollBox" then constructed = constructed + 1 end
    local o = Obj(cls, n .. " /Engine/Transient.obj_" .. nextAddr, { offset = 0 })
    if n == "ScrollBox" or n == "VerticalBox" then Panel(o) end
    if n == "SizeBox" then
        o.GetContent = function(self) return self.content end
        o.SetContent = function(self, c)
            if c.parent and c.parent.kids then for k, v in ipairs(c.parent.kids) do if v == c then table.remove(c.parent.kids, k) end end end
            if c.parent and c.parent.content == c then c.parent.content = nil end
            self.content = c c.parent = self
        end
        o.SetMaxDesiredHeight = function(self, h) self.MaxDesiredHeight = h end
        o.ClearMaxDesiredHeight = function(self) self.MaxDesiredHeight = nil end
    end
    o.GetParent = function(self) return self.parent end
    o.SetScrollbarThickness = function(self, v) self.thickness = v.X end
    o.SetAlwaysShowScrollbar = function(self, v) self.always = v end
    o.SetVisibility = function(self, v) self.vis = v end
    o.GetScrollOffset = function(self) return self.offset end
    o.GetScrollOffsetOfEnd = function() return 128 end
    o.SetScrollOffset = function(self, v) self.offset = v end
    o.SetJustification = function(self, v) self.justify = v end
    o.SetText = function(self, t) self.text = t.text end
    o.RemoveFromParent = function(self)
        local pr = self.parent
        if pr and pr.kids then for k, v in ipairs(pr.kids) do if v == self then table.remove(pr.kids, k) break end end end
        self.parent = nil
    end
    o.SetColorAndOpacity = function(self, c) self.color = c.SpecifiedColor end
    o.SetRenderOpacity = function(self, v) self.opacity = v end
    return o
end
local styleTemplate = Obj(scrollClass, "ScrollBox /Game/Moz/CommonUI/W_ScrollBox_Master.W_ScrollBox_Master_C:WidgetTree.ScrollBox",
    { WidgetStyle = "gameStyle", WidgetBarStyle = "gameBar", ScrollbarPadding = "gamePad" })
function FindAllOf(n)
    if n == "ScrollBox" then return { styleTemplate } end
    if n == "QuestTracker_C" then return trackers end
    if n == "InputSettingsPage_C" then return { inputPage } end
    if n == "C_PlayerComponent_C" then return { otherComp, comp } end
    return {}
end
function StaticFindObject(path)
    if path == "/Script/UMG.Default__WidgetBlueprintLibrary" then return wbl end
    if path == "/Script/Engine.Default__InputSettings" then return inputSettings end
    if classes[path] then return classes[path] end
    if path:find("QuestTrackerEntry_C$") then return entryClass end
    local params = { ["SetTrackedQuest"] = { Prop("Index", "IntProperty") } }
    local fname = path:match(":(.+)$")
    if fname and params[fname] then return Class(fname, params[fname]) end
    return { IsValid = function() return false end }
end
-- Options > Input: a page with one native rebind row, and InputSettings holding the action mappings.
local function Leaf(cls, nm)
    local o = Obj(Class(cls), cls .. " /Engine/Transient.leaf_" .. nextAddr, {})
    o.GetFName = function() return FName(nm or cls) end
    o.SetText = function(self, t) self.text = t.text end
    return o
end
function MakeRow(ctl)
    local label, slot = Leaf("TextBlock", "LabelText"), Obj(Class("NamedSlot"), "NamedSlot /Engine/Transient.slot", {})
    slot.children = {}
    slot.GetChildrenCount = function(s) return #s.children end
    slot.GetChildAt = function(s, i) return s.children[i + 1] end
    slot.SetContent = function(s, c) s.children = { c } end
    if ctl then slot:SetContent(ctl) end
    local rowRoot = Obj(Class("HorizontalBox"), "HorizontalBox /Engine/Transient.hb", {})
    rowRoot.children = { label, slot }
    rowRoot.GetChildrenCount = function(s) return #s.children end
    rowRoot.GetChildAt = function(s, i) return s.children[i + 1] end
    local row = Obj(Class("InputRow_C"), "InputRow_C /Engine/Transient.row", { WidgetTree = { RootWidget = rowRoot, IsValid = function() return true end } })
    row.Content1 = slot
    row.GetParent = function(s) return s.parent end
    return row
end
local sampleCtl = Obj(Class("StyledActionMapping_C"), "StyledActionMapping_C /Engine/Transient.ctl",
    { ActionName = FName("Jump"), MappingGroup = 0, KeyGroup = { TagName = "KeyGroup.KeyboardMouse" },
      GetChildrenCount = function() return 0 end, UpdateLabel = function() end })
local inputList = Obj(Class("VerticalBox"), "VerticalBox /Engine/Transient.inputlist", { children = {} })
inputList.GetChildrenCount = function(s) return #s.children end
inputList.GetChildAt = function(s, i) return s.children[i + 1] end
inputList.AddChild = function(s, c) s.children[#s.children + 1] = c c.parent = s end
do
    local nativeRow = MakeRow(sampleCtl)
    inputList:AddChild(nativeRow)
end
inputPage = Obj(Class("InputSettingsPage_C"), "InputSettingsPage_C /Engine/Transient.GameEngine_0:SettingsUI.InputSettingsPage",
    { WidgetTree = { RootWidget = inputList, IsValid = function() return true end } })
local mappings = {}
inputSettings = Obj(Class("InputSettings"), "InputSettings /Script/Engine.Default__InputSettings", { added = {} })
inputSettings.AddActionMapping = function(s, m)
    s.added[#s.added + 1] = m.ActionName:ToString() .. "=" .. m.Key.KeyName:ToString()
    mappings[#mappings + 1] = { ActionName = m.ActionName, bShift = m.bShift, bCtrl = m.bCtrl, bAlt = m.bAlt, Key = m.Key }
end
inputSettings.ActionMappings = { ForEach = function(_, fn) for i, v in ipairs(mappings) do fn(i, { get = function() return v end }) end end }
local down = {}
controller.IsInputKeyDown = function(_, k) return down[k.KeyName:ToString()] == true end
package.preload.UEHelpers = function() return {
    GetPlayerController = function() return controller end, GetWorld = function() return Obj(Class("World"), "World /Engine/Transient.World") end,
} end

local logs = {}
local realPrint = print
print = function(s) logs[#logs + 1] = s end

assert(loadfile(mainPath))()

local failures = 0
local function check(label, cond)
    realPrint((cond and "ok   " or "FAIL ") .. label)
    if not cond then failures = failures + 1 end
end
local function extrasOf(w)
    local out = {}
    for i = 4, #w.children do out[#out + 1] = w.children[i] end
    return out
end
local function shownIds(w)
    local ids = {}
    for _, c in ipairs(w.children) do
        if c.vis == 0 and c.QuestID and not c.dirty then ids[#ids + 1] = c.QuestID:ToString() end
    end
    return table.concat(ids, ",")
end

-- Startup
GameInitTracker(live)
check("nothing happens before the player component exists", live.scale == nil and #extrasOf(live) == 0)
for _, l in ipairs(loops) do l() end
check("runtime tracker scaled to 1.0", live.scale == 1.0)
check("Blueprint template left alone", template.scale == nil and #extrasOf(template) == 0)
check("InitTracker hook registered", hooks["/Game/Moz/Journal/QuestLog/Tracker/QuestTracker.QuestTracker_C:InitTracker"] ~= nil)
runDelayed()
check("6 tracked quests: 3 built-in + 3 extra entries", #extrasOf(live) == 3)
check("all 6 tracked quests shown once, in quest log order", shownIds(live) == "Q1,Q2,Q4,Q5,Q6,Q7")
check("extras filled with their quest part", (extrasOf(live)[1] or {}).shownPart == "P5")
check("extras get the built-in slot padding", ((extrasOf(live)[1] or {}).padding or {}).Top == 4)

-- Pre and post hook both fire, the fill runs once.
runDelayed()
GameInitTracker(live)
check("both hook callbacks schedule a single fill", #delayed == 1)
runDelayed()
check("refresh reuses the extra widgets", created == 3 and #extrasOf(live) == 3)
check("each extra filled once per refresh", (extrasOf(live)[1] or {}).calls == 2)

-- Untracking two quests collapses one extra.
SetQuests({ true, false, false, true, true, false, true, false })
GameInitTracker(live)
runDelayed()
check("4 tracked: one extra shown, two collapsed", shownIds(live) == "Q1,Q4,Q5,Q7" and (extrasOf(live)[2] or {}).vis == 1 and (extrasOf(live)[3] or {}).vis == 1)

-- No cap by default: every tracked quest is shown, the pool grows.
SetQuests({ true, true, true, true, true, true, true, true })
GameInitTracker(live)
runDelayed()
check("8 tracked with no cap: all 8 shown", shownIds(live) == "Q1,Q2,Q3,Q4,Q5,Q6,Q7,Q8" and created == 5)

-- A tracker freed between the hook and the delayed fill is not touched.
local gone = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_1.WidgetTree.QuestTracker")
GameInitTracker(gone)
gone._valid = false
runDelayed()
check("freed tracker gets no extras", #extrasOf(gone) == 0)

-- Scrolling, with 8 tracked quests
local function layoutOf(w)
    local outer = w.sizer.content
    local cap = outer and outer.GetChildAt and outer:GetChildAt(0)
    return outer, cap, cap and cap.content, outer and outer.GetChildAt and outer:GetChildAt(1)
end
local outer, cap, scroll, hint = layoutOf(live)
check("SizeBox_73 holds VerticalBox > [cap SizeBox > ScrollBox, hint]", outer and cap and scroll and scroll:GetClass() == scrollClass and hint)
check("VerticalBox_79 moved into the ScrollBox", scroll and scroll:GetChildAt(0) == live.box)
check("cap fits exactly the first 6 entries (6 x 54)", cap and cap.MaxDesiredHeight == 324)
check("SizeBox_73 itself is not capped", live.sizer.MaxDesiredHeight == nil)
check("scrollbar styled like the game's scroll box", scroll and scroll.WidgetBarStyle == "gameBar" and scroll.WidgetStyle == "gameStyle")
check("thin scrollbar, shown only when needed", scroll and scroll.thickness == 4 and scroll.always == false)
check("hint shown on overflow, right-aligned", hint and hint.vis == 3 and hint.halign == 3 and hint.justify == 2)
check("hint shows only the count", hint and hint.text == "8 tracked")
check("hint is a RichTextBlock", hint and hint:GetClass():GetFName():ToString() == "RichTextBlock")
check("hint copies the objective text style set, decorators and default style",
    hint and hint.TextStyleSet == "questStyles" and hint.DecoratorClasses == "questDecorators" and hint.OverrideDefaultStyle == true
    and hint.DefaultTextStyleOverride and hint.DefaultTextStyleOverride.Font.Size == 16)
check("hint is opaque", hint and hint.opacity == 1)
check("refresh does not wrap twice", constructed == 1)

-- A wrapped entry is taller: the cap follows the real heights.
live.base[2].height = 90
GameInitTracker(live)
runDelayed()
runDelayed()
check("taller entry raises the cap to fit 6", cap and cap.MaxDesiredHeight == 364)

local keyLoop = loopAt(50)
local function press(key)
    down[key] = true keyLoop() down[key] = false keyLoop()
end
check("scroll actions registered with the bracket defaults",
    inputSettings.added[1] == "QuestTrackerScrollUp=LeftBracket" and inputSettings.added[2] == "QuestTrackerScrollDown=RightBracket")
press("RightBracket")
check("] scrolls down one entry", scroll and scroll.offset == 64)
press("RightBracket") press("RightBracket")
check("scrolling stops at the end", scroll and scroll.offset == 128)
press("LeftBracket") press("LeftBracket") press("LeftBracket")
check("scrolling stops at the top", scroll and scroll.offset == 0)
down.RightBracket = true keyLoop() keyLoop() keyLoop()
check("a held key scrolls once", scroll and scroll.offset == 64)
down.RightBracket = false keyLoop()
SHARED["SNMAS.test.keys"] = "RightBracket"
keyLoop() SHARED["SNMAS.test.keys"] = "" keyLoop()
check("the test driver's fake keys scroll", scroll and scroll.offset == 128)
down.LeftShift = true press("LeftBracket") down.LeftShift = false
check("an extra modifier does not match the plain key", scroll and scroll.offset == 128)

-- Rebinding on the Options > Input page: scroll up becomes Ctrl+K, read by polling with no restart.
for i = #mappings, 1, -1 do if mappings[i].ActionName:ToString() == "QuestTrackerScrollUp" then table.remove(mappings, i) end end
mappings[#mappings + 1] = { ActionName = FName("QuestTrackerScrollUp"), bShift = false, bCtrl = true, bAlt = false, Key = { KeyName = FName("K") } }
local realClock = os.clock
os.clock = function() return realClock() + 10 end
keyLoop()
down.LeftControl = true press("K") down.LeftControl = false
check("a rebound chord scrolls", scroll and scroll.offset == 64)
press("LeftBracket")
check("the old default no longer scrolls up", scroll and scroll.offset == 64)
os.clock = realClock
for i = #mappings, 1, -1 do if mappings[i].ActionName:ToString() == "QuestTrackerScrollUp" then table.remove(mappings, i) end end
mappings[#mappings + 1] = { ActionName = FName("QuestTrackerScrollUp"), bShift = false, bCtrl = false, bAlt = false, Key = { KeyName = FName("LeftBracket") } }
os.clock = function() return realClock() + 20 end
keyLoop()
os.clock = realClock
press("LeftBracket") press("LeftBracket")
scroll.offset = 0

-- Options > Input rows
local rowLoopFn = loopAt(5000)
rowLoopFn()
local added = {}
for i = 2, #inputList.children do added[#added + 1] = inputList.children[i] end
check("two rebind rows added after the native one", #added == 2)
local upCtl = added[1] and added[1].Content1.children[1]
check("scroll up row is bound to its action with the native key group",
    upCtl and upCtl.ActionName:ToString() == "QuestTrackerScrollUp" and upCtl.KeyGroup.TagName == "KeyGroup.KeyboardMouse")
check("row labels", added[1] and added[1].Label.text == "Scroll quests up" and added[2] and added[2].Label.text == "Scroll quests down" and added[1].WidgetTree.RootWidget.children[1].text == "Scroll quests up")
rowLoopFn()
check("rows are not added twice", #inputList.children == 3)

-- 5 tracked: everything fits, no cap and no hint.
SetQuests({ true, true, true, true, true, false, false, false })
GameInitTracker(live)
runDelayed()
runDelayed()
check("5 tracked: cap cleared", cap and cap.MaxDesiredHeight == nil)
check("5 tracked: hint shows the count only", hint and hint.vis == 3 and hint.text == "5 tracked")
SetQuests({ true, true, true, false, false, false, false, false })
GameInitTracker(live)
runDelayed()
runDelayed()
check("3 tracked: hint hidden", hint and hint.vis == 1)
SetQuests({ true, true, true, true, true, true, true, true })
GameInitTracker(live)
runDelayed()
runDelayed()

-- Migration from the earlier layout, where SizeBox_73 held the ScrollBox directly.
local old = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_4.WidgetTree.QuestTracker")
local oldScroll = StaticConstructObject(scrollClass, nil)
oldScroll:AddChild(old.box)
old.sizer:SetContent(oldScroll)
old.sizer.MaxDesiredHeight = 384
local made = constructed
GameInitTracker(old)
runDelayed()
local _, ocap, oscroll = layoutOf(old)
check("old layout migrated: same ScrollBox reused under the cap", oscroll == oldScroll and constructed == made)
check("old fixed 384 cap removed from SizeBox_73", old.sizer.MaxDesiredHeight == nil)

-- New tracker after respawn: scaled, and filled when its InitTracker runs.
local fresh = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_3.WidgetTree.QuestTracker")
notify.f(fresh)
GameInitTracker(fresh)
runDelayed()
check("respawned tracker scaled, wrapped and filled", fresh.scale == 1.0 and #extrasOf(fresh) == 5 and select(3, layoutOf(fresh)) ~= nil)

-- Probe
local probeFile
for _, l in ipairs(logs) do probeFile = probeFile or l:match("probe written to (%S+)") end
check("probe ran at startup", probeFile ~= nil)
if probeFile then os.remove(probeFile) end

-- A hint left by an earlier version is a TextBlock. The reload swaps it for the RichTextBlock.
do
    local o = select(1, layoutOf(live))
    local oldHint = StaticConstructObject(classes["/Script/UMG.TextBlock"], nil)
    oldHint.parent = o
    o.kids[2].parent = nil
    o.kids[2] = oldHint
end
-- Hot reload: a fresh Lua state finds the earlier runtime entries in the box and reuses them.
local before = created
local beforeCount = #live.children
loops = {}
assert(loadfile(mainPath))()
for _, l in ipairs(loops) do l() end
runDelayed()
GameInitTracker(live)
runDelayed()
check("hot reload adopts earlier extras instead of duplicating them", created == before and #live.children == beforeCount)
check("after reload every tracked quest still shows once", shownIds(live) == "Q1,Q2,Q3,Q4,Q5,Q6,Q7,Q8")
check("after reload the existing scroll area is reused", constructed == 3)
do
    local o = select(1, layoutOf(live))
    local h = o:GetChildAt(1)
    check("hot reload replaces an old TextBlock hint with a RichTextBlock", h and h:GetClass():GetFName():ToString() == "RichTextBlock" and #o.kids == 2)
    check("the replaced hint is right-aligned and shows the count", h and h.halign == 3 and h.text == "8 tracked")
end

-- Map load
live.scale = nil
maphook()
runDelayed()
runDelayed()
check("map load rescales and refills", live.scale == 1.0)

-- A player reported: track quests one at a time on a fresh tracker. Each refresh must paint every tracked quest.
do
    local seq = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_9.WidgetTree.QuestTracker")
    table.insert(trackers, seq)
    SetQuests({})
    runDelayed() runDelayed()
    local want = {}
    for n = 1, 7 do
        local t = {}
        for i = 1, n do t[i] = true end
        SetQuests(t)
        GameInitTracker(seq)
        runDelayed() runDelayed()
        want[#want + 1] = "Q" .. n
        check(string.format("tracking %d quest(s) one by one shows all of them", n), shownIds(seq) == table.concat(want, ","))
    end
    table.remove(trackers)
end

-- A player reported: the tracker is built while the save has not filled QuestLog yet, and the game never calls
-- InitTracker again. The 6 tracked quests must still show.
do
    local late = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_8.WidgetTree.QuestTracker")
    table.insert(trackers, late)
    SetQuests({})
    GameInitTracker(late)
    runDelayed() runDelayed()
    check("empty quest log at build time: no extras", #extrasOf(late) == 0)
    SetQuests({ true, true, true, true, true, true, false, false })
    local watchLoop = loopAt(1000)
    watchLoop()
    runDelayed() runDelayed()
    check("quest log filled late: 6 tracked, all 6 shown", shownIds(late) == "Q1,Q2,Q3,Q4,Q5,Q6" and #extrasOf(late) == 3)
    check("late fill with 6 and VisibleEntries 6: no scroll", select(2, layoutOf(late)).MaxDesiredHeight == nil)
    local calls = late.initCalls
    watchLoop()
    runDelayed()
    check("an unchanged quest log is left alone", late.initCalls == calls)
    table.remove(trackers)
end

-- Zone map: InitQuestMarker shows marker i for tracked quest i, but only 3 designer markers exist. The mod grows
-- the arrays and calls InitQuestMarker again.
do
    local markerClass, hookPath = Class("MapMarker_C"), "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap.WBP_ZoneMap_C:InitQuestMarker"
    local overlay = Obj(Class("Overlay"), "Overlay /Engine/Transient.zone.MapOverlay", { kids = {}, slots = {} })
    overlay.AddChildToOverlay = function(s, c) s.kids[#s.kids + 1] = c c.parent = s
        local slot = { IsValid = function() return true end, SetPadding = function(self, v) self.Padding = v end,
            SetHorizontalAlignment = function(self, v) self.HorizontalAlignment = v end, SetVerticalAlignment = function(self, v) self.VerticalAlignment = v end }
        c.Slot = slot s.slots[#s.slots + 1] = slot return slot end
    local function Marker()
        local m = Obj(markerClass, "MapMarker_C /Engine/Transient.zone.QuestMarker_" .. nextAddr, {})
        m.GetParent = function(s) return s.parent end
        m.SetVisibility = function(s, v) s.vis = v end
        m.Icon = Obj(Class("Image"), "Image /Engine/Transient.zone.Icon_" .. nextAddr, {
            SetColorAndOpacity = function(s, c) s.color = c end, InvalidateLayoutAndVolatility = function() end })
        return m
    end
    function NewMarker() return Marker() end
    local function Image()
        local i = Obj(Class("Image"), "Image /Engine/Transient.zone.Circle_" .. nextAddr,
            { Brush = "circleBrush", ColorAndOpacity = "circleColor", Visibility = 1 })
        i.GetParent = function(s) return s.parent end
        return i
    end
    local function RW(list, growable)
        return setmetatable({ GetArrayNum = function() return #list end }, {
            __index = function(_, k) return list[k] end,
            __newindex = function(_, k, v) if k == #list + 1 and growable then list[k] = v elseif list[k] then list[k] = v else error("oob") end end })
    end
    local function MakeZone(growable)
        local ms, cs = {}, {}
        for n = 1, 3 do
            local m, c = Marker(), Image()
            overlay:AddChildToOverlay(m) m.Slot.HorizontalAlignment = "Left" m.Slot.Padding = { Left = n, Top = 0, Right = 0, Bottom = 0 }
            overlay:AddChildToOverlay(c) c.Slot.HorizontalAlignment = "Left"
            ms[n], cs[n] = m, c
        end
        local z = Obj(Class("WBP_ZoneMap_C"), "WBP_ZoneMap_C /Engine/Transient.GameEngine_0:UI.ZoneMap_" .. nextAddr,
            { QuestMarkers = RW(ms, growable), QuestCircles = RW(cs, growable), WidgetTree = Obj(Class("WidgetTree"), "WidgetTree /Engine/Transient.zt") })
        z.GetOwningPlayer = function() return controller end
        z.ms, z.cs, z.inits = ms, cs, 0
        z.InitQuestMarker = function(self)
            self.inits = self.inits + 1
            local tracked = 0
            for _, q in ipairs(quests) do if q[TF].GameplayTags[1].TagName:ToString() == "Quest.Tracked" then tracked = tracked + 1 end end
            local game = { { R = 1, G = 0.1216, B = 0.0824, A = 1 }, { R = 1, G = 0.6667, B = 0.0627, A = 1 }, { R = 0.1451, G = 0.3569, B = 1, A = 1 } }
            for i, m in ipairs(self.ms) do
                m.vis = i <= tracked and 0 or 2
                m.Icon.color = game[i]
            end
        end
        return z
    end
    SetQuests({ true, true, true, true, true, true, true, false })
    local zone = MakeZone(true)
    local watch0 = loopAt(1000)
    watch0()
    check("zone map hook registered by the watch loop", hooks[hookPath] ~= nil)
    runDelayed() runDelayed()
    zone:InitQuestMarker()
    local h = hooks[hookPath]
    h.pre({ get = function() return zone end }) h.post({ get = function() return zone end })
    check("both hook callbacks schedule a single zone fill", #delayed == 1)
    runDelayed()
    check("7 tracked: markers and circles grown to 7", #zone.ms == 7 and #zone.cs == 7)
    check("InitQuestMarker ran again to place them", zone.inits == 2)
    local shown = 0
    for _, m in ipairs(zone.ms) do if m.vis == 0 then shown = shown + 1 end end
    check("every tracked quest has a visible marker", shown == 7)
    check("clones sit in the template's parent with its alignment", zone.ms[7].parent == overlay and zone.ms[7].Slot.HorizontalAlignment == "Left"
        and zone.ms[7].Slot.Padding.Left == 3 and zone.cs[7].parent == overlay)
    check("circle clones copy the template's brush", zone.cs[7].Brush == "circleBrush" and zone.cs[7].ColorAndOpacity == "circleColor")
    h.post({ get = function() return zone end }) runDelayed()
    check("a second map open adds nothing and does not re-init", #zone.ms == 7 and zone.inits == 2)
    SetQuests({ true, true, true, true, true, true, true, true })
    local watch = watch0
    watch() runDelayed() runDelayed()
    local initsBefore = zone.inits
    h.post({ get = function() return zone end }) runDelayed()
    check("an 8th tracked quest grows the arrays by one", #zone.ms == 8 and #zone.cs == 8 and zone.inits == initsBefore + 1)
    -- Quest colors and new quests --------------------------------------------------------------------------
    local function SetLog(spec)
        for i = #quests, 1, -1 do quests[i] = nil end
        for i, q in ipairs(spec) do quests[i] = Quest(q[1], "P" .. i, q[2]) end
    end
    local function refresh()
        GameInitTracker(live) runDelayed() runDelayed()
        h.post({ get = function() return zone end }) runDelayed() runDelayed()
    end
    local function trophy(id)
        for _, c in ipairs(live.children) do
            if c.vis == 0 and c.QuestID and c.QuestID:ToString() == id then return c.ChaliceIcon.tint end
        end
    end
    local function marker(id)
        local n = 0
        for _, q in ipairs(quests) do
            if q[TF].GameplayTags[1].TagName:ToString() == "Quest.Tracked" then
                n = n + 1
                if q[QF]:ToString() == id then return zone.ms[n].Icon.color end
            end
        end
    end
    local function same(a, b)
        return a and b and math.abs(a.R - b.R) < 1e-4 and math.abs(a.G - b.G) < 1e-4 and math.abs(a.B - b.B) < 1e-4
    end
    local function ids(spec) local o = {} for _, q in ipairs(spec) do o[#o + 1] = q[1] end return o end
    local function allDistinct(list)
        for i = 1, #list do
            for j = i + 1, #list do
                if same(trophy(list[i]), trophy(list[j])) then return false, list[i], list[j] end
            end
        end
        return true
    end
    local function snapshot(list)
        local o = {}
        for _, id in ipairs(list) do o[id] = trophy(id) end
        return o
    end
    local function unchanged(before, list)
        for _, id in ipairs(list) do
            if not same(before[id], trophy(id)) then return false, id end
        end
        return true
    end
    local function bothMatch(list)
        for _, id in ipairs(list) do
            if not same(trophy(id), marker(id)) then return false, id end
        end
        return true
    end

    -- Start from an empty tracker so the slots are free, then track 8 quests one by one.
    local spec = {}
    for i = 1, 8 do spec[i] = { "C" .. i, false } end
    SetLog(spec) refresh()
    local order = {}
    for i = 1, 8 do spec[i][2] = true SetLog(spec) refresh() order[i] = "C" .. i end
    check("quests 1 to 3 keep the game's red, orange and blue",
        same(trophy("C1"), { R = 1, G = 0.1222, B = 0.0824 }) and same(trophy("C2"), { R = 1, G = 0.6679, B = 0.0662 })
        and same(trophy("C3"), { R = 0.1456, G = 0.3592, B = 1 }))
    check("8 tracked quests all have different colors", allDistinct(order))
    check("quests 4 to 6 are bright", (function()
        for i = 4, 6 do local c = trophy("C" .. i) if not c or math.max(c.R, c.G, c.B) < 0.85 then return false end end
        return true end)())
    check("quests 7 and up are darker than the bright ones", (function()
        for i = 7, 8 do local c = trophy("C" .. i) if not c or math.max(c.R, c.G, c.B) > 0.61 then return false end end
        return true end)())
    check("extra entries and built-in entries both carry the color", trophy("C8") ~= nil and trophy("C1") ~= nil)
    check("each marker matches its quest's trophy", bothMatch(order))
    check("shown list is every tracked quest in log order", shownIds(live) == "C1,C2,C3,C4,C5,C6,C7,C8")

    -- Accepting a new quest: the game appends it to the log and tracks it, so it is a ninth tracked quest.
    local before = snapshot(order)
    spec[#spec + 1] = { "C9", true } SetLog(spec) refresh()
    order[#order + 1] = "C9"
    do local ok_, who_ = unchanged(before, { "C1", "C2", "C3", "C4", "C5", "C6", "C7", "C8" }) check("accepting a quest keeps every other color " .. tostring(who_), ok_) end
    check("the new quest is listed and has its own color", shownIds(live):sub(-3) == ",C9" and allDistinct(order))
    check("the new quest's marker matches its trophy", bothMatch(order))
    check("hint counts the new quest", select(4, layoutOf(live)).text == "9 tracked")
    check("markers grew to 9", #zone.ms >= 9)

    -- A new quest while the game refuses to track it (limit pak missing): nothing changes.
    before = snapshot(order)
    spec[#spec + 1] = { "C10", false } SetLog(spec) refresh()
    check("an untracked new quest changes nothing", shownIds(live) == "C1,C2,C3,C4,C5,C6,C7,C8,C9" and unchanged(before, order))

    -- Untracking a built-in quest shifts every position but no color.
    spec[10] = nil
    spec[2][2] = false SetLog(spec) refresh()
    local rest = {}
    for _, id in ipairs(order) do if id ~= "C2" then rest[#rest + 1] = id end end
    check("untracking a quest keeps the others' trophy colors", unchanged(before, rest))
    check("untracking a quest keeps the others' marker colors", (function()
        for _, id in ipairs(rest) do if not same(marker(id), before[id]) then return false end end
        return true end)())
    check("untracked quest leaves the list", shownIds(live) == "C1,C3,C4,C5,C6,C7,C8,C9")

    -- Finishing a tracked quest removes it from the log. Other colors stay.
    before = snapshot(rest)
    table.remove(spec, 1) SetLog(spec) refresh()
    local left = {}
    for _, id in ipairs(rest) do if id ~= "C1" then left[#left + 1] = id end end
    check("finishing a quest keeps the others' colors", unchanged(before, left))
    check("finished quest leaves the list", shownIds(live) == "C3,C4,C5,C6,C7,C8,C9")
    check("hint counts after finishing", select(4, layoutOf(live)).text == "7 tracked")

    -- A new quest takes the freed first color, and the quest tracked again gets its old color back.
    spec[#spec + 1] = { "C11", true } SetLog(spec) refresh()
    left[#left + 1] = "C11"
    check("new quest takes the freed slot and stays distinct", same(trophy("C11"), { R = 1, G = 0.1222, B = 0.0824 }) and allDistinct(left))
    spec[1][2] = true SetLog(spec) refresh()
    check("a quest tracked again gets its old color when it is free", same(trophy("C2"), { R = 1, G = 0.6679, B = 0.0662 }))
    -- Its old slot is taken: it gets a free one and everything stays distinct.
    spec[2][2] = false SetLog(spec) refresh()
    spec[#spec + 1] = { "C12", true } SetLog(spec) refresh()
    spec[2][2] = true SetLog(spec) refresh()
    left = { "C3", "C4", "C5", "C6", "C7", "C8", "C9", "C11", "C12", "C2" }
    check("a re-tracked quest whose slot is taken still gets a distinct color", allDistinct(left))

    -- A tracked quest abandoned without InitTracker: the watch loop repairs the list and colors.
    before = snapshot({ "C4", "C5" })
    for i = #spec, 1, -1 do if spec[i][1] == "C3" then table.remove(spec, i) end end
    SetLog(spec)
    watch0() runDelayed() runDelayed()
    check("abandoning a tracked quest drops it from the list", not shownIds(live):find("C3", 1, true))
    check("abandoning keeps the others' colors", unchanged(before, { "C4", "C5" }))
    check("map markers still match after abandoning", (function()
        h.post({ get = function() return zone end }) runDelayed() runDelayed()
        return bothMatch({ "C4", "C5", "C9", "C11" }) end)())

    -- UE4SS builds that cannot append to a TArray: no error, the 3 designer markers keep working.
    local fixed = MakeZone(false)
    h.post({ get = function() return fixed end }) runDelayed()
    check("an array that cannot grow is left alone", #fixed.ms == 3 and fixed.inits == 0)

    -- Without the quest limit pak the game tracks at most 3 quests. The mod must add nothing then.
    SetLog({ { "D1", true }, { "D2", true }, { "D3", true }, { "D4", false }, { "D5", false } })
    local tracker3 = Tracker("QuestTracker_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_4.WidgetTree.QuestTracker")
    notify.f(tracker3)
    local zone3 = MakeZone(true)
    local createdBefore, logsBefore = created, #logs
    GameInitTracker(tracker3) runDelayed() runDelayed()
    h.post({ get = function() return zone3 end }) runDelayed() runDelayed()
    local problems = 0
    for i = logsBefore + 1, #logs do
        if logs[i]:find("error", 1, true) or logs[i]:find("failed", 1, true) or logs[i]:find("could not", 1, true) then problems = problems + 1 end
    end
    local visible3 = 0
    for _, c in ipairs(tracker3.children) do if c.vis == 0 and c.QuestID then visible3 = visible3 + 1 end end
    local _, _, _, hint3 = layoutOf(tracker3)
    check("3 tracked: all three show once, in log order", shownIds(tracker3) == "D1,D2,D3")
    check("3 tracked: no extra entry is created or left empty", created == createdBefore and #extrasOf(tracker3) == 0 and visible3 == 3)
    check("3 tracked: the hint stays hidden", hint3 and hint3.vis == 1)
    check("3 tracked: the zone map keeps its 3 markers and circles", #zone3.ms == 3 and #zone3.cs == 3 and zone3.inits == 0)
    check("3 tracked: nothing is logged as an error", problems == 0)
    SetLog({ { "D1", true } })
    GameInitTracker(tracker3) runDelayed() runDelayed()
    h.post({ get = function() return zone3 end }) runDelayed() runDelayed()
    check("1 tracked: one entry, still no extras or map growth", shownIds(tracker3) == "D1" and #extrasOf(tracker3) == 0 and #zone3.ms == 3)
end

print = realPrint
if failures > 0 then
    for _, l in ipairs(logs) do print(l) end
    os.exit(1)
end
print("all checks passed")
