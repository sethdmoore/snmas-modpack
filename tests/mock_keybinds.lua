-- Mock UE4SS environment for the shared key binding helper. Run from the repo root: lua5.4 tests/mock_keybinds.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path

local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

local SHARED, binds, shown, loops = {}, {}, {}, {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(x) return x end
Key = setmetatable({}, { __index = function(_, k) return k end })
ModifierKey = { CONTROL = "CONTROL", SHIFT = "SHIFT", ALT = "ALT" }
function RegisterKeyBind(k, a, b) binds[k] = { f = b or a, mods = b and a or nil } end
function LoopInGameThreadWithDelay(_, f) loops[#loops + 1] = f end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(_, f) f() end
function ExecuteInGameThreadAfterFrames(_, f) f() end
function FText(t) return t end
function FindAllOf() return {} end
local realPrint = print
print = function(...) if os.getenv("KB_DEBUG") then io.stderr:write(..., "\n") end end
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() return nil end, GetWorld = function() end }
end

-- The game's InputSettings: a list of { action, key, shift, ctrl, alt } and axes.
local actions, axes, added = {}, {}, {}
local function List(items, nameField)
    return { ForEach = function(_, f)
        for i, m in ipairs(items) do
            f(i, { get = function() return {
                [nameField] = { ToString = function() return m.name end },
                Key = { KeyName = { ToString = function() return m.key end } },
                bShift = m.shift or false, bCtrl = m.ctrl or false, bAlt = m.alt or false } end })
        end
    end }
end
local settings = {
    IsValid = function() return true end, bF11TogglesFullscreen = false,
    AddActionMapping = function(_, m) added[#added + 1] = m.ActionName .. ":" .. m.Key.KeyName end,
    RemoveActionMapping = function() end,
}
setmetatable(settings, { __index = function(_, k)
    if k == "ActionMappings" then return List(actions, "ActionName") end
    if k == "AxisMappings" then return List(axes, "AxisName") end
end })
function StaticFindObject(path) if path:find("Default__InputSettings", 1, true) then return settings end end

local function Fresh()
    package.loaded["SNMASCommon"] = nil
    SHARED, binds, shown, added = {}, {}, {}, {}
    local C = require("SNMASCommon")
    C.ShowMessage = function(text) shown[#shown + 1] = text end
    C.config = {}
    return C
end


-- A free key binds, registers the action and warns about nothing.
local C = Fresh()
actions = { { name = "Jump", key = "SpaceBar" } }
local n = 0
local r = C.Keys.Claim({ mod = "SNMAS_Perf", id = "Toggle", label = "performance toggle", default = "F9", onPress = function() n = n + 1 end })
eq(r.status, "bound", "free key binds") eq(r.chord, "F9", "chord")
eq(added[1], "SNMAS_Perf_Toggle:F9", "action registered with its default key")
binds.F9.f()
eq(n, 1, "the key press calls the mod")

-- A key the game uses is not bound and warns, once.
C = Fresh()
actions = { { name = "Hotbar1", key = "F9" } }
r = C.Keys.Claim({ mod = "SNMAS_Perf", id = "Toggle", label = "performance toggle", default = "F9", onPress = function() n = n + 1 end })
eq(r.status, "unbound", "game key is not bound") eq(binds.F9, nil, "no key bind registered")
eq(r.conflict, "the game's Hotbar1 action", "conflict names the game action")
eq(#added, 0, "no default mapping added")
-- Run the loop until the warning shows. The helper waits for a player controller, so give it one.
local UE = require("UEHelpers")
UE.GetPlayerController = function() return { IsValid = function() return true end } end
UE.GetPlayer = function() return { IsValid = function() return true end } end
local fakeTime = 0
os.time = function() fakeTime = fakeTime + 10 return fakeTime end
for _ = 1, 100 do for _, f in ipairs(loops) do f() end end
eq(shown[1], "Warning: performance toggle is unbound. Bind it in Esc > Options > Input", "warning text")
for _ = 1, 100 do for _, f in ipairs(loops) do f() end end
eq(#shown, 1, "the warning shows once")

-- Modifiers count: Ctrl+F9 clashes with a game F9 that sets no modifier, F9 does not clash with Shift+F9.
C = Fresh()
actions = { { name = "Hotbar1", key = "F9" }, { name = "Other", key = "F8", shift = true } }
eq(C.Keys.Claim({ mod = "A", id = "x", label = "a", default = "Ctrl+F9", onPress = function() end }).status, "unbound", "ctrl chord clashes with a plain game key")
eq(C.Keys.Claim({ mod = "A", id = "y", label = "b", default = "F8", onPress = function() end }).status, "bound", "plain key is free beside a shift binding")

-- The player's Input.ini replaces an action's defaults.
C = Fresh()
actions = { { name = "Hotbar1", key = "F9" } }
local iniPath = "keybinds-input.ini"
local f = io.open(iniPath, "w")
f:write('PlayerInputOverrides=(MappingOverrides=(MappingGroups=((ActionMappings=((KeyGroup=(TagName="KeyGroup.KeyboardMouse"),ActionName="Hotbar1",Key=H))))))\n')
f:close()
C.config = { InputIni = iniPath }
eq(C.Keys.Claim({ mod = "A", id = "z", label = "c", default = "F9", onPress = function() end }).status, "bound", "a rebound game action frees its old key")
os.remove(iniPath)

-- Axes and the pause menu.
C = Fresh()
actions, axes = {}, { { name = "Crouch", key = "End" } }
eq(C.Keys.Claim({ mod = "A", id = "a", label = "a", default = "End", onPress = function() end }).status, "unbound", "axis key is taken")
eq(C.Keys.Claim({ mod = "A", id = "b", label = "b", default = "Escape", onPress = function() end }).status, "unbound", "Escape is taken")
settings.bF11TogglesFullscreen = true
eq(C.Keys.Claim({ mod = "A", id = "c", label = "c", default = "F11", onPress = function() end }).status, "unbound", "F11 is taken while it toggles fullscreen")
settings.bF11TogglesFullscreen = false
axes = {}

-- Two mods ask for the same key: the first wins, the second warns.
C = Fresh()
actions = {}
eq(C.Keys.Claim({ mod = "SNMAS_One", id = "k", label = "one", default = "F7", onPress = function() end }).status, "bound", "first mod binds")
local C2 = require("SNMASCommon")
C2.ShowMessage = function() end
r = C2.Keys.Claim({ mod = "SNMAS_Two", id = "k", label = "two", default = "F7", onPress = function() end })
eq(r.status, "unbound", "second mod does not bind") eq(r.conflict, "SNMAS_One", "conflict names the mod")
-- The same mod claiming again after a hot reload does not clash with itself.
eq(C.Keys.Claim({ mod = "SNMAS_One", id = "k", label = "one", default = "F7", onPress = function() end }).status, "bound", "reclaim after a reload")

-- A key set in config.lua wins over a conflict and still warns. false turns the key off.
C = Fresh()
actions = { { name = "Hotbar1", key = "F6" } }
r = C.Keys.Claim({ mod = "SNMAS_Perf", id = "Toggle", label = "performance toggle", configured = "F6", configName = "ToggleKey", onPress = function() end })
eq(r.status, "bound", "configured key binds despite a conflict") eq(binds.F6 ~= nil, true, "configured key registered")
eq(C.Keys.Claim({ mod = "SNMAS_Perf", id = "Off", label = "off", default = "F5", configured = false, onPress = function() end }).status, "off", "false turns the key off")
eq(binds.F5, nil, "an off key is not registered")

-- A renamed row label, as for a renamed loadout: the action name is what the key belongs to, so a new label after a
-- restart (a fresh Lua state with the same Input.ini) changes the warning text only.
local slotIni = "keybinds-slot.ini"
f = io.open(slotIni, "w")
f:write('PlayerInputOverrides=(MappingOverrides=(MappingGroups=((ActionMappings=((KeyGroup=(TagName="KeyGroup.KeyboardMouse"),ActionName="LoadoutSlot2",Key=Insert))))))\n')
f:close()
for _, label in ipairs({ "Loadout: Rogue", "Loadout: Mage II", "Loadout 2" }) do
    for k in pairs(loops) do loops[k] = nil end
    C = Fresh()
    actions = { { name = "Hotbar2", key = "Two" } }
    C.config = { InputIni = slotIni }
    local before = #added
    r = C.Keys.Claim({ mod = "SNMAS_LoadoutWheel", id = "Slot2", action = "LoadoutSlot2", label = label, default = "Shift+Two",
        external = true, onPress = function() end })
    eq(r.status, "unbound", "the default clashes with Hotbar2 under the label " .. label)
    eq(#added, before, "an external claim adds no mapping under the label " .. label)
    local seen = #shown
    fakeTime = fakeTime + 100
    for _ = 1, 100 do for _, fn in ipairs(loops) do fn() end end
    eq(shown[#shown], "Warning: " .. label .. " is unbound. Bind it in Esc > Options > Input", "the warning uses the current label " .. label)
    eq(#shown, seen + 1, "one warning for " .. label)
    SHARED["SNMAS.keys.warned"], SHARED["SNMAS.keys.nextWarn"] = nil, nil
end
-- The player's key for the action is not read as a game binding, so another mod cannot claim Insert by accident.
C = Fresh()
actions = {}
C.config = { InputIni = slotIni }
eq(C.Keys.Claim({ mod = "SNMAS_Other", id = "i", label = "other", default = "Insert", onPress = function() end }).conflict,
    "the game's LoadoutSlot2 action", "a saved slot key still counts as taken when the mod has not claimed it")
C.Keys.Claim({ mod = "SNMAS_LoadoutWheel", id = "Slot2", action = "LoadoutSlot2", label = "Loadout: Rogue", external = true, onPress = function() end })
os.remove(slotIni)

-- Names the player writes in other styles.
local p = C.Keys.Parse("PAGE_UP") eq(p.key, "PageUp", "snake case key") eq(C.Keys.Parse("ctrl+shift+F9").shift, true, "modifiers")
print = realPrint
print(checks .. " checks passed")
