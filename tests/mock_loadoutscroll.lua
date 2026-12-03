-- Offline test for mods/SNMAS_LoadoutScroll. Run: lua5.4 tests/mock_loadoutscroll.lua mods/SNMAS_LoadoutScroll/Scripts/main.lua
local mainPath = arg[1] or "mods/SNMAS_LoadoutScroll/Scripts/main.lua"
local root = mainPath:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
local stateFile = root .. "/bindings.txt"
os.remove(stateFile)

local failures, logs = 0, {}
local function check(cond, label)
    if cond then print("ok    " .. label) else print("FAIL  " .. label) failures = failures + 1 end
end

local realPrint = print
print = function(s, ...) if type(s) == "string" and s:find("^%[LoadoutScroll%]") then logs[#logs + 1] = s else realPrint(s, ...) end end

function FName(s) return { ToString = function() return s end, _s = s } end
local function Name(s) return FName(s) end

local mappings, overrideCalls, lagIni = {}, 0, false
local function Map(action, key, ctrl, shift, alt)
    return { ActionName = Name(action), Key = { KeyName = Name(key) }, bCtrl = ctrl or false, bShift = shift or false,
        bAlt = alt or false, bCmd = false }
end
local function find(action, key)
    for _, m in ipairs(mappings) do
        if m.ActionName:ToString() == action and m.Key.KeyName:ToString() == key then return m end
    end
end

-- InputSettings keeps the defaults. The player's effective bindings live only in Input.ini, as in the game.
local defaults = {}
local iniPath = os.tmpname()
local realGetenv = os.getenv
os.getenv = function(k) if k == "LOCALAPPDATA" then return "/nonexistent" end return realGetenv(k) end
local realOpen = io.open
local iniExpected = "/nonexistent\\SNM2020\\Saved\\Config\\WindowsNoEditor\\Input.ini"
io.open = function(p, mode) if p == iniExpected then p = iniPath end return realOpen(p, mode) end
local function sync()
    local parts = {}
    for _, m in ipairs(mappings) do
        parts[#parts + 1] = string.format('(KeyGroup=(TagName="KeyGroup.KeyboardMouse"),ActionName="%s"%s%s%s,Key=%s)',
            m.ActionName:ToString(), m.bShift and ",bShift=True" or "", m.bCtrl and ",bCtrl=True" or "",
            m.bAlt and ",bAlt=True" or "", m.Key.KeyName:ToString())
    end
    local f = realOpen(iniPath, "w")
    f:write("PlayerInputOverrides=(MappingGroups=((ActionMappings=(" .. table.concat(parts, ",") .. ")))\n")
    f:close()
end
local function Defaults(list)
    defaults = {}
    for _, m in ipairs(list) do defaults[#defaults + 1] = Map(m.ActionName:ToString(), m.Key.KeyName:ToString(), true) end
end

local pc = { _valid = true, bShowMouseCursor = false }
function pc:IsValid() return self._valid end
pc.PlayerInput = {
    IsValid = function() return true end,
    -- Not iterable in the game: reading it gives a plain object.
    ActionMappings = {},
}
local inputSettings = {
    IsValid = function() return true end,
    ActionMappings = { ForEach = function(_, cb) for i, m in ipairs(defaults) do cb(i, { get = function() return m end }) end end },
}

local manager = {
    IsValid = function() return true end,
    AddPlayerActionOverrideStatic = function(_, player, mapping, group, anyGroup)
        assert(player == pc and group == 0 and anyGroup == false)
        overrideCalls = overrideCalls + 1
        local m = find(mapping.ActionName:ToString(), mapping.Key.KeyName:ToString())
        m.bShift, m.bCtrl, m.bAlt, m.bCmd = mapping.bShift, mapping.bCtrl, mapping.bAlt, mapping.bCmd
        if not lagIni then sync() end
    end,
}
local fn = { IsValid = function() return true end, ForEachProperty = function() end }
function StaticFindObject(path)
    if path:find("Default__InputMappingManager", 1, true) then return manager end
    if path:find("Default__InputSettings", 1, true) then return inputSettings end
    if path:find(":AddPlayerActionOverrideStatic", 1, true) then return fn end
    return { IsValid = function() return false end }
end

local loop
function LoopInGameThreadWithDelay(ms, f) loop = f return 1 end
package.preload.UEHelpers = function() return { GetPlayerController = function() return pc end } end

local function load()
    package.loaded.UEHelpers = nil
    loop = nil
    dofile(mainPath)
end
local function tick(n) for _ = 1, n or 1 do loop() end end
local function chord(action, key)
    local m = find(action, key)
    return (m.bCtrl and "C" or "") .. (m.bShift and "S" or "") .. (m.bAlt and "A" or "")
end

-- 1. Normal play records the originals and changes nothing.
mappings = { Map("LoadoutSwap", "MouseScrollUp", true), Map("LoadoutReverse", "MouseScrollDown", true), Map("LoadoutSwap", "X") }
Defaults(mappings)
os.remove(iniPath)
load()
tick()
check(overrideCalls == 0, "no override during play")
local failedRead = false
for _, l in ipairs(logs) do if l:find("not readable", 1, true) or l:find("failed", 1, true) then failedRead = true end end
check(not failedRead, "defaults read from InputSettings without a read error")
check(io.open(stateFile, "r") ~= nil, "originals saved to bindings.txt")

-- 2. Opening a menu parks both wheel bindings and leaves X alone.
pc.bShowMouseCursor = true
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "CSA" and chord("LoadoutReverse", "MouseScrollDown") == "CSA", "menu open parks both wheel bindings")
check(chord("LoadoutSwap", "X") == "", "non-wheel binding untouched")
check(overrideCalls == 2, "two override calls on open")
tick(5)
check(overrideCalls == 2, "no repeated calls while the menu stays open")

-- 3. Closing restores the original chords.
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "C" and chord("LoadoutReverse", "MouseScrollDown") == "C", "menu closed restores Ctrl+wheel")
check(overrideCalls == 4, "two override calls on close")

-- 4. A rebind made while the menu is open wins.
pc.bShowMouseCursor = true
tick()
local m = find("LoadoutSwap", "MouseScrollUp")
m.bCtrl, m.bShift, m.bAlt = false, false, false
sync()
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "", "rebind to plain wheel kept")
check(chord("LoadoutReverse", "MouseScrollDown") == "C", "other binding restored")
pc.bShowMouseCursor = true
tick()
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "", "new plain-wheel original restored after the next menu")

-- 5. A hot reload while parked restores on close.
pc.bShowMouseCursor = true
tick()
load()
tick()
check(chord("LoadoutReverse", "MouseScrollDown") == "CSA", "still parked after reload with the menu open")
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutReverse", "MouseScrollDown") == "C" and chord("LoadoutSwap", "MouseScrollUp") == "", "reload then close restores the originals")

-- 6. Crash recovery: a fresh start finds the parked chord saved in Input.ini and restores it.
pc.bShowMouseCursor = true
tick()
pc._valid = false
load()
pc._valid = true
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutReverse", "MouseScrollDown") == "C", "fresh start restores a parked binding")

-- 7. A parked binding with no saved original is left alone.
os.remove(stateFile)
mappings = { Map("LoadoutSwap", "MouseScrollUp", true, true, true) }
sync()
load()
local before = overrideCalls
tick()
check(overrideCalls == before, "parked binding without an original is not touched")
local warned = false
for _, l in ipairs(logs) do if l:find("no saved original", 1, true) then warned = true end end
check(warned, "logs the missing original")

-- 8. Input.ini that lags behind a parked chord still gets restored, and a rebind still wins.
os.remove(stateFile)
mappings = { Map("LoadoutSwap", "MouseScrollUp", true), Map("LoadoutReverse", "MouseScrollDown", true) }
sync()
load()
tick()
lagIni = true
pc.bShowMouseCursor = true
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "CSA", "parked while Input.ini lags")
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "C" and chord("LoadoutReverse", "MouseScrollDown") == "C", "restored while Input.ini lags")
lagIni = false

-- 9. An override in Input.ini replaces the defaults, so a rebound action is not parked on its default key.
os.remove(stateFile)
mappings = { Map("LoadoutSwap", "MouseScrollUp", false), Map("LoadoutReverse", "MouseScrollDown", false) }
sync()
load()
tick()
pc.bShowMouseCursor = true
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "CSA", "plain-wheel rebind is the original, not the Ctrl default")
pc.bShowMouseCursor = false
tick()
check(chord("LoadoutSwap", "MouseScrollUp") == "", "plain-wheel rebind restored as plain")

os.remove(stateFile)
os.remove(iniPath)
print = realPrint
if failures > 0 then print(failures .. " LoadoutScroll check(s) failed") os.exit(1) end
print("all LoadoutScroll checks passed")
