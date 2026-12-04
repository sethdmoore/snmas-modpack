-- Dev probe: the most FPS a "freeze every unseen NPC" culler could gain. Freezes the actor, the AI controller and every
-- component tick of each BP_AI_NPC_C whose mesh was not rendered in the last 0.5 s, and gives all of it back when the
-- NPC is drawn again or the probe turns off. Nothing is hidden, so shadows and visibility stay as they were.
-- UBrainComponent::PauseLogic is not a UFUNCTION (BrainComponent.h:157), so Lua cannot call it. The brain's
-- component tick is switched off instead, which is what drives the behavior tree (BehaviorTreeComponent::TickComponent).
local M = {}

local NPC_CLASS = "BP_AI_NPC_C"
local SCAN_MS = 500
local RECENT = 0.5
local GEN_VAR = "SNMAS.test.npccullGen"

function M.New(log, try)
    local S = { on = false, frozen = {}, nFrozen = 0, lastTotal = 0, lastSeen = 0, scans = 0, comps = 0, ctlComps = 0 }
    local compClass

    local function Generation()
        return tonumber(try(function() return ModRef:GetSharedVariable(GEN_VAR) end))
    end

    local function Components(actor)
        compClass = compClass or StaticFindObject("/Script/Engine.ActorComponent")
        local arr = try(function() return actor:K2_GetComponentsByClass(compClass) end)
        local out = {}
        for i = 1, (arr and try(function() return #arr end) or 0) do
            local c = try(function() return arr[i] end)
        if c and not try(function() return c.IsValid end) and c.get then c = c:get() end
            if c and c:IsValid() then out[#out + 1] = c end
        end
        return out
    end

    -- Switches off whatever still ticks and returns the list of switched components, so a restore touches only those.
    local function FreezeActor(actor)
        local rec = { actor = actor, comps = {} }
        if try(function() return actor:IsActorTickEnabled() end) then
            pcall(actor.SetActorTickEnabled, actor, false)
            rec.actorTick = true
        end
        for _, c in ipairs(Components(actor)) do
            if try(function() return c:IsComponentTickEnabled() end) then
                pcall(c.SetComponentTickEnabled, c, false)
                rec.comps[#rec.comps + 1] = c
            end
        end
        return rec
    end

    local function Freeze(a)
        local rec = FreezeActor(a)
        local mesh = try(function() return a.Mesh end)
        if mesh and mesh:IsValid() then
            rec.mesh = mesh
            rec.paused = try(function() return mesh.bPauseAnims end)
            pcall(function() mesh.bPauseAnims = true end)
        end
        local ctl = try(function() return a:GetController() end)
        if ctl and ctl:IsValid() then rec.ctl = FreezeActor(ctl) end
        S.comps = S.comps + #rec.comps + (rec.ctl and #rec.ctl.comps or 0)
        return rec
    end

    local function Thaw(rec)
        local function back(r)
            if r.actor:IsValid() and r.actorTick then pcall(r.actor.SetActorTickEnabled, r.actor, true) end
            for _, c in ipairs(r.comps) do if c:IsValid() then pcall(c.SetComponentTickEnabled, c, true) end end
        end
        back(rec)
        if rec.ctl then back(rec.ctl) end
        if rec.mesh and rec.mesh:IsValid() and rec.paused ~= nil then pcall(function() rec.mesh.bPauseAnims = rec.paused end) end
    end

    local function ThawAll()
        for addr, rec in pairs(S.frozen) do Thaw(rec) S.frozen[addr] = nil end
        S.nFrozen = 0
    end

    local function Seen(a)
        if try(function() return a:WasRecentlyRendered(RECENT) end) then return true end
        local mesh = try(function() return a.Mesh end)
        return mesh and mesh:IsValid() and try(function() return mesh:WasRecentlyRendered(RECENT) end) or false
    end

    local function Scan()
        local list = FindAllOf(NPC_CLASS) or {}
        local total, seen, newly, thawed = 0, 0, 0, 0
        for _, a in ipairs(list) do
            if a:IsValid() then
                total = total + 1
                local addr = a:GetAddress()
                local rec = S.frozen[addr]
                if Seen(a) then
                    seen = seen + 1
                    if rec then Thaw(rec) S.frozen[addr] = nil S.nFrozen = S.nFrozen - 1 thawed = thawed + 1 end
                elseif not rec then
                    S.frozen[addr] = Freeze(a)
                    S.nFrozen = S.nFrozen + 1
                    newly = newly + 1
                end
            end
        end
        for addr, rec in pairs(S.frozen) do
            if not rec.actor:IsValid() then S.frozen[addr] = nil S.nFrozen = S.nFrozen - 1 end
        end
        S.scans, S.lastTotal, S.lastSeen = S.scans + 1, total, seen
        if newly > 0 or thawed > 0 or S.scans % 20 == 0 then
            log("npccull: frozen %d of %d, %d on screen, +%d frozen, %d thawed", S.nFrozen, total, seen, newly, thawed)
        end
    end

    -- A reload makes a new probe, and the old loop ends so two scans never run.
    local gen = (Generation() or 0) + 1
    try(function() ModRef:SetSharedVariable(GEN_VAR, tostring(gen)) end)
    LoopInGameThreadWithDelay(SCAN_MS, function()
        if gen ~= Generation() then return true end
        if S.on then
            local ok, err = pcall(Scan)
            if not ok then log("npccull error: %s", tostring(err)) end
        end
        return false
    end)

    local M2 = {}
    function M2.Set(on)
        if on == S.on then return end
        S.on = on
        if not on then ThawAll() else S.scans = 0 end
    end
    function M2.Stats()
        return string.format("npccull %s frozen=%d total=%d onscreen=%d tickcomps=%d", S.on and "on" or "off", S.nFrozen, S.lastTotal, S.lastSeen, S.comps)
    end
    return M2
end

return M
