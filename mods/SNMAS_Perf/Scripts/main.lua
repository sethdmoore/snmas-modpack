-- SNMAS_Perf: F9 turns every optimization on or off. Distance-based tick throttling, engine threading
-- switches, streaming budgets, a frame cap and cheaper ghost mode. Turning on and off is spread over
-- frames, so the toggle itself does not hitch.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Perf")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

if Config.FarWidgetTick then
    Config.ComponentRules[N.WidgetComponentClass.name] = Config.FarWidgetInterval
    Config.LocalOnlyClasses[N.WidgetComponentClass.name] = true
end

local opt = {
    playerAddrs = {}, netCur = {}, netObjByAddr = {},
    on = false, owners = {}, ownerByAddr = {}, seen = {}, count = 0, cursor = 1, pawn = nil,
    classes = {}, scanQueue = {}, pending = nil, restoreQueue = nil,
    hitches = 0, hitchesAfterScan = 0, scannedLastFrame = false,
    rescanIdx = 0, lastRescan = 0, passes = 0, maxStepMs = 0, lastReport = 0, findMs = 0,
}

-- Shared by the modules below. The modules add their functions to it, so each file calls the others through P.
-- NpcSim and NavWalk stay nil unless their config switch is on. uroDirty means uroSaved or offSaved changed.
local P = { C = C, N = N, Config = Config, opt = opt, log = log, try = try, UEHelpers = UEHelpers,
            ROOT = ROOT, uroDirty = false }

-- Load order matters: a module copies the functions of the earlier ones when it loads.
for _, file in ipairs({ "healthbar", "nativestep", "track", "players", "netupdate", "throttle", "step", "ghost", "gpu" }) do
    dofile(ROOT .. "/Scripts/" .. file .. ".lua")(P)
end

-- A new map destroys the tracked objects, so start tracking from scratch.
pcall(function()
    RegisterLoadMapPostHook(function()
        P.hb.pending = {}
        if opt.on then P.BuildClasses() P.ResetTracking() end
    end)
end)

if Config.NpcSim then
    local ok, mod = pcall(dofile, ROOT .. "/Scripts/npcsim.lua")
    if ok then
        P.NpcSim = mod.New({
            C = C, Config = Config, N = N, log = log, try = try, world = UEHelpers.GetWorld,
            isPlayer = function(a) return opt.playerAddrs[a:GetAddress()] == true end,
            pauseFile = Config.NpcSimPauseFile and (ROOT .. "/" .. Config.NpcSimPauseFile),
        })
    else
        log("npc sim not loaded: %s", tostring(mod))
    end
end

if Config.NpcNavWalk then
    local ok, mod = pcall(dofile, ROOT .. "/Scripts/navwalk.lua")
    if ok then
        P.NavWalk = mod.New({
            Config = Config, N = N, log = log, try = try, world = UEHelpers.GetWorld,
            isPlayer = function(a) return opt.playerAddrs[a:GetAddress()] == true end,
            pauseFile = Config.NpcNavWalkPauseFile and (ROOT .. "/" .. Config.NpcNavWalkPauseFile),
        })
    else
        log("npc navwalk not loaded: %s", tostring(mod))
    end
end

LoopInGameThreadAfterFrames(1, P.Step)

local function LogStreamingSettings()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    for _, name in ipairs(Config.ReportCVars) do
        log("setting %s = %s", name, tostring(try(function() return KSL:GetConsoleVariableFloatValue(name) end)))
    end
    local world = UEHelpers.GetWorld()
    log("net mode: standalone=%s server=%s", tostring(try(function() return KSL:IsStandalone(world) end)),
        tostring(try(function() return KSL:IsServer(world) end)))
end

-- Turn on once a player controller exists (the main menu has one), so the toggle message has somewhere to show.
if Config.StartEnabled then
    local started = false
    LoopInGameThreadWithDelay(1000, function()
        if started then return end
        local pc = UEHelpers.GetPlayerController()
        if pc and pc:IsValid() then
            started = true
            LogStreamingSettings()
            P.SetAll(true)
        end
    end)
end

local toggleKey = C.Keys.Claim({
    mod = "SNMAS_Perf", id = "Toggle", label = "performance toggle", default = "F9",
    configured = Config.ToggleKey, configName = "ToggleKey", dedupe = Config.HotkeyDedupeSeconds,
    onPress = function() local ok, err = pcall(P.SetAll, not opt.on) if not ok then log("error: %s", tostring(err)) end end,
})

-- Thousands of short-lived object wrappers make full garbage collections pause the game.
collectgarbage("generational")

log("loaded from %s (%s toggle all)", ROOT, toggleKey.chord or "no key")
