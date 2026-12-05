return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers
local Track, Restore, PersistURO = P.Track, P.Restore, P.PersistURO
local CheckMenu, OtherPlayerLocations, UpdateMode = P.CheckMenu, P.OtherPlayerLocations, P.UpdateMode
local NetUpdatePass = P.NetUpdatePass
local Housekeeping, SampleHitch, ThrottlePass = P.Housekeeping, P.SampleHitch, P.ThrottlePass

local uroSavedAt = 0

-- os.clock ticks in whole milliseconds under Wine, so one lap is 0 or 1 ms. Summed over many frames the average is
-- still right, because the tick lands at a random point of the frame. Names are fixed, so a lap allocates nothing.
local lapMark
local worstKey = { pawn = "w_pawn", scan = "w_scan", rescan = "w_rescan", players = "w_players", pass = "w_pass" }
local function Lap(name)
    local n = os.clock()
    local d, c = (n - lapMark) * 1000, opt.cost
    lapMark = n
    c[name] = (c[name] or 0) + d
    local wk = worstKey[name]
    if d > (c[wk] or 0) then c[wk] = d end
end

local noLocs = {}
local function PawnLoc(pawn)
    local ok, l = pcall(pawn.K2_GetActorLocation, pawn)
    if ok and l then return l.X, l.Y, l.Z end
end

local function Step()
    local t0 = os.clock()
    opt.cost = opt.cost or { frames = 0 }
    opt.cost.frames = opt.cost.frames + 1
    lapMark = t0

    local q = opt.restoreQueue
    if q then
        local stop = math.min(#q, q.i + Config.MaxRestorePerFrame - 1)
        for i = q.i, stop do Restore(q[i]) end
        q.i = stop + 1
        if q.i > #q then opt.restoreQueue = nil end
    end
    if P.uroDirty and (os.clock() - uroSavedAt > 5 or not opt.on) then
        uroSavedAt = os.clock()
        PersistURO()
    end

    local sample = Housekeeping()
    if not opt.on or opt.paused then return end

    -- Once a second is soon enough for a player: a menu or a new pawn is noticed within MenuCheckSeconds.
    CheckMenu(t0)

    if sample then SampleHitch() end
    opt.scannedLastFrame = false

    -- Dying swaps the player to a ghost pawn while the body stays valid, so check which pawn is controlled
    -- every PawnCheckSeconds instead of only when the old one goes away. A lost pawn is looked for every frame.
    local pawn = opt.pawn
    if not (pawn and pawn:IsValid()) or t0 - (opt.pawnCheckAt or -1e9) >= Config.PawnCheckSeconds then
        opt.pawnCheckAt = t0
        local current = C.PlayerObjects()
        if current and (not (pawn and pawn:IsValid()) or current:GetAddress() ~= pawn:GetAddress()) then
            pcall(P.OnNewPawn, current)
        end
        pawn = current
        opt.pawn = pawn
        if not pawn then return end
    end

    if P.nat.mode == nil then P.nat.Pick(pawn) end
    Lap("pawn")
    -- Scanning a class is spread over frames too: FindAllOf once, then a fixed number of objects per frame.
    if not opt.pending and #opt.scanQueue > 0 then
        local mc = table.remove(opt.scanQueue, 1)
        local f0 = os.clock()
        opt.pending = { mc = mc, objs = FindAllOf(mc.name) or {}, i = 1 }
        opt.scannedLastFrame = true
        opt.findMs = math.max(opt.findMs, (os.clock() - f0) * 1000)
    end
    Lap("scan")
    local p = opt.pending
    if p then
        local _, pc = C.PlayerObjects()
        local perFrame = opt.coop and Config.CoopMaxRescanPerFrame or Config.MaxRescanPerFrame
        local stop = math.min(#p.objs, p.i + perFrame - 1)
        for i = p.i, stop do
            local o = p.objs[i]
            if o:IsValid() then Track(o, p.mc, pawn, pc) end
        end
        p.i = stop + 1
        if p.i > #p.objs then
            opt.pending = nil
            if P.uroDirty then PersistURO() end
        end
    end

    Lap("rescan")
    -- The native pass reads the pawn position itself. Lua reads it only for what still needs it.
    local px, py, pz
    if not P.nat.mode then
        px, py, pz = PawnLoc(pawn)
        if not px then return end
    end
    -- A solo player with nothing that needs the other players is checked every few frames, not every frame.
    local locs = noLocs
    opt.nf = (opt.nf or 0) + 1
    if not (P.nat.mode and opt.mode == "solo" and not P.NpcSim and not P.NavWalk and opt.nf % 8 ~= 0) then
        locs = OtherPlayerLocations(pawn)
        UpdateMode(#locs)
        if not px and (opt.mode ~= "solo" or P.NpcSim or P.NavWalk) then
            px, py, pz = PawnLoc(pawn)
            if not px then return end
        end
        NetUpdatePass(px, py, pz, locs)
        if P.NpcSim then
            -- Only the machine that decides the AI, and only when every other player's position is known.
            P.NpcSim.Step(px, py, pz, locs, not opt.client and (opt.players or 0) <= #locs + 1)
        end
        if P.NavWalk then P.NavWalk.Step(not opt.client and (opt.players or 0) <= #locs + 1) end
    end
    Lap("players")


    ThrottlePass(px, py, pz, locs)

    Lap("pass")
    -- Streaming loads new objects, so queue one managed class for a rescan every few seconds.
    local now = os.clock()
    if #opt.scanQueue == 0 and not opt.pending and #opt.classes > 0
        and now - opt.lastRescan > Config.RescanSeconds / #opt.classes then
        opt.lastRescan = now
        opt.rescanIdx = opt.rescanIdx % #opt.classes + 1
        opt.scanQueue[1] = opt.classes[opt.rescanIdx]
    end

    local ms = (os.clock() - t0) * 1000
    if ms > opt.maxStepMs then opt.maxStepMs = ms end
    if now - opt.lastReport > 10 then
        opt.lastReport = now
        local ns = P.nat.mode and P.nat.Stats()
        local parts = {}
        if ns then
            opt.hitches, opt.hitchesAfterScan = ns.hitches, ns.after
            for i, v in ipairs(ns.hist) do parts[i] = v end
        else
            local hist = {}
            for _, rec in ipairs(opt.owners) do
                for _, e in ipairs(rec.items) do
                    local k = e.off and "off" or string.format("%.3fs", e.cur)
                    hist[k] = (hist[k] or 0) + 1
                end
            end
            for k, v in pairs(hist) do parts[#parts + 1] = k .. "=" .. v end
        end
        table.sort(parts)
        -- SNMAS_Diagnostics reads this to log which classes grow.
        do
            local byClass, out = {}, {}
            for _, rec in ipairs(opt.owners) do
                for _, e in ipairs(rec.items) do byClass[e.name] = (byClass[e.name] or 0) + 1 end
            end
            for k, v in pairs(byClass) do out[#out + 1] = k .. "=" .. v .. ";" end
            C.SaveShared("SNMAS.perf.classcounts", table.concat(out))
        end
        log("throttle: %d objects on %d actors, %d passes, worst step %.2f ms, worst FindAllOf %.1f ms, frames over %d ms: %d (%d right after a scan), intervals %s",
            opt.count, #opt.owners, opt.passes, opt.maxStepMs, opt.findMs, Config.HitchMs, opt.hitches, opt.hitchesAfterScan, table.concat(parts, " "))
        opt.maxStepMs, opt.findMs, opt.hitches, opt.hitchesAfterScan = 0, 0, 0, 0
        local c, n = opt.cost, math.max(opt.cost.frames, 1)
        local parts2 = {}
        for _, k in ipairs({ "pass", "rescan", "scan", "players", "pawn" }) do
            parts2[#parts2 + 1] = string.format("%s %.3f (%.0f)", k, (c[k] or 0) / n, c["w_" .. k] or 0)
        end
        log("cost per frame, average ms (worst ms) over %d frames: %s", n, table.concat(parts2, ", "))
        opt.cost = { frames = 0 }
        if ns then
            log("native pass: %d frames, average %.1f us, worst %.0f us, %d faults, queue tokens a=%d r=%d d=%d o=%d",
                ns.frames, ns.us, ns.worst, ns.faults, ns.tokens.a or 0, ns.tokens.r or 0, ns.tokens.d or 0, ns.tokens.o or 0)
        end
        if P.NpcSim then log("%s", P.NpcSim.Report()) end
        if P.NavWalk then log("%s", P.NavWalk.Report()) end
        if px and ((opt.players or 0) > 1 or #(opt.otherLocs or {}) > 0) then
            local near = math.huge
            for _, l in ipairs(opt.otherLocs or {}) do
                near = math.min(near, math.sqrt((l[1] - px) ^ 2 + (l[2] - py) ^ 2 + (l[3] - pz) ^ 2))
            end
            log("co-op: %d players in the game state, %d other pawns found%s, nearest %.0f m, player lookup worst %.1f ms",
                opt.players or 0, #(opt.otherLocs or {}), opt.viaSearch and " (needed a search)" or "", near / 100, opt.scanMs or 0)
            opt.scanMs = 0
        end
    end
end

P.Step = Step
end
