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
function ExecuteInGameThreadWithDelay() end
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

-- The game's text button: an inner Button, a label text block, ButtonText and ButtonStyle variables.
local function MakeUIButton()
    local txt = Leaf("TextBlock") txt.__name = "BTNText"
    local root = Panel("SizeBox") root:AddChild(txt)
    local w = UserWidget("UI_Button_C", root)
    w.Button, w.txt = Button(), txt
    return w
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
local textures, badTex = {}, {}
local inputSettings = Obj("InputSettings", { added = {} })
inputSettings.AddActionMapping = function(s, m) s.added[#s.added + 1] = m.ActionName:ToString() .. "=" .. m.Key.KeyName:ToString() end
local wbl = Obj("WidgetBlueprintLibrary", {
    SetInputMode_GameAndUIEx = function() modes[#modes + 1] = "ui" end,
    SetInputMode_GameOnly = function() modes[#modes + 1] = "game" end,
    Create = function(_, _, cls)
        local name = cls.__cls
        local w
        if name == "WBP_HotSlot_Icon_C" then w = MakeHost()
        elseif name == "UI_Button_C" then w = MakeUIButton()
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
    if path:find("OnScreenErrorMsg_C:SetErrorMessage") then
        local function prop(n, c) return { GetFName = function() return Str(n) end, GetClass = function() return { GetFName = function() return Str(c) end } end } end
        return Obj("Function", { ForEachProperty = function(_, fn)
            fn(prop("Message", "StrProperty")) fn(prop("ErrorColorOverride", "StructProperty")) fn(prop("Duration", "FloatProperty")) end })
    end
    if path:find("OnScreenErrorMsg_C") then return Obj("OnScreenErrorMsg_C") end
    if path:find("UI_Button_C") then return Obj("UI_Button_C") end
    if badTex[path] then return Obj("Missing", { IsValid = function() return false end }) end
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
    GetGameInstance = function() return gi end, GetPlayer = function() return pc end,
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
check(rows[4].LabelTextBlock.text == "Loadout: Melee" and rows[6].LabelTextBlock.text == "Loadout: Archer"
    and rows[7].LabelTextBlock.text == "Loadout 4", "slot rows show the loadout names, and the position when there is no loadout")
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
-- Helpers for the picker tests
local clockOffset, realOsClock = 0, os.clock
os.clock = function() return realOsClock() + clockOffset end
local function later(sec) clockOffset = clockOffset + sec tick() end
local function findIn(p, cls) for _, c in ipairs(p.children or {}) do if c.__cls == cls then return c end local f = findIn(c, cls) if f then return f end end end
local function uiButton(root, label)
    for _, c in ipairs(root.children or {}) do
        if c.__cls == "UI_Button_C" and c.txt.text == label then return c end
        local f = uiButton(c, label) if f then return f end
    end
end
local function allText(root, out)
    out = out or {}
    for _, c in ipairs(root.children or {}) do
        if c.__cls == "TextBlock" and c.text then out[#out + 1] = c.text end
        allText(c, out)
    end
    return out
end
local function hasText(root, text) for _, t in ipairs(allText(root)) do if t == text then return true end end return false end
local function click(b) local i = b.Button i.pressed, i.hovered = true, true tick() i.pressed = false tick() i.hovered = false end
local function pickerRoot()
    local h = wheelObj()
    for _, c in ipairs(h and h.WidgetTree.RootWidget.children or {}) do
        if c.__cls == "Border" and c.children[1] and c.children[1].__cls == "VerticalBox" then return c end
    end
end
local function savedFile() local f = io.open(MOD .. "/loadout-icons.txt") local t = f and f:read("*a") or "" if f then f:close() end return t end
local function savedChoice(who) return savedFile():match("Tester\t" .. who .. "\t([^\t\n]+)\n") end
local function gridOf(pb) return findIn(pb, "UniformGridPanel") end
-- Visible cells, and cells that are empty inside the packed run: hidden, or visible after a collapsed one.
local function packing(pb)
    local vis, gaps, ended = 0, 0, false
    for _, c in ipairs(gridOf(pb).children) do
        local v = c.vis or 0
        if v == 0 then vis = vis + 1 if ended or not (c.children[1] and c.children[1].tex) then gaps = gaps + 1 end
        elseif v == 1 then ended = true else gaps = gaps + 1 end
    end
    return vis, gaps
end
local function pageInfo(pb) local p, n = table.concat(allText(pb), "\n"):match("Page (%d+) of %d+, (%d+) icons") return tonumber(p), tonumber(n) end
local function pathsOnAllPages(pb)
    local seen, count = {}, 0
    local nextB = uiButton(pb, "Next >")
    for _ = 1, 40 do
        for _, c in ipairs(gridOf(pb).children) do
            local t = c.children[1].tex
            if (c.vis or 0) == 0 and t then seen[t.path] = (seen[t.path] or 0) + 1 count = count + 1 end
        end
        local p, n = pageInfo(pb)
        if p * #gridOf(pb).children >= n then break end
        click(nextB)
    end
    return seen, count
end
local function setOf(...) local t = {} for _, l in ipairs({ ... }) do for k in pairs(l) do t[k] = true end end return t end
local function sizeOf(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

local printed = {}
local realPrint = print
print = function(...)
    local line = table.concat({ ... }, " ")
    if line:find("^%[LoadoutWheel%]") then printed[#printed + 1] = line else realPrint(...) end
end

-- Three bag icons whose textures never load. The packed grid must close over them.
local badList = {}
do
    local paths = {}
    for p in pairs(bagIcons) do paths[#paths + 1] = p end
    table.sort(paths)
    for _, p in ipairs(paths) do
        if #badList < 3 and p ~= ItemIconsData.Weapon_Fist_Leather and p ~= ItemIconsData.Weapon_Dagger_Wooden then
            badList[#badList + 1] = p badTex[p] = true
        end
    end
end
local goodIds = {}
for _, id in ipairs(bagIds) do if not badTex[ItemIconsData[id]] then goodIds[#goodIds + 1] = id end end
local fistIcon, daggerIcon = ItemIconsData.Weapon_Fist_Leather, ItemIconsData.Weapon_Dagger_Wooden
local function expectedIcons(bag)
    local t = setOf(bag, { [fistIcon] = true, [daggerIcon] = true })
    for _, p in ipairs(badList) do t[p] = nil end
    return t
end

-- Inventory panel: icon and Change icon
check(#loadoutBox.children == 4 and #comboRow.children == 2, "panel got a controls row and the icon button")
local iconBtn = comboRow.children[1]
local btnRow = loadoutBox.children[4]
check(#btnRow.children == 1, "the inventory row has Change icon and no Default button")
local changeBtn = btnRow.children[1]
local panelImage = iconBtn.children[1]
check(panelImage.tex and panelImage.tex.path:find("Icons_Dagger_Wooden"), "panel icon follows the left hand, found through a renamed field")
local function press(b) b.pressed, b.hovered = true, true tick() b.pressed = false tick() b.hovered = false end
local function hostShown() local h = wheelObj() return h and shown(h) end
press(iconBtn)
check(hostShown(), "clicking the icon opens the picker from the inventory")
local ph = wheelObj()
local pb = pickerRoot()
check(pb and pb.vis == 0, "picker visible")
check(#slotBorders(ph) == 0 or slotBorders(ph)[1].vis == 1, "wheel slots hidden while picking from the inventory")
for _, label in ipairs({ "OK", "Use left hand icon", "Use right hand icon", "Cancel" }) do
    check(uiButton(pb, label) ~= nil, "bottom button " .. label .. " is the game's UI_Button")
end
check(uiButton(pb, "OK").txt.text == "OK" and uiButton(pb, "OK").ButtonText ~= nil, "button label set through ButtonText and BTNText")

-- Packing: bad textures are left out, the visible cells run from the first without a gap
local expected = expectedIcons(bagIcons)
local page, total = pageInfo(pb)
check(total == sizeOf(expected), "the list holds the icons of the bag and hands that load (" .. tostring(total) .. "/" .. sizeOf(expected) .. ")")
local vis, gaps = packing(pb)
check(vis == 40 and gaps == 0, "first page is full with no empty cell (" .. vis .. "/" .. gaps .. ")")
local seenAll, countAll = pathsOnAllPages(pb)
check(countAll == total and sizeOf(seenAll) == total, "every icon is on exactly one page")
do
    local p, n = pageInfo(pb)
    local v, g = packing(pb)
    check(v == n - 40 * (p - 1) and g == 0, "last page holds the remainder with no empty cell (" .. v .. "/" .. g .. ")")
end
for _, p in ipairs(badList) do check(not seenAll[p], "an icon that fails to load is not offered") end
local okSet = true
for p in pairs(seenAll) do if not expected[p] then okSet = false end end
check(okSet, "only icons of the bag and hands are offered")
check(hasText(pb, "Left hand\nDagger Wooden") and hasText(pb, "Right hand\nFist Leather"), "side panel names the item in each hand")
check(hasText(pb, "A hand icon follows your equipment\nand updates when it changes."), "side panel says a hand icon follows the equipment")
check(hasText(pb, "Left hand icon"), "a loadout with no choice starts on the left hand icon")

-- Back to page one, pick a cell, apply with OK
click(uiButton(pb, "Next >"))
local g1 = gridOf(pb).children[3]
press(g1)
local cellPath = g1.children[1].tex.path
check(hasText(pb, "This icon"), "clicking an icon selects it")
check(savedChoice("Melee") == nil, "a selection is not saved until OK")
click(uiButton(pb, "OK"))
check(savedChoice("Melee") == cellPath, "OK saves the selected icon for the active loadout")
check(not hostShown(), "OK closes the picker and the host")
check(panelImage.tex and panelImage.tex.path == cellPath, "panel icon shows the chosen icon")

-- Hand icons
press(changeBtn)
pb = pickerRoot()
check(hostShown() and hasText(pb, "This icon"), "Change icon reopens on the saved choice")
click(uiButton(pb, "Use right hand icon"))
check(hasText(pb, "Right hand icon") and savedChoice("Melee") == cellPath, "Use right hand icon selects it, OK applies it")
click(uiButton(pb, "OK"))
check(savedChoice("Melee") == "hand:right" and panelImage.tex.path == fistIcon, "right hand choice shows the right-hand item's icon")
press(changeBtn) pb = pickerRoot()
click(uiButton(pb, "Use left hand icon"))
click(uiButton(pb, "OK"))
check(savedChoice("Melee") == "hand:left" and panelImage.tex.path == daggerIcon, "left hand choice shows the left-hand item's icon")
press(changeBtn) pb = pickerRoot()
press(gridOf(pb).children[5])
click(uiButton(pb, "Cancel"))
check(savedChoice("Melee") == "hand:left" and not hostShown(), "Cancel closes and keeps the saved choice")

-- The hand icon follows the equipment: the left-hand item changes with the picker closed
loadoutItems.Melee = { Item("Weapon_Fist_Leather", "Item.Equipment.Slot.Hand.Right"), Item(goodIds[2], "Item.Equipment.Slot.Hand.Left") }
comp.NewLoadouts = LoadoutsArr()
later(1)
check(panelImage.tex and panelImage.tex.path == ItemIconsData[goodIds[2]], "the panel icon follows a new left-hand item")

-- Inventory changes while the picker is open ---------------------------------------------------------------
press(changeBtn) pb = pickerRoot()
local function pretty(id) return (id:gsub("^%a+_", ""):gsub("_", " ")) end
check(hasText(pb, "Left hand\n" .. pretty(goodIds[2])), "side panel shows the new left-hand item")
-- the bag holds equipped items with slot tags, which then say what is in the hands
comp.PlayerInventory = Arr({ Item(goodIds[3], "Item.Equipment.Slot.Hand.Left"), Item(goodIds[4], "Item.Equipment.Slot.Hand.Right"), Item(goodIds[5], "Item.Equipment.Slot.Head") })
later(1)
pb = pickerRoot()
check(hasText(pb, "Left hand\n" .. pretty(goodIds[3])) and hasText(pb, "Right hand\n" .. pretty(goodIds[4])), "equipped bag items set the hands shown")
local small = expectedIcons({ [ItemIconsData[goodIds[3]]] = true, [ItemIconsData[goodIds[4]]] = true, [ItemIconsData[goodIds[5]]] = true })
small[daggerIcon], small[fistIcon] = nil, nil
local pg, tot = pageInfo(pb)
check(tot == sizeOf(small), "the list is rebuilt when the bag changes (" .. tostring(tot) .. "/" .. sizeOf(small) .. ")")
local v2, g2 = packing(pb)
check(v2 == tot and g2 == 0, "a short list fills its cells from the first (" .. v2 .. "/" .. g2 .. ")")
check((uiButton(pb, "Next >").vis or 0) == 1, "page buttons are hidden when one page holds everything")
-- the bag is emptied: the picker keeps working
comp.PlayerInventory = Arr({})
later(1)
check(hostShown(), "an empty bag leaves the picker open")
-- an icon texture is destroyed while shown
comp.PlayerInventory = BagArr()
later(1)
pb = pickerRoot()
local before1 = select(2, pageInfo(pb))
local victim = gridOf(pb).children[2].children[1].tex.path
textures[victim].__valid = false
badList[#badList + 1] = victim
press(gridOf(pb).children[1])
local after1 = select(2, pageInfo(pb))
local v3, g3 = packing(pb)
check(after1 == before1 - 1 and g3 == 0, "a texture that went invalid is dropped without a gap (" .. before1 .. "/" .. after1 .. "/" .. g3 .. ")")
-- the bag cannot be read: only the active loadout's icons stay, logged once
comp.PlayerInventory = nil
later(1)
pb = pickerRoot()
local seenLo = pathsOnAllPages(pb)
check(sizeOf(seenLo) == 2 and seenLo[fistIcon] and seenLo[ItemIconsData[goodIds[2]]], "an unreadable bag leaves the active loadout's icons")
-- the loadout being edited is deleted
LASTMSG = nil
loadoutNames = { "Mage", "Archer" }
comp.NewLoadouts = LoadoutsArr()
later(1)
check(not hostShown(), "the picker closes when its loadout is deleted")
check(LASTMSG and LASTMSG:find("deleted") ~= nil, "a message says so")
check(savedChoice("Melee") == "hand:left", "nothing is saved for the deleted loadout")
loadoutNames = { "Melee", "Mage", "Archer" }
comp.NewLoadouts = LoadoutsArr()
comp.PlayerInventory = BagArr()
later(1)
-- no inventory item is held: every reference is a widget or a path
local warns = 0
for _, l in ipairs(printed) do if l:find("could not read the bag", 1, true) then warns = warns + 1 end end
check(warns == 1, "the unreadable bag is logged once (" .. warns .. ")")
print = realPrint
printed = {}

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

-- Icon picker from the wheel ---------------------------------------------------------------------------------
loadoutItems.Melee = { Item("Weapon_Fist_Leather", "Item.Equipment.Slot.Hand.Right"), Item("Weapon_Dagger_Wooden", "Item.Equipment.Slot.Hand.Left") }
comp.NewLoadouts = LoadoutsArr()
down.G = true tick() hover(0) tick()
down.B = true tick()
local border = pickerRoot()
check(border and border.vis == 0, "B opens the icon picker over the wheel")
down.G = false down.B = false tick()
check(shown(w), "wheel stays open while picking, even after G is released")
local wgrid = gridOf(border)
check(wgrid and #wgrid.children == 40, "40 grid cells (" .. (wgrid and #wgrid.children or 0) .. ")")
press(wgrid.children[5])
local wpath = wgrid.children[5].children[1].tex.path
click(uiButton(border, "OK"))
local chosen = savedChoice("Melee")
check(chosen == wpath and chosen:find("^/Game/Textures/UI/Icons/") ~= nil, "OK saves the icon for this character and loadout")
check(slotTex(w, 1) and slotTex(w, 1).path == chosen, "wheel shows the new icon right away")
check(not shown(w) and #changed == 1, "OK closes the picker and the wheel without switching")
-- Cancel, with the driver's shared click flag
down.G = true tick() hover(0) tick() down.B = true tick() down.G, down.B = false, false tick()
border = pickerRoot()
local cancel = uiButton(border, "Cancel")
cancel.Button.hovered = true
SHARED["SNMAS.test.click"] = "1" tick()
check(not shown(w) and SHARED["SNMAS.test.click"] == "" and #changed == 1 and savedChoice("Melee") == chosen,
    "the driver's shared click flag clicks the hovered button once, Cancel changes nothing")
cancel.Button.hovered = false
-- B again closes the picker and the wheel
down.G = true tick() hover(0) tick() down.B = true tick() down.B = false tick()
down.B = true tick() down.B = false down.G = false tick()
check(not shown(w), "the picker key closes the picker and the wheel")

-- Only items in the bag are offered, whatever the loadouts hold
comp.PlayerInventory = BagArr(chosen)
local function openFromWheel(k)
    down.G = true tick() hover(k) tick() down.B = true tick() down.G, down.B = false, false tick()
    return pickerRoot()
end
border = openFromWheel(1)
check(border and border.vis == 0, "picker opens for the Mage loadout")
local seen, count = pathsOnAllPages(border)
local want = expectedIcons(bagIcons)
want[chosen] = nil
-- Archer is active by now and holds nothing, so the Melee items count only when the bag has them too.
want[fistIcon], want[daggerIcon] = bagIcons[fistIcon], bagIcons[daggerIcon]
local unexpected = 0
for path, n in pairs(seen) do if not want[path] or n > 1 then unexpected = unexpected + 1 end end
for path in pairs(want) do if not seen[path] then unexpected = unexpected + 1 end end
check(unexpected == 0 and count == sizeOf(want), "the picker offers each icon of the bag once and nothing else (" .. unexpected .. ")")
check(not seen[chosen], "an icon of an item that is not in the bag is not offered")
click(uiButton(border, "Cancel"))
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


-- A deleted loadout: its slot key does nothing, and warns once with the key's name
do
    local before = #changed
    local function chord(keysDown)
        for _, k in ipairs(keysDown) do down[k] = true end
        tick(2)
        for _, k in ipairs(keysDown) do down[k] = false end
        tick(2)
    end
    later(20)
    loadoutNames = { "Melee", "Mage" }
    comp.NewLoadouts = LoadoutsArr()
    later(20)
    LASTMSG = nil
    chord({ "LeftShift", "Three" })
    check(#changed == before and LASTMSG and LASTMSG:find("Shift+3", 1, true) and LASTMSG:find("deleted", 1, true),
        "the key of a deleted loadout does nothing and warns with its name (" .. tostring(LASTMSG) .. ")")
    LASTMSG = nil
    chord({ "LeftShift", "Three" })
    check(LASTMSG == nil, "the warning shows once")
    chord({ "LeftShift", "Nine" })
    check(LASTMSG == nil and #changed == before, "a key that never had a loadout stays silent")
    check(savedFile():find("#loadouts\tTester\t2", 1, true) ~= nil, "the loadout count last seen is saved")
    loadoutNames = { "Melee", "Mage", "Archer" }
    comp.NewLoadouts = LoadoutsArr()
    later(20)
    comp.CurrentLoadout = 0
    chord({ "LeftShift", "Three" })
    check(#changed == before + 1 and LASTMSG == nil, "the key works again when a loadout is back at its position")
    comp.CurrentLoadout = 0
end

-- A middle loadout is deleted: the keys that now point elsewhere warn once and do not switch
do
    local function chord(keysDown)
        for _, k in ipairs(keysDown) do down[k] = true end
        tick(2)
        for _, k in ipairs(keysDown) do down[k] = false end
        tick(2)
    end
    local function setNames(list) loadoutNames = list comp.NewLoadouts = LoadoutsArr() later(20) end
    setNames({ "Melee", "Mage", "Archer" })
    comp.CurrentLoadout = 0
    chord({ "LeftShift", "Two" }) chord({ "LeftShift", "Three" })
    local before = #changed
    setNames({ "Melee", "Archer" })
    LASTMSG = nil
    comp.CurrentLoadout = 0
    chord({ "LeftShift", "Two" })
    check(#changed == before and LASTMSG == "Hotkey Shift+2 now opens Archer. Mage was deleted. Press again to switch.",
        "a key that now points at another loadout warns and does not switch (" .. tostring(LASTMSG) .. ")")
    LASTMSG = nil
    chord({ "LeftShift", "Two" })
    check(#changed == before + 1 and changed[#changed] == 1 and LASTMSG == nil, "the next press switches to the new loadout, silently")
    check(savedFile():find("#slotname\tTester\t2\tArcher\n", 1, true) ~= nil, "the new name is saved for the slot")
    chord({ "LeftShift", "Three" })
    check(LASTMSG and LASTMSG:find("its loadout was deleted", 1, true), "a key past the end keeps its deleted-loadout warning")
    -- a rename keeps the count, so the key switches without a message
    comp.CurrentLoadout = 0
    setNames({ "Melee", "Archer II" })
    LASTMSG = nil
    chord({ "LeftShift", "Two" })
    check(#changed == before + 2 and LASTMSG == nil, "a renamed loadout is switched to silently")
    check(savedFile():find("#slotname\tTester\t2\tArcher II\n", 1, true) ~= nil, "the renamed name is saved")
    -- the deleted name still exists on another key: say it moved
    setNames({ "Melee", "Mage", "Archer" })
    comp.CurrentLoadout = 2
    chord({ "LeftShift", "One" }) chord({ "LeftShift", "Two" }) chord({ "LeftShift", "Three" })
    before = #changed
    setNames({ "Mage", "Archer" })
    LASTMSG = nil
    chord({ "LeftShift", "Two" })
    check(LASTMSG == "Hotkey Shift+2 now opens Archer. Mage moved to another key. Press again to switch.",
        "a name that moved to another key is not called deleted (" .. tostring(LASTMSG) .. ")")
    comp.CurrentLoadout = 0
    setNames({ "Melee", "Mage", "Archer" })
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

-- Slot row labels follow the loadout names while the actions and the player's keys stay put
do
    local function chord(keysDown)
        for _, k in ipairs(keysDown) do down[k] = true end
        tick(2)
        for _, k in ipairs(keysDown) do down[k] = false end
        tick(2)
    end
    local function setNames(list) loadoutNames = list comp.NewLoadouts = LoadoutsArr() later(20) end
    local function label(i) return inputList.children[3 + i].LabelTextBlock.text end
    local function actionOf(i) return inputList.children[3 + i].Content1.children[1].ActionName:ToString() end
    local rowCount = #inputList.children
    setNames({ "Melee", "Mage", "Archer" })
    check(label(1) == "Loadout: Melee" and label(3) == "Loadout: Archer", "row labels start from the loadout names")
    setNames({ "Melee", "Mage II", "Archer" })
    check(label(2) == "Loadout: Mage II", "a rename changes the row label (" .. label(2) .. ")")
    check(actionOf(2) == "LoadoutSlot2" and #inputList.children == rowCount, "a rename keeps the action name and adds no row")
    comp.CurrentLoadout = 0
    local before = #changed
    chord({ "LeftShift", "Two" })
    check(#changed == before + 1 and changed[#changed] == 1, "the player's key still switches after a rename")
    setNames({ "Archer", "Melee", "Mage II" })
    check(label(1) == "Loadout: Archer" and label(2) == "Loadout: Melee" and label(3) == "Loadout: Mage II",
        "a reorder moves the names, the keys stay on their positions")
    check(actionOf(1) == "LoadoutSlot1" and actionOf(3) == "LoadoutSlot3", "a reorder keeps the action names")
    setNames({ "Archer", "Melee" })
    check(label(3) == "Loadout 3" and label(2) == "Loadout: Melee", "a deleted loadout leaves the position label")
    LASTMSG = nil
    chord({ "LeftShift", "Three" })
    check(LASTMSG ~= nil and LASTMSG:find("Shift+3", 1, true) ~= nil and LASTMSG:find("deleted", 1, true) ~= nil,
        "the slot shift warning still shows after a delete (" .. tostring(LASTMSG) .. ")")
    setNames({ "Mage", "mage", "Archer" })
    check(label(1) == "Loadout 1" and label(2) == "Loadout 2" and label(3) == "Loadout: Archer",
        "a name two loadouts share falls back to the position (" .. label(1) .. ", " .. label(2) .. ")")
    setNames({ "", "None", "Archer" })
    check(label(1) == "Loadout 1" and label(2) == "Loadout 2", "an empty name falls back to the position")
    setNames({ "Line\nTwo\tTabbed", string.rep("x", 40), "Caf\u{E9} Gr\u{FC}n" })
    check(label(1) == "Loadout: Line Two Tabbed", "control characters become spaces (" .. label(1) .. ")")
    check(label(2) == "Loadout: " .. string.rep("x", 24) .. "...", "a long name is cut (" .. label(2) .. ")")
    check(label(3) == "Loadout: Caf\u{E9} Gr\u{FC}n", "spaces and non-ASCII letters stay")
    setNames({ "Melee", "Mage", "Archer" })
end

-- A restart reads the names again, and the saved keys still point at the same actions
do
    loadoutNames = { "Rogue", "Mage", "Archer" }
    comp.NewLoadouts = LoadoutsArr()
    for h in pairs(loops) do loops[h] = nil end
    local rowCount = #inputList.children
    local okR, errR = pcall(dofile, MOD .. "/Scripts/main.lua")
    check(okR, "restart works " .. tostring(errR or ""))
    later(20) tick(2)
    check(#inputList.children == rowCount, "a restart adds no duplicate rows")
    check(inputList.children[4].LabelTextBlock.text == "Loadout: Rogue" and inputList.children[4].Content1.children[1].ActionName:ToString() == "LoadoutSlot1",
        "after a restart the row shows the loadout name on the same action")
    comp.CurrentLoadout = 2
    local before = #changed
    down.LeftShift, down.One = true, true tick(2) down.LeftShift, down.One = false, false tick(2)
    check(#changed == before + 1 and changed[#changed] == 0, "after a restart the saved key still switches (" .. #changed - before .. ")")
    loadoutNames = { "Melee", "Mage", "Archer" }
    comp.NewLoadouts = LoadoutsArr()
    later(20)
end

-- Key conflicts: a default key another action uses is left unbound, with one warning
do
    local wanted = { { "LoadoutWheel", "G" }, { "LoadoutIconPicker", "B" }, { "LoadoutSlot1", "One" }, { "LoadoutSlot2", "Two" } }
    for h in pairs(loops) do loops[h] = nil end
    local cf = io.open(MOD .. "/Scripts/config.user.lua", "w")
    cf:write("return { SlotBindByDefault = true }\n")
    cf:close()
    inputSettings.ActionMappings = Arr({
        { ActionName = Str("Zoom"), bShift = false, bCtrl = false, bAlt = false, Key = { KeyName = Str("G") } },
        { ActionName = Str("Dodge"), bShift = true, bCtrl = false, bAlt = false, Key = { KeyName = Str("Two") } },
    })
    inputSettings.added = {}
    SHARED["SNMAS.keys.warned"], SHARED["SNMAS.keys.nextWarn"], SHARED["SNMAS.keys.claims"] = nil, nil, nil
    package.loaded.SNMASCommon = nil
    local msgs = {}
    local realDelay, realTime = ExecuteInGameThreadWithDelay, os.time
    function ExecuteInGameThreadWithDelay(_, fn) fn() end
    local ok3, err3 = pcall(dofile, MOD .. "/Scripts/main.lua")
    check(ok3, "mod loads with the slot keys bound by default " .. tostring(err3 or ""))
    tick()
    os.time = function() return realTime() + 1000 end
    for _ = 1, 4 do LASTMSG = nil tick(50) if LASTMSG then msgs[#msgs + 1] = LASTMSG end end
    os.time = realTime
    ExecuteInGameThreadWithDelay = realDelay
    local added = table.concat(inputSettings.added, ",")
    check(not added:find("LoadoutWheel=G", 1, true), "the wheel key is not bound when the game uses G (" .. added .. ")")
    check(added:find("LoadoutIconPicker=B", 1, true) and added:find("LoadoutSlot1=One", 1, true), "free default keys are still bound")
    check(not added:find("LoadoutSlot2=Two", 1, true), "Shift+2 is not bound when the game's Dodge uses it")
    check(#msgs == 2 and msgs[1] == "Warning: Loadout Wheel is unbound. Bind it in Esc > Options > Input"
        and msgs[2] == "Warning: Loadout 2 is unbound. Bind it in Esc > Options > Input",
        "each unbound key shows one warning (" .. table.concat(msgs, " | ") .. ")")
    down.G = true tick()
    check(not shown(wheelObj()), "an unbound wheel key does not open the wheel")
    down.G = false tick()
    local cu = os.remove(MOD .. "/Scripts/config.user.lua")
end

sh("rm -rf " .. tmp)
if fails > 0 then print(fails .. " check(s) failed") os.exit(1) end
print("all LoadoutWheel checks passed")
