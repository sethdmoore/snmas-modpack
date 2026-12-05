return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers

-- Ghost mode adds a point light that follows the player. A shadow-casting point light renders the scene six
-- more times per frame, so its shadows are turned off. Values are logged to see what else the ghost costs.
local function OnNewPawn(pawn)
    local name = C.ShortClass(pawn)
    log("player pawn is now %s", name)
    if name ~= C.GhostClass then return end
    local light = C.FindComponent(pawn, N.GhostPointLight.name)
    if light and light:IsValid() then
        log("ghost light: CastShadows=%s Intensity=%s AttenuationRadius=%s",
            tostring(try(function() return light.CastShadows end)), tostring(try(function() return light.Intensity end)),
            tostring(try(function() return light.AttenuationRadius end)))
        if Config.GhostLightShadows == false then
            pcall(function() light:SetCastShadows(false) end)
            log("ghost light shadows off")
        end
    end
    local pp = C.FindComponent(pawn, C.Names.GhostPostProcess.name)
    if pp and pp:IsValid() then
        log("ghost post process: BlendWeight=%s bUnbound=%s", tostring(try(function() return pp.BlendWeight end)),
            tostring(try(function() return pp.bUnbound end)))
        if Config.GhostPostProcessWeight then
            pcall(function() pp.BlendWeight = Config.GhostPostProcessWeight end)
            log("ghost post process weight set to %s", tostring(Config.GhostPostProcessWeight))
        end
    end
end

P.OnNewPawn = OnNewPawn
end
