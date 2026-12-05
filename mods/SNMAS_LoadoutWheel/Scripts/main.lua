-- SNMAS_LoadoutWheel: a radial wheel for loadouts, built from a second instance of the game's R hotbar wheel.
-- Hold the wheel key, aim at a loadout and release to switch. While the wheel is open, the picker key opens a
-- grid of icons for the hovered loadout. Icon choices are saved in loadout-icons.txt, never in the game save.
-- Design and the game's loadout functions: docs/loadout-wheel.md in the repository.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("LoadoutWheel")
local UEHelpers = C.UEHelpers
local Icons = dofile(ROOT .. "/Scripts/icons.lua")
local ItemIcons = dofile(ROOT .. "/Scripts/itemicons.lua")
local SAVE_FILE = ROOT .. "/loadout-icons.txt"

local log, try = C.log, C.try
local function Valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
local function Addr(o) return try(function() return o:GetAddress() end) end
local function Name(o) return try(function() return o:GetFName():ToString() end) or "?" end

-- ESlateVisibility
local VISIBLE, COLLAPSED, SELF_HIT_TEST_INVISIBLE = 0, 1, 4

-- Icon choices: one "character<TAB>loadout<TAB>value" per line. The value is a texture path, or "hand:left" or
-- "hand:right" for an icon that follows that hand's item. A loadout with no line follows the left hand.
-- The Edit loadout icons toggle is one extra line, "#editicons<TAB>0 or 1". "#loadouts<TAB>character<TAB>count" is
-- the loadout count last seen, which tells a deleted loadout from one that never existed.
-- "#slotname<TAB>character<TAB>slot<TAB>name" is the loadout name that slot's hotkey last pointed to.
local HAND_LEFT, HAND_RIGHT = "hand:left", "hand:right"
local choices = {}
local knownCount = {}
local slotNames = {}
local editIcons = Config.EditIconsDefault
local function LoadChoices()
    local f = io.open(SAVE_FILE, "r")
    if not f then return end
    for line in f:lines() do
        local flag = line:match("^#editicons\t([01])$")
        if flag then editIcons = flag == "1" end
        local seenWho, seenCount = line:match("^#loadouts\t([^\t]*)\t(%d+)$")
        if seenWho then knownCount[seenWho] = tonumber(seenCount) end
        local nWho, nSlot, nName = line:match("^#slotname\t([^\t]*)\t(%d+)\t(.+)$")
        if nWho then
            slotNames[nWho] = slotNames[nWho] or {}
            slotNames[nWho][tonumber(nSlot)] = nName
        end
        local who, loadout, path = line:match("^([^\t#][^\t]*)\t([^\t]*)\t([^\t]+)$")
        if who then choices[who .. "\t" .. loadout] = path end
    end
    f:close()
end
local function SaveChoices()
    local f = io.open(SAVE_FILE, "w")
    if not f then log("cannot write %s", SAVE_FILE) return end
    local keys = {}
    for k in pairs(choices) do keys[#keys + 1] = k end
    table.sort(keys)
    f:write("#editicons\t", editIcons and "1" or "0", "\n")
    local who = {}
    for k in pairs(knownCount) do who[#who + 1] = k end
    table.sort(who)
    for _, k in ipairs(who) do f:write("#loadouts\t", k, "\t", knownCount[k], "\n") end
    local named = {}
    for k in pairs(slotNames) do named[#named + 1] = k end
    table.sort(named)
    for _, k in ipairs(named) do
        for i = 1, 9 do
            if slotNames[k][i] then f:write("#slotname\t", k, "\t", i, "\t", slotNames[k][i], "\n") end
        end
    end
    for _, k in ipairs(keys) do f:write(k, "\t", choices[k], "\n") end
    f:close()
end
LoadChoices()

local function CharacterKey()
    local gi = try(function() return UEHelpers.GetGameInstance() end)
    local v = Valid(gi) and try(function() return gi[N.CharacterName.name] end)
    local s = v and (try(function() return v:ToString() end) or (type(v) == "string" and v))
    if s and s ~= "" then return s end
    return "default"
end

-- The icon of the item in one hand of the loadout at the 1-based index. The active loadout uses what is equipped now.
local function HandIcon(lo, index, side)
    local hands = lo.current == index - 1 and lo.now or lo.hands[index]
    local id = hands and hands[side]
    return id and ItemIcons[id] or nil
end

-- Icon sources in order, the last being a default cycled by position. A fixed choice falls back to the left hand.
local function Candidates(choice, index, lo)
    local default = Config.DefaultIcons[(index - 1) % #Config.DefaultIcons + 1]
    if choice == HAND_RIGHT then return { HandIcon(lo, index, "right"), nil, default } end
    if choice and choice ~= HAND_LEFT then return { choice, HandIcon(lo, index, "left"), default } end
    return { HandIcon(lo, index, "left"), nil, default }
end
local function IconCandidates(index, lo)
    return Candidates(choices[CharacterKey() .. "\t" .. tostring(lo.names[index])], index, lo)
end

local textures, missing = {}, {}
local function Texture(path)
    local t = textures[path]
    if Valid(t) then return t end
    if missing[path] then return nil end
    t = StaticFindObject(path)
    if not Valid(t) then
        pcall(LoadAsset, path:match("^(.-)%.") or path)
        t = StaticFindObject(path)
    end
    if Valid(t) then textures[path] = t return t end
    missing[path] = true
    log("icon texture not found: %s", path)
    return nil
end

local function SetImageTexture(img, path, wantSize, alsoTry)
    local tex = Valid(img) and Texture(path)
    if not tex then return false end
    local ok = pcall(function() img:SetBrushFromTexture(tex, false) end)
    if wantSize then
        local size = try(function() return img.Brush.ImageSize end)
        local w = size and tonumber(size.X) or 0
        if w < 1 then pcall(function() img:SetBrushSize({ X = wantSize, Y = wantSize }) end) end
    end
    pcall(function() img:SetColorAndOpacity({ R = 1, G = 1, B = 1, A = 1 }) end)
    pcall(function() img:SetRenderOpacity(1) end)
    pcall(function() img:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    return ok
end

-- Draws the first candidate that loads. Returns the path that was used.
local function SetFirstTexture(img, candidates, wantSize)
    for i = 1, 3 do
        local path = candidates[i]
        if path and SetImageTexture(img, path, wantSize) then return path end
    end
    return nil
end

-- The top notification bar, through the shared helper.
local function ShowMessage(text, color) C.ShowMessage(text, color or C.Colors.Blue) end

-- Loadouts --------------------------------------------------------------------------------------------------

local function Str(v)
    if v == nil then return nil end
    return try(function() return v:ToString() end) or (type(v) == "string" and v) or nil
end

-- Blueprint struct fields are named <DisplayName>_<counter>_<GUID>. A rename keeps the GUID, a delete and recreate
-- changes the counter and the GUID but keeps the display name. The field is found by its exact name first, then by
-- GUID, then by display name, among the properties of the struct. The result is cached and logged.
local fieldNames = {}
local function FieldName(entry)
    local cached = fieldNames[entry.name]
    if cached then return cached end
    local display, guid = entry.name:match("^(.+)_%d+_(%x+)$")
    local struct = StaticFindObject(entry.asset .. "." .. entry.asset:match("[^/]+$"))
    local names = {}
    if Valid(struct) then
        pcall(function() struct:ForEachProperty(function(p) names[#names + 1] = p:GetFName():ToString() end) end)
    end
    local resolved, how = entry.name, "exact name, struct fields not readable"
    if #names > 0 then
        local byGuid, byDisplay
        for _, n in ipairs(names) do
            if n == entry.name then resolved, how = n, "exact name" byGuid = nil byDisplay = nil break end
            local d, g = n:match("^(.+)_%d+_(%x+)$")
            if guid and g == guid then byGuid = byGuid or n end
            if display and d == display then byDisplay = byDisplay or n end
        end
        if how ~= "exact name" then
            if byGuid then resolved, how = byGuid, "GUID match"
            elseif byDisplay then resolved, how = byDisplay, "display name match"
            else how = "not found, keeping the exact name" end
        end
    end
    fieldNames[entry.name] = resolved
    log("field %s resolved to %s (%s)", entry.name, resolved, how)
    return resolved
end

local function Field(struct, entry) return try(function() return struct[FieldName(entry)] end) end

local function PlayerComponent()
    local pc = UEHelpers.GetPlayerController()
    if not Valid(pc) then return nil end
    local comp = try(function() return pc[N.PlayerComponentProperty.name] end)
    if Valid(comp) then return comp end
    local cls = StaticFindObject(N.PlayerComponentClass.asset .. "." .. N.PlayerComponentClass.name)
    comp = Valid(cls) and try(function() return pc:GetComponentByClass(cls) end)
    if Valid(comp) then return comp end
    return nil
end

-- Reads an array of ST_PlayerInventoryItem once. Returns { icons = set of icon paths, read = item ids read,
-- tagged = items that sit in an equipment slot, left = id, right = id }. It copies strings out of the array inside the
-- callback and keeps no reference to an element, so a changed or emptied inventory cannot leave a stale one behind.
local function ScanItems(items)
    local acc = { icons = {}, read = 0, tagged = 0 }
    pcall(function()
        items:ForEach(function(_, e)
            local it = e:get()
            local id = Str(Field(it, N.ItemIdField))
            if not id or id == "" or id == "None" then return end
            acc.read = acc.read + 1
            local icon = ItemIcons[id]
            if icon then acc.icons[icon] = true end
            local slot = Field(it, N.ItemSlotField)
            local any, side = false, nil
            pcall(function()
                slot.GameplayTags:ForEach(function(_, t)
                    any = true
                    local tag = Str(t:get().TagName)
                    if tag == N.LeftHandTag.name then side = "left" end
                    if tag == N.RightHandTag.name then side = "right" end
                end)
            end)
            if any then acc.tagged = acc.tagged + 1 end
            if side and not acc[side] then acc[side] = id end
        end)
    end)
    return acc
end

-- The bag, read from the player component now. Returns nil when it cannot be read. sig changes with the items and the
-- equipped hands, so a caller can tell that the list it built is out of date.
local function BagInfo(comp)
    local arr = Valid(comp) and try(function() return comp[N.InventoryProperty.name] end)
    if not arr then return nil end
    local acc = ScanItems(arr)
    if acc.read == 0 then return nil end
    local list = {}
    for p in pairs(acc.icons) do list[#list + 1] = p end
    table.sort(list)
    acc.sig = acc.read .. "|" .. table.concat(list, ",") .. "|" .. tostring(acc.left) .. "|" .. tostring(acc.right)
    return acc
end

-- Returns { count, names, hands = { { left = id, right = id } per loadout }, iconsOf = { icon set per loadout },
-- current = 0-based index or nil, now = the hands equipped now, bag = BagInfo or nil }.
-- The bag is scanned only when withBag is set. It says what is equipped now when it carries slot tags, and the
-- active loadout's stored hands stand in when it does not.
local function ReadLoadouts(comp, withBag)
    local count = try(function() return comp[N.GetLoadoutCount.name](comp) end) or 0
    local names, hands, iconsOf = {}, {}, {}
    local arr = try(function() return comp[N.LoadoutsProperty.name] end)
    if arr then
        pcall(function()
            arr:ForEach(function(i, elem)
                local s = elem:get()
                names[i] = Str(Field(s, N.LoadoutNameField))
                local items = Field(s, N.LoadoutItemsField)
                local acc = items and ScanItems(items) or { icons = {} }
                hands[i], iconsOf[i] = { left = acc.left, right = acc.right }, acc.icons
            end)
        end)
    end
    for i = 1, count do
        if not names[i] or names[i] == "" or names[i] == "None" then names[i] = "Loadout " .. i end
    end
    local current = tonumber(try(function() return comp[N.CurrentLoadoutProperty.name] end))
    local out = {}
    if current == nil and pcall(function() comp[N.GetCurrentLoadout.name](comp, {}, out) end) then
        local v = out.Index
        if type(v) == "table" or type(v) == "userdata" then v = try(function() return v:get() end) end
        current = tonumber(v)
    end
    local lo = { count = count, names = names, hands = hands, iconsOf = iconsOf, current = current, now = {} }
    if withBag then lo.bag = BagInfo(comp) end
    local stored = current and hands[current + 1] or {}
    lo.now = lo.bag and lo.bag.tagged > 0 and { left = lo.bag.left, right = lo.bag.right } or stored
    return lo
end

-- Input page row labels ---------------------------------------------------------------------------------------
-- The row's action name stays LoadoutSlot<n>, so only the text a player reads follows the loadout names.

local function CleanName(s)
    s = tostring(s or ""):gsub("%c", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
    local len = utf8.len(s)
    if len and len > Config.SlotLabelMax then s = s:sub(1, utf8.offset(s, Config.SlotLabelMax + 1) - 1) .. "..." end
    return s
end

-- Nine labels. A loadout that is unnamed, or whose name another loadout also has, gets the position label.
local function BuildSlotLabels(lo)
    local clean, seen = {}, {}
    for i = 1, lo.count do
        local n = CleanName(lo.names[i])
        if n ~= "" and n ~= "None" and n ~= Config.SlotLabel .. i then
            clean[i] = n
            local k = n:lower()
            seen[k] = (seen[k] or 0) + 1
        end
    end
    local labels = {}
    for i = 1, #Config.SlotKeys do
        local n = clean[i]
        labels[i] = n and seen[n:lower()] == 1 and (Config.SlotNamedLabel .. n) or (Config.SlotLabel .. i)
    end
    return labels
end

local slotLabels, slotLabelSig = {}, nil
local function SlotLabelFor(i) return slotLabels[i] or (Config.SlotLabel .. i) end
-- True when the labels changed.
local function UpdateSlotLabels(lo)
    local labels = BuildSlotLabels(lo)
    local sig = table.concat(labels, "\n")
    if sig == slotLabelSig then return false end
    slotLabels, slotLabelSig = labels, sig
    return true
end
local RelabelInputRows

-- Key bindings ----------------------------------------------------------------------------------------------

-- Each slot holds a list of chords, { key = "One", shift = true, ctrl = false, alt = false }.
local function DefaultSlots()
    local t = {}
    for i, k in ipairs(Config.SlotKeys) do
        t[i] = Config.SlotBindByDefault and { { key = k, shift = Config.SlotDefaultShift, ctrl = false, alt = false } } or {}
    end
    return t
end
local keys = { wheel = { Config.WheelDefaultKey }, picker = { Config.PickerDefaultKey }, slots = DefaultSlots() }
local KEY_MOD = "SNMAS_LoadoutWheel"
local keysReadAt = -math.huge

-- Claim only checks for conflicts and warns. A default key is bound here only when it is free, and the action names
-- stay the same so the bindings players saved keep working.
local function ClaimDefault(id, action, label, chord)
    return C.Keys.Claim({ mod = KEY_MOD, id = id, action = action, label = label, default = chord, external = true,
        configName = "WheelDefaultKey", onPress = function() end })
end

local function RegisterActions()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    if not Valid(settings) then log("InputSettings not found") return end
    local wanted = { { Config.WheelAction, Config.WheelLabel, "Wheel", Config.WheelDefaultKey, "wheel" },
        { Config.PickerAction, Config.PickerLabel, "Picker", Config.PickerDefaultKey, "picker" } }
    for _, a in ipairs(wanted) do
        local claim = ClaimDefault(a[3], a[1], a[2], a[4])
        if claim.status == "bound" then
            local ok, err = pcall(function()
                settings:AddActionMapping({ ActionName = FName(a[1]), bShift = false, bCtrl = false, bAlt = false, bCmd = false,
                    Key = { KeyName = FName(a[4]) } }, true)
            end)
            log("action %s default %s %s", a[1], a[4], ok and "registered" or ("failed: " .. tostring(err)))
        else
            keys[a[5]] = {}
            log("action %s default %s not bound, in use", a[1], a[4])
        end
    end
    for i, k in ipairs(Config.SlotBindByDefault and Config.SlotKeys or {}) do
        local shift = Config.SlotDefaultShift == true
        local claim = ClaimDefault("Slot" .. i, Config.SlotAction .. i, Config.SlotLabel .. i, (shift and "Shift+" or "") .. k)
        if claim.status == "bound" then
            local ok, err = pcall(function()
                settings:AddActionMapping({ ActionName = FName(Config.SlotAction .. i), bShift = shift,
                    bCtrl = false, bAlt = false, bCmd = false, Key = { KeyName = FName(k) } }, true)
            end)
            if not ok then log("action %s%d failed: %s", Config.SlotAction, i, tostring(err)) end
        else
            keys.slots[i] = {}
        end
    end
end

-- Follows rebinding: AutoSettings writes the player's overrides into the PlayerInput mappings.
local keySource = nil
local function ReadKeys()
    local pc = UEHelpers.GetPlayerController()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    local pi = Valid(pc) and try(function() return pc.PlayerInput end)
    -- PlayerInput.ActionMappings is not readable in this build (it comes back as a plain object), so the
    -- InputSettings list is tried first. It is also where AutoSettings stores a rebind.
    local sources = {
        { "InputSettings", Valid(settings) and try(function() return settings.ActionMappings end) },
        { "PlayerInput", Valid(pi) and try(function() return pi.ActionMappings end) },
    }
    for _, src in ipairs(sources) do
        local arr = src[2]
        if arr and type(try(function() return arr.ForEach end)) == "function" then
            local found = { wheel = {}, picker = {}, slots = {} }
            local slotOf = {}
            for i = 1, #Config.SlotKeys do slotOf[Config.SlotAction .. i] = i end
            pcall(function()
                arr:ForEach(function(_, elem)
                    local m = elem:get()
                    local action = try(function() return m.ActionName:ToString() end)
                    local key = try(function() return m.Key.KeyName:ToString() end)
                    if action == Config.WheelAction and key then found.wheel[#found.wheel + 1] = key end
                    if action == Config.PickerAction and key then found.picker[#found.picker + 1] = key end
                    local slot = slotOf[action]
                    if slot and key then
                        local list = found.slots[slot] or {}
                        found.slots[slot] = list
                        list[#list + 1] = { key = key, shift = try(function() return m.bShift end) == true,
                            ctrl = try(function() return m.bCtrl end) == true, alt = try(function() return m.bAlt end) == true }
                    end
                end)
            end)
            if keySource ~= src[1] then keySource = src[1] log("keys read from %s: wheel %s, picker %s", src[1],
                table.concat(found.wheel, ","), table.concat(found.picker, ",")) end
            if #found.wheel > 0 then keys.wheel = found.wheel end
            if #found.picker > 0 then keys.picker = found.picker end
            for i = 1, #Config.SlotKeys do if found.slots[i] then keys.slots[i] = found.slots[i] end end
            return
        end
    end
    if keySource ~= "none" then keySource = "none" log("no readable action mapping list, keeping the default keys") end
end

-- Wheel -----------------------------------------------------------------------------------------------------
-- The wheel is built from plain widgets: one bordered picture per loadout on a circle. It does not use the game's
-- WBP_HotSlots, which refills its slots from the item hotbar and recentres the mouse on its own.

local wheel = { widget = nil, canvas = nil, label = nil, open = false, pinned = false, loadouts = nil, hovered = nil,
                hoverIdx = nil, slots = {}, wheelWasDown = false, pickerWasDown = false }


local function RootCanvas(w)
    local tree = try(function() return w.WidgetTree end)
    local root = Valid(tree) and try(function() return tree.RootWidget end)
    return Valid(root) and root or nil
end

local function NewWidget(className, outerWidget)
    local cls = StaticFindObject("/Script/UMG." .. className)
    local tree = try(function() return outerWidget.WidgetTree end)
    if not (Valid(cls) and Valid(tree)) then return nil end
    local w = try(function() return StaticConstructObject(cls, tree) end)
    return Valid(w) and w or nil
end

local function MakeText(outer, text, size)
    local tb = NewWidget("TextBlock", outer)
    if not tb then return nil end
    pcall(function() tb:SetText(FText(text)) end)
    if size then pcall(function() local f = tb.Font f.Size = size tb:SetFont(f) end) end
    pcall(function() tb:SetShadowOffset({ X = 1, Y = 1 }) end)
    return tb
end

local function LayoutLibrary() 
    local l = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    return Valid(l) and l or nil
end

-- Viewport size and mouse in slate units, which is what widget positions use. The UI scale is a DPI scale, so
-- following it here keeps the wheel sized with the rest of the interface, including after the slider moves.
local function ViewportMetrics()
    local l = LayoutLibrary()
    if not l then return nil end
    local world = UEHelpers.GetWorld()
    local size = try(function() return l:GetViewportSize(world) end)
    local scale = tonumber(try(function() return l:GetViewportScale(world) end)) or 1
    if not size or scale <= 0 then return nil end
    return { w = size.X / scale, h = size.Y / scale, px = size.X, py = size.Y, scale = scale }
end

local function CreateHost()
    local classPath = N.HostClass.name
    local cls = StaticFindObject(classPath)
    if not Valid(cls) then
        pcall(LoadAsset, N.HostClass.asset)
        cls = StaticFindObject(classPath)
    end
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    if not (Valid(cls) and Valid(wbl)) then log("host widget class not found") return nil end
    local host = try(function() return wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController()) end)
    if not Valid(host) then log("could not create the wheel host") return nil end
    -- The host's own contents are replaced with an empty canvas before it is first drawn.
    local tree = try(function() return host.WidgetTree end)
    local canvasClass = StaticFindObject("/Script/UMG.CanvasPanel")
    local canvas = Valid(tree) and Valid(canvasClass) and try(function() return StaticConstructObject(canvasClass, tree) end)
    if not Valid(canvas) then log("could not build the wheel canvas") return nil end
    local ok, err = pcall(function() tree.RootWidget = canvas end)
    if not ok then log("could not set the wheel root: %s", tostring(err)) return nil end
    return host, canvas
end

-- The R hotbar's ring material on an Image under the slots. The material draws Segments arcs and lights
-- the CurrentIndex one, so it is driven from the loadout count and the hovered index.
local function RingParam(name, value)
    local dyn = wheel.ring and wheel.ring.dyn
    if Valid(dyn) then pcall(function() dyn:SetScalarParameterValue(FName(name), value) end) end
end

local function BuildRing()
    local img = NewWidget("Image", wheel.widget)
    if not img then log("could not build the ring image") return end
    local object = N.RingMaterial.name .. "." .. N.RingMaterial.name:match("[^/]+$")
    local mat = StaticFindObject(object)
    if not Valid(mat) then
        pcall(LoadAsset, N.RingMaterial.name)
        mat = StaticFindObject(object)
    end
    if not Valid(mat) then log("ring material not found") return end
    pcall(function() img:SetBrushFromMaterial(mat) end)
    local dyn = try(function() return img:GetDynamicMaterial() end)
    local size = Config.WheelRingSize
    pcall(function() img:SetBrushSize({ X = size, Y = size }) end)
    pcall(function() img:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    local slot = try(function() return wheel.canvas:AddChildToCanvas(img) end)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetPosition({ X = 0, Y = 0 })
        slot:SetAutoSize(true)
        slot:SetZOrder(-1)
    end)
    wheel.ring = { image = img, dyn = dyn }
    log("ring built: dynamic material %s", Valid(dyn) and "ok" or "missing")
end

local function EnsureWheel()
    if Valid(wheel.widget) and Valid(wheel.canvas) then return wheel.widget end
    local host, canvas = CreateHost()
    if not host then return nil end
    pcall(function() host:AddToViewport(50) end)
    pcall(function() host:SetVisibility(COLLAPSED) end)
    pcall(function() ModRef:SetSharedVariable("LoadoutWheelWidget", host) end)
    wheel.widget, wheel.canvas, wheel.slots, wheel.label, wheel.ring = host, canvas, {}, nil, nil
    BuildRing()
    local label = MakeText(host, "", 28)
    if label then
        local slot = try(function() return canvas:AddChildToCanvas(label) end)
        pcall(function()
            slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
            slot:SetAlignment({ X = 0.5, Y = 0.5 })
            slot:SetPosition({ X = 0, Y = 0 })
            slot:SetAutoSize(true)
        end)
        pcall(function() label:SetJustification(1) end) -- ETextJustify::Center
        wheel.label = label
    end
    log("wheel created")
    return host
end

local function SetLabel(text)
    if Valid(wheel.label) then pcall(function() wheel.label:SetText(FText(text:upper())) end) end
end

local function ClearSlots()
    for _, s in ipairs(wheel.slots) do
        if Valid(s.widget) then pcall(function() s.widget:RemoveFromParent() end) end
    end
    wheel.slots = {}
end

-- ClearIcon or the slot's own state may leave the picture or a parent collapsed, so show the chain up to the slot.
local function RevealChain(img, stop)
    local w, n = img, 0
    while Valid(w) and n < 6 do
        if stop and Addr(w) == Addr(stop) then break end
        local v = try(function() return w:GetVisibility() end)
        if v == COLLAPSED or v == 2 then pcall(function() w:SetVisibility(SELF_HIT_TEST_INVISIBLE) end) end
        w = try(function() return w:GetParent() end)
        n = n + 1
    end
end

-- The slots are the game's own hotbar slot widget, so they look like the R hotbar's. Nothing fills them from the
-- hotbar, because no WBP_HotSlots instance is involved.
local function BuildSlots(count)
    ClearSlots()
    local cls = StaticFindObject(N.HostClass.name)
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    for i = 1, count do
        local widget = Valid(cls) and Valid(wbl) and try(function()
            return wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController())
        end)
        if Valid(widget) then
            local deg = -90 + 360 / count * (i - 1)
            local x = math.cos(math.rad(deg)) * Config.WheelRadius
            local y = math.sin(math.rad(deg)) * Config.WheelRadius
            local slot = try(function() return wheel.canvas:AddChildToCanvas(widget) end)
            pcall(function()
                slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
                slot:SetAlignment({ X = 0.5, Y = 0.5 })
                slot:SetPosition({ X = x, Y = y })
                slot:SetAutoSize(true)
            end)
            wheel.slots[i] = { widget = widget, image = try(function() return widget[N.SlotIconImage.name] end) }
        end
    end
    -- The game's own label font for the center text.
    local first = wheel.slots[1]
    local font = first and try(function() return first.widget[N.SlotIconAmount.name].Font end)
    if font and Valid(wheel.label) then
        pcall(function()
            font.Size = Config.LabelSize
            font.OutlineSettings = { OutlineSize = 2, OutlineColor = { R = 0, G = 0, B = 0, A = 1 } }
            wheel.label:SetFont(font)
        end)
    end
end

-- Pictures and numbers, on open and after an icon is chosen.
local function PaintIcons()
    local lo = wheel.loadouts
    local filled = 0
    for i, s in ipairs(wheel.slots) do
        pcall(function() s.widget[N.SlotIconClear.name](s.widget) end)
        pcall(function() s.widget:SetInputLabel(FName(tostring(i))) end)
        if SetFirstTexture(s.image, IconCandidates(i, lo), Config.WheelIconSize) then
            RevealChain(s.image, s.widget)
            filled = filled + 1
        end
    end
    return filled
end

-- Ring segment, scale and tint, on every hover change.
local function PaintSlots()
    local lo = wheel.loadouts
    RingParam(N.RingSegments.name, lo.count)
    RingParam(N.RingIndex.name, wheel.hoverIdx or -1)
    for i, s in ipairs(wheel.slots) do
        local hot = wheel.hoverIdx == i - 1
        local tint = lo.current == i - 1 and { R = 0.6, G = 1, B = 0.6, A = 1 } or { R = 1, G = 1, B = 1, A = 1 }
        pcall(function() s.widget:SetColorAndOpacity(tint) end)
        pcall(function() s.widget:SetRenderScale(hot and { X = Config.WheelHoverScale, Y = Config.WheelHoverScale } or { X = 1, Y = 1 }) end)
    end
end

-- Index (0-based, clockwise from the top) of the slot the mouse points at, or nil near the center.
local function ComputeHover()
    local lo = wheel.loadouts
    local m = ViewportMetrics()
    local l = LayoutLibrary()
    local mouse = m and try(function() return l:GetMousePositionOnViewport(UEHelpers.GetWorld()) end)
    if not (lo and mouse) then return nil end
    local dx, dy = mouse.X - m.w / 2, mouse.Y - m.h / 2
    if math.sqrt(dx * dx + dy * dy) < Config.WheelDeadZone then return nil end
    local deg = math.deg(math.atan(dy, dx))
    local step = 360 / lo.count
    return math.floor(((deg + 90 + step / 2) % 360) / step)
end

local function HoveredIndex() return wheel.hoverIdx end

local function SetInputMode(open)
    local pc = UEHelpers.GetPlayerController()
    if not Valid(pc) then return end
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    pcall(function() pc.bShowMouseCursor = open end)
    pcall(function() pc:SetIgnoreLookInput(open) end)
    if Valid(wbl) then
        if open then
            pcall(function() wbl:SetInputMode_GameAndUIEx(pc, nil, 0, false) end)
        else
            pcall(function() wbl:SetInputMode_GameOnly(pc) end)
        end
    end
end

-- The ring, the slots and the name label, hidden while the picker is shown from the inventory.
local function SetWheelParts(show)
    local v = show and SELF_HIT_TEST_INVISIBLE or COLLAPSED
    if wheel.ring and Valid(wheel.ring.image) then pcall(function() wheel.ring.image:SetVisibility(v) end) end
    if Valid(wheel.label) then pcall(function() wheel.label:SetVisibility(v) end) end
    for _, sl in ipairs(wheel.slots) do
        if Valid(sl.widget) then pcall(function() sl.widget:SetVisibility(v) end) end
    end
end

-- Visits w's descendants, entering nested user widgets through their WidgetTree.
local function FindChild(w, pred, depth)
    if depth > 14 or not Valid(w) then return nil end
    if depth > 0 and pred(w) then return w end
    local tree = try(function() return w.WidgetTree end)
    local inner = Valid(tree) and try(function() return tree.RootWidget end)
    if Valid(inner) then return FindChild(inner, pred, depth + 1) end
    local n = try(function() return w:GetChildrenCount() end) or 0
    for i = 0, n - 1 do
        local found = FindChild(try(function() return w:GetChildAt(i) end), pred, depth + 1)
        if found then return found end
    end
    return nil
end


local ClosePicker -- defined with the picker below

local function OpenWheel()
    local pc = UEHelpers.GetPlayerController()
    -- Another menu or the chat owns the cursor, so a G typed there must not open the wheel.
    if try(function() return pc.bShowMouseCursor end) then return end
    local comp = PlayerComponent()
    if not comp then log("no player component yet") return end
    local lo = ReadLoadouts(comp, true)
    if lo.count < 2 then ShowMessage(lo.count == 0 and "No loadouts yet" or "Only one loadout") return end
    if not EnsureWheel() then return end
    wheel.loadouts, wheel.hoverIdx, wheel.hovered = lo, nil, nil
    if #wheel.slots ~= lo.count then BuildSlots(lo.count) end
    local filled = PaintIcons()
    PaintSlots()
    wheel.panelMode = false
    SetWheelParts(true)
    pcall(function() wheel.widget:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    SetInputMode(true)
    local m = ViewportMetrics()
    if m then pcall(function() pc:SetMouseLocation(math.floor(m.px / 2), math.floor(m.py / 2)) end) end
    wheel.open, wheel.pinned = true, false
    SetLabel("")
    log("wheel open: %d loadouts, %d icons, current %s, viewport %s", lo.count, filled, tostring(lo.current),
        m and string.format("%.0fx%.0f at scale %.2f", m.w, m.h, m.scale) or "unknown")
end

local function CloseWheel(select)
    if not wheel.open then return end
    local idx = ComputeHover()
    log("closing: select %s, hovered %s, current %s", tostring(select), tostring(idx), tostring(wheel.loadouts and wheel.loadouts.current))
    if ClosePicker then ClosePicker() end
    pcall(function() wheel.widget:SetVisibility(COLLAPSED) end)
    SetInputMode(false)
    wheel.open, wheel.pinned = false, false
    local lo = wheel.loadouts
    if not (select and idx and lo and idx >= 0 and idx < lo.count) then return end
    if idx == lo.current then return end
    local comp = PlayerComponent()
    if not comp then return end
    -- The list was read when the wheel opened. Switch only if that loadout is still at that position.
    local now = ReadLoadouts(comp)
    if idx >= now.count or now.names[idx + 1] ~= lo.names[idx + 1] then log("loadouts changed, no switch") return end
    local ok, err = pcall(function() comp[N.ChangeLoadout.name](comp, idx) end)
    log("switch to loadout %d (%s): %s", idx, lo.names[idx + 1] or "?", ok and "ok" or tostring(err))
end

local ClosePanelPicker, RefreshPanelIcon -- defined with the inventory panel below

-- Icon picker -----------------------------------------------------------------------------------------------
-- A grid of the icons of items in the player's bag, a side panel with what each hand holds, and a bottom row with OK,
-- the two hand buttons and Cancel. The buttons are the game's UI_Button_C where it can be made. Clicks are polled,
-- never bound with OnClicked:Add, which crashed the game.
-- The picker keeps icon paths, a loadout name and widgets, never an inventory item. Every widget is checked with Valid
-- before use, and the list is read again from the bag every PickerRefreshSeconds while it is open.

local picker = { root = nil, open = false, loadoutName = nil, lo = nil, index = nil, page = 1, list = {}, buttons = {},
                 pending = nil, sig = nil, refreshedAt = -math.huge, pressed = {} }

local NORMAL_COLOR = { R = 0.12, G = 0.1, B = 0.08, A = 0.9 }
local SELECTED_COLOR = { R = 0.6, G = 0.45, B = 0.15, A = 1 }

local function MakeButton(outer, child)
    local b = NewWidget("Button", outer)
    if not b then return nil end
    if child then pcall(function() b:SetContent(child) end) end
    pcall(function() b:SetBackgroundColor(NORMAL_COLOR) end)
    return b
end

local function SetGameButtonLabel(b, text)
    if not Valid(b) then return end
    pcall(function() b[N.GameButtonText.name] = FText(text) end)
    local tb = FindChild(b, function(x) return Name(x) == N.GameButtonTextBlock.name end, 0)
    if Valid(tb) then pcall(function() tb:SetText(FText(text)) end) end
end

-- A live UI_Button_C other than the ones this mod made, whose style and font the new buttons copy.
local function SampleButton(except)
    for _, b in ipairs(FindAllOf(N.GameButtonClass.name:match("[^.]+$")) or {}) do
        local full = try(function() return b:GetFullName() end) or ""
        if Valid(b) and Addr(b) ~= Addr(except) and full:find("/Engine/Transient", 1, true) and not full:find("Default__", 1, true)
            and try(function() return b[N.GameButtonStyle.name] end) ~= nil then
            return b
        end
    end
    return nil
end

-- A UI_Button_C with the label, or a plain Button holding a text block when the game's class is not available.
local function NewGameButton(label)
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local cls = StaticFindObject(N.GameButtonClass.name)
    if not Valid(cls) then
        pcall(LoadAsset, N.GameButtonClass.asset)
        cls = StaticFindObject(N.GameButtonClass.name)
    end
    local b = Valid(cls) and Valid(wbl) and try(function() return wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController()) end)
    if not Valid(b) then return MakeButton(wheel.widget, MakeText(wheel.widget, label, 18)) end
    local src = SampleButton(b)
    for _, field in ipairs({ N.GameButtonStyle.name, N.GameButtonFont.name }) do
        local v = src and try(function() return src[field] end)
        if v ~= nil and v ~= false then pcall(function() b[field] = v end) end
    end
    SetGameButtonLabel(b, label)
    -- PreConstruct copies the ButtonText variable over the text when the button is first drawn.
    ExecuteInGameThreadAfterFrames(5, function() SetGameButtonLabel(b, label) end)
    return b
end

-- The Button inside a UI_Button_C, or the widget itself for a plain Button.
local function InnerButton(b)
    local inner = try(function() return b[N.GameButtonInner.name] end)
    return Valid(inner) and inner or b
end

local function SetText(tb, text)
    if Valid(tb) then pcall(function() tb:SetText(FText(text)) end) end
end

local OTHER = #Icons + 1
local iconCategory = {}
for ci, cat in ipairs(Icons) do for _, path in ipairs(cat.icons) do iconCategory[path] = ci end end
local bagWarned = false

local function ItemName(id) return (id:gsub("^%a+_", ""):gsub("_", " ")) end

-- The icons on offer, packed: the bag's items now, the hands' items, and the stored items of the active loadout only
-- when the bag cannot say what is equipped. An icon whose texture does not load is left out here, so the grid has no
-- gap. Nothing from the full icon folder is offered, so no unseen item shows.
local function RebuildList(lo)
    local set = {}
    if lo.bag then
        for path in pairs(lo.bag.icons) do set[path] = true end
    elseif not bagWarned then
        bagWarned = true
        log("could not read the bag (%s), the picker shows only the icons of the active loadout", N.InventoryProperty.name)
    end
    for _, side in ipairs({ "left", "right" }) do
        local id = lo.now[side]
        if id and ItemIcons[id] then set[ItemIcons[id]] = true end
    end
    if not (lo.bag and lo.bag.tagged > 0) and lo.current then
        for path in pairs(lo.iconsOf[lo.current + 1] or {}) do set[path] = true end
    end
    local list = {}
    for path in pairs(set) do
        if Texture(path) then list[#list + 1] = path end
    end
    table.sort(list, function(a, b)
        local ca, cb = iconCategory[a] or OTHER, iconCategory[b] or OTHER
        if ca ~= cb then return ca < cb end
        return a < b
    end)
    picker.list = list
end

local function PageCount() return math.max(1, math.ceil(#picker.list / math.max(1, #picker.buttons))) end

-- Fills the grid from the first icon of the page, in order, and collapses the cells after the last one, so no
-- cell inside the grid is empty. An icon that stops loading is dropped and the page is filled again.
local function ShowPage()
    local per = #picker.buttons
    for _ = 1, 3 do
        local dropped = false
        local first = (picker.page - 1) * per
        for i, entry in ipairs(picker.buttons) do
            local path = picker.list[first + i]
            if path and not (Valid(entry.image) and SetImageTexture(entry.image, path)) then
                table.remove(picker.list, first + i)
                dropped = true
                break
            end
            entry.path = path
            if Valid(entry.button) then
                pcall(function() entry.button:SetVisibility(path and VISIBLE or COLLAPSED) end)
                pcall(function() entry.button:SetBackgroundColor(path and path == picker.pending and SELECTED_COLOR or NORMAL_COLOR) end)
            end
        end
        if not dropped then break end
    end
    picker.page = math.max(1, math.min(picker.page, PageCount()))
    local pages = PageCount()
    SetText(picker.pageText, string.format("Page %d of %d, %d icons", picker.page, pages, #picker.list))
    for _, b in ipairs({ picker.prev, picker.next }) do
        if Valid(b) then pcall(function() b:SetVisibility(pages > 1 and VISIBLE or COLLAPSED) end) end
    end
end

local function SetPicture(img, candidates, size)
    if SetFirstTexture(img, candidates, size) then return true end
    if Valid(img) then pcall(function() img:SetVisibility(COLLAPSED) end) end
    return false
end

-- The side panel: the selection, then each hand with its item's icon and name, then the note.
local function PaintPickerPanel()
    local lo, index = picker.lo, picker.index
    if not (lo and index) then return end
    local size = Config.PickerHandIconSize
    for _, h in ipairs({ { "left", picker.leftImage, picker.leftText, "Left hand" },
                         { "right", picker.rightImage, picker.rightText, "Right hand" } }) do
        local id = lo.now[h[1]]
        SetPicture(h[2], { id and ItemIcons[id] or nil }, size)
        SetText(h[3], h[4] .. "\n" .. (id and ItemName(id) or "Empty"))
    end
    local p = picker.pending
    local text = "Nothing selected"
    if p == HAND_LEFT or p == HAND_RIGHT then
        local side = p == HAND_LEFT and "left" or "right"
        text = (side == "left" and "Left" or "Right") .. " hand icon"
        if not HandIcon(lo, index, side) then text = text .. "\n(hand empty, shows the default)" end
    elseif p then
        text = "This icon"
    end
    SetText(picker.selectedText, text)
    SetPicture(picker.selectedImage, Candidates(p, index, lo), size)
    SetText(picker.title, string.format("Icon for %s", picker.loadoutName or "?"))
end

local function AddH(box, w, pad)
    local sl = try(function() return box:AddChildToHorizontalBox(w) end)
    if pad and sl then pcall(function() sl:SetPadding(pad) end) end
end
local function AddV(box, w, pad)
    local sl = try(function() return box:AddChildToVerticalBox(w) end)
    if pad and sl then pcall(function() sl:SetPadding(pad) end) end
end

-- One side panel row, a picture and a text. Returns both.
local function PanelRow(w, parent)
    local row, img, tb = NewWidget("HorizontalBox", w), NewWidget("Image", w), MakeText(w, "", 16)
    if not (row and img and tb) then return nil, nil end
    pcall(function() img:SetBrushSize({ X = Config.PickerHandIconSize, Y = Config.PickerHandIconSize }) end)
    AddH(row, img, { Left = 0, Top = 0, Right = 10, Bottom = 0 })
    AddH(row, tb)
    AddV(parent, row, { Left = 0, Top = 6, Right = 0, Bottom = 0 })
    return img, tb
end

local function BuildPicker()
    local w = wheel.widget
    local canvas = RootCanvas(w)
    if not canvas then return false end
    local border, box, mid, left = NewWidget("Border", w), NewWidget("VerticalBox", w), NewWidget("HorizontalBox", w), NewWidget("VerticalBox", w)
    local grid, pageRow, bottom = NewWidget("UniformGridPanel", w), NewWidget("HorizontalBox", w), NewWidget("HorizontalBox", w)
    local side, sideBox = NewWidget("Border", w), NewWidget("VerticalBox", w)
    if not (border and box and mid and left and grid and pageRow and bottom and side and sideBox) then
        log("could not build the icon picker") return false
    end
    pcall(function() border:SetBrushColor({ R = 0.03, G = 0.025, B = 0.02, A = 0.92 }) end)
    pcall(function() border:SetPadding({ Left = 16, Top = 12, Right = 16, Bottom = 12 }) end)
    pcall(function() border:SetContent(box) end)
    pcall(function() side:SetBrushColor({ R = 0.09, G = 0.07, B = 0.05, A = 0.95 }) end)
    pcall(function() side:SetPadding({ Left = 12, Top = 10, Right = 12, Bottom = 10 }) end)
    pcall(function() side:SetContent(sideBox) end)
    local slot = try(function() return canvas:AddChildToCanvas(border) end)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetAutoSize(true)
        slot:SetZOrder(10)
    end)

    picker.title = MakeText(w, "", 22)
    if picker.title then AddV(box, picker.title, { Left = 0, Top = 0, Right = 0, Bottom = 8 }) end
    AddV(box, mid)
    AddH(mid, left)
    AddH(mid, side, { Left = 16, Top = 0, Right = 0, Bottom = 0 })

    -- A grid that fills its column spreads the few cells of the last page across the whole width.
    local gridSlot = try(function() return left:AddChildToVerticalBox(grid) end)
    if gridSlot then pcall(function() gridSlot:SetHorizontalAlignment(1) end) end
    pcall(function() grid:SetSlotPadding({ Left = 3, Top = 3, Right = 3, Bottom = 3 }) end)
    picker.buttons = {}
    for r = 0, Config.PickerRows - 1 do
        for c = 0, Config.PickerColumns - 1 do
            local img = NewWidget("Image", w)
            local b = img and MakeButton(w, img)
            if b then
                pcall(function() img:SetBrushSize({ X = Config.PickerIconSize, Y = Config.PickerIconSize }) end)
                pcall(function() grid:AddChildToUniformGrid(b, r, c) end)
                picker.buttons[#picker.buttons + 1] = { button = b, image = img }
            end
        end
    end
    AddV(left, pageRow, { Left = 0, Top = 8, Right = 0, Bottom = 0 })
    picker.prev, picker.next = NewGameButton("< Prev"), NewGameButton("Next >")
    picker.pageText = MakeText(w, "", 16)
    if picker.prev then AddH(pageRow, picker.prev, { Left = 0, Top = 0, Right = 12, Bottom = 0 }) end
    if picker.pageText then AddH(pageRow, picker.pageText, { Left = 0, Top = 6, Right = 12, Bottom = 0 }) end
    if picker.next then AddH(pageRow, picker.next) end

    local function Header(text)
        local tb = MakeText(w, text, 18)
        if tb then AddV(sideBox, tb, { Left = 0, Top = 10, Right = 0, Bottom = 0 }) end
    end
    Header("Selected icon")
    picker.selectedImage, picker.selectedText = PanelRow(w, sideBox)
    Header("In your hands now")
    picker.leftImage, picker.leftText = PanelRow(w, sideBox)
    picker.rightImage, picker.rightText = PanelRow(w, sideBox)
    local note = MakeText(w, table.concat(Config.HandNote, "\n"), 14)
    if note then AddV(sideBox, note, { Left = 0, Top = 14, Right = 0, Bottom = 0 }) end

    AddV(box, bottom, { Left = 0, Top = 12, Right = 0, Bottom = 0 })
    picker.okButton, picker.leftButton = NewGameButton("OK"), NewGameButton("Use left hand icon")
    picker.rightButton, picker.cancelButton = NewGameButton("Use right hand icon"), NewGameButton("Cancel")
    for _, b in ipairs({ picker.okButton, picker.leftButton, picker.rightButton, picker.cancelButton }) do
        if b then AddH(bottom, b, { Left = 0, Top = 0, Right = 10, Bottom = 0 }) end
    end
    picker.root = border
    log("icon picker built: %d icon buttons, game buttons %s", #picker.buttons,
        Valid(try(function() return picker.okButton[N.GameButtonInner.name] end)) and "ok" or "plain")
    return true
end

-- Reads the bag and the loadouts again. Returns false when the loadout being edited no longer exists. The grid, the
-- panel and the selection are redrawn only when what they show changed.
local function RefreshPicker(force)
    local comp = PlayerComponent()
    if not comp then return false end
    local lo = ReadLoadouts(comp, true)
    local index
    for i = 1, lo.count do
        if lo.names[i] == picker.loadoutName then index = i break end
    end
    if not index then return false end
    local sig = table.concat({ lo.bag and lo.bag.sig or "nobag", tostring(lo.now.left), tostring(lo.now.right), index, lo.count,
        lo.current or "-" }, "|")
    if not force and sig == picker.sig then return true end
    picker.lo, picker.index, picker.sig = lo, index, sig
    RebuildList(lo)
    PaintPickerPanel()
    ShowPage()
    return true
end

local function ShowPicker(loadoutName)
    if not (Valid(picker.root) or BuildPicker()) then return false end
    picker.loadoutName, picker.pressed, picker.sig, picker.page = loadoutName, {}, nil, 1
    picker.pending = choices[CharacterKey() .. "\t" .. loadoutName] or HAND_LEFT
    if not RefreshPicker(true) then return false end
    for i, path in ipairs(picker.list) do
        if path == picker.pending then picker.page = math.ceil(i / #picker.buttons) break end
    end
    ShowPage()
    pcall(function() picker.root:SetVisibility(VISIBLE) end)
    picker.open, picker.refreshedAt = true, os.clock()
    return true
end

local function OpenPicker()
    if not editIcons then ShowMessage("Loadout icon editing is off (Gameplay settings)") return end
    local idx = HoveredIndex()
    local lo = wheel.loadouts
    if not (idx and lo and idx >= 0 and idx < lo.count) then ShowMessage("Point at a loadout first") return end
    if not ShowPicker(lo.names[idx + 1]) then return end
    wheel.pinned = true
    local pc = UEHelpers.GetPlayerController()
    picker.cursorWas = try(function() return pc.bShowMouseCursor end)
    pcall(function() pc.bShowMouseCursor = true end)
end

ClosePicker = function()
    if not picker.open then return end
    if Valid(picker.root) then pcall(function() picker.root:SetVisibility(COLLAPSED) end) end
    picker.open = false
    -- Fixes the next wheel key press being ignored: OpenWheel skips while the cursor shows.
    local pc = UEHelpers.GetPlayerController()
    if picker.cursorWas ~= nil and Valid(pc) then pcall(function() pc.bShowMouseCursor = picker.cursorWas end) end
    picker.cursorWas = nil
end

-- Saves the selection for the loadout, if that loadout still exists under the same name. Returns true when saved.
local function ApplyPending()
    local name, choice = picker.loadoutName, picker.pending
    local comp = PlayerComponent()
    local lo = comp and ReadLoadouts(comp)
    local found = false
    for i = 1, lo and lo.count or 0 do if lo.names[i] == name then found = true end end
    if not (name and choice and found) then ShowMessage("That loadout is gone, the icon was not saved", C.Colors.Yellow) return false end
    choices[CharacterKey() .. "\t" .. name] = choice
    SaveChoices()
    if wheel.loadouts and #wheel.slots > 0 then PaintIcons() end
    if RefreshPanelIcon then RefreshPanelIcon() end
    log("icon for %s set to %s", name, choice)
    return true
end

-- A click is a press then release while hovered. Buttons swallow the mouse, so the PlayerInput never sees it.
local function Clicked(id, button)
    if not Valid(button) then return false end
    local inner = InnerButton(button)
    local hovered = try(function() return inner:IsHovered() end) == true
    -- The dev test driver cannot press the mouse, so it raises this shared flag over a hovered button instead.
    local fake = hovered and try(function() return ModRef:GetSharedVariable("SNMAS.test.click") end) == "1"
    if fake then pcall(function() ModRef:SetSharedVariable("SNMAS.test.click", "") end) return true end
    local down = try(function() return inner:IsPressed() end) == true
    local was = picker.pressed[id]
    picker.pressed[id] = down
    return was and not down and hovered
end

-- Closes the picker after OK or Cancel. From the wheel it closes the wheel too.
local function EndPicker()
    if wheel.panelMode then ClosePanelPicker() return end
    ClosePicker()
    wheel.pinned = false
    CloseWheel(false)
end

local function Select(choice)
    picker.pending = choice
    PaintPickerPanel()
    ShowPage()
end

local function PollPicker()
    if not Valid(picker.root) then EndPicker() return end
    if Clicked("cancel", picker.cancelButton) then EndPicker() return end
    if Clicked("ok", picker.okButton) then ApplyPending() EndPicker() return end
    if Clicked("left", picker.leftButton) then Select(HAND_LEFT) end
    if Clicked("right", picker.rightButton) then Select(HAND_RIGHT) end
    local pages = PageCount()
    if Clicked("prev", picker.prev) then picker.page = picker.page > 1 and picker.page - 1 or pages ShowPage() end
    if Clicked("next", picker.next) then picker.page = picker.page < pages and picker.page + 1 or 1 ShowPage() end
    for i, entry in ipairs(picker.buttons) do
        if entry.path and Clicked("icon" .. i, entry.button) then Select(entry.path) end
    end
    local now = os.clock()
    if now - picker.refreshedAt >= Config.PickerRefreshSeconds then
        picker.refreshedAt = now
        if not RefreshPicker(false) then
            ShowMessage("The loadout was deleted or renamed, the picker was closed", C.Colors.Yellow)
            EndPicker()
        end
    end
end

-- Main loop -------------------------------------------------------------------------------------------------

-- A slot key whose loadout was deleted. The game deletes a loadout in the inventory, the loadouts after it move up,
-- and a bound key past the new count has nothing to switch to. The count seen last is saved, so a drop in it marks
-- the keys that lost their loadout, and the first press of each shows one warning.
-- A key below the new count may now point at another loadout. The name each key last pointed to is saved, and after a
-- drop the first press of such a key shows what changed and does not switch. A rename keeps the count, so it switches.
local deletedSlots = {}
local shiftedSlots = {}
local function ObserveCount(lo)
    local count = lo.count
    -- CharacterName reads as an unusable object in the world, so every character shares the "default" key. Swapping
    -- characters in one session can show one false warning.
    local who = CharacterKey()
    local before = knownCount[who]
    local names = slotNames[who] or {}
    slotNames[who] = names
    local dirty = false
    if before and count < before then
        for i = count + 1, before do deletedSlots[i] = true end
        for i = 1, count do
            if names[i] and lo.names[i] and names[i] ~= lo.names[i] then shiftedSlots[i] = true end
        end
        for i = count + 1, 9 do
            if names[i] then names[i] = nil dirty = true end
        end
    end
    for i = 1, count do
        deletedSlots[i] = nil
        if not names[i] and lo.names[i] then names[i] = lo.names[i] dirty = true end
        if names[i] == lo.names[i] then shiftedSlots[i] = nil end
    end
    if before ~= count or dirty then
        knownCount[who] = count
        SaveChoices()
    end
end

local function KeyLabel(chord)
    local names = { One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9" }
    local parts = {}
    if chord.ctrl then parts[#parts + 1] = "Ctrl" end
    if chord.alt then parts[#parts + 1] = "Alt" end
    if chord.shift then parts[#parts + 1] = "Shift" end
    parts[#parts + 1] = names[chord.key] or chord.key
    return table.concat(parts, "+")
end

-- Switches to the loadout at the 0-based index. A slot with no loadout, or the loadout that is already active, does
-- nothing. A menu that owns the cursor ignores the key, as for the wheel.
local function SwitchToSlot(idx)
    local pc = UEHelpers.GetPlayerController()
    if try(function() return pc.bShowMouseCursor end) then return end
    local comp = PlayerComponent()
    if not comp then return end
    local lo = ReadLoadouts(comp)
    ObserveCount(lo)
    local chord = keys.slots[idx + 1] and keys.slots[idx + 1][1]
    local label = chord and KeyLabel(chord) or ("Loadout " .. (idx + 1))
    if idx >= lo.count then
        if deletedSlots[idx + 1] then
            deletedSlots[idx + 1] = nil
            ShowMessage(string.format("Hotkey %s: its loadout was deleted", label), C.Colors.Yellow)
        end
        return
    end
    local who = CharacterKey()
    local names = slotNames[who]
    local now, was = lo.names[idx + 1], names and names[idx + 1]
    if names and now and was ~= now then
        names[idx + 1] = now
        SaveChoices()
        if shiftedSlots[idx + 1] then
            shiftedSlots[idx + 1] = nil
            local gone = true
            for _, n in ipairs(lo.names) do if n == was then gone = false end end
            ShowMessage(string.format(gone and "Hotkey %s now opens %s. %s was deleted. Press again to switch."
                or "Hotkey %s now opens %s. %s moved to another key. Press again to switch.", label, now, was), C.Colors.Yellow)
            return
        end
    end
    if idx == lo.current then return end
    local ok, err = pcall(function() comp[N.ChangeLoadout.name](comp, idx) end)
    log("slot key: switch to loadout %d (%s): %s", idx, lo.names[idx + 1] or "?", ok and "ok" or tostring(err))
end

local Schedule
-- Native reports the presses, so the loop does not poll keys. While the wheel is open Poll reads wheelSub and
-- pickerSub, which it needs for the release. Closed, an edge opens the wheel or switches the slot.
local wheelSub, pickerSub
local function BindKeys()
    wheelSub = C.KeyWatch.Bind("wheel:wheel", keys.wheel, function(down)
        if wheel.open then return end
        local was = wheel.wheelWasDown
        log("wheel key %s (open false)", down and "down" or "up")
        wheel.wheelWasDown = down
        if down and not was then OpenWheel() if wheel.open then Schedule(true) end end
    end)
    pickerSub = C.KeyWatch.Bind("wheel:picker", keys.picker, function(down) if not wheel.open then wheel.pickerWasDown = down end end)
    for i = 1, #Config.SlotKeys do
        C.KeyWatch.Bind("wheel:slot" .. i, keys.slots[i] or {}, function(down)
            if down and not wheel.open then SwitchToSlot(i - 1) end
        end)
    end
end

local function Poll()
    local pc = UEHelpers.GetPlayerController()
    if not Valid(pc) then return end
    local now = os.clock()
    if not wheel.open and now - keysReadAt > Config.KeyRefreshSeconds then
        keysReadAt = now
        ReadKeys()
        BindKeys()
        -- A count of 0 is skipped here, because the component reports it while the save loads.
        local comp = PlayerComponent()
        local n = comp and try(function() return comp[N.GetLoadoutCount.name](comp) end) or 0
        if n > 0 then
            local lo = ReadLoadouts(comp)
            ObserveCount(lo)
            if UpdateSlotLabels(lo) and RelabelInputRows then RelabelInputRows() end
        end
    end
    C.KeyWatch.Poll(pc, "wheel")
    local wheelDown, pickerDown = wheelSub.down, pickerSub.down
    local wheelPressed = wheelDown and not wheel.wheelWasDown
    local pickerPressed = pickerDown and not wheel.pickerWasDown
    if wheelDown ~= wheel.wheelWasDown then log("wheel key %s (open %s)", wheelDown and "down" or "up", tostring(wheel.open)) end
    wheel.wheelWasDown, wheel.pickerWasDown = wheelDown, pickerDown

    if not wheel.open then return end
    if not Valid(wheel.widget) then wheel.open = false return end

    if picker.open then
        if pickerPressed or wheelPressed then
            ClosePicker()
            wheel.pinned = false
            CloseWheel(false)
            return
        end
        PollPicker()
        return
    end

    local idx = ComputeHover()
    if idx ~= wheel.hovered then
        wheel.hovered, wheel.hoverIdx = idx, idx
        local lo = wheel.loadouts
        local l = LayoutLibrary()
        local mp = l and try(function() return l:GetMousePositionOnViewport(UEHelpers.GetWorld()) end)
        local vm = ViewportMetrics()
        log("hover %s (%s), mouse %s, viewport %s", tostring(idx), tostring(idx and lo and lo.names[idx + 1]),
            mp and string.format("%.0f,%.0f", mp.X, mp.Y) or "unreadable",
            vm and string.format("%.0fx%.0f px %.0fx%.0f scale %.2f", vm.w, vm.h, vm.px, vm.py, vm.scale) or "unreadable")
        SetLabel(idx and lo and lo.names[idx + 1] or "")
        PaintSlots()
    end
    if pickerPressed then OpenPicker() return end
    if not wheelDown and not wheel.pinned then CloseWheel(true) end
end

local loop, loopMs = nil, nil
function Schedule(fast)
    local idle = (C.KeyWatch.Native() and not C.KeyWatch.NeedsPoll("wheel")) and 1000 or Config.PollMs
    local ms = fast and Config.OpenPollMs or idle
    if loop and ms == loopMs then return end
    if loop then CancelDelayedAction(loop) end
    loopMs = ms
    loop = LoopInGameThreadWithDelay(ms, function()
        local ok, err = pcall(Poll)
        if not ok then log("error: %s", tostring(err)) end
        Schedule(wheel.open)
    end)
end

-- Settings rows ---------------------------------------------------------------------------------------------

local function ClassIs(name) return function(w) return Name(try(function() return w:GetClass() end)) == name end end

local function AddInputRow(page, action, label, onlyExisting)
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local sample = FindChild(page, ClassIs(N.ActionMappingClass.name), 0)
    local sampleRow = sample and FindChild(page, function(w)
        return Name(try(function() return w:GetClass() end)) == N.InputRowClass.name
            and FindChild(w, function(x) return Addr(x) == Addr(sample) end, 0) ~= nil
    end, 0)
    if not (Valid(wbl) and sample and sampleRow) then log("input page has no rebind row to copy yet") return false end
    local existing = FindChild(page, function(w)
        local a = try(function() return w.ActionName:ToString() end)
        return a == action
    end, 0)
    if existing then
        local old = FindChild(page, function(w)
            return Name(try(function() return w:GetClass() end)) == N.InputRowClass.name
                and FindChild(w, function(x) return Addr(x) == Addr(existing) end, 0) ~= nil
        end, 0)
        if old then
            pcall(function() old[N.RowLabelVariable.name] = FText(label) end)
            local etb = FindChild(old, function(w) return Name(w) == "LabelText" end, 0)
            if etb then pcall(function() etb:SetText(FText(label)) end) end
        end
        return true
    end
    if onlyExisting then return false end
    local parent = try(function() return sampleRow:GetParent() end)
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    local row = try(function() return wbl:Create(world, sampleRow:GetClass(), pc) end)
    local ctl = try(function() return wbl:Create(world, sample:GetClass(), pc) end)
    if not (Valid(parent) and Valid(row) and Valid(ctl)) then log("could not create the %s row", action) return false end
    pcall(function() row[N.RowLabelVariable.name] = FText(label) end)
    local tb = FindChild(row, function(w) return Name(w) == "LabelText" end, 0)
    if tb then pcall(function() tb:SetText(FText(label)) end) end
    pcall(function() ctl.ActionName = FName(action) end)
    pcall(function() ctl.MappingGroup = sample.MappingGroup end)
    pcall(function() ctl.KeyGroup = sample.KeyGroup end)
    local slotOk = pcall(function() row.Content1:SetContent(ctl) end)
    if not slotOk then
        local ns = FindChild(row, ClassIs("NamedSlot"), 0)
        slotOk = ns and pcall(function() ns:SetContent(ctl) end)
    end
    pcall(function() parent:AddChild(row) end)
    pcall(function() ctl:UpdateLabel() end)
    ExecuteInGameThreadAfterFrames(2, function()
        if tb and Valid(tb) then pcall(function() tb:SetText(FText(label)) end) end
        if Valid(ctl) then pcall(function() ctl:UpdateLabel() end) end
    end)
    log("added input row %s (%s)", label, slotOk and "ok" or "no slot")
    return true
end

-- Gameplay page: "Edit loadout icons" -----------------------------------------------------------------------

-- A SettingRow with the page's own CheckBox style. The mod polls the box while the page exists, so it needs no
-- delegate binding. Unchecked, the picker key does nothing.
local gameplay = { check = nil, loop = nil, last = nil }

local function CollectByClass(w, className, out, depth)
    if depth > 14 or not Valid(w) then return out end
    if depth > 0 and Name(try(function() return w:GetClass() end)) == className then out[#out + 1] = w end
    local tree = try(function() return w.WidgetTree end)
    local inner = Valid(tree) and try(function() return tree.RootWidget end)
    if Valid(inner) then return CollectByClass(inner, className, out, depth + 1) end
    local n = try(function() return w:GetChildrenCount() end) or 0
    for i = 0, n - 1 do CollectByClass(try(function() return w:GetChildAt(i) end), className, out, depth + 1) end
    return out
end

local function SetRowLabel(row, label)
    pcall(function() row[N.SettingRowLabelVar.name] = FText(label) end)
    local tb = FindChild(row, function(w) return Name(w) == N.SettingRowLabelText.name end, 0)
    if tb then pcall(function() tb:SetText(FText(label)) end) end
end

local function RowText(row)
    local tb = FindChild(row, function(w) return Name(w) == N.SettingRowLabelText.name end, 0)
    return tb and try(function() return tb:GetText():ToString() end)
end

local function PollEditToggle()
    local cb = gameplay.check
    if not Valid(cb) then return end
    local on = try(function() return cb:IsChecked() end)
    if on == nil or on == gameplay.last then return end
    gameplay.last = on
    if on ~= editIcons then
        editIcons = on
        SaveChoices()
        log("loadout icon editing %s", on and "on" or "off")
    end
end

local function AddGameplayRow(page)
    local rows = CollectByClass(page, N.SettingRowClass.name, {}, 0)
    local natives = {}
    for _, r in ipairs(rows) do
        if RowText(r) == Config.EditIconsLabel then
            pcall(function() r:RemoveFromParent() end)
        else
            natives[#natives + 1] = r
        end
    end
    local anchor = natives[#natives]
    local sampleBox = CollectByClass(page, N.CheckBoxClass.name, {}, 0)[1]
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    if not (anchor and Valid(wbl)) then log("gameplay page has no SettingRow yet") return false end
    local parent = try(function() return anchor:GetParent() end)
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    local row = try(function() return wbl:Create(world, anchor:GetClass(), pc) end)
    local cb = Valid(row) and NewWidget("CheckBox", row)
    if not (Valid(parent) and cb) then log("could not create the Edit loadout icons row") return false end
    if Valid(sampleBox) then pcall(function() cb.WidgetStyle = sampleBox.WidgetStyle end) end
    pcall(function() cb:SetIsChecked(editIcons) end)
    SetRowLabel(row, Config.EditIconsLabel)
    local slot = try(function() return row[N.SettingRowContent.name] end)
    if not Valid(slot) then slot = FindChild(row, ClassIs("NamedSlot"), 0) end
    if not (Valid(slot) and pcall(function() slot:SetContent(cb) end)) then log("row has no slot for the checkbox") return false end
    local idx = try(function() return parent:GetChildIndex(anchor) end)
    local inserted = idx and idx >= 0 and pcall(function() parent:InsertChildAt(idx + 1, row) end)
    if not inserted then pcall(function() parent:AddChild(row) end) end
    gameplay.check, gameplay.last = cb, editIcons
    if gameplay.loop then CancelDelayedAction(gameplay.loop) end
    gameplay.loop = LoopInGameThreadWithDelay(250, function() pcall(PollEditToggle) end)
    -- PreConstruct copies the row's Label variable over the text when the row is first drawn.
    ExecuteInGameThreadAfterFrames(2, function() if Valid(row) then SetRowLabel(row, Config.EditIconsLabel) end end)
    log("added the %s row", Config.EditIconsLabel)
    return true
end

local gameplayDone = {}

-- Returns true once the rows are on a live Input page. The settings UI may not exist yet at startup.
-- The Gameplay row is retried on the same schedule.
local function AddSettingsRows()
    local done = false
    local comp = PlayerComponent()
    if comp and (try(function() return comp[N.GetLoadoutCount.name](comp) end) or 0) > 0 then UpdateSlotLabels(ReadLoadouts(comp)) end
    for _, page in ipairs(FindAllOf("InputSettingsPage_C") or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        if Valid(page) and path:find("/Engine/Transient", 1, true) then
            local a = AddInputRow(page, Config.WheelAction, Config.WheelLabel)
            local b = AddInputRow(page, Config.PickerAction, Config.PickerLabel)
            for i = 1, #Config.SlotKeys do
                b = AddInputRow(page, Config.SlotAction .. i, SlotLabelFor(i)) and b
            end
            done = done or (a and b)
        end
    end
    for _, page in ipairs(FindAllOf("GameplaySettingsPage_C") or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        local key = Addr(page)
        if Valid(page) and path:find("/Engine/Transient", 1, true) and not gameplayDone[key] then
            gameplayDone[key] = AddGameplayRow(page) or nil
        end
    end
    return done
end

-- Rewrites the slot labels of the rows already on a live Input page after a rename, delete or reorder.
RelabelInputRows = function()
    for _, page in ipairs(FindAllOf("InputSettingsPage_C") or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        if Valid(page) and path:find("/Engine/Transient", 1, true) then
            for i = 1, #Config.SlotKeys do AddInputRow(page, Config.SlotAction .. i, SlotLabelFor(i), true) end
        end
    end
end

-- Inventory panel -------------------------------------------------------------------------------------------
-- The inventory's LOADOUTS box gets the active loadout's icon beside the dropdown, a Change icon button that opens
-- the picker. Buttons are polled, as in the picker.

local panel = { widget = nil, iconButton = nil, iconImage = nil, changeButton = nil, refreshedAt = -math.huge }

local function ActiveLoadout()
    local comp = PlayerComponent()
    if not comp then return nil end
    local lo = ReadLoadouts(comp, true)
    if lo.current == nil or lo.current < 0 or lo.current >= lo.count then return nil end
    return lo, lo.current
end

RefreshPanelIcon = function()
    if not (Valid(panel.widget) and Valid(panel.iconImage)) then return end
    local lo, idx = ActiveLoadout()
    if not lo then return end
    SetFirstTexture(panel.iconImage, IconCandidates(idx + 1, lo), Config.PanelIconSize)
end

local function OpenPanelPicker()
    local lo, idx = ActiveLoadout()
    if not lo then ShowMessage("No active loadout") return end
    if not EnsureWheel() then return end
    wheel.panelMode = true
    SetWheelParts(false)
    pcall(function() wheel.widget:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    if not ShowPicker(lo.names[idx + 1]) then
        wheel.panelMode = false
        pcall(function() wheel.widget:SetVisibility(COLLAPSED) end)
        return
    end
    picker.cursorWas = nil
    log("picker opened from the inventory for loadout %d (%s)", idx, tostring(picker.loadoutName))
end

ClosePanelPicker = function()
    ClosePicker()
    wheel.panelMode = false
    if Valid(wheel.widget) then pcall(function() wheel.widget:SetVisibility(COLLAPSED) end) end
end

local function InsertAt(parent, idx, widget)
    if pcall(function() parent:InsertChildAt(idx, widget) end) then return end
    local n = try(function() return parent:GetChildrenCount() end) or 0
    local kids = {}
    for i = idx, n - 1 do
        local c = try(function() return parent:GetChildAt(i) end)
        if Valid(c) then kids[#kids + 1] = c end
    end
    for _, c in ipairs(kids) do pcall(function() c:RemoveFromParent() end) end
    pcall(function() parent:AddChild(widget) end)
    for _, c in ipairs(kids) do pcall(function() parent:AddChild(c) end) end
end

local function TextButton(outer, text, font)
    local tb = NewWidget("TextBlock", outer)
    if tb then
        pcall(function() tb:SetText(FText(text)) end)
        if font then pcall(function() font.Size = Config.PanelFontSize tb:SetFont(font) end) end
        pcall(function() tb:SetColorAndOpacity({ SpecifiedColor = { R = 0.2, G = 0.12, B = 0.05, A = 1 }, ColorUseRule = 0 }) end)
    end
    local b = MakeButton(outer, tb)
    if b then pcall(function() b:SetBackgroundColor({ R = 0.9, G = 0.75, B = 0.5, A = 1 }) end) end
    return b
end

local function AttachPanel(w)
    if not Valid(w) then return false end
    local box = FindChild(w, function(x) return Name(x) == N.InventoryLoadoutBox.name end, 0)
    local combo = FindChild(w, function(x) return Name(x) == N.InventoryLoadoutCombo.name end, 0)
    local comboRow = combo and try(function() return combo:GetParent():GetParent() end)
    if not (Valid(box) and Valid(comboRow)) then return false end

    -- Controls from before a hot reload sit in the same boxes. The game's box holds 3 children, and its combo row 1.
    local extra = (try(function() return box:GetChildrenCount() end) or 0) - 3
    for i = 1, extra do
        local c = try(function() return box:GetChildAt(3) end)
        if Valid(c) then pcall(function() c:RemoveFromParent() end) end
    end
    local first = try(function() return comboRow:GetChildAt(0) end)
    if Valid(first) and Name(try(function() return first:GetClass() end)) == "Button" then
        pcall(function() first:RemoveFromParent() end)
    end

    local font = try(function() return combo.Font end)
    local image = NewWidget("Image", w)
    pcall(function() image:SetBrushSize({ X = Config.PanelIconSize, Y = Config.PanelIconSize }) end)
    local iconButton = image and MakeButton(w, image)
    if not iconButton then log("could not build the loadout icon button") return false end
    pcall(function() iconButton:SetBackgroundColor({ R = 0.9, G = 0.75, B = 0.5, A = 1 }) end)
    InsertAt(comboRow, 0, iconButton)

    local row = NewWidget("HorizontalBox", w)
    local change = TextButton(w, "Change icon", font)
    if row and change then
        pcall(function() row:AddChildToHorizontalBox(change) end)
        pcall(function() box:AddChildToVerticalBox(row) end)
    end
    panel.widget, panel.iconButton, panel.iconImage, panel.changeButton = w, iconButton, image, change
    panel.pressed = {}
    RefreshPanelIcon()
    log("added the loadout icon controls to the inventory panel")
    return true
end

local function PanelClicked(id, button)
    if not Valid(button) then return false end
    local hovered = try(function() return button:IsHovered() end) == true
    local fake = hovered and try(function() return ModRef:GetSharedVariable("SNMAS.test.click") end) == "1"
    if fake then pcall(function() ModRef:SetSharedVariable("SNMAS.test.click", "") end) return true end
    local down = try(function() return button:IsPressed() end) == true
    local was = panel.pressed[id]
    panel.pressed[id] = down
    return was and not down and hovered
end

local function PanelPoll()
    if not Valid(panel.widget) then return end
    if picker.open and wheel.panelMode then
        -- The inventory closing leaves the picker orphaned on screen.
        if not (try(function() return panel.iconButton:IsVisible() end) == true) then ClosePanelPicker() return end
        PollPicker()
        return
    end
    if wheel.open then return end
    if PanelClicked("icon", panel.iconButton) or PanelClicked("change", panel.changeButton) then OpenPanelPicker() return end
    local now = os.clock()
    if now - panel.refreshedAt > Config.PanelRefreshSeconds then
        panel.refreshedAt = now
        if try(function() return panel.iconButton:IsVisible() end) == true then RefreshPanelIcon() end
    end
end

local function TryAttachPanel(w)
    local tries = 0
    local function attempt()
        tries = tries + 1
        local ok, done = pcall(AttachPanel, w)
        if not (ok and done) and tries < 10 then ExecuteInGameThreadAfterFrames(15, attempt) end
    end
    ExecuteInGameThreadAfterFrames(5, attempt)
end

local function StartPanel()
    for _, w in ipairs(FindAllOf("U_Equipment_C") or {}) do
        local path = try(function() return w:GetFullName() end) or ""
        if Valid(w) and path:find("/Engine/Transient", 1, true) then TryAttachPanel(w) end
    end
    pcall(function()
        NotifyOnNewObject(N.InventoryPanelClass.name, function(w) TryAttachPanel(w) end)
    end)
    LoopInGameThreadWithDelay(Config.PanelPollMs, function() pcall(PanelPoll) end)
end

-- Startup ---------------------------------------------------------------------------------------------------

-- A hot reload drops this state but not the old wheel widget, which may still hold the input mode.
local function RemoveStaleWheel()
    local old = try(function() return ModRef:GetSharedVariable("LoadoutWheelWidget") end)
    if not Valid(old) then return end
    pcall(function() old:RemoveFromParent() end)
    SetInputMode(false)
    pcall(function() ModRef:SetSharedVariable("LoadoutWheelWidget", nil) end)
    log("removed the wheel from before the reload")
end

ExecuteInGameThread(function()
    RemoveStaleWheel()
    RegisterActions()
    local started = false
    local wait
    wait = LoopInGameThreadWithDelay(1000, function()
        if started then return end
        if not Valid(UEHelpers.GetPlayerController()) then return end
        started = true
        BindKeys()
        Schedule(false)
        StartPanel()
        CancelDelayedAction(wait)
        local tries = 0
        local rows
        rows = LoopInGameThreadWithDelay(5000, function()
            tries = tries + 1
            local ok, done = pcall(AddSettingsRows)
            if (ok and done) or tries >= 60 then CancelDelayedAction(rows) end
        end)
    end)
end)

collectgarbage("generational")
log("loaded (hold %s for the loadout wheel, %s in the wheel picks an icon, both rebindable on the Input page)",
    Config.WheelDefaultKey, Config.PickerDefaultKey)
