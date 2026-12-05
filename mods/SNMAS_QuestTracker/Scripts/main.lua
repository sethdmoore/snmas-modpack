-- SNMAS_QuestTracker: scales the on-screen quest tracker, shows tracked quests past the tracker's 3 built-in
-- entries, and probes the quest system read-only. The 3-quest limit itself is a literal in Blueprint bytecode,
-- which SNMAS_QuestLimit_P.pak raises (see pak/).

-- The mock harness has no UE4SS package path, so the shared folder next to the mods is added.
local here = (debug.getinfo(1, "S").source:gsub("^@", "")):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
package.path = here .. "/../shared/?/?.lua;" .. package.path
local C = require("SNMASCommon")
local ROOT, Config, Names = C.Init("QuestTracker")
local function N(key) return Names[key].name end
local function Prefix(key) return "^" .. N(key):gsub("%p", "%%%0") end

local try, valid, name = C.try, C.Valid, C.Name

local S = {
    C = C, Config = Config, ROOT = ROOT, N = N, Prefix = Prefix,
    log = C.log, try = try, valid = valid, name = name,
    TRACKER_CLASS = N("TrackerClassPath"),
    VISIBLE = 0, COLLAPSED = 1, HIDDEN = 2,
}
local TRACKER_CLASS = S.TRACKER_CLASS
local log = C.log
local W = C.Widgets

function S.FindChild(w, wanted) return W.FindByNameContent(w, wanted) end

for _, file in ipairs({ "tracker", "layout", "colors", "questdata", "zonemap", "compass", "fill", "probe", "scrollkeys" }) do
    dofile(ROOT .. "/Scripts/" .. file .. ".lua")(S)
end
local ScaleTracker, ScaleAllTrackers, FillAllTrackers = S.ScaleTracker, S.ScaleAllTrackers, S.FillAllTrackers
local IsRuntimeInstance, Probe = S.IsRuntimeInstance, S.Probe

-- Wiring --------------------------------------------------------------------------------------------------

local function Delayed(f)
    ExecuteInGameThreadWithDelay(Config.ApplyDelayMs, C.Guard(f))
end

local hooked = false
local function HookNewTrackers()
    if hooked then return end
    local ok = pcall(function()
        NotifyOnNewObject(TRACKER_CLASS, function(w)
            -- May run outside the game thread, so only schedule work here.
            Delayed(function() ScaleTracker(w) end)
        end)
    end)
    hooked = ok
    log("new-tracker hook %s", ok and "registered" or "failed, relying on map loads")
end

local started = false
LoopInGameThreadWithDelay(2000, function()
    if started then return end
    local found = false
    for _, c in ipairs(FindAllOf(N("ComponentClass")) or {}) do
        if valid(c) and IsRuntimeInstance(c) then found = true break end
    end
    if not found then return end
    started = true
    HookNewTrackers()
    S.HookInitTracker()
    ScaleAllTrackers()
    FillAllTrackers()
    if Config.CompassMarkers then S.HookCompass() S.RefreshCompasses() end
    if Config.ProbeOnStart then pcall(Probe) end
end)

LoopInGameThreadWithDelay(Config.WatchMs, function()
    C.Guard(S.WatchQuestLog)()
end)

pcall(function()
    RegisterLoadMapPostHook(function()
        Delayed(function() HookNewTrackers() S.HookInitTracker() ScaleAllTrackers() FillAllTrackers() if Config.CompassMarkers then S.RefreshCompasses() end end)
    end)
end)

-- The mouse wheel only reaches the tracker while the cursor is shown. These keys scroll it during play.
-- They are actions on the game's Options > Input page, read by polling so a rebind applies without a restart.
S.StartKeyLoop()
local rowTries = 0
local rowLoop
rowLoop = LoopInGameThreadWithDelay(Config.InputRowRetryMs, function()
    rowTries = rowTries + 1
    local ok, done = pcall(S.AddInputRows)
    if (ok and done) or rowTries >= 60 then CancelDelayedAction(rowLoop) end
end)
ExecuteInGameThread(function() pcall(S.RegisterActions) end)

if Config.ProbeKeyCtrlF1 then
    RegisterKeyBind(Key.F1, { ModifierKey.CONTROL }, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(Probe)
            if not ok then log("probe error: %s", tostring(err)) end
        end)
    end)
end

log("loaded (scale %.2f%s)", Config.TrackerScale, Config.ProbeKeyCtrlF1 and ", Ctrl+F1 probe" or "")
