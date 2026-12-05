-- Offline test for mods/SNMAS_PlayerMarkers. Run from the repo root: lua5.4 tests/mock_playermarkers.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local MOD = ROOT .. "/mods/SNMAS_PlayerMarkers/Scripts"

local checks, failures = 0, 0
local function check(cond, label)
    checks = checks + 1
    if not cond then failures = failures + 1 end
    print((cond and "ok    " or "FAIL  ") .. label)
end

local names = dofile(MOD .. "/names.lua")
for k, e in pairs(names) do check(e.kind and e.name and e.how, "names.lua entry " .. k .. " has kind, name and how") end

local hooks, delayed, logs = {}, {}, {}
ModRef = { SetSharedVariable = function() end, GetSharedVariable = function() end }
function FName(x) return x end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(_, f) delayed[#delayed + 1] = f end
function StaticFindObject() return nil end
function LoadAsset() end
function LoadExport() end
function RegisterHook(path, cb) hooks[path] = cb end
local loops, cancelled, loadMaps = {}, {}, {}
function LoopInGameThreadWithDelay(ms, f) loops[#loops + 1] = { f = f, ms = ms } return #loops end
function CancelDelayedAction(h) cancelled[h] = true end
function RegisterLoadMapPostHook(f) loadMaps[#loadMaps + 1] = f end
local realPrint = print
print = function(s) logs[#logs + 1] = s realPrint(s) end
package.preload.UEHelpers = function() return { GetPlayer = function() end, GetPlayerController = function() end, GetWorld = function() end } end

local addr = 0
local function Obj(full, f)
    local o = f or {}
    addr = addr + 1
    local a = addr
    o.IsValid = function() return true end
    o.GetFullName = function() return full end
    o.GetAddress = function() return a end
    return o
end
local function Image() return Obj("Image", { SetColorAndOpacity = function(s, c) s.color = c end, SetRenderScale = function(s, v) s.scale = v end }) end
local function Marker(id, name)
    local ps = Obj("PlayerState", { PlayerId = id, GetPlayerName = function() return { ToString = function() return name end } end })
    return Obj("MapMarker_C", { Actor = ps, Icon = Image(), Shadow = Image(), PlayerName = Image(),
        SetRenderScale = function(s, v) s.scale = v end })
end
local function Arr(t) return setmetatable({ GetArrayNum = function() return #t end }, { __index = function(_, k) return t[k] end }) end
local function Zone(own, others)
    return Obj("WBP_ZoneMap_C /Engine/Transient.GameEngine_0:UI.ZoneMap", { OwnPlayerMarker = own, OtherPlayerMarkers = Arr(others) })
end

C = require("SNMASCommon")
C.LoadObject = function() return {} end
local ok, err = pcall(dofile, MOD .. "/main.lua")
check(ok, "main.lua loads: " .. tostring(err))
local ZONE = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap.WBP_ZoneMap_C:"
check(hooks[ZONE .. "AddOtherPlayerMarkers"] ~= nil and hooks[ZONE .. "RebaseOwnPlayerMarker"] ~= nil, "both zone map functions are hooked")

local function run(zone)
    hooks[ZONE .. "AddOtherPlayerMarkers"]({ get = function() return zone end })
    for _, f in ipairs(delayed) do f() end
    delayed = {}
end

local own, a, b = Marker(5, "Me"), Marker(2, "Host"), Marker(9, "Third")
local zone = Zone(own, { a, b })
run(zone)
local function same(x, y) return x and y and math.abs(x.R - y.R) < 1e-6 and math.abs(x.G - y.G) < 1e-6 and math.abs(x.B - y.B) < 1e-6 end
check(a.Icon.color and own.Icon.color and b.Icon.color, "every player marker icon is tinted")
check(not same(a.Icon.color, own.Icon.color) and not same(own.Icon.color, b.Icon.color) and not same(a.Icon.color, b.Icon.color), "each player has a different color")
check(a.PlayerName.color and same(a.PlayerName.color.SpecifiedColor, a.Icon.color), "the name takes the icon's color")
local top = math.max(a.Icon.color.R, a.Icon.color.G, a.Icon.color.B)
local low = math.min(a.Icon.color.R, a.Icon.color.G, a.Icon.color.B)
check(top - low < 0.6, "colors are pastel, not saturated like quest colors")
check(own.scale and own.scale.X == 1.4 and own.Shadow.scale.X == 1.25 and own.Shadow.color.R == 1, "own marker is larger with a white enlarged shadow")
check(a.scale == nil and a.Shadow.scale == nil, "other markers keep their size")

-- the client sees the same players, with its own marker being another one: colors agree per player
local own2, h, t = Marker(2, "Host"), Marker(5, "Me"), Marker(9, "Third")
run(Zone(own2, { h, t }))
check(same(h.Icon.color, own.Icon.color) and same(own2.Icon.color, a.Icon.color) and same(t.Icon.color, b.Icon.color), "host and client give a player the same color")
check(own2.scale and own2.scale.X == 1.4 and h.scale == nil, "only the local marker is enlarged")

-- a marker without a readable player id falls back to the name and does not error
local m1 = Marker(nil, "Zed")
m1.Actor.PlayerId = nil
local ok2 = pcall(run, Zone(Marker(1, "Amy"), { m1 }))
check(ok2 and m1.Icon.color ~= nil, "a player without a PlayerId is ranked by name")

-- two hook calls before the delay run once
delayed = {}
hooks[ZONE .. "AddOtherPlayerMarkers"]({ get = function() return zone end })
hooks[ZONE .. "RebaseOwnPlayerMarker"]({ get = function() return zone end })
check(#delayed == 1, "both hooks schedule a single restyle")
for _, f in ipairs(delayed) do f() end
delayed = {}

-- pulse: native only. Without SNMAS_PulseAdd the glow is steady and no timer exists.
local MGR = "/Game/Moz/Map/MapOverhaul/WBP_MapManager.WBP_MapManager_C:"
local CLOSE = MGR .. "BndEvt__WBP_MapManager_Close_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"
local mgr = Obj("WBP_MapManager_C /Engine/Transient.x", { vis = 4, GetVisibility = function(s) return s.vis end })
check(hooks[MGR .. "Toggle"] ~= nil and hooks[CLOSE] ~= nil, "the map manager's Toggle and Close are hooked")
local function openMap() mgr.vis = 4 run(zone) end
local function closeMap(hook)
    mgr.vis = 1
    hooks[hook]({ get = function() return mgr end })
    for _, f in ipairs(delayed) do f() end
    delayed = {}
end
openMap()
check(#loops == 0, "without native no timer exists and the glow is steady")
check(own.Shadow.color.R == 1 and own.Shadow.scale.X == 1.25, "the steady glow is still drawn")
local warnings = 0
for _, l in ipairs(logs) do if l:find("no native pulse", 1, true) then warnings = warnings + 1 end end
check(warnings == 1, "one log line says the pulse needs native (" .. warnings .. ")")

local adds, clears = {}, {}
local setter = Obj("Function /Script/UMG.Widget:SetRenderOpacity")
local realFind = StaticFindObject
function StaticFindObject(path) if path == "/Script/UMG.Widget:SetRenderOpacity" then return setter end return realFind(path) end
SNMAS_PulseAdd = function(mod, address, fn, period, lo, hi) adds[#adds + 1] = { mod, address, period, lo, hi, fn } return 1 end
SNMAS_PulseClear = function(mod) clears[#clears + 1] = mod end
openMap()
check(#adds == 1 and adds[1][1] == "SNMAS_PlayerMarkers" and adds[1][3] == 1.5 and adds[1][4] == 0.4 and adds[1][5] == 1.0, "opening the map registers the own marker's shadow for a 1.5 s pulse that stays visible")
check(adds[1][2] == own.Shadow.GetAddress() and adds[1][6] == setter.GetAddress(), "the registered widget is the own marker's shadow, with the setter's address")
check(#loops == 0, "with native no Lua timer runs")
openMap()
check(#clears == 1 and #adds == 2, "a reopen clears the old entry before adding it again")
closeMap(MGR .. "Toggle")
check(#clears == 2, "closing the map through Toggle clears the pulse")
openMap()
closeMap(CLOSE)
check(#clears == 3, "the close button clears the pulse")
openMap()
mgr.vis = 4
hooks[MGR .. "Toggle"]({ get = function() return mgr end })
for _, f in ipairs(delayed) do f() end
delayed = {}
check(#clears == 3, "a Toggle that leaves the map open keeps the pulse")
for _, f in ipairs(loadMaps) do f() end
check(#clears == 4, "a level change clears the pulse")
SNMAS_PulseAdd = function() return 0 end
openMap()
check(#loops == 0, "when native refuses the widget there is still no timer")
SNMAS_PulseAdd, SNMAS_PulseClear = nil, nil

realPrint(failures == 0 and "all checks passed" or (failures .. " check(s) failed"))
os.exit(failures == 0 and 0 or 1)
