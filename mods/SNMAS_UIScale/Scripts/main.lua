-- SNMAS_UIScale: scales the whole game UI through UserInterfaceSettings.ApplicationScale.
-- PageUp and PageDown step the scale, Home restores the game's own value. The choice is saved in uiscale.txt.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("UIScale")
local log, try = C.log, C.try
local SAVE_FILE = ROOT .. "/uiscale.txt"

-- Shared by the modules below. current is the scale this mod last applied. original is the game's own value.
local S = { C = C, N = N, Config = Config, current = nil }

function S.Round(x) return math.floor(x * 100 + 0.5) / 100 end
function S.Clamp(x) return math.max(Config.MinScale, math.min(Config.MaxScale, x)) end

function S.LoadSaved()
    local f = io.open(SAVE_FILE, "r")
    if not f then return nil end
    local v = tonumber(f:read("l") or "")
    f:close()
    return v
end

function S.Save(scale)
    local f = io.open(SAVE_FILE, "w")
    if not f then log("cannot write %s", SAVE_FILE) return end
    f:write(string.format("%.2f\n", scale))
    f:close()
end

function S.Settings()
    local s = StaticFindObject(N.UserInterfaceSettings.name)
    return C.Valid(s) and s or nil
end

function S.ViewportScale()
    local wll = StaticFindObject(N.WidgetLayoutLibrary.name)
    local world = C.UEHelpers.GetWorld()
    if not (C.Valid(wll) and C.Valid(world)) then return nil end
    return try(function() return wll:GetViewportScale(world) end)
end

-- The CDO's value before this mod changed it. A hot reload sees the changed value, so the first one read
-- is kept in a UE4SS shared variable, which survives reloads.
-- An earlier version stored a number, which C.LoadShared would drop, so read the variable directly.
local okShared, storedOriginal = pcall(function() return ModRef:GetSharedVariable("UIScale.original") end)
S.original = okShared and tonumber(storedOriginal) or nil

-- Slate may hold the old DPI scale until the viewport changes size. Re-applying the current resolution
-- forces that layout pass.
local function RefreshLayout()
    local gus = try(function() return StaticFindObject(N.GameUserSettings.name):GetGameUserSettings() end)
    if C.Valid(gus) then
        pcall(function() gus:ApplyResolutionSettings(false) end)
        log("re-applied resolution to refresh the UI layout")
    end
end

function S.Apply(scale, announce)
    local s = S.Settings()
    if not s then log("UserInterfaceSettings not found") return end
    if S.original == nil then
        S.original = try(function() return s[N.ApplicationScale.name] end) or 1.0
        C.SaveShared("UIScale.original", string.format("%.17g", S.original))
        log("game's own ApplicationScale is %.2f", S.original)
    end
    scale = S.Round(S.Clamp(scale))
    local previous = try(function() return s[N.ApplicationScale.name] end)
    local before = S.ViewportScale()
    local ok, err = pcall(function() s[N.ApplicationScale.name] = scale end)
    if not ok then log("setting ApplicationScale failed: %s", tostring(err)) return end
    S.current = scale
    if announce then C.ShowMessage(string.format("UI scale %d%%", math.floor(scale * 100 + 0.5)), C.Colors.Blue) end
    ExecuteInGameThreadAfterFrames(2, function()
        local after = S.ViewportScale()
        log("ApplicationScale %s -> %.2f, viewport scale %s -> %s", tostring(previous), scale, tostring(before), tostring(after))
        local scaleChanged = previous and math.abs(previous - scale) > 1e-4
        if Config.RefreshIfUnchanged and scaleChanged and before and after and math.abs(before - after) < 1e-4 then
            RefreshLayout()
        end
    end)
end

dofile(ROOT .. "/Scripts/hud.lua")(S)
dofile(ROOT .. "/Scripts/settingsrow.lua")(S)

local function Step(delta)
    local base = S.current or S.LoadSaved() or Config.Scale
    local scale = S.Round(S.Clamp(base + delta))
    S.Save(scale)
    S.Apply(scale, true)
    if Config.DebugDumpHud then ExecuteInGameThreadAfterFrames(3, function() pcall(S.DumpHud, "after step", Config.DumpFilter) end) end
end

local function Reset()
    local scale = S.original or 1.0
    os.remove(SAVE_FILE)
    S.Apply(scale, false)
    C.ShowMessage(string.format("UI scale reset to %d%%", math.floor(scale * 100 + 0.5)), C.Colors.Blue)
end

if Config.SettingsSlider then
    ExecuteInGameThread(function()
        if S.SetupSettingsRow(false) then return end
        -- The game may load the page class only when a player first opens Options, so there is no limit.
        local retry
        retry = LoopInGameThreadWithDelay(Config.SettingsPageRetryMs, function()
            local ok, done = pcall(S.SetupSettingsRow, true)
            if ok and done then CancelDelayedAction(retry) end
        end)
    end)
end

local function ClaimKey(id, label, configName, press)
    if not Config[configName] then return end
    C.Keys.Claim({ mod = "SNMAS_UIScale", id = id, label = label, configured = Config[configName], configName = configName, dedupe = 0.2,
        onPress = C.Guard(press) })
end
ClaimKey("Bigger", "UI scale up", "KeyBigger", function() Step(Config.Step) end)
ClaimKey("Smaller", "UI scale down", "KeySmaller", function() Step(-Config.Step) end)
ClaimKey("Reset", "UI scale reset", "KeyReset", Reset)

-- Apply as early as possible so the main menu already uses the scale.
ExecuteInGameThread(function()
    local ok, err = pcall(S.Apply, S.LoadSaved() or Config.Scale, false)
    if not ok then log("startup apply failed: %s", tostring(err)) end
end)

-- The HUD is recreated on respawn and map loads. Checking is cheap while the known HUD is still valid.
if Config.FixHudAnchors then
    LoopInGameThreadWithDelay(2000, function()
        local ok, err = pcall(S.FixHud)
        if not ok then log("HUD fix failed: %s", tostring(err)) end
    end)
end

log("loaded (keys: %s bigger, %s smaller, %s reset)", Config.KeyBigger or "none", Config.KeySmaller or "none", Config.KeyReset or "none")
