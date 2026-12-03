-- SNMAS_LoadoutScroll: keeps mouse wheel loadout bindings out of menus. While the game shows the mouse cursor
-- (journal, inventory, bank, settings), each wheel binding of a loadout action moves to Ctrl+Shift+Alt on the
-- same wheel key, a chord nobody presses, so the wheel only scrolls the menu. When the cursor hides they move back.
--
-- AutoSettings saves every binding change to Input.ini. A crash or hot reload while a menu is open would leave
-- the blocked chord saved, so the original chords are kept in bindings.txt and put back on the next check.

local UEHelpers = require("UEHelpers")

local function ModRoot()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
end
local ROOT = ModRoot()
local Config = dofile(ROOT .. "/Scripts/config.lua")
local N = dofile(ROOT .. "/Scripts/names.lua")
local STATE_FILE = ROOT .. "/bindings.txt"

local function log(fmt, ...) print(string.format("[LoadoutScroll] " .. fmt .. "\n", ...)) end
local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local function valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
local function str(n) return try(function() return n:ToString() end) or tostring(n) end

local ACTIONS = { [N.LoadoutSwapAction.name] = true, [N.LoadoutReverseAction.name] = true }
local WHEEL = { [N.WheelUp.name] = true, [N.WheelDown.name] = true }

local function IsBlocked(b) return b.shift and b.ctrl and b.alt end
local function Id(b) return b.action .. " " .. b.key end
local function Chord(b)
    return (b.ctrl and "Ctrl+" or "") .. (b.shift and "Shift+" or "") .. (b.alt and "Alt+" or "") .. b.key
end

-- Originals by Id, as "action key shift ctrl alt cmd" lines with 0 or 1 flags.
local originals = {}
local function LoadOriginals()
    local f = io.open(STATE_FILE, "r")
    if not f then return end
    for line in f:lines() do
        local a, k, s, c, al, cm = line:match("^(%S+) (%S+) ([01]) ([01]) ([01]) ([01])$")
        if a then
            originals[a .. " " .. k] = { action = a, key = k, shift = s == "1", ctrl = c == "1", alt = al == "1", cmd = cm == "1" }
        end
    end
    f:close()
end
local function SaveOriginals()
    local f = io.open(STATE_FILE, "w")
    if not f then log("cannot write %s", STATE_FILE) return end
    local function b01(v) return v and "1" or "0" end
    for _, b in pairs(originals) do
        f:write(string.format("%s %s %s %s %s %s\n", b.action, b.key, b01(b.shift), b01(b.ctrl), b01(b.alt), b01(b.cmd)))
    end
    f:close()
end

-- PlayerInput has no ActionMappings list in UE 4.26, so the bindings are rebuilt from two sources. InputSettings
-- holds the defaults. AutoSettings keeps the player's own bindings only in Input.ini, and an action listed there
-- replaces its defaults. A parked chord is saved to Input.ini too, which is how a crash leftover shows up.
local function InputIniPath()
    if Config.InputIni then return Config.InputIni end
    local base = os.getenv("LOCALAPPDATA")
    if not base then return nil end
    return base .. "\\SNM2020\\Saved\\Config\\WindowsNoEditor\\Input.ini"
end

local function ReadOverrides()
    local path = InputIniPath()
    local f = path and io.open(path, "r")
    if not f then return {} end
    local text = f:read("a")
    f:close()
    local out = {}
    for action, flags, key in text:gmatch('ActionName="([^"]+)"([^%)]-)Key=([%w_]+)') do
        if ACTIONS[action] then
            local list = out[action] or {}
            out[action] = list
            local function on(name) return flags:find(name .. "=True", 1, true) ~= nil end
            list[#list + 1] = { action = action, key = key, shift = on("bShift"), ctrl = on("bCtrl"), alt = on("bAlt"),
                cmd = on("bCmd") }
        end
    end
    return out
end

local function ReadDefaults()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    if not valid(settings) then return nil end
    local arr = try(function() return settings.ActionMappings end)
    if not arr or type(try(function() return arr.ForEach end)) ~= "function" then return nil end
    local out = {}
    local ok = pcall(function()
        arr:ForEach(function(_, elem)
            local m = elem:get()
            out[#out + 1] = { action = str(m.ActionName), key = str(m.Key.KeyName), shift = m.bShift == true,
                ctrl = m.bCtrl == true, alt = m.bAlt == true, cmd = m.bCmd == true }
        end)
    end)
    if not ok then return nil end
    return out
end

local sourceLogged = false
local function ReadWheelMappings()
    local defaults = ReadDefaults()
    if not defaults then log("InputSettings ActionMappings not readable") return nil end
    local overrides = ReadOverrides()
    local out = {}
    local function add(b) if ACTIONS[b.action] and WHEEL[b.key] then out[#out + 1] = b end end
    for _, b in ipairs(defaults) do
        if not overrides[b.action] then add(b) end
    end
    for _, list in pairs(overrides) do
        for _, b in ipairs(list) do add(b) end
    end
    if not sourceLogged then
        sourceLogged = true
        log("wheel bindings read from InputSettings defaults and %s", InputIniPath() or "no Input.ini")
    end
    return out
end

local signatureLogged = false
local function LogSignature()
    if signatureLogged then return end
    signatureLogged = true
    local cls = N.InputMappingManager.name:gsub("Default__", "")
    local fn = StaticFindObject(cls .. ":" .. N.AddOverride.name)
    if not valid(fn) then log("%s not found", N.AddOverride.name) return end
    local sig = {}
    pcall(function()
        fn:ForEachProperty(function(p) sig[#sig + 1] = str(p:GetFName()) .. ":" .. str(p:GetClass():GetFName()) end)
    end)
    log("%s(%s)", N.AddOverride.name, table.concat(sig, ", "))
end

local function Override(pc, b, blocked)
    LogSignature()
    local mgr = StaticFindObject(N.InputMappingManager.name)
    if not valid(mgr) then log("InputMappingManager not found") return false end
    local mapping = {
        ActionName = FName(b.action),
        bShift = blocked or b.shift, bCtrl = blocked or b.ctrl, bAlt = blocked or b.alt, bCmd = b.cmd,
        Key = { KeyName = FName(b.key) },
    }
    local ok, err = pcall(function() mgr:AddPlayerActionOverrideStatic(pc, mapping, Config.MappingGroup, false) end)
    if not ok then log("%s failed: %s", N.AddOverride.name, tostring(err)) return false end
    return true
end

local state = { pc = nil, blocked = nil }

-- Records unblocked wheel bindings as the originals, so a binding the player changes in the settings menu wins.
local function Rescan(pc)
    local live = ReadWheelMappings()
    if not live then return nil end
    local changed, anyBlocked = false, false
    for _, b in ipairs(live) do
        if IsBlocked(b) then
            anyBlocked = true
            if not originals[Id(b)] then log("%s is blocked but has no saved original, leaving it", Id(b)) end
        else
            local o = originals[Id(b)]
            if not o or o.shift ~= b.shift or o.ctrl ~= b.ctrl or o.alt ~= b.alt or o.cmd ~= b.cmd then
                originals[Id(b)] = b
                changed = true
            end
        end
    end
    if changed then
        SaveOriginals()
        for _, b in pairs(originals) do log("managing %s on %s", b.action, Chord(b)) end
    end
    return live, anyBlocked
end

local function SameChord(a, b) return a.shift == b.shift and a.ctrl == b.ctrl and a.alt == b.alt and a.cmd == b.cmd end

-- Ids this run parked. The restore also covers them when Input.ini has not caught up with the parked chord yet.
local parked = {}

local function SetBlocked(pc, blocked)
    local live = ReadWheelMappings() or {}
    local liveById = {}
    for _, b in ipairs(live) do liveById[Id(b)] = b end
    local n = 0
    for id, o in pairs(originals) do
        local cur = liveById[id]
        -- Only touch a binding that still is ours: unblocked before blocking, blocked or parked here before restoring.
        local ours = cur and (blocked and not IsBlocked(cur) or
            not blocked and (IsBlocked(cur) or parked[id] and SameChord(cur, o)))
        if ours and Override(pc, o, blocked) then
            n = n + 1
            parked[id] = blocked or nil
        end
    end
    state.blocked = blocked
    if n > 0 then log("%s %d wheel binding(s)", blocked and "menu open, parked" or "menu closed, restored", n) end
end

local function Tick()
    local pc = state.pc
    if not valid(pc) then
        pc = UEHelpers.GetPlayerController()
        if not valid(pc) then return end
        state.pc = pc
        local _, anyBlocked = Rescan(pc)
        state.blocked = anyBlocked == true
    end
    local menuOpen = try(function() return pc.bShowMouseCursor end) == true
    if menuOpen == state.blocked then return end
    if not menuOpen then
        SetBlocked(pc, false)
        Rescan(pc)
    else
        Rescan(pc)
        SetBlocked(pc, true)
    end
end

LoadOriginals()
LoopInGameThreadWithDelay(Config.PollMs, function() pcall(Tick) end)
log("loaded, wheel loadout bindings pause while the cursor is shown")
