-- Mock test for SNMAS_LoadoutWheel. Run from the repo root: lua5.4 tests/mock_loadoutwheel.lua
-- The mod is copied to a temporary folder so loadout-icons.txt is written there.

local function sh(cmd) local p = io.popen(cmd) local out = p:read("*a") p:close() return out end
local tmp = sh("mktemp -d"):gsub("%s+$", "")
sh("cp -r mods/SNMAS_LoadoutWheel " .. tmp .. "/")
local MOD = tmp .. "/SNMAS_LoadoutWheel"

local fails = 0
local function check(cond, msg) print((cond and "ok   " or "FAIL ") .. msg) if not cond then fails = fails + 1 end end

-- Engine mocks ----------------------------------------------------------------------------------------------
local ringParams = {}
local nextAddr = 1000
local function Obj(cls, t)
    t = t or {}
    nextAddr = nextAddr + 1
    t.__addr, t.__cls, t.__valid = nextAddr, cls, true
    t.IsValid = t.IsValid or function(s) return s.__valid end
    t.GetAddress = function(s) return s.__addr end
    t.GetClass = function(s) return { __cls = s.__cls, GetFName = function() return { ToString = function() return s.__cls end } end,
                                      IsValid = function() return true end } end
    t.GetFName = function(s) return { ToString = function() return s.__name or s.__cls end } end
    t.GetFullName = function(s) return s.__full or ("/Engine/Transient.X:" .. s.__cls) end
    return t
end
local function Arr(list)
    return { ForEach = function(_, fn) for i, v in ipairs(list) do fn(i, { get = function() return v end }) end end, list = list }
end
local function Str(s) return { ToString = function() return s end } end
function FName(s) return Str(s) end
function FText(s) return { text = s } end

local loops, handle = {}, 0
function LoopInGameThreadWithDelay(ms, fn) handle = handle + 1 loops[handle] = fn return handle end
function CancelDelayedAction(h) loops[h] = nil end
function ExecuteInGameThread(fn) fn() end
function ExecuteInGameThreadAfterFrames(_, fn) fn() end
local function tick(n) for _ = 1, n or 1 do local cur = {} for h, f in pairs(loops) do cur[#cur + 1] = f end for _, f in ipairs(cur) do f() end end end

-- Panels and widgets
local function Panel(cls)
    local p = Obj(cls, { children = {} })
    p.GetChildrenCount = function(s) return #s.children end
    p.GetChildAt = function(s, i) return s.children[i + 1] end
    p.AddChild = function(s, c) s.children[#s.children + 1] = c c.parent = s return {} end
    p.SetContent = function(s, c) s.children = { c } c.parent = s end
    local slot = function(s, c) s.children[#s.children + 1] = c c.parent = s
        return { SetAnchors = function() end, SetAlignment = function() end, SetAutoSize = function() end, SetZOrder = function() end,
            SetPosition = function(sl, p) sl.pos = p end } end
    p.AddChildToCanvas, p.AddChildToVerticalBox, p.AddChildToHorizontalBox = slot, slot, slot
    p.AddChildToUniformGrid = function(s, c) return slot(s, c) end
    p.GetParent = function(s) return s.parent end
    p.SetVisibility = function(s, v) s.vis = v end
    p.SetBrushColor = function(s, c) s.color = c end
    p.SetRenderScale = function(s, v) s.rscale = v end
    p.SetPadding, p.SetSlotPadding = function() end, function() end
    p.RemoveFromParent = function(s) local pr = s.parent if pr then for i, c in ipairs(pr.children) do if c == s then table.remove(pr.children, i) break end end s.parent = nil end end
    return p
end
local function Leaf(cls)
    local w = Obj(cls)
    w.GetChildrenCount = function() return 0 end
    w.SetText = function(s, t) s.text = t.text end
    w.SetFont = function(s, f) s.Font = f end
    w.Font = { Size = 12 }
    w.SetShadowOffset, w.SetJustification = function() end, function() end
    w.SetVisibility = function(s, v) s.vis = v end
    w.SetBrushFromTexture = function(s, tex) s.tex = tex end
    w.SetBrushSize = function() end
    w.SetBrushFromMaterial = function(s, m) s.mat = m end
    w.GetDynamicMaterial = function(s) return { IsValid = function() return true end, SetScalarParameterValue = function(_, n, v) ringParams[n:ToString()] = v end } end
    w.GetParent = function(s) return s.parent end
    return w
end
local function UserWidget(cls, root)
    local w = Obj(cls)
    w.WidgetTree = Obj("WidgetTree", { RootWidget = root })
    w.GetParent = function(s) return s.parent end
    w.GetChildrenCount = function() return 0 end
    w.SetVisibility = function(s, v) s.vis = v end
    w.GetVisibility = function(s) return s.vis or 0 end
    w.AddToViewport = function() end
    w.RemoveFromParent = function(s)
        local p = s.parent
        if p then for i, c in ipairs(p.children) do if c == s then table.remove(p.children, i) break end end s.parent = nil end
    end
    return w
end

-- Buttons: pressed and hovered are set by the test.
local function Button()
    local b = Panel("Button")
    b.IsPressed = function(s) return s.pressed == true end
    b.IsHovered = function(s) return s.hovered == true end
    b.SetBackgroundColor = function() end
    b.IsVisible = function() return true end
    return b
end

-- Game objects
local loadoutNames = { "Melee", "Mage", "Archer" }
local changed = {}
local comp = Obj("C_PlayerComponent_C", {
    CurrentLoadout = 0,
    GetLoadoutCount = function() return #loadoutNames end,
    ChangeLoadout = function(s, i) changed[#changed + 1] = i s.CurrentLoadout = i end,
})
-- The item id field has a different counter than names.lua knows, as after a game update.
local function Item(id, tag)
    return { ItemID_9_79444A364A2C411A49CD16A4A5525129 = Str(id),
             EquippedSlot_23_DAB9F157474E7D26DB9445897A9BDEDA = { GameplayTags = Arr({ { TagName = Str(tag) } }) } }
end
local loadoutItems = {
    Melee = { Item("Weapon_Fist_Leather", "Item.Equipment.Slot.Hand.Right"), Item("Weapon_Dagger_Wooden", "Item.Equipment.Slot.Hand.Left") },
}
local function LoadoutsArr()
    local l = {}
    for i, n in ipairs(loadoutNames) do
        l[i] = { LoadoutName_14_11EF15D24E0D3AA74D2AB5A2560CDFF5 = Str(n),
                 Loadout_7_5D43275640DA75D03C295FA456F23D26 = Arr(loadoutItems[n] or {}) }
    end
    return Arr(l)
end
comp.NewLoadouts = LoadoutsArr()

-- The bag: 49 items with distinct icons, plus a duplicate of the first. The item id field has the same renamed counter.
local ItemIconsData = dofile(MOD .. "/Scripts/itemicons.lua")
local bagIds, bagIcons, seenIcon = {}, {}, {}
do
    local ids = {}
    for id in pairs(ItemIconsData) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local icon = ItemIconsData[id]
        if #bagIds < 49 and not seenIcon[icon] and id:find("^Weapon_") then seenIcon[icon] = true bagIds[#bagIds + 1] = id bagIcons[icon] = true end
    end
end
local function BagArr(skipIcon)
    local l = {}
    for _, id in ipairs(bagIds) do
        if ItemIconsData[id] ~= skipIcon then l[#l + 1] = { ItemID_9_79444A364A2C411A49CD16A4A5525129 = Str(id) } end
    end
    l[#l + 1] = { ItemID_9_79444A364A2C411A49CD16A4A5525129 = Str(bagIds[1]) }
    return Arr(l)
end
comp.PlayerInventory = BagArr()

local down = {}
local mouseSet, modes, lookIgnored = {}, {}, {}
local mappings = { { ActionName = Str("LoadoutWheel"), Key = { KeyName = Str("G") } },
                   { ActionName = Str("LoadoutIconPicker"), Key = { KeyName = Str("B") } } }
local pc = Obj("BP_PlayerController_C", {
    C_PlayerComponent = comp, bShowMouseCursor = false,
    PlayerInput = Obj("PlayerInput", {}),
    IsInputKeyDown = function(_, key) return down[key.KeyName:ToString()] == true end,
    SetMouseLocation = function(_, x, y) mouseSet[#mouseSet + 1] = { x, y } end,
    SetIgnoreLookInput = function(_, v) lookIgnored[#lookIgnored + 1] = v end,
})
pc.PlayerInput.ActionMappings = Arr(mappings)
local gi = Obj("BP_GameInstance_C", { CharacterName = Str("Tester") })

-- The wheel host: a small game widget whose root the mod replaces with its own canvas.
local created = {}
local viewport = { px = 1920, py = 1080, scale = 1 }
local mouse = { X = 960, Y = 540 }
local function MakeHost()
    local w = UserWidget("WBP_HotSlot_Icon_C", Panel("SizeBox"))
    w.Icon, w.AmountText = Leaf("Image"), Leaf("TextBlock")
    w.ClearIcon = function(s) s.Icon.tex = nil end
    w.SetInputLabel = function(s, l) s.label = l:ToString() end
    w.SetColorAndOpacity = function(s, c) s.tint = c end
    w.SetRenderScale = function(s, v) s.rscale = v end
    return w
end

-- Settings: an Input page with one native rebind row.
local function MakeInputPage()
    local sample = Obj("StyledActionMapping_C", { ActionName = Str("Jump"), MappingGroup = 0, KeyGroup = { TagName = "KeyGroup.KeyboardMouse" },
        GetChildrenCount = function() return 0 end, UpdateLabel = function() end })
    local function MakeRow(ctl)
        local rowRoot = Panel("HorizontalBox")
        local label = Leaf("TextBlock") label.__name = "LabelText"
        local slot1 = Panel("NamedSlot") slot1.__name = "Content1"
        rowRoot:AddChild(label) rowRoot:AddChild(slot1)
        if ctl then slot1:SetContent(ctl) end
        local row = UserWidget("InputRow_C", rowRoot)
        row.Content1, row.LabelTextBlock = slot1, label
        return row
    end
    local list = Panel("VerticalBox")
    list:AddChild(MakeRow(sample))
    local page = UserWidget("InputSettingsPage_C", list)
    page.__full = "/Engine/Transient.GameEngine_0:SettingsUI.InputSettingsPage"
    return page, list, MakeRow, sample
end
local inputPage, inputList, MakeRow, sample = MakeInputPage()

-- Settings: a Gameplay page with one native SettingRow holding a CheckBox.
local function MakeSettingRow(content)
    local rowRoot = Panel("HorizontalBox")
    local label = Leaf("TextBlock") label.__name = "LabelText"
    local slot = Panel("NamedSlot") slot.__name = "SettingContent"
    rowRoot:AddChild(label) rowRoot:AddChild(slot)
    if content then slot:SetContent(content) end
    local row = UserWidget("SettingRow_C", rowRoot)
    row.SettingContent, row.LabelTextBlock = slot, label
    label.GetText = function(s) return Str(s.text or "SETTING LABEL") end
    return row
end
local function MakeCheckBox() return Leaf("CheckBox") end
local nativeBox = MakeCheckBox()
nativeBox.WidgetStyle = { style = "game" }
local gpList = Panel("VerticalBox")
gpList.InsertChildAt = function(s, i, c) table.insert(s.children, i + 1, c) c.parent = s end
gpList.GetChildIndex = function(s, c) for i, k in ipairs(s.children) do if k == c then return i - 1 end end return -1 end
gpList:AddChild(MakeSettingRow(nativeBox))
local gameplayPage = UserWidget("GameplaySettingsPage_C", gpList)
gameplayPage.__full = "/Engine/Transient.GameEngine_0:SettingsUI.GameplaySettingsPage"

SHARED = {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }

-- Library objects
local layout = Obj("WidgetLayoutLibrary", {
    GetViewportSize = function() return { X = viewport.px, Y = viewport.py } end,
    GetViewportScale = function() return viewport.scale end,
    GetMousePositionOnViewport = function() return mouse end,
})
local textures = {}
local inputSettings = Obj("InputSettings", { added = {} })
inputSettings.AddActionMapping = function(s, m) s.added[#s.added + 1] = m.ActionName:ToString() .. "=" .. m.Key.KeyName:ToString() end
local wbl = Obj("WidgetBlueprintLibrary", {
    SetInputMode_GameAndUIEx = function() modes[#modes + 1] = "ui" end,
    SetInputMode_GameOnly = function() modes[#modes + 1] = "game" end,
    Create = function(_, _, cls)
        local name = cls.__cls
        local w
        if name == "WBP_HotSlot_Icon_C" then w = MakeHost()
        elseif name == "InputRow_C" then w = MakeRow(nil)
        elseif name == "SettingRow_C" then w = MakeSettingRow(nil)
        elseif name == "StyledActionMapping_C" then
            w = Obj("StyledActionMapping_C", { GetChildrenCount = function() return 0 end, UpdateLabel = function(s) s.updated = true end })
        else w = Obj(name, { AddToViewport = function() end, SetErrorMessage = function(_, t) LASTMSG = t end }) end
        created[#created + 1] = w
        return w
    end,
})
local itemStruct
function StaticFindObject(path)
    if path == "/Script/UMG.Default__WidgetBlueprintLibrary" then return wbl end
    if path == "/Script/Engine.Default__InputSettings" then return inputSettings end
    if path == "/Script/UMG.Default__WidgetLayoutLibrary" then return layout end
    if path:find("^/Script/UMG%.") then return Obj(path:match("%.(.*)$")) end
    if path:find("M_RadialHotbar") then return Obj("Material") end
    if path == "/Game/Blueprints/Misc/Struct/ST_PlayerInventoryItemvvv.ST_PlayerInventoryItemvvv" then return itemStruct end
    if path:find("WBP_HotSlot_Icon_C") then return Obj("WBP_HotSlot_Icon_C") end
    if path:find("OnScreenErrorMsg_C") then return Obj("OnScreenErrorMsg_C") end
    if path:find("^/Game/Textures/") then textures[path] = textures[path] or Obj("Texture2D", { path = path }) return textures[path] end
    return Obj("Missing", { IsValid = function() return false end })
end
function LoadAsset() end
function StaticConstructObject(cls)
    local n = cls.__cls
    if n == "Button" then return Button() end
    if n == "CheckBox" then local c = MakeCheckBox() c.checked = false
        c.SetIsChecked = function(s, v) s.checked = v end c.IsChecked = function(s) return s.checked end return c end
    if n == "Border" or n == "CanvasPanel" or n == "VerticalBox" or n == "HorizontalBox" or n == "UniformGridPanel" then return Panel(n) end
    return Leaf(n)
end
itemStruct = Obj("UserDefinedStruct", { ForEachProperty = function(_, fn)
    for _, n in ipairs({ "ItemID_9_79444A364A2C411A49CD16A4A5525129", "EquippedSlot_23_DAB9F157474E7D26DB9445897A9BDEDA" }) do
        fn({ GetFName = function() return Str(n) end })
    end
end })

-- The inventory's equipment page with its LOADOUTS box.
local function Named(w, n) w.__name = n return w end
local comboBox = Named(Leaf("ComboBoxString"), "LoadoutsComboBox")
comboBox.Font = { Size = 20 }
local comboSize = Named(Panel("SizeBox"), "SizeBox_4") comboSize:AddChild(comboBox)
local comboRow = Named(Panel("HorizontalBox"), "HorizontalBox_0") comboRow:AddChild(comboSize)
comboRow.InsertChildAt = function(s, i, c) table.insert(s.children, i + 1, c) c.parent = s end
local nameRow = Named(Panel("HorizontalBox"), "HorizontalBox_2")
local titleBox = Named(Panel("SizeBox"), "SizeBox_5")
local loadoutBox = Named(Panel("VerticalBox"), "LoadoutBox")
loadoutBox:AddChild(titleBox) loadoutBox:AddChild(comboRow) loadoutBox:AddChild(nameRow)
local equipPage = UserWidget("U_Equipment_C", loadoutBox)
equipPage.__full = "/Engine/Transient.GameEngine_0:BP_GameInstance_C_0.UI_Player_C_0.WidgetTree.Inventory.WidgetTree.U_Equipment"
function NotifyOnNewObject() end

function FindAllOf(name)
    if name == "U_Equipment_C" then return { equipPage } end
    if name == "InputSettingsPage_C" then return { inputPage } end
    if name == "GameplaySettingsPage_C" then return { gameplayPage } end
    return {}
end

package.preload.UEHelpers = function() return {
    GetPlayerController = function() return pc end, GetWorld = function() return Obj("World") end,
    GetGameInstance = function() return gi end,
} end

package.path = "mods/shared/SNMASCommon/?.lua;" .. package.path

-- Load -------------------------------------------------------------------------------------------------------
local ok, err = pcall(dofile, MOD .. "/Scripts/main.lua")
check(ok, "mod loads " .. tostring(err or ""))
check(#inputSettings.added == 2 and inputSettings.added[1] == "LoadoutWheel=G" and inputSettings.added[2] == "LoadoutIconPicker=B",
    "wheel and picker registered with default keys, loadout slots left unbound")

tick() -- startup: finds the controller, starts polling and the settings rows loop
tick()
local rows = {}
for _, c in ipairs(inputList.children) do rows[#rows + 1] = c end
check(#rows == 12, "eleven input rows added next to the native one (" .. #rows .. ")")
local wheelRow = rows[2]
local ctl = wheelRow and wheelRow.Content1.children[1]
check(ctl and ctl.ActionName and ctl.ActionName:ToString() == "LoadoutWheel", "wheel row's control bound to LoadoutWheel")
check(ctl and ctl.KeyGroup and ctl.KeyGroup.TagName == "KeyGroup.KeyboardMouse", "control copies the native key group")
check(wheelRow and wheelRow.LabelTextBlock.text == "Loadout Wheel", "wheel row label")
tick(3)
check(#inputList.children == 12, "rows are not added twice")

-- Gameplay page toggle
check(#gpList.children == 2, "Edit loadout icons row added to the Gameplay page (" .. #gpList.children .. ")")
local gpRow = gpList.children[2]
check(gpRow and gpRow.LabelTextBlock.text == "Edit loadout icons", "gameplay row label")
local gpBox = gpRow and gpRow.SettingContent.children[1]
check(gpBox and gpBox.checked == true and gpBox.WidgetStyle and gpBox.WidgetStyle.style == "game", "checkbox starts on and copies the game's style")
tick(3)
check(#gpList.children == 2, "gameplay row is not added twice")

-- Open, hover, release ---------------------------------------------------------------------------------------
local function shown(w) return w and (w.vis or 0) ~= 1 end
local function wheelObj() for i = #created, 1, -1 do local c = created[i] if c.__cls == "WBP_HotSlot_Icon_C" and c.WidgetTree.RootWidget.__cls == "CanvasPanel" then return c end end end
local function slotBorders(w) local l = {} for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "WBP_HotSlot_Icon_C" then l[#l + 1] = c end end return l end
local function slotTex(w, i) local b = slotBorders(w)[i] return b and b.Icon.tex end
-- Points the mouse at loadout k of n (0-based, clockwise from the top), or at the center when k is nil.
local function hover(k, n)
    local cx, cy = viewport.px / viewport.scale / 2, viewport.py / viewport.scale / 2
    if k == nil then mouse = { X = cx, Y = cy } return end
    local a = math.rad(-90 + 360 / (n or 3) * k)
    mouse = { X = cx + math.cos(a) * 200, Y = cy + math.sin(a) * 200 }
end
-- Inventory panel: icon, Change icon and Default
check(#loadoutBox.children == 4 and #comboRow.children == 2, "panel got a controls row and the icon button")
local iconBtn = comboRow.children[1]
local btnRow = loadoutBox.children[4]
local changeBtn, resetBtn = btnRow.children[1], btnRow.children[2]
local panelImage = iconBtn.children[1]
check(panelImage.tex and panelImage.tex.path:find("Icons_Dagger_Wooden"), "panel icon is the left-hand item's icon, found through a renamed field")
local function press(b) b.pressed, b.hovered = true, true tick() b.pressed = false tick() b.hovered = false end
local function hostShown() local h = wheelObj() return h and shown(h) end
press(iconBtn)
check(hostShown(), "clicking the icon opens the picker from the inventory")
local ph = wheelObj()
local pickerBorder
for _, c in ipairs(ph.WidgetTree.RootWidget.children) do if c.__cls == "Border" and c.children[1] and c.children[1].__cls == "VerticalBox" then pickerBorder = c end end
check(pickerBorder and pickerBorder.vis == 0, "picker visible")
check(#slotBorders(ph) == 0 or slotBorders(ph)[1].vis == 1, "wheel slots hidden while picking from the inventory")
local pgrid
local function findIn(p, cls) for _, c in ipairs(p.children or {}) do if c.__cls == cls then return c end local f = findIn(c, cls) if f then return f end end end
pgrid = findIn(pickerBorder, "UniformGridPanel")
press(pgrid.children[3])
local pf = io.open(MOD .. "/loadout-icons.txt") local ptxt = pf and pf:read("*a") or "" if pf then pf:close() end
local pchosen = ptxt:match("Tester\tMelee\t([^\t\n]+)\n")
check(pchosen ~= nil, "choosing an icon from the inventory saves it for the active loadout")
tick(2)
check(panelImage.tex and panelImage.tex.path == pchosen, "panel icon shows the chosen icon")
local pnavs = {}
for _, c in ipairs(pickerBorder.children[1].children) do if c.__cls == "HorizontalBox" then pnavs[#pnavs + 1] = c end end
press(pnavs[#pnavs].children[3])
check(not hostShown(), "Close hides the picker and the host")
press(changeBtn)
check(hostShown(), "Change icon button opens the picker too")
press(pnavs[#pnavs].children[3])
press(resetBtn)
local rf = io.open(MOD .. "/loadout-icons.txt") local rtxt = rf and rf:read("*a") or "" if rf then rf:close() end
check(not rtxt:find("Melee", 1, true), "Default removes the saved choice")
check(panelImage.tex and panelImage.tex.path:find("Icons_Dagger_Wooden"), "panel icon is back to the left-hand item")

down.G = true tick()
local w = wheelObj()
check(w and shown(w), "holding G opens the wheel")
check(pc.bShowMouseCursor == true and modes[#modes] == "ui" and lookIgnored[#lookIgnored] == true, "cursor shown, camera locked, UI input mode on open")
check(#mouseSet == 1 and mouseSet[1][1] == 960 and mouseSet[1][2] == 540, "mouse centered on open")
check(w and #slotBorders(w) == 3, "one slot per loadout")
check(slotTex(w, 2) and slotTex(w, 2).path:find("Staff_Elderwood"), "default icon on slot 2")
check(not w.WidgetTree.RootWidget.__hotbar, "wheel has no game hotbar slots in it")
hover(2) tick()
check(ringParams.Segments == 3 and ringParams.CurrentIndex == 2, "ring shows 3 segments with the hovered one lit")
check(slotBorders(w)[3].rscale and slotBorders(w)[3].rscale.X > 1.1 and slotBorders(w)[1].rscale.X == 1, "hovered slot scales up")
check(slotBorders(w)[1].tint and slotBorders(w)[1].tint.R < 1, "current loadout tinted green")
check(slotBorders(w)[1].label == "1", "slot numbers set")
local label
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "TextBlock" then label = c end end
check(label and label.text == "ARCHER", "hovered loadout's name in the center")
down.G = false tick()
check(not shown(w) and pc.bShowMouseCursor == false and modes[#modes] == "game" and lookIgnored[#lookIgnored] == false, "release closes the wheel and restores input")
check(changed[#changed] == 2, "release switches to the hovered loadout")

-- The test driver's faked keys count as held
ModRef:SetSharedVariable("SNMAS.test.keys", "G")
down.G = false tick()
tick()
check(shown(w), "a key held by the test driver opens the wheel")
ModRef:SetSharedVariable("SNMAS.test.keys", "")
hover(nil) tick(2)
check(not shown(w), "releasing the driver key closes it")

-- Second open: same slots, icons still painted, nothing doubled
hover(nil)
down.G = true tick()
check(shown(w) and #slotBorders(w) == 3 and slotTex(w, 2) ~= nil, "second open has 3 slots with icons, none doubled")
hover(2) tick() down.G = false tick()
check(not shown(w), "wheel hidden on release")

-- Releasing on the current loadout does nothing
down.G = true tick() hover(2) tick() down.G = false tick()
check(#changed == 1, "no switch when the hovered loadout is already current")

-- Releasing over the center (no slot) does nothing
down.G = true tick() hover(nil) tick() down.G = false tick()
check(#changed == 1, "no switch without a hovered slot")

-- Another menu owns the cursor
pc.bShowMouseCursor = true
down.G = true tick()
check(not shown(w), "G does nothing while another menu shows the cursor")
down.G = false tick()
pc.bShowMouseCursor = false

-- With the toggle off the picker key does nothing
gpBox.checked = false tick(2)
down.G = true tick() hover(0) tick() down.B = true tick() down.B = false tick()
local pickerShown
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "Border" and c.children[1] and c.children[1].__cls == "VerticalBox" then pickerShown = c end end
check(pickerShown == nil or pickerShown.vis == 1, "picker key ignored while Edit loadout icons is off")
hover(nil) tick()
down.G = false tick()
local fo = io.open(MOD .. "/loadout-icons.txt") local offTxt = fo and fo:read("*a") or "" if fo then fo:close() end
check(offTxt:find("#editicons\t0", 1, true) ~= nil, "toggle state saved")
gpBox.checked = true tick(2)

-- Icon picker -------------------------------------------------------------------------------------------------
down.G = true tick() hover(0) tick()
down.B = true tick()
local border
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "Border" then border = c end end
check(border and border.vis == 0, "B opens the icon picker over the wheel")
down.G = false down.B = false tick()
check(shown(w), "wheel stays open while picking, even after G is released")
local grid
local function find(p, cls) for _, c in ipairs(p.children or {}) do if c.__cls == cls then return c end local f = find(c, cls) if f then return f end end end
grid = find(border, "UniformGridPanel")
check(grid and #grid.children == 40, "40 icon buttons per page (" .. (grid and #grid.children or 0) .. ")")
local b5 = grid.children[5]
b5.pressed, b5.hovered = true, true tick()
b5.pressed = false tick()
local f = io.open(MOD .. "/loadout-icons.txt") local saved = f and f:read("*a") or "" if f then f:close() end
check(saved:find("\nTester\tMelee\t/Game/Textures/UI/Icons/") ~= nil, "click saves the icon for this character and loadout")
local chosen = saved:match("Tester\tMelee\t([^\t\n]+)\n")
check(slotTex(w, 1) and slotTex(w, 1).path == chosen, "wheel shows the new icon right away")
-- Next page, then close without switching
local navs = {}
for _, c in ipairs(border.children[1].children) do if c.__cls == "HorizontalBox" then navs[#navs + 1] = c end end
local nav = navs[#navs]
local nextBtn, closeBtn = nav.children[2], nav.children[3]
local before = grid.children[1].children[1].tex
nextBtn.pressed, nextBtn.hovered = true, true tick() nextBtn.pressed = false tick()
check(grid.children[1].children[1].tex ~= before, "Next shows the next page")
nextBtn.hovered = true
local beforeFlag = grid.children[1].children[1].tex
SHARED["SNMAS.test.click"] = "1" tick()
check(grid.children[1].children[1].tex ~= beforeFlag and SHARED["SNMAS.test.click"] == "", "the driver's shared click flag clicks the hovered button once")
nextBtn.hovered = false
closeBtn.pressed, closeBtn.hovered = true, true tick() closeBtn.pressed = false tick()
check(not shown(w) and #changed == 1, "Close shuts the picker and wheel without switching")

-- Picker source: only items the player has -------------------------------------------------------------------
local function openPickerFor(k, key)
    down[key or "G"] = true tick() hover(k) tick()
    down.B = true tick()
    down[key or "G"], down.B = false, false tick()
end
local function pickerPaths(border)
    local grid = find(border, "UniformGridPanel")
    local navs = {}
    for _, c in ipairs(border.children[1].children) do if c.__cls == "HorizontalBox" then navs[#navs + 1] = c end end
    local nav = navs[#navs]
    local out, order = {}, {}
    for cat = 1, 12 do
        local tab = navs[1].children[cat]
        if tab and tab.vis ~= 1 then
            local tb = tab
            tb.pressed, tb.hovered = true, true tick() tb.pressed = false tick()
            local firstPath
            for _ = 1, 40 do
                local head = grid.children[1].children[1].tex
                if firstPath and head and head.path == firstPath then break end
                firstPath = firstPath or (head and head.path)
                for _, b in ipairs(grid.children) do
                    local tex = b.children[1].tex
                    if b.vis ~= 1 and tex then out[tex.path] = (out[tex.path] or 0) + 1 order[#order + 1] = tex.path end
                end
                nav.children[2].pressed, nav.children[2].hovered = true, true tick() nav.children[2].pressed = false tick()
            end
            tab.hovered = false
        end
    end
    return out, order, nav
end
local function closePicker(nav) nav.children[3].pressed, nav.children[3].hovered = true, true tick() nav.children[3].pressed = false tick() end
local chosenGone = chosen
local chosenId
for id, icon in pairs(ItemIconsData) do if icon == chosenGone then chosenId = id end end
comp.PlayerInventory = BagArr(chosenGone)
local printed = {}
local realPrint = print
print = function(...)
    local line = table.concat({ ... }, " ")
    if line:find("^%[LoadoutWheel%]") then printed[#printed + 1] = line else realPrint(...) end
end
openPickerFor(1)
local border2
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "Border" then border2 = c end end
check(border2 and border2.vis == 0, "picker opens for the Mage loadout")
local seen, order, nav2 = pickerPaths(border2)
local meleeIcons = { [ItemIconsData.Weapon_Fist_Leather] = true, [ItemIconsData.Weapon_Dagger_Wooden] = true }
local unexpected, count = 0, 0
for path, n in pairs(seen) do
    count = count + 1
    if not (bagIcons[path] or meleeIcons[path]) then unexpected = unexpected + 1 end
    if n > 1 then unexpected = unexpected + 1 end
end
check(unexpected == 0, "bag mode offers only bag and loadout icons, each once (" .. unexpected .. " unexpected)")
check(count >= 49, "every bag icon is offered (" .. count .. ")")
check(not seen[chosenGone], "an icon that is not in the bag is not offered for a loadout that does not use it")
closePicker(nav2)
check(not shown(w), "picker closed")

-- The current choice stays offered, first, even though its item left the bag.
openPickerFor(0)
local borderCur
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "Border" then borderCur = c end end
local gridCur = find(borderCur, "UniformGridPanel")
check(gridCur.children[1].children[1].tex and gridCur.children[1].children[1].tex.path == chosen, "the current icon is shown first")
local _, _, navCur = pickerPaths(borderCur)
closePicker(navCur)

-- An unreadable bag falls back to the loadouts' icons and logs once, never to every icon.
comp.PlayerInventory = nil
openPickerFor(1)
local seenLo, _, navLo = pickerPaths(borderCur)
local loCount = 0
for path in pairs(seenLo) do loCount = loCount + 1 if not meleeIcons[path] then loCount = loCount + 1000 end end
check(loCount == 2, "an unreadable bag leaves the loadouts' icons (" .. loCount .. ")")
closePicker(navLo)
openPickerFor(1)
local _, _, navLo2 = pickerPaths(borderCur)
closePicker(navLo2)
print = realPrint
local warns = 0
for _, l in ipairs(printed) do if l:find("could not read the bag", 1, true) then warns = warns + 1 end end
check(warns == 1, "the unreadable bag is logged once (" .. warns .. ")")
comp.PlayerInventory = BagArr()

-- Loadout slot keys: Shift plus a number switches loadouts ----------------------------------------------------
do
    local before = #changed
    local function chord(keysDown, ticks)
        for _, k in ipairs(keysDown) do down[k] = true end
        tick(ticks or 2)
        for _, k in ipairs(keysDown) do down[k] = false end
        tick(2)
    end
    comp.CurrentLoadout = 2
    chord({ "LeftShift", "One" })
    check(#changed == before, "Shift+1 does nothing while the slots are unbound")
    -- The player binds Shift+1 to Shift+9 on the Input page
    local bound = { table.unpack(mappings) }
    local names = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }
    for i, k in ipairs(names) do
        bound[#bound + 1] = { ActionName = Str("LoadoutSlot" .. i), bShift = true, bCtrl = false, bAlt = false, Key = { KeyName = Str(k) } }
    end
    mappings = bound
    pc.PlayerInput.ActionMappings = Arr(mappings)
    local realClock = os.clock
    os.clock = function() return realClock() + 4 end
    tick()
    os.clock = realClock
    chord({ "Two" })
    check(#changed == before, "a plain number key does not switch loadouts")
    chord({ "LeftShift", "One" })
    check(#changed == before + 1 and changed[#changed] == 0 and comp.CurrentLoadout == 0, "Shift+1 switches to the first loadout")
    chord({ "LeftShift", "One" })
    check(#changed == before + 1, "Shift+1 does nothing when that loadout is already active")
    down.LeftShift, down.Two = true, true
    tick(6)
    check(#changed == before + 2 and changed[#changed] == 1, "holding Shift+2 switches once, with no repeat")
    down.LeftShift, down.Two = false, false
    tick(2)
    chord({ "RightShift", "Nine" })
    check(#changed == before + 2, "a slot with no loadout does nothing and raises no error")
    pc.bShowMouseCursor = true
    chord({ "LeftShift", "Three" })
    pc.bShowMouseCursor = false
    check(#changed == before + 2, "slot keys are ignored while a menu owns the cursor")
    chord({ "LeftShift", "LeftControl", "One" })
    check(#changed == before + 2, "extra modifiers do not match Shift+1")
    -- Rebinding: slot 3 becomes Ctrl+F, read from the mappings like the wheel keys
    local rebound = {}
    for _, m in ipairs(mappings) do if m.ActionName:ToString() ~= "LoadoutSlot3" then rebound[#rebound + 1] = m end end
    rebound[#rebound + 1] = { ActionName = Str("LoadoutSlot3"), bShift = false, bCtrl = true, bAlt = false, Key = { KeyName = Str("F") } }
    pc.PlayerInput.ActionMappings = Arr(rebound)
    local realClock2 = os.clock
    os.clock = function() return realClock2() + 8 end
    tick()
    os.clock = realClock2
    chord({ "LeftControl", "F" })
    check(#changed == before + 3 and changed[#changed] == 2, "a rebound chord switches to its loadout")
    chord({ "LeftShift", "Three" })
    check(#changed == before + 3, "the old default no longer switches after the rebind")
    pc.PlayerInput.ActionMappings = Arr(mappings)
end

-- UI scale: the wheel follows the viewport scale, so hover and centering use slate units
viewport.scale = 2
mouseSet = {}
hover(nil)
down.G = true tick()
check(shown(w) and mouseSet[1] and mouseSet[1][1] == 960 and mouseSet[1][2] == 540, "mouse centered in pixels at UI scale 2")
hover(1) tick()
local lbl
for _, c in ipairs(w.WidgetTree.RootWidget.children) do if c.__cls == "TextBlock" then lbl = c end end
check(lbl and lbl.text == "MAGE", "hover works at UI scale 2 (center is in slate units)")
hover(nil) tick() down.G = false tick()
viewport.scale = 1
mouseSet = {}
hover(nil)

-- Rebinding -------------------------------------------------------------------------------------------------
mappings[1].Key.KeyName = Str("V")
pc.PlayerInput.ActionMappings = Arr(mappings)
local realClock = os.clock
os.clock = function() return realClock() + 1000 end
tick()
os.clock = realClock
down.G = true tick()
check(not shown(w), "old key no longer opens the wheel after a rebind")
down.G = false down.V = true tick()
check(shown(w), "rebound key opens the wheel")
down.V = false tick()

-- Hot reload: the old wheel is removed, saved choices and the toggle come back
local oldWheel = SHARED.LoadoutWheelWidget
check(oldWheel == w, "wheel widget remembered for reloads")
local removed = false
oldWheel.RemoveFromParent = function() removed = true end
for h in pairs(loops) do loops[h] = nil end
local before = #inputList.children
local ok2, err2 = pcall(dofile, MOD .. "/Scripts/main.lua")
check(ok2, "reload works " .. tostring(err2 or ""))
tick(2)
check(removed and SHARED.LoadoutWheelWidget == nil, "reload removes the stale wheel")
check(pc.bShowMouseCursor == false and modes[#modes] == "game", "reload hands the input mode back")
check(#loadoutBox.children == 4 and #comboRow.children == 2, "reload adds no second set of inventory controls (" .. #loadoutBox.children .. "/" .. #comboRow.children .. ")")
check(#inputList.children == before and #gpList.children == 2, "reload adds no duplicate rows (" .. #inputList.children .. "/" .. before .. " " .. #gpList.children .. ")")
down.V = true tick()
local w2 = wheelObj()
check(w2 ~= w and shown(w2), "wheel opens again after the reload")
check(slotTex(w2, 1) and slotTex(w2, 1).path == chosen, "saved icon choice loaded after reload")
down.V = false tick()

-- PickerSource = "all" keeps the old behavior.
do
    local cf = io.open(MOD .. "/Scripts/config.lua") local txt = cf:read("*a") cf:close()
    txt = txt:gsub('PickerSource = "bag"', 'PickerSource = "all"')
    cf = io.open(MOD .. "/Scripts/config.lua", "w") cf:write(txt) cf:close()
    for h in pairs(loops) do loops[h] = nil end
    check(pcall(dofile, MOD .. "/Scripts/main.lua"), "reload with PickerSource all")
    tick(2)
    openPickerFor(1, "V")
    local wa = wheelObj()
    local ba
    for _, c in ipairs(wa.WidgetTree.RootWidget.children) do if c.__cls == "Border" then ba = c end end
    local all, _, navAll = pickerPaths(ba)
    local n = 0 for _ in pairs(all) do n = n + 1 end
    check(n > 300, "PickerSource all offers every icon (" .. n .. ")")
    closePicker(navAll)
end

sh("rm -rf " .. tmp)
if fails > 0 then print(fails .. " check(s) failed") os.exit(1) end
print("all LoadoutWheel checks passed")
