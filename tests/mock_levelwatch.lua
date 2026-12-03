-- Mock for SNMAS_TestDriver levelwatch.lua. Run from the repo root: lua5.4 tests/mock_levelwatch.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
local function actor(x, y) return { IsValid = function() return true end, K2_GetActorLocation = function() return { X = x, Y = y } end } end
local function level(name, loaded, visible, ax, ay)
    local actors = { actor(ax, ay), actor(ax + 200, ay) }
    return { IsValid = function() return true end,
        GetWorldAssetPackageFName = function() return { ToString = function() return "/Game/Maps/Azura/" .. name end } end,
        IsLevelLoaded = function() return loaded end, IsLevelVisible = function() return visible end,
        LoadedLevel = loaded and { IsValid = function() return true end, Actors = setmetatable({ GetArrayNum = function() return 2 end }, { __index = actors }) } or nil }
end
local levels = setmetatable({ GetArrayNum = function() return 2 end }, { __index = { level("Azura_NPCs", true, true, 10000, 0), level("Azura_Far", false, false, 0, 0) } })
local calls, loop = {}, nil
function LoopInGameThreadWithDelay(_, f) loop = f end
package.preload.UEHelpers = function() return {
    GetWorld = function() return { IsValid = function() return true end, StreamingLevels = levels } end,
    GetPlayerController = function() return { Pawn = actor(0, 0) } end } end
local M = dofile(ROOT .. "/mods/SNMAS_TestDriver/Scripts/levelwatch.lua")
local out = {}
M.Start({ LevelSampleActors = 20 }, function(fmt, ...) out[#out + 1] = string.format(fmt, ...) end, function() return true end)
loop()
assert(out[1] == "LEVELS loaded=1 visible=1 changed=2 Azura_NPCs=LV@101m Azura_Far=--@?m", out[1])
loop()
assert(out[2]:find("changed=0", 1, true), out[2])
print("2 checks passed")
