-- Dev-only. Once a second after possession, logs which streaming levels changed state (loaded, visible) with an
-- approximate distance from the player. The distance is the mean location of up to SampleActors actors of the
-- loaded level, so it is a guess. Read-only: nothing here changes level state.
-- Caveat: every UObject is re-fetched each pass and checked with IsValid, because a stale pointer crashes
-- the game past pcall.
local UEHelpers = require("UEHelpers")
local M = {}

local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end

-- Returns "name loaded visible dist" tokens for one streaming level, or nil when it cannot be read.
function M.Describe(ls, px, py, sampleActors)
    if not (ls and ls:IsValid()) then return nil end
    local name = try(function() return ls:GetWorldAssetPackageFName():ToString() end) or "?"
    name = name:match("([^/%.]+)$") or name
    local loaded = try(function() return ls:IsLevelLoaded() end) == true
    local visible = try(function() return ls:IsLevelVisible() end) == true
    local dist
    if loaded and px then
        dist = try(function()
            local lvl = ls.LoadedLevel
            if not (lvl and lvl:IsValid()) then return nil end
            local sx, sy, n = 0, 0, 0
            for i = 1, math.min(sampleActors, lvl.Actors:GetArrayNum()) do
                local a = lvl.Actors[i]
                if a and a:IsValid() then
                    local loc = a:K2_GetActorLocation()
                    sx, sy, n = sx + loc.X, sy + loc.Y, n + 1
                end
            end
            if n == 0 then return nil end
            local dx, dy = sx / n - px, sy / n - py
            return math.floor(math.sqrt(dx * dx + dy * dy) / 100)
        end)
    end
    return name, loaded, visible, dist
end

function M.Start(Config, log, isActive)
    local last = {}
    LoopInGameThreadWithDelay(1000, function()
        if not isActive() then last = {} return end
        local world = UEHelpers.GetWorld()
        if not (world and world:IsValid()) then return end
        local px, py
        local pc = UEHelpers.GetPlayerController()
        local loc = try(function() return pc.Pawn:K2_GetActorLocation() end)
        if loc then px, py = loc.X, loc.Y end
        local levels = try(function() return world.StreamingLevels end)
        if not levels then return end
        local changed, nLoaded, nVisible = {}, 0, 0
        for i = 1, levels:GetArrayNum() do
            local name, loaded, visible, dist = M.Describe(levels[i], px, py, Config.LevelSampleActors)
            if name then
                if loaded then nLoaded = nLoaded + 1 end
                if visible then nVisible = nVisible + 1 end
                local state = (loaded and "L" or "-") .. (visible and "V" or "-")
                if last[name] ~= state then
                    last[name] = state
                    changed[#changed + 1] = string.format("%s=%s@%sm", name, state, dist and tostring(dist) or "?")
                end
            end
        end
        log("LEVELS loaded=%d visible=%d changed=%d %s", nLoaded, nVisible, #changed, table.concat(changed, " "))
    end)
end

return M
