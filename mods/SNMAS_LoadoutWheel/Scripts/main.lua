-- SNMAS_LoadoutWheel: a radial wheel for loadouts, built from a second instance of the game's R hotbar wheel.
-- Hold the wheel key, aim at a loadout and release to switch. While the wheel is open, the picker key opens a
-- grid of icons for the hovered loadout. Icon choices are saved in loadout-icons.txt, never in the game save.
-- Design and the game's loadout functions: docs/loadout-wheel.md in the repository.

local UEHelpers = require("UEHelpers")
local C = require("SNMASCommon")

local function ModRoot()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
end
local ROOT = ModRoot()
local Config = dofile(ROOT .. "/Scripts/config.lua")
local N = dofile(ROOT .. "/Scripts/names.lua")
local Icons = dofile(ROOT .. "/Scripts/icons.lua")
local ItemIcons = dofile(ROOT .. "/Scripts/itemicons.lua")
local SAVE_FILE = ROOT .. "/loadout-icons.txt"

local function log(fmt, ...) print(string.format("[LoadoutWheel] " .. fmt .. "\n", ...)) end
local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local function Valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
local function Addr(o) return try(function() return o:GetAddress() end) end
local function Name(o) return try(function() return o:GetFName():ToString() end) or "?" end

-- ESlateVisibility
local VISIBLE, COLLAPSED, SELF_HIT_TEST_INVISIBLE = 0, 1, 4

-- Icon choices: one "character<TAB>loadout<TAB>texture path" per line.
-- The Edit loadout icons toggle is one extra line, "#editicons<TAB>0 or 1".
local choices = {}
local editIcons = Config.EditIconsDefault
local function LoadChoices()
    local f = io.open(SAVE_FILE, "r")
    if not f then return end
    for line in f:lines() do
        local flag = line:match("^#editicons\t([01])$")
        if flag then editIcons = flag == "1" end
        local who, loadout, path = line:match("^([^\t]*)\t([^\t]*)\t([^\t]+)$")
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

-- Icon sources in order: the player's choice, the loadout's left-hand item, then a default cycled by position.
local function IconCandidates(index, loadoutName, left)
    return { choices[CharacterKey() .. "\t" .. loadoutName], left, Config.DefaultIcons[(index - 1) % #Config.DefaultIcons + 1] }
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

-- On-screen status through the game's own message widget, as in the other SNMAS mods.
local msgWidget = nil
local function ShowMessage(text)
    log("%s", text)
    if not Config.ShowMessages then return end
    pcall(function()
        local cls = StaticFindObject("/Game/UI/UI/Player/OnScreenErrorMsg.OnScreenErrorMsg_C")
        if not Valid(cls) then
            LoadAsset("/Game/UI/UI/Player/OnScreenErrorMsg")
            cls = StaticFindObject("/Game/UI/UI/Player/OnScreenErrorMsg.OnScreenErrorMsg_C")
        end
        if not Valid(msgWidget) then
            local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
            msgWidget = wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController())
            msgWidget:AddToViewport(1000)
        end
        msgWidget:SetErrorMessage(text, { R = 0.6, G = 0.8, B = 1.0, A = 1.0 }, Config.MessageSeconds)
    end)
end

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

-- The icon path of the item in the loadout's left hand, or nil when that hand is empty.
local function LeftHandIcon(items)
    local found
    pcall(function()
        items:ForEach(function(_, e)
            if found then return end
            local it = e:get()
            local slot = Field(it, N.ItemSlotField)
            local isLeft = false
            pcall(function()
                slot.GameplayTags:ForEach(function(_, t)
                    if Str(t:get().TagName) == N.LeftHandTag.name then isLeft = true end
                end)
            end)
            if isLeft then found = ItemIcons[Str(Field(it, N.ItemIdField)) or ""] end
        end)
    end)
    return found
end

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

-- Adds the icon path of every item in an array of ST_PlayerInventoryItem to the set. Returns how many item ids it read.
local function CollectItemIcons(items, set)
    local read = 0
    pcall(function()
        items:ForEach(function(_, e)
            local id = Str(Field(e:get(), N.ItemIdField))
            if id and id ~= "" and id ~= "None" then
                read = read + 1
                local icon = ItemIcons[id]
                if icon then set[icon] = true end
            end
        end)
    end)
    return read
end

-- Returns { count, names = {...}, left = { icon path of each loadout's left-hand item }, current = 0-based index or nil,
-- icons = set of the icon paths of every item in every loadout }.
local function ReadLoadouts(comp)
    local count = try(function() return comp[N.GetLoadoutCount.name](comp) end) or 0
    local names, left, icons = {}, {}, {}
    local arr = try(function() return comp[N.LoadoutsProperty.name] end)
    if arr then
        pcall(function()
            arr:ForEach(function(i, elem)
                local s = elem:get()
                names[i] = Str(Field(s, N.LoadoutNameField))
                local items = Field(s, N.LoadoutItemsField)
                left[i] = items and LeftHandIcon(items) or nil
                if items then CollectItemIcons(items, icons) end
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
    return { count = count, names = names, left = left, current = current, icons = icons }
end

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
local keysReadAt = -math.huge

local function RegisterActions()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    if not Valid(settings) then log("InputSettings not found") return end
    for _, a in ipairs({ { Config.WheelAction, Config.WheelDefaultKey }, { Config.PickerAction, Config.PickerDefaultKey } }) do
        local ok, err = pcall(function()
            settings:AddActionMapping({ ActionName = FName(a[1]), bShift = false, bCtrl = false, bAlt = false, bCmd = false,
                Key = { KeyName = FName(a[2]) } }, true)
        end)
        log("action %s default %s %s", a[1], a[2], ok and "registered" or ("failed: " .. tostring(err)))
    end
    for i, k in ipairs(Config.SlotBindByDefault and Config.SlotKeys or {}) do
        local ok, err = pcall(function()
            settings:AddActionMapping({ ActionName = FName(Config.SlotAction .. i), bShift = Config.SlotDefaultShift == true,
                bCtrl = false, bAlt = false, bCmd = false, Key = { KeyName = FName(k) } }, true)
        end)
        if not ok then log("action %s%d failed: %s", Config.SlotAction, i, tostring(err)) end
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

local function AnyDown(pc, list)
    for _, k in ipairs(list) do
        if C.KeyDown(pc, k) then return true end
    end
    return false
end

-- True when the chord is held: its key is down, and Shift, Ctrl and Alt match exactly, so a rebind to a plain key does
-- not also fire with a modifier held.
local function ChordDown(pc, chord)
    if not C.KeyDown(pc, chord.key) then return false end
    local function mod(a, b) return C.KeyDown(pc, a) or C.KeyDown(pc, b) end
    return mod("LeftShift", "RightShift") == chord.shift and mod("LeftControl", "RightControl") == chord.ctrl
        and mod("LeftAlt", "RightAlt") == chord.alt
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
        if SetFirstTexture(s.image, IconCandidates(i, lo.names[i], lo.left[i]), Config.WheelIconSize) then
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

local ClosePicker -- defined with the picker below

local function OpenWheel()
    local pc = UEHelpers.GetPlayerController()
    -- Another menu or the chat owns the cursor, so a G typed there must not open the wheel.
    if try(function() return pc.bShowMouseCursor end) then return end
    local comp = PlayerComponent()
    if not comp then log("no player component yet") return end
    local lo = ReadLoadouts(comp)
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
    local ok, err = pcall(function() comp[N.ChangeLoadout.name](comp, idx) end)
    log("switch to loadout %d (%s): %s", idx, lo.names[idx + 1] or "?", ok and "ok" or tostring(err))
end

local ClosePanelPicker, RefreshPanelIcon -- defined with the inventory panel below

-- Icon picker -----------------------------------------------------------------------------------------------

local picker = { root = nil, open = false, loadout = nil, category = 1, page = 1, buttons = {}, tabs = {}, cats = {},
                 prev = nil, next = nil, close = nil, title = nil, pressed = {} }

local function MakeButton(outer, child)
    local b = NewWidget("Button", outer)
    if not b then return nil end
    if child then pcall(function() b:SetContent(child) end) end
    pcall(function() b:SetBackgroundColor({ R = 0.12, G = 0.1, B = 0.08, A = 0.9 }) end)
    return b
end

-- The icons the picker offers, grouped as in icons.lua, plus an "Other" group for items that icons.lua lacks.
local OTHER = #Icons + 1
local iconCategory = {}
for ci, cat in ipairs(Icons) do for _, path in ipairs(cat.icons) do iconCategory[path] = ci end end
local bagWarned = false

-- The icon paths of the items in the player's bag, or nil when the bag cannot be read.
local function BagIcons()
    local comp = PlayerComponent()
    if not Valid(comp) then return nil end
    local arr = try(function() return comp[N.InventoryProperty.name] end)
    if not arr then return nil end
    local set = {}
    local read = CollectItemIcons(arr, set)
    if read == 0 then return nil end
    log("bag read: %d items", read)
    return set
end

-- Builds picker.cats for the loadout at the 0-based index. In "bag" mode that is the icons of items in the bag, in every
-- loadout, and the loadout's current icon. It never falls back to every icon.
local function BuildCategories(lo, idx)
    local cats = {}
    for i = 1, OTHER do cats[i] = { name = i <= #Icons and Icons[i].name or "Other", icons = {} } end
    local current = choices[CharacterKey() .. "\t" .. tostring(lo.names[idx + 1])]
    if Config.PickerSource == "all" then
        for i, cat in ipairs(Icons) do for _, path in ipairs(cat.icons) do cats[i].icons[#cats[i].icons + 1] = path end end
    else
        local set = BagIcons()
        if not set then
            if not bagWarned then
                bagWarned = true
                log("could not read the bag (%s), the picker shows only the icons of items in the loadouts", N.InventoryProperty.name)
            end
            set = {}
        end
        for path in pairs(lo.icons or {}) do set[path] = true end
        if current then set[current] = nil end
        local list = {}
        for path in pairs(set) do list[#list + 1] = path end
        table.sort(list)
        for _, path in ipairs(list) do
            local c = cats[iconCategory[path] or OTHER].icons
            c[#c + 1] = path
        end
    end
    picker.category, picker.page = nil, 1
    if current and Config.PickerSource ~= "all" then
        local ci = iconCategory[current] or OTHER
        table.insert(cats[ci].icons, 1, current)
        picker.category = ci
    end
    if not picker.category then
        for i, cat in ipairs(cats) do if #cat.icons > 0 then picker.category = i break end end
    end
    picker.category = picker.category or 1
    picker.cats = cats
end

local function PageCount(cat)
    local per = Config.PickerColumns * Config.PickerRows
    return math.max(1, math.ceil(#picker.cats[cat].icons / per))
end

local function ShowPage()
    local cat = picker.cats[picker.category]
    local per = Config.PickerColumns * Config.PickerRows
    local first = (picker.page - 1) * per
    for i, entry in ipairs(picker.buttons) do
        local path = cat.icons[first + i]
        if path and not SetImageTexture(entry.image, path) then
            path = nil
            pcall(function() entry.button:SetVisibility(2) end) -- hidden, keeps its cell
        elseif path then
            pcall(function() entry.button:SetVisibility(VISIBLE) end)
        else
            pcall(function() entry.button:SetVisibility(COLLAPSED) end)
        end
        entry.path = path
    end
    for i, tab in ipairs(picker.tabs) do
        local on = i == picker.category
        pcall(function() tab.button:SetVisibility(#picker.cats[i].icons > 0 and VISIBLE or COLLAPSED) end)
        pcall(function() tab.button:SetBackgroundColor(on and { R = 0.45, G = 0.35, B = 0.15, A = 1 } or { R = 0.12, G = 0.1, B = 0.08, A = 0.9 }) end)
    end
    if Valid(picker.title) then
        pcall(function()
            picker.title:SetText(FText(string.format("Icon for %s    %s %d/%d", picker.loadoutName or "?", cat.name,
                picker.page, PageCount(picker.category))))
        end)
    end
end

local function BuildPicker()
    local w = wheel.widget
    local canvas = RootCanvas(w)
    if not canvas then return false end
    local border = NewWidget("Border", w)
    local box = NewWidget("VerticalBox", w)
    local tabsBox = NewWidget("HorizontalBox", w)
    local grid = NewWidget("UniformGridPanel", w)
    local nav = NewWidget("HorizontalBox", w)
    if not (border and box and tabsBox and grid and nav) then log("could not build the icon picker") return false end
    pcall(function() border:SetBrushColor({ R = 0.03, G = 0.025, B = 0.02, A = 0.92 }) end)
    pcall(function() border:SetPadding({ Left = 16, Top = 12, Right = 16, Bottom = 12 }) end)
    pcall(function() border:SetContent(box) end)
    local slot = try(function() return canvas:AddChildToCanvas(border) end)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetAutoSize(true)
        slot:SetZOrder(10)
    end)

    picker.title = MakeText(w, "", 22)
    if picker.title then pcall(function() box:AddChildToVerticalBox(picker.title) end) end
    pcall(function() box:AddChildToVerticalBox(tabsBox) end)
    picker.tabs = {}
    for i = 1, OTHER do
        local b = MakeButton(w, MakeText(w, i <= #Icons and Icons[i].name or "Other", 16))
        if b then
            pcall(function() tabsBox:AddChildToHorizontalBox(b) end)
            picker.tabs[i] = { button = b }
        end
    end
    pcall(function() box:AddChildToVerticalBox(grid) end)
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
    pcall(function() box:AddChildToVerticalBox(nav) end)
    picker.prev = MakeButton(w, MakeText(w, "< Prev", 18))
    picker.next = MakeButton(w, MakeText(w, "Next >", 18))
    picker.close = MakeButton(w, MakeText(w, "Close", 18))
    for _, b in ipairs({ picker.prev, picker.next, picker.close }) do
        if b then pcall(function() nav:AddChildToHorizontalBox(b) end) end
    end
    picker.root = border
    log("icon picker built: %d icon buttons, %d categories", #picker.buttons, #picker.tabs)
    return true
end

local function OpenPicker()
    if not editIcons then ShowMessage("Loadout icon editing is off (Gameplay settings)") return end
    local idx = HoveredIndex()
    local lo = wheel.loadouts
    if not (idx and lo and idx >= 0 and idx < lo.count) then ShowMessage("Point at a loadout first") return end
    if not (Valid(picker.root) or BuildPicker()) then return end
    picker.loadout, picker.loadoutName = idx, lo.names[idx + 1]
    picker.pressed = {}
    BuildCategories(lo, idx)
    pcall(function() picker.root:SetVisibility(VISIBLE) end)
    picker.open, wheel.pinned = true, true
    local pc = UEHelpers.GetPlayerController()
    picker.cursorWas = try(function() return pc.bShowMouseCursor end)
    pcall(function() pc.bShowMouseCursor = true end)
    ShowPage()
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

local function Assign(path)
    local lo = wheel.loadouts
    local name = lo and lo.names[picker.loadout + 1]
    if not (name and path) then return end
    choices[CharacterKey() .. "\t" .. name] = path
    SaveChoices()
    if wheel.loadouts and #wheel.slots > 0 then PaintIcons() end
    if RefreshPanelIcon then RefreshPanelIcon() end
    log("icon for %s set to %s", name, path)
end

-- A click is a press then release while hovered. Buttons swallow the mouse, so the PlayerInput never sees it.
local function Clicked(id, button)
    if not Valid(button) then return false end
    local hovered = try(function() return button:IsHovered() end) == true
    -- The dev test driver cannot press the mouse, so it raises this shared flag over a hovered button instead.
    local fake = hovered and try(function() return ModRef:GetSharedVariable("SNMAS.test.click") end) == "1"
    if fake then pcall(function() ModRef:SetSharedVariable("SNMAS.test.click", "") end) return true end
    local down = try(function() return button:IsPressed() end) == true
    local was = picker.pressed[id]
    picker.pressed[id] = down
    return was and not down and hovered
end

local function PollPicker()
    if Clicked("close", picker.close) then
        if wheel.panelMode then ClosePanelPicker() return end
        ClosePicker()
        wheel.pinned = false
        CloseWheel(false)
        return
    end
    local pages = PageCount(picker.category)
    if Clicked("prev", picker.prev) then picker.page = picker.page > 1 and picker.page - 1 or pages ShowPage() end
    if Clicked("next", picker.next) then picker.page = picker.page < pages and picker.page + 1 or 1 ShowPage() end
    for i, tab in ipairs(picker.tabs) do
        if Clicked("tab" .. i, tab.button) then picker.category, picker.page = i, 1 ShowPage() end
    end
    for i, entry in ipairs(picker.buttons) do
        if entry.path and Clicked("icon" .. i, entry.button) then Assign(entry.path) end
    end
end

-- Main loop -------------------------------------------------------------------------------------------------

-- Switches to the loadout at the 0-based index. A slot with no loadout, or the loadout that is already active, does
-- nothing. A menu that owns the cursor ignores the key, as for the wheel.
local slotWasDown = {}
local function SwitchToSlot(idx)
    local pc = UEHelpers.GetPlayerController()
    if try(function() return pc.bShowMouseCursor end) then return end
    local comp = PlayerComponent()
    if not comp then return end
    local lo = ReadLoadouts(comp)
    if idx >= lo.count or idx == lo.current then return end
    local ok, err = pcall(function() comp[N.ChangeLoadout.name](comp, idx) end)
    log("slot key: switch to loadout %d (%s): %s", idx, lo.names[idx + 1] or "?", ok and "ok" or tostring(err))
end

local function PollSlots(pc)
    for i = 1, #Config.SlotKeys do
        local down = false
        for _, chord in ipairs(keys.slots[i] or {}) do
            if ChordDown(pc, chord) then down = true break end
        end
        if down and not slotWasDown[i] then SwitchToSlot(i - 1) end
        slotWasDown[i] = down
    end
end

local function Poll()
    local pc = UEHelpers.GetPlayerController()
    if not Valid(pc) then return end
    local now = os.clock()
    if not wheel.open and now - keysReadAt > Config.KeyRefreshSeconds then
        keysReadAt = now
        ReadKeys()
    end
    local wheelDown = AnyDown(pc, keys.wheel)
    local pickerDown = AnyDown(pc, keys.picker)
    local wheelPressed = wheelDown and not wheel.wheelWasDown
    local pickerPressed = pickerDown and not wheel.pickerWasDown
    if wheelDown ~= wheel.wheelWasDown then log("wheel key %s (open %s)", wheelDown and "down" or "up", tostring(wheel.open)) end
    wheel.wheelWasDown, wheel.pickerWasDown = wheelDown, pickerDown

    if not wheel.open then
        if wheelPressed then OpenWheel() return end
        PollSlots(pc)
        return
    end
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

local loopFast = false
local loop = nil
local function Schedule(fast)
    if loop and fast == loopFast then return end
    if loop then CancelDelayedAction(loop) end
    loopFast = fast
    loop = LoopInGameThreadWithDelay(fast and Config.OpenPollMs or Config.PollMs, function()
        local ok, err = pcall(Poll)
        if not ok then log("error: %s", tostring(err)) end
        Schedule(wheel.open)
    end)
end

-- Settings rows ---------------------------------------------------------------------------------------------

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


local function ClassIs(name) return function(w) return Name(try(function() return w:GetClass() end)) == name end end

local function AddInputRow(page, action, label)
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local sample = FindChild(page, ClassIs(N.ActionMappingClass.name), 0)
    local sampleRow = sample and FindChild(page, function(w)
        return Name(try(function() return w:GetClass() end)) == N.InputRowClass.name
            and FindChild(w, function(x) return Addr(x) == Addr(sample) end, 0) ~= nil
    end, 0)
    if not (Valid(wbl) and sample and sampleRow) then log("input page has no rebind row to copy yet") return false end
    if FindChild(page, function(w)
        local a = try(function() return w.ActionName:ToString() end)
        return a == action
    end, 0) then return true end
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
    for _, page in ipairs(FindAllOf("InputSettingsPage_C") or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        if Valid(page) and path:find("/Engine/Transient", 1, true) then
            local a = AddInputRow(page, Config.WheelAction, Config.WheelLabel)
            local b = AddInputRow(page, Config.PickerAction, Config.PickerLabel)
            for i = 1, #Config.SlotKeys do
                b = AddInputRow(page, Config.SlotAction .. i, Config.SlotLabel .. i) and b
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

-- Inventory panel -------------------------------------------------------------------------------------------
-- The inventory's LOADOUTS box gets the active loadout's icon beside the dropdown, a Change icon button that opens
-- the picker, and a Default button that drops the player's choice. Buttons are polled, as in the picker.

local panel = { widget = nil, iconButton = nil, iconImage = nil, changeButton = nil, resetButton = nil, refreshedAt = -math.huge }

local function ActiveLoadout()
    local comp = PlayerComponent()
    if not comp then return nil end
    local lo = ReadLoadouts(comp)
    if lo.current == nil or lo.current < 0 or lo.current >= lo.count then return nil end
    return lo, lo.current
end

RefreshPanelIcon = function()
    if not (Valid(panel.widget) and Valid(panel.iconImage)) then return end
    local lo, idx = ActiveLoadout()
    if not lo then return end
    SetFirstTexture(panel.iconImage, IconCandidates(idx + 1, lo.names[idx + 1], lo.left[idx + 1]), Config.PanelIconSize)
end

local function OpenPanelPicker()
    local lo, idx = ActiveLoadout()
    if not lo then ShowMessage("No active loadout") return end
    if not EnsureWheel() then return end
    wheel.loadouts = lo
    if not (Valid(picker.root) or BuildPicker()) then return end
    picker.loadout, picker.loadoutName = idx, lo.names[idx + 1]
    picker.pressed = {}
    BuildCategories(lo, idx)
    wheel.panelMode = true
    SetWheelParts(false)
    pcall(function() wheel.widget:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    pcall(function() picker.root:SetVisibility(VISIBLE) end)
    picker.open, picker.cursorWas = true, nil
    ShowPage()
    log("picker opened from the inventory for loadout %d (%s)", idx, tostring(picker.loadoutName))
end

ClosePanelPicker = function()
    ClosePicker()
    wheel.panelMode = false
    if Valid(wheel.widget) then pcall(function() wheel.widget:SetVisibility(COLLAPSED) end) end
end

local function ResetPanelIcon()
    local lo, idx = ActiveLoadout()
    if not lo then return end
    local key = CharacterKey() .. "\t" .. lo.names[idx + 1]
    if choices[key] then
        choices[key] = nil
        SaveChoices()
    end
    RefreshPanelIcon()
    if lo.left[idx + 1] then ShowMessage("Icon reset to the left-hand item") else ShowMessage("Icon reset to the default") end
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
    local reset = TextButton(w, "Default", font)
    if row and change and reset then
        pcall(function() row:AddChildToHorizontalBox(change) end)
        pcall(function() row:AddChildToHorizontalBox(reset) end)
        pcall(function() box:AddChildToVerticalBox(row) end)
    end
    panel.widget, panel.iconButton, panel.iconImage, panel.changeButton, panel.resetButton = w, iconButton, image, change, reset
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
    if PanelClicked("reset", panel.resetButton) then ResetPanelIcon() return end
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
