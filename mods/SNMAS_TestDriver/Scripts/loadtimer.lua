-- Dev-only load timer. Logs LoadMap pre and post and the first possession of the real player pawn, then actor
-- counts and per-second frame stats after possession. Elapsed times come from the UE4SS.log timestamps.
-- LoadWindow is an experiment, off by default: it raises the streaming budgets and lifts the frame cap from
-- LoadMap until the player pawn is possessed.
-- Caveat: a stale UObject read crashes the game past pcall (seen when this sampled FindAllOf and the world
-- during the title map load), so nothing here touches the world until the player pawn exists.
local UEHelpers = require("UEHelpers")
local M = {}

local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end

function M.Start(Config, log)
    local armed = false
    local saved = nil
    local possessed = false
    local sampleLeft, frameLeft = 0, 0
    local StartFrames, StopFrames
    local GS = UEHelpers.GetGameplayStatics and UEHelpers.GetGameplayStatics()

    local function mark(what) log("LOADTIMER %s", what) end

    local function Console(cmd)
        local pc, world = UEHelpers.GetPlayerController(), UEHelpers.GetWorld()
        local KSL = UEHelpers.GetKismetSystemLibrary()
        if pc and world and KSL then try(function() KSL:ExecuteConsoleCommand(world, cmd, pc) end) end
    end

    local function Widen()
        local KSL = UEHelpers.GetKismetSystemLibrary()
        saved = {}
        for _, e in ipairs(Config.LoadWindowCVars) do
            saved[#saved + 1] = { e[1], try(function() return KSL:GetConsoleVariableFloatValue(e[1]) end) }
            Console(string.format("%s %g", e[1], e[2]))
        end
        mark("load window ON")
    end

    local function Restore()
        if not saved then return end
        for _, e in ipairs(saved) do
            if e[2] ~= nil then Console(string.format("%s %g", e[1], e[2])) end
        end
        saved = nil
        mark("load window OFF, cvars restored")
    end

    pcall(function()
        RegisterLoadMapPreHook(function()
            armed, possessed, sampleLeft, frameLeft = true, false, 0, 0
            StopFrames()
            mark("LoadMap pre")
            if Config.LoadWindow then Widen() end
        end)
        RegisterLoadMapPostHook(function() mark("LoadMap post") end)
    end)

    local lastPawn, pawnSince = "", 0
    LoopInGameThreadWithDelay(100, function()
        local pc = UEHelpers.GetPlayerController()
        local name = try(function()
            local p = pc.Pawn
            return p:IsValid() and p:GetClass():GetFName():ToString() or ""
        end) or ""
        if name ~= lastPawn then
            lastPawn = name
            if armed then mark("pawn is " .. name) end
            if Config.PsoBatch and name == "BP_CreationDummy_C" then Console("r.ShaderPipelineCache.SetBatchMode fast") mark("PSO batch mode fast") end
            if armed and name == "BP_PlayerCharacter_C" then
                if Config.PsoBatch then Console("r.ShaderPipelineCache.SetBatchMode background") mark("PSO batch mode background") end
                armed, possessed = false, true
                sampleLeft, frameLeft = Config.SampleSeconds, Config.FrameSeconds
                Restore()
                StartFrames()
            end
        end
        if saved and armed then
            pawnSince = pawnSince + 1
            if pawnSince > 900 then Restore() end
        else
            pawnSince = 0
        end
    end)

    local tick = 0
    LoopInGameThreadWithDelay(1000, function()
        if not possessed or sampleLeft <= 0 then return end
        sampleLeft, tick = sampleLeft - 1, tick + 1
        log("LOADTIMER sample %d actors=%s", tick, tostring(try(function() return #FindAllOf("Actor") end)))
    end)

    -- Frame stats per second for FrameSeconds after possession.
    local acc, frames, over, worst = 0, 0, 0, 0
    local frameLoop = nil
    StopFrames = function()
        if frameLoop then CancelDelayedAction(frameLoop) frameLoop = nil end
    end
    local function FrameStep()
        if not possessed or frameLeft <= 0 then return StopFrames() end
        local dt = try(function()
            local w = UEHelpers.GetWorld()
            if not (w and w:IsValid()) then return nil end
            return GS:GetWorldDeltaSeconds(w)
        end)
        if type(dt) ~= "number" then return end
        dt = dt * 1000
        frames, acc = frames + 1, acc + dt
        if dt > 10 then over = over + 1 end
        if dt > worst then worst = dt end
        if acc >= 1000 then
            frameLeft = frameLeft - 1
            log("LOADTIMER frames n=%d over10ms=%d worst=%.0fms", frames, over, worst)
            acc, frames, over, worst = 0, 0, 0, 0
            if frameLeft <= 0 then StopFrames() end
        end
    end
    -- A 1 ms loop costs a callback per frame, so it only exists from possession until the stats window ends.
    StartFrames = function()
        StopFrames()
        acc, frames, over, worst = 0, 0, 0, 0
        if frameLeft > 0 then frameLoop = LoopInGameThreadWithDelay(1, function() pcall(FrameStep) end) end
    end
    if Config.LevelWatch then
        local ok2, lw = pcall(dofile, debug.getinfo(1, "S").source:gsub("^@", ""):gsub("loadtimer%.lua$", "levelwatch.lua"))
        if ok2 then lw.Start(Config, log, function() return possessed and frameLeft > 0 end) end
    end
    log("LOADTIMER ready, LoadWindow=%s", tostring(Config.LoadWindow))
end

return M
