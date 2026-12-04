-- Mock UE4SS environment for SNMAS_UIScale. Run from the repo root:
--   lua5.4 tests/mock_uiscale.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
local MOD = ROOT .. "/mods/SNMAS_UIScale"
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local SAVE = MOD .. "/uiscale.txt"
os.remove(SAVE)

local binds, frames, delays = {}, {}, {}
Key = setmetatable({}, { __index = function(_, k) return k end })
-- Each simulated press moves the clock on, so the helper's double press guard does not swallow the next one.
local clockOffset, realClock = 0, os.clock
os.clock = function() return realClock() + clockOffset end
function RegisterKeyBind(k, f) binds[k] = function(...) clockOffset = clockOffset + 1 return f(...) end end
function ExecuteInGameThread(f) f() end
function FName(x) return x end
function ExecuteInGameThreadAfterFrames(n, f) frames[#frames + 1] = f end
function ExecuteInGameThreadWithDelay(ms, f) delays[#delays + 1] = f end
function LoadAsset() end
function FText(t) return { text = t } end
local cancelled = {}
function CancelDelayedAction(h) cancelled[h] = true end
local newObjectCbs = {}
function NotifyOnNewObject(path, cb) newObjectCbs[path] = cb end
local hooks = {}
function RegisterHook(path, pre, post) hooks[path] = { pre = pre, post = post } end
local loops, loopMs = {}, {}
function LoopInGameThreadWithDelay(ms, f) loops[#loops + 1] = f loopMs[f] = ms return #loops end

-- A HUD laid out for a 1920x1080-unit canvas, anchored top-left like the game's UI_Player.
local addr = 100
local function Named(name, cls, t)
    addr = addr + 1
    t = t or {}
    local a = addr
    t.valid = true
    t.IsValid = function(s) return s.valid end
    t.GetAddress = function() return a end
    t.GetFName = function() return { ToString = function() return name end } end
    t.GetClass = function() return { GetFName = function() return { ToString = function() return cls end } end } end
    return t
end
local function Slot(pos, size, align)
    local sl = Named("slot", "CanvasPanelSlot", { anchors = { Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } },
        pos = pos, size = size, align = align or { X = 0, Y = 0 } })
    sl.GetAnchors = function(s) return s.anchors end
    sl.SetAnchors = function(s, v) s.anchors = v end
    sl.GetPosition = function(s) return s.pos end
    sl.SetPosition = function(s, v) s.pos = v end
    sl.GetSize = function(s) return s.size end
    sl.GetAlignment = function(s) return s.align end
    sl.GetAutoSize = function() return false end
    return sl
end
HUDKIDS = {
    Named("PlayerBar", "Border", { Slot = Slot({ X = 40, Y = 940 }, { X = 400, Y = 100 }) }),
    Named("Minimap", "Border", { Slot = Slot({ X = 1880, Y = 40 }, { X = 300, Y = 300 }, { X = 1, Y = 0 }) }),
    Named("Clock", "Border", { Slot = Slot({ X = 900, Y = 20 }, { X = 120, Y = 40 }) }),
    Named("Quests", "Border", { Slot = Slot({ X = 20, Y = 200 }, { X = 300, Y = 200 }) }),
}
local rootCanvas = Named("Root", "CanvasPanel", {
    GetChildrenCount = function() return #HUDKIDS end,
    GetChildAt = function(_, i) return HUDKIDS[i + 1] end,
})
-- The game nests the bar one level down: UI_Player_C > CanvasPanel_0 > PlayerUI (full stretch) > its own canvas.
local function Tree(root) return { RootWidget = root, IsValid = function() return true end } end
local playerUISlot = Slot({ X = 0, Y = 0 }, { X = 0, Y = 0 })
playerUISlot.anchors = { Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } }
local playerUI = Named("PlayerUI", "WBP_PlayerUI_C", { Slot = playerUISlot, WidgetTree = Tree(rootCanvas) })
local outer = Named("CanvasPanel_0", "CanvasPanel", {
    GetChildrenCount = function() return 1 end,
    GetChildAt = function() return playerUI end,
})
local hudObj = Named("UI_Player_C_0", "UI_Player_C", { WidgetTree = Tree(outer) })
function FindFirstOf(n) if n == "UI_Player_C" then return hudObj end end
LIVE_PAGES = {}
function FindAllOf(n) if n == "VideoSettingsPage_C" then return LIVE_PAGES end return {} end

SHARED = {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }

local function Obj(props)
    local o = props or {}
    o.valid = o.valid ~= false
    o.IsValid = function(s) return s.valid end
    return o
end

local refreshes, msgs = 0, {}
local settings = Obj({ ApplicationScale = 1.0 })
-- The viewport scale follows ApplicationScale only when STALE is false, to exercise the refresh path.
STALE = false
local viewportScale = 2.0
local world = Obj()
local wll = Obj({ GetViewportScale = function() return viewportScale end, GetViewportSize = function() return { X = 3840, Y = 2160 } end })
local gus = Obj({ ApplyResolutionSettings = function() refreshes = refreshes + 1 viewportScale = 2.0 * settings.ApplicationScale end })
local gusCdo = Obj({ GetGameUserSettings = function() return gus end })
local function NewWidget()
    return Obj({ AddToViewport = function() end, RemoveFromParent = function(s) s.valid = false end,
                 SetErrorMessage = function(_, t, c, d)
                     assert(type(t) == "string" and type(c) == "table" and type(d) == "number", "bad message args")
                     msgs[#msgs + 1] = t
                 end })
end
local MakeRow, MakeSlider
local wbl = Obj({ Create = function(_, w, cls)
    if cls and cls.kind == "row" then return MakeRow() end
    if cls and cls.kind == "slider" then return MakeSlider() end
    return NewWidget()
end })
function StaticFindObject(p)
    if p == "/Script/Engine.Default__UserInterfaceSettings" then return settings end
    if p == "/Script/UMG.Default__WidgetLayoutLibrary" then return wll end
    if p == "/Script/Engine.Default__GameUserSettings" then return gusCdo end
    if p == "/Script/UMG.Default__WidgetBlueprintLibrary" then return wbl end
    if p:find("StyledSliderSetting_C") then return SLIDER_CLASS end
    if p:find("VideoSettingsPage_C") and PAGE_CLASS_LOADED == false then return Obj({ valid = false, IsValid = function() return false end }) end
    if p:find("VideoSettingsPage_C") then return Named("VideoSettingsPage_C", "WidgetBlueprintGeneratedClass") end
    if p:find(":SetErrorMessage") then
        return Obj({ ForEachProperty = function(_, cb)
            for _, prop in ipairs({ { "Message", "StrProperty" }, { "ErrorColorOverride", "StructProperty" }, { "Duration", "FloatProperty" } }) do
                cb({ GetFName = function() return { ToString = function() return prop[1] end } end,
                     GetClass = function() return { GetFName = function() return { ToString = function() return prop[2] end } end } end })
            end
        end })
    end
    return Obj()
end
package.preload.UEHelpers = function()
    return { GetWorld = function() return world end, GetPlayerController = function() return Obj() end }
end

local function RunFrames()
    local fs = frames
    frames = {}
    for _, f in ipairs(fs) do f() end
end
-- Writes to ApplicationScale go through this proxy and update the viewport scale unless STALE is set.
local realSettings = settings
local function SetScale(v)
    realSettings.ApplicationScale = v
    if not STALE then viewportScale = 2.0 * v end
end
settings = setmetatable({}, {
    __index = function(_, k) return realSettings[k] end,
    __newindex = function(_, k, v) if k == "ApplicationScale" then SetScale(v) else realSettings[k] = v end end,
})
settings.IsValid = function() return true end

local function load()
    package.loaded["SNMASCommon"] = nil
    local chunk = assert(loadfile(MOD .. "/Scripts/main.lua"))
    -- debug.getinfo in the mod resolves ROOT from this path.
    chunk()
end

load()
RunFrames()
local function check(cond, msg) if not cond then error("FAIL: " .. msg) end print("ok  " .. msg) end
check(next(binds) == nil, "no key is bound by default")
local realDofile = dofile
function dofile(path)
    local cfg = realDofile(path)
    if path:find("config.lua", 1, true) then cfg.KeyBigger, cfg.KeySmaller, cfg.KeyReset = "PAGE_UP", "PAGE_DOWN", "HOME" end
    return cfg
end
load()
RunFrames()
check(binds.PageUp and binds.PageDown and binds.Home, "keys set in config are bound")
check(math.abs(realSettings.ApplicationScale - 0.8) < 1e-6, "startup applies config scale 0.8")
check(tonumber(SHARED["UIScale.original"]) == 1.0, "original 1.0 kept in shared variable")

binds.PageDown() RunFrames()
check(math.abs(realSettings.ApplicationScale - 0.75) < 1e-6, "PageDown steps to 0.75")
check(msgs[#msgs] == "UI scale 75%", "message shows 75%")
local f = io.open(SAVE) local saved = f:read("l") f:close()
check(saved == "0.75", "scale saved to uiscale.txt")

binds.PageUp() binds.PageUp() RunFrames()
check(math.abs(realSettings.ApplicationScale - 0.85) < 1e-6, "PageUp twice steps to 0.85")

for _ = 1, 30 do binds.PageDown() end RunFrames()
check(math.abs(realSettings.ApplicationScale - 0.4) < 1e-6, "clamped at MinScale 0.4")

-- Hot reload: new Lua state, same engine objects and shared variables.
binds = {}
load() RunFrames()
check(math.abs(realSettings.ApplicationScale - 0.4) < 1e-6, "reload restores saved 0.4")
check(tonumber(SHARED["UIScale.original"]) == 1.0, "reload keeps original 1.0, not the modded value")

-- An earlier version stored the original as a number.
binds = {}
SHARED["UIScale.original"] = 1.0
load() RunFrames()
check(SHARED["UIScale.original"] == 1.0 and realSettings.ApplicationScale < 1.0, "reload from an old numeric original keeps it")
binds.Home() RunFrames()
check(math.abs(realSettings.ApplicationScale - 1.0) < 1e-6, "reset after an old numeric original restores 1.0")
binds = {}
load() RunFrames()

STALE = true
binds.PageUp() RunFrames()
check(refreshes == 1, "stale viewport scale triggers one layout refresh")
STALE = false

for _, f in ipairs(loops) do f() end
local bar, mm, clock, quests = HUDKIDS[1].Slot, HUDKIDS[2].Slot, HUDKIDS[3].Slot, HUDKIDS[4].Slot
check(bar.anchors.Minimum.X == 0 and bar.anchors.Minimum.Y == 1 and math.abs(bar.pos.Y - (940 - 1080)) < 1e-3, "health bar re-anchored bottom-left, same distance from bottom")
check(mm.anchors.Minimum.X == 1 and mm.anchors.Minimum.Y == 0 and math.abs(mm.pos.X - (1880 - 1920)) < 1e-3, "minimap re-anchored top-right")
check(clock.anchors.Minimum.X == 0.5 and math.abs(clock.pos.X - (900 - 960)) < 1e-3, "clock re-anchored top-center")
check(quests.anchors.Minimum.X == 0 and quests.anchors.Minimum.Y == 0 and quests.pos.Y == 200, "top-left part left alone")
local before = bar.pos.Y
for _, f in ipairs(loops) do f() end
check(bar.pos.Y == before, "second pass does not move anything again")
binds.Home() RunFrames()
check(math.abs(realSettings.ApplicationScale - 1.0) < 1e-6, "Home resets to original 1.0")
check(io.open(SAVE) == nil, "reset removes uiscale.txt")
check(msgs[#msgs] == "UI scale reset to 100%", "reset message")
-- Settings slider: a Video settings page with one SettingRow in a VerticalBox.
SLIDER_CLASS = Obj({ kind = "slider" })
local ROW_CLASS = Named("SettingRow_C", "Class", { kind = "row" })
local created = {}
local box
-- The real row: Overlay_0/HorizontalBox_3 with a LabelText TextBlock and a ContentSize SizeBox holding the
-- SettingContent NamedSlot.
local function RowTree(labelText, minWidth, content)
    local tb = Named("LabelText", "TextBlock", { txt = labelText })
    tb.SetText = function(s, t) s.txt = t.text end
    tb.GetText = function(s) return { ToString = function() return s.txt end } end
    local slotW = Named("SettingContent", "NamedSlot", { content = content })
    slotW.SetContent = function(s, c) s.content = c end
    slotW.GetChildrenCount = function(s) return s.content and 1 or 0 end
    slotW.GetChildAt = function(s) return s.content end
    local cs = Named("ContentSize", "SizeBox", { MinDesiredWidth = minWidth })
    cs.SetMinDesiredWidth = function(s, v) s.MinDesiredWidth = v end
    cs.GetChildrenCount = function() return 1 end
    cs.GetChildAt = function() return slotW end
    local hb = Named("HorizontalBox_3", "HorizontalBox")
    hb.GetChildrenCount = function() return 2 end
    hb.GetChildAt = function(_, i) if i == 0 then return tb end return cs end
    return hb, tb, cs, slotW
end
local function RemovableRow(r)
    r.RemoveFromParent = function(s)
        for i, k in ipairs(box.kids) do if k == s then table.remove(box.kids, i) break end end
    end
    return r
end
function MakeRow()
    local hb, tb, cs, slotW = RowTree("SETTING LABEL", 0, nil)
    local r = RemovableRow(Named("SettingRow_new", "SettingRow_C", { SettingContent = slotW, WidgetTree = Tree(hb) }))
    r.labelTB, r.cs = tb, cs
    created.row = r
    return r
end
function MakeSlider()
    local inner = Obj({ value = 0, step = nil, captured = false, focused = false })
    inner.GetValue = function(s) return s.value end
    inner.SetValue = function(s, v) s.value = v end
    inner.SetStepSize = function(s, v) s.step = v end
    inner.HasMouseCapture = function(s) return s.captured end
    inner.HasAnyUserFocus = function(s) return s.focused end
    local label = Obj({ SetText = function(s, t) s.text = t.text end })
    local sl = Named("StyledSliderSetting_new", "StyledSliderSetting_C", { Slider = inner, TextLabel = label })
    created.slider = sl
    return sl
end
local nativeSlider = Named("StyledSliderSetting_C_5", "StyledSliderSetting_C")
local nativeTree = RowTree("GAMMA", 200, nativeSlider)
local existingRow = RemovableRow(Named("SettingRow_GAMMA", "SettingRow_C", { WidgetTree = Tree(nativeTree),
    GetParent = function() return box end }))
existingRow.GetClass = function() return ROW_CLASS end
box = Named("VerticalBox_0", "VerticalBox", { kids = { existingRow } })
box.GetChildrenCount = function(s) return #s.kids end
box.GetChildAt = function(s, i) return s.kids[i + 1] end
box.GetChildIndex = function(s, c) for i, k in ipairs(s.kids) do if k == c then return i - 1 end end return -1 end
box.InsertChildAt = function(s, i, c) table.insert(s.kids, i + 1, c) end
box.AddChild = function(s, c) s.kids[#s.kids + 1] = c return c end
local page = Named("VideoSettingsPage_C_0", "VideoSettingsPage_C", { WidgetTree = Tree(box),
    GetFullName = function() return "VideoSettingsPage_C /Engine/Transient.GameEngine_0:BP_GameInstance_C_0.SettingsUI_C_0.WidgetTree_0.VideoSettingsPage" end })

local pageCb = newObjectCbs["/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C"]
check(pageCb ~= nil, "registers for the Video settings page")
local loopsBefore = #loops
pageCb(page) RunFrames()
check(#box.kids == 2 and box.kids[1] == created.row, "UI Scale row inserted above the first row")
check(created.row.SettingContent.content == created.slider, "slider placed in the row's NamedSlot")
check(created.row.labelTB.txt == "UI Scale", "row's LabelText TextBlock reads UI Scale")
check(created.row.cs.MinDesiredWidth == 200, "row content min width copied from the native slider row (200)")
local inner, label = created.slider.Slider, created.slider.TextLabel
check(math.abs(inner.value - 0.8) < 1e-6, "slider starts at the current 100% (0.8 of 40..115)")
check(label.text == "100%", "label shows 100%")
local poll = loops[#loops]
check(#loops == loopsBefore + 1, "one poll loop started")

-- AutoSettings resets the unbound slider on first draw. That must not apply.
inner.value = 0 poll()
check(math.abs(realSettings.ApplicationScale - 1.0) < 1e-6 and math.abs(inner.value - 0.8) < 1e-6, "untouched reset is put back, not applied")

-- The native Blueprint writes the raw value on every change. The hook puts the percentage back at once.
local hookPath = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting.StyledSliderSetting_C:"
    .. "BndEvt__StyledSliderSetting_Slider_K2Node_ComponentBoundEvent_0_OnFloatValueChangedEvent__DelegateSignature"
check(hooks[hookPath] ~= nil, "registers a post hook on the slider's value-changed event")
inner.captured = true inner.value = (0.7 - 0.4) / 0.75 label.text = "1"
hooks[hookPath].post({ get = function() return created.slider end })
check(label.text == "70%", "hook replaces the native raw label with 70% mid-drag")
label.text = "1"
hooks[hookPath].post({ get = function() return created.slider end })
check(label.text == "70%", "hook keeps the percentage on every change")
inner.captured = false inner.value = 0.8 poll()

-- Dragging previews but does not apply until release.
inner.captured = true inner.value = (0.6 - 0.4) / 0.75 poll()
check(math.abs(realSettings.ApplicationScale - 1.0) < 1e-6 and label.text == "60%", "drag previews 60% without applying")
inner.captured = false poll()
check(math.abs(realSettings.ApplicationScale - 0.6) < 1e-6, "release applies 60%")
local f2 = io.open(SAVE) local saved2 = f2:read("l") f2:close()
check(saved2 == "0.60", "slider choice saved")

-- Values snap to 5% steps and the range ends at 40% and 115%.
inner.focused = true inner.value = (0.83 - 0.4) / 0.75 poll()
check(math.abs(realSettings.ApplicationScale - 0.85) < 1e-6, "focused change snaps 83% to 85%")
inner.value = 1 poll()
check(math.abs(realSettings.ApplicationScale - 1.15) < 1e-6 and label.text == "115%", "slider end is 115%")
inner.value = 0 poll()
check(math.abs(realSettings.ApplicationScale - 0.4) < 1e-6 and label.text == "40%", "slider start is 40%")
inner.focused = false

-- Hot reload: the page already holds the row. The new Lua state finds the live page and reuses the row.
local template = Named("VideoSettingsPage", "VideoSettingsPage_C", { WidgetTree = Tree(box),
    GetFullName = function() return "VideoSettingsPage_C /Game/UI/OptionsMenu/SettingsUI.SettingsUI_C:WidgetTree.VideoSettingsPage" end })
LIVE_PAGES = { page, template }
binds = {}
load() RunFrames()
check(#box.kids == 2 and box.kids[1] == created.row, "reload replaces our row instead of adding a second")
check(created.row.labelTB.txt == "UI Scale", "new row labeled UI Scale")
poll = loops[#loops]
inner, label = created.slider.Slider, created.slider.TextLabel
inner.focused = true inner.value = (0.5 - 0.4) / 0.75 poll() inner.focused = false
check(math.abs(realSettings.ApplicationScale - 0.5) < 1e-6, "rebuilt slider applies 50%")
-- A second notification for the same page in the same Lua state adds nothing.
pageCb(page) RunFrames()
check(#box.kids == 2, "same page gets one row per session")

-- A box without InsertChildAt: rows after the anchor are taken out and put back after ours.
local box2
local function NativeRow(name, label)
    local r = Named(name, "SettingRow_C", { WidgetTree = Tree((RowTree(label, 200, Named("S", "StyledSliderSetting_C")))),
        GetParent = function() return box2 end })
    r.GetClass = function() return ROW_CLASS end
    r.RemoveFromParent = function(self) for i, k in ipairs(box2.kids) do if k == self then table.remove(box2.kids, i) break end end end
    return r
end
local header = Named("Header", "TextBlock")
local fov, gamma = NativeRow("Row_FOV", "FOV"), NativeRow("Row_GAMMA", "GAMMA")
box2 = Named("VerticalBox_1", "VerticalBox", { kids = { header, fov, gamma } })
header.RemoveFromParent = function(self) for i, k in ipairs(box2.kids) do if k == self then table.remove(box2.kids, i) break end end end
box2.GetChildrenCount = function(s) return #s.kids end
box2.GetChildAt = function(s, i) return s.kids[i + 1] end
box2.GetChildIndex = function(s, c) for i, k in ipairs(s.kids) do if k == c then return i - 1 end end return -1 end
box2.AddChild = function(s, c) s.kids[#s.kids + 1] = c return c end
local page2 = Named("VideoSettingsPage_C_1", "VideoSettingsPage_C", { WidgetTree = Tree(box2) })
pageCb(page2) RunFrames()
check(#box2.kids == 4 and box2.kids[1] == header and box2.kids[2] == created.row and box2.kids[3] == fov and box2.kids[4] == gamma,
    "without InsertChildAt the row still lands above the first setting row")

-- Keys change the scale while the page is open: the slider follows.
binds.PageUp() RunFrames() poll()
check(math.abs(inner.value - (0.55 - 0.4) / 0.75) < 1e-6 and label.text == "55%", "slider follows PageUp to 55%")

-- Closing the page stops the loop.
page.valid = false poll()
check(next(cancelled) ~= nil, "poll loop cancelled when the page closes")
-- Cold start: the settings page class is not loaded yet, then the game loads it. The row is added once.
page.valid = true
box.kids = { existingRow }
LIVE_PAGES = {}
newObjectCbs = {}
PAGE_CLASS_LOADED = false
local loopsBeforeCold = #loops
load() RunFrames()
local retry
for i = loopsBeforeCold + 1, #loops do if loopMs[loops[i]] == 3000 then retry = loops[i] end end
check(retry ~= nil, "class missing at startup: a retry loop is started")
check(newObjectCbs["/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C"] == nil, "nothing registered while the class is missing")
local function countCancelled() local n = 0 for _ in pairs(cancelled) do n = n + 1 end return n end
local c0 = countCancelled()
for _ = 1, 500 do retry() end
check(countCancelled() == c0 and #box.kids == 1, "still no row, and no give-up, after 500 retries while the class is missing")
PAGE_CLASS_LOADED = true
LIVE_PAGES = { page }
local cancelledBefore = 0
for _ in pairs(cancelled) do cancelledBefore = cancelledBefore + 1 end
retry() RunFrames()
local cancelledAfter = 0
for _ in pairs(cancelled) do cancelledAfter = cancelledAfter + 1 end
check(newObjectCbs["/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C"] ~= nil, "class loaded later: registers for new pages")
check(#box.kids == 2 and box.kids[1] == created.row, "class loaded later: the row is added to the live page")
check(cancelledAfter == cancelledBefore + 1, "the retry loop stops once the class is found")
newObjectCbs["/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C"](page) RunFrames()
check(#box.kids == 2, "the row is added once")
PAGE_CLASS_LOADED = nil

os.remove(SAVE)
print("all UIScale checks passed")
