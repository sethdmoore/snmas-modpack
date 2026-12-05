return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers
local Restore, SetMenu, ResetTracking, RestoreNet = P.Restore, P.SetMenu, P.ResetTracking, P.RestoreNet

-- The preset's settings, plus the resolution scale. Layered: performance includes balanced.
local function GpuSettings(all)
    local list = {}
    local function add(entries) for _, e in ipairs(entries or {}) do list[#list + 1] = e end end
    local preset = Config.GpuPreset
    if all or preset == "balanced" or preset == "performance" then add(Config.GpuPresets.balanced) end
    if all or preset == "performance" then add(Config.GpuPresets.performance) end
    if preset and not (preset == "balanced" or preset == "performance") then
        log("unknown GpuPreset %s, use balanced or performance", tostring(preset))
    end
    if all or Config.ScreenPercentage then
        list[#list + 1] = { N.ScreenPercentageCVar.name, Config.ScreenPercentage or 0 }
    end
    -- Listed twice, the later value wins and the first saved original is kept.
    local shadow = Config.ShadowPreset
    if all then
        add(Config.ShadowPresets.balanced) add(Config.ShadowPresets.fast)
    elseif shadow == "balanced" or shadow == "fast" then
        add(Config.ShadowPresets[shadow])
    elseif shadow and shadow ~= "game" then
        log("unknown ShadowPreset %s, use game, balanced or fast", tostring(shadow))
    end
    return list
end

-- Streaming budgets only go up, so a higher value the player set in Engine.ini is not lowered.
local function RaisedOnly(list)
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local out = {}
    for _, e in ipairs(list) do
        local cur = try(function() return KSL:GetConsoleVariableFloatValue(e[1]) end)
        out[#out + 1] = { e[1], (cur and cur > e[2]) and cur or e[2] }
    end
    return out
end

-- A client only throttles what changes its own picture. The host and a solo player throttle everything.
local function BuildClasses()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local server = try(function() return KSL:IsServer(UEHelpers.GetWorld()) end)
    local client = server == false
    if client ~= opt.client then log("playing as %s", client and "a client, throttling local-only classes" or "the host or solo") end
    opt.client = client
    opt.classes = {}
    local function add(kind, rules)
        for k, cap in pairs(rules) do
            -- With another player in the game, health bar widgets keep the game's tick on every machine.
            local keep = not ((client or opt.coop) and k == N.WidgetComponentClass.name)
            if keep and (not (client or (opt.coop and not Config.CoopThrottleReplicated)) or Config.LocalOnlyClasses[k]) then
                opt.classes[#opt.classes + 1] = { kind = kind, name = k, cap = cap }
            end
        end
    end
    add("actor", Config.ActorRules)
    add("comp", Config.ComponentRules)
end

local function SetAll(on)
    if C.GetFlag(C.Flags.ProfileRunning) then log("F7 profile still running, press F9 after it finishes") return end
    if on == opt.on then return end
    if on then
        -- A restore still in progress must finish first, or it would undo the new settings.
        if opt.restoreQueue then
            local q = opt.restoreQueue
            for i = q.i, #q do Restore(q[i]) end
            opt.restoreQueue = nil
        end
        BuildClasses()
        ResetTracking()
        opt.passes, opt.lastRescan, opt.lastReport = 0, os.clock(), 0
        C.SetCVars(Config.ThreadingCVars, true, "PerfProbe.cvars")
        opt.mode = nil
        C.SetCVars(RaisedOnly(Config.StreamingCVars), true, "PerfProbe.floats")
        if Config.FrameCap and Config.FrameCap > 0 then
            C.SetCVars({ { N.FrameCapCVar.name, Config.FrameCap } }, true, "PerfProbe.floats")
        end
        if Config.IncludeParallelAnim then C.SetCVars(Config.RiskyCVars, true, "PerfProbe.cvars") end
        C.SetCVars(GpuSettings(), true, "SNMAS.gpu")
        opt.on = true
        C.ShowMessage("Performance mod ON", C.Colors.Green)
    else
        SetMenu(false)
        opt.on = false
        P.nat.Off()
        if P.NpcSim then P.NpcSim.ReleaseAll() end
        if P.NavWalk then P.NavWalk.Restore() end
        local q = { i = 1 }
        for _, rec in ipairs(opt.owners) do
            for _, e in ipairs(rec.items) do q[#q + 1] = e end
        end
        opt.restoreQueue = q
        ResetTracking(true)
        C.SetCVars(Config.ThreadingCVars, false, "PerfProbe.cvars")
        RestoreNet()
        C.SetCVars(Config.SoloOnlyCVars, false, "SNMAS.solo")
        opt.mode, opt.coop = nil, false
        C.SetCVars(Config.StreamingCVars, false, "PerfProbe.floats")
        -- Restores a cap set earlier even if FrameCap was turned off since. Without a saved value it does nothing.
        C.SetCVars({ { N.FrameCapCVar.name, 0 } }, false, "PerfProbe.floats")
        C.SetCVars(Config.RiskyCVars, false, "PerfProbe.cvars")
        -- Restores values set earlier even if GpuPreset was changed since. Without saved values it does nothing.
        C.SetCVars(GpuSettings(true), false, "SNMAS.gpu")
        C.ShowMessage("Performance mod OFF", C.Colors.Red)
    end
end

P.BuildClasses = BuildClasses
P.SetAll = SetAll
end
