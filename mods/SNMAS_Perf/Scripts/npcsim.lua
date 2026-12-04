-- NPC route simulation. A townsperson that no player can see keeps choosing its task and node in the game's own
-- behavior tree, but its walk to the node is replayed here along the navmesh path the game already computed:
-- the CharacterMovement tick is off and the mod places the actor along the path every NpcSimStepSeconds.
-- Path following keeps running, so it sees the arrival and the tree goes on to the node animation and wait.
-- A far, unseen NPC that stands still (idle path following, or not yet woken by the game) only loses its movement
-- tick and is given it back when a player comes near, it is drawn, or its AI starts a move. NpcSimStanding turns that off.
-- Loaded by main.lua only when Config.NpcSim is true, and only while F9 is on.
local M = {}

-- Builds the simulation. d holds the shared helpers and the mod's state, see main.lua. d.clock and d.static are
-- replaced by the tests.
function M.New(d)
    local C, Config, N, log, try = d.C, d.Config, d.N, d.log, d.try
    local clock = d.clock or os.clock
    local S = { cand = {}, order = {}, cursor = 1, sims = {}, lastScan = -1e9, nSims = 0, nStand = 0, stats = { engaged = 0, arrived = 0, released = 0, stood = 0 },
                controlled = {}, pathOk = false, pathFails = 0, disabled = false, why = {}, paused = false, pauseChecked = -1e9 }
    local static = d.static or function(path)
        local o = StaticFindObject(path)
        return o and o:IsValid() and o or nil
    end

    -- A hot reload wipes this Lua state but not a movement component left without its tick. The addresses of the
    -- stopped ones live in a shared variable, and the first scan after a reload turns them back on.
    local savedOff = {}
    for k in C.LoadShared("SNMAS.npcsim.off"):gmatch("(%d+);") do savedOff[tonumber(k)] = true end
    local function Persist()
        local parts = {}
        for addr in pairs(S.sims) do parts[#parts + 1] = addr .. ";" end
        C.SaveShared("SNMAS.npcsim.off", table.concat(parts))
    end

    local function Dist(ax, ay, az, bx, by, bz)
        return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
    end

    -- Nearest of every player pawn, the host's included.
    local function NearestPlayer(x, y, z, px, py, pz, locs)
        local best = Dist(x, y, z, px, py, pz)
        for _, l in ipairs(locs) do best = math.min(best, Dist(x, y, z, l[1], l[2], l[3])) end
        return best
    end

    -- Position on the polyline at distance s from its start.
    local function PointAt(pts, cum, s)
        local n = #pts
        if s >= cum[n] then return pts[n][1], pts[n][2], pts[n][3] end
        local i = 2
        while cum[i] < s do i = i + 1 end
        local seg = cum[i] - cum[i - 1]
        local f = seg > 0 and (s - cum[i - 1]) / seg or 1
        local a, b = pts[i - 1], pts[i]
        return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
    end

    -- Distance from a point to the polyline, and the distance along the polyline of the closest point.
    local function Project(pts, cum, x, y, z)
        local best, along = math.huge, 0
        for i = 2, #pts do
            local a, b = pts[i - 1], pts[i]
            local vx, vy, vz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
            local len2 = vx * vx + vy * vy + vz * vz
            local t = len2 > 0 and ((x - a[1]) * vx + (y - a[2]) * vy + (z - a[3]) * vz) / len2 or 0
            t = math.max(0, math.min(1, t))
            local dd = Dist(x, y, z, a[1] + vx * t, a[2] + vy * t, a[3] + vz * t)
            if dd < best then best, along = dd, cum[i - 1] + (cum[i] - cum[i - 1]) * t end
        end
        return best, along
    end

    local function ReadPoints(arr)
        local n = try(function() return #arr end)
        if not n or n < 2 then return nil end
        local pts, cum = {}, { 0 }
        for i = 1, n do
            local ok, x, y, z = pcall(function() local p = arr[i] return p.X, p.Y, p.Z end)
            if not (ok and x and y and z) then return nil end
            pts[i] = { x, y, z }
            if i > 1 then cum[i] = cum[i - 1] + Dist(x, y, z, pts[i - 1][1], pts[i - 1][2], pts[i - 1][3]) end
        end
        return pts, cum
    end

    -- The path the game's path following is on right now. When that call is missing, a path of our own to the
    -- tree's TaskNode. A roaming hop has no node, so it needs the first call.
    local function PathFor(a, ctl, x, y, z)
        local lib = static(N.AIHelperLibrary.name)
        local path = lib and try(function() return lib:GetCurrentPath(ctl) end)
        if path and path:IsValid() then
            local pts, cum = ReadPoints(try(function() return path[N.PathPointsProperty.name] end))
            if pts then return pts, cum end
        end
        local nav = static(N.NavigationSystem.name)
        local bb = try(function() return ctl.Blackboard end)
        local node = bb and bb:IsValid() and try(function() return bb:GetValueAsObject(N.TaskNodeKey.name) end)
        if not (nav and node and node:IsValid()) then return nil end
        local nl = try(function() return node:K2_GetActorLocation() end)
        local world = d.world()
        local np = nl and world and try(function()
            return nav:FindPathToLocationSynchronously(world, { X = x, Y = y, Z = z }, nl, nil, nil)
        end)
        if np and np:IsValid() then return ReadPoints(try(function() return np[N.PathPointsProperty.name] end)) end
        return nil
    end

    local function SetCmTick(s, on)
        if s.cm:IsValid() then pcall(s.cm.SetComponentTickEnabled, s.cm, on) end
    end

    -- Gives movement back. The actor stays where the simulation put it, and nothing else is changed.
    local function Release(s, why)
        if S.sims[s.addr] ~= s then return end
        S.sims[s.addr] = nil
        if s.stand then S.nStand = S.nStand - 1 else S.nSims = S.nSims - 1 end
        SetCmTick(s, true)
        S.stats.released = S.stats.released + 1
        s.cand.holdUntil = clock() + (why == "arrived" and Config.NpcSimHoldSeconds or 0)
        Persist()
    end

    local function ReleaseAll()
        for _, s in pairs(S.sims) do Release(s, "all") end
    end

    local function Excluded(c, a)
        if d.isPlayer(a) then return "player" end
        if S.controlled[a:GetAddress()] then return "scripted" end
        if not c.tree then
            local da = try(function() return a[N.NpcDataAsset.name] end)
            local bt = da and da:IsValid() and try(function() return da[N.NpcBehaviorTree.name] end)
            if not (da and da:IsValid()) then return "nodata" end
            if not (bt and bt:IsValid()) then return "notree" end
            if try(function() return bt:GetFName():ToString() end) ~= N.NpcTreeName.object then return "tree" end
            c.tree = true
        end
        local t = try(function() return a[N.TargetProperty.name] end)
        if t and t:IsValid() then return "target" end
        t = try(function() return a[N.DialogueProperty.name] end)
        if t and t:IsValid() then return "dialogue" end
        local life = try(function() return a[N.LifeStateProperty.name] end)
        if life == nil then return "nolife" end
        if Config.NpcSimBadLifeStates[life] then return "dead" end
        return false
    end

    local function Rendered(a)
        local ok, seen = pcall(a.WasRecentlyRendered, a, Config.NpcSimRenderedSeconds)
        return not ok or seen == true
    end

    -- EPathFollowingStatus: Idle 0, Waiting 1, Paused 2, Moving 3.
    local function MoveStatus(ctl)
        return try(function() return ctl:GetMoveStatus() end)
    end

    local function Moving(ctl)
        return MoveStatus(ctl) == 3
    end

    -- The waypoint path following aims at has to lie on the path being replayed, or the MoveTo was replaced.
    local function OnPath(s, ctl)
        local ok, w = pcall(function() local v = ctl:GetImmediateMoveDestination() return { v.X, v.Y, v.Z } end)
        if not ok then return true end
        return (Project(s.pts, s.cum, w[1], w[2], w[3])) <= Config.NpcSimPathTolerance
    end

    local function Why(k) S.why[k] = (S.why[k] or 0) + 1 end

    -- EMovementMode: None 0, Walking 1, NavWalking 2. Falling, swimming and flying are left to the game.
    local function StartStand(c, a, cm, now, x, y, z, dormant, nodata)
        local mode = try(function() return cm[N.MovementModeProperty.name] end)
        if mode ~= 0 and mode ~= 1 and mode ~= 2 then return Why("nomode") end
        local ok, vx, vy = pcall(function() local v = cm[N.VelocityProperty.name] return v.X, v.Y end)
        if not ok or math.abs(vx) + math.abs(vy) > Config.NpcSimStandMaxSpeed then return Why("sliding") end
        pcall(cm.SetComponentTickEnabled, cm, false)
        local s = { cand = c, addr = c.addr, actor = a, cm = cm, stand = true, dormant = dormant, nodata = nodata, x = x, y = y, z = z,
                    nextAt = now + Config.NpcSimStandStepSeconds }
        S.sims[s.addr] = s
        S.nStand = S.nStand + 1
        S.stats.stood = S.stats.stood + 1
        Persist()
    end

    local function TryStart(c, a, now, x, y, z, px, py, pz, locs)
        if NearestPlayer(x, y, z, px, py, pz, locs) < Config.NpcSimDistance then return Why("near") end
        if S.taskControllers then return Why("taskctl") end
        if Rendered(a) then return Why("rendered") end
        local ex = Excluded(c, a)
        local ctl = try(function() return a:GetController() end)
        ctl = ctl and ctl:IsValid() and ctl or nil
        -- No controller means no AI is running it, whether the game has not set it up yet (no data asset) or not.
        local dormant = not ctl and (not ex or ex == "nodata") and Config.NpcSimStanding
        if ex and not dormant then return Why("excluded_" .. ex) end
        local cm = try(function() return a[N.MovementProperty.name] end)
        if not (cm and cm:IsValid()) or try(function() return cm:IsComponentTickEnabled() end) ~= true then return Why("nocm") end
        if dormant or (ctl and Config.NpcSimStanding and MoveStatus(ctl) == 0) then
            return StartStand(c, a, cm, now, x, y, z, dormant, ex == "nodata")
        end
        if not ctl then return Why("noctl") end
        if MoveStatus(ctl) ~= 3 then return Why("notmoving") end
        local pts, cum = PathFor(a, ctl, x, y, z)
        if not pts then
            Why("nopath")
            S.pathFails = S.pathFails + 1
            if not S.pathOk and S.pathFails >= Config.NpcSimMaxFailures then
                S.disabled = true
                log("npc sim off: the navmesh path could not be read %d times in a row", S.pathFails)
            end
            return
        end
        S.pathOk, S.pathFails = true, 0
        local off, along = Project(pts, cum, x, y, z)
        if off > Config.NpcSimPathTolerance * 2 then return Why("offpath") end
        if cum[#cum] - along < Config.NpcSimMinRemaining then return Why("short") end
        local s = { cand = c, addr = c.addr, actor = a, ctl = ctl, cm = cm, pts = pts, cum = cum, dist = along,
                    total = cum[#cum], last = now, nextAt = now + Config.NpcSimStepSeconds, x = x, y = y, z = z }
        s.speed = (try(function() return cm.MaxWalkSpeed end) or 0) * Config.NpcSimSpeedScale
        local cap = try(function() return a[N.CapsuleProperty.name] end)
        s.half = cap and cap:IsValid() and try(function() return cap:GetScaledCapsuleHalfHeight() end)
        if s.speed < Config.NpcSimMinSpeed or not s.half then return Why("speed") end
        pcall(cm.SetComponentTickEnabled, cm, false)
        S.sims[s.addr] = s
        S.nSims = S.nSims + 1
        S.stats.engaged = S.stats.engaged + 1
        Persist()
    end

    local function Drop(s)
        S.sims[s.addr] = nil
        if s.stand then S.nStand = S.nStand - 1 else S.nSims = S.nSims - 1 end
        Persist()
    end

    -- A standing NPC keeps its place. Its tick comes back when it would matter, and the AI's next MoveTo is then
    -- picked up again as a walk.
    local function AdvanceStand(s, now, px, py, pz, locs)
        local a = s.actor
        if not a:IsValid() then return Drop(s) end
        s.nextAt = now + Config.NpcSimStandStepSeconds
        local ex = Excluded(s.cand, a)
        local still = s.nodata and ex == "nodata"
        if still then ex = nil end
        local ctl = try(function() return a:GetController() end)
        ctl = ctl and ctl:IsValid() and ctl or nil
        local why = NearestPlayer(s.x, s.y, s.z, px, py, pz, locs) < Config.NpcSimDistance - Config.NpcSimHysteresis and "near"
            or Rendered(a) and "rendered" or ex and "excluded" or S.taskControllers and "taskctl"
            or s.nodata and not still and "woke" or ctl and (s.dormant and "woke" or MoveStatus(ctl) ~= 0 and "active")
        if why then
            Why("released " .. why)
            return Release(s, "unqualified")
        end
    end

    local function Advance(s, now, px, py, pz, locs)
        if s.stand then return AdvanceStand(s, now, px, py, pz, locs) end
        local a = s.actor
        if not (a:IsValid() and s.ctl:IsValid()) then return Drop(s) end
        s.nextAt = now + Config.NpcSimStepSeconds
        local back = Config.NpcSimDistance - Config.NpcSimHysteresis
        local why = NearestPlayer(s.x, s.y, s.z, px, py, pz, locs) < back and "near" or Rendered(a) and "rendered"
            or (Excluded(s.cand, a) or nil) and "excluded" or S.taskControllers and "taskctl" or not Moving(s.ctl) and "notmoving"
            or not OnPath(s, s.ctl) and "offpath"
        if why then
            Why("released " .. why)
            return Release(s, "unqualified")
        end
        local dt = math.max(0, math.min(now - s.last, Config.NpcSimMaxDelta))
        s.last = now
        s.dist = math.min(s.total, s.dist + s.speed * dt)
        local x, y, z = PointAt(s.pts, s.cum, s.dist)
        s.x, s.y, s.z = x, y, z + s.half + Config.NpcSimLift
        pcall(a.K2_SetActorLocation, a, { X = s.x, Y = s.y, Z = s.z }, false, {}, true)
        if s.dist >= s.total then
            S.stats.arrived = S.stats.arrived + 1
            Release(s, "arrived")
        end
    end

    local function Scan(now)
        S.lastScan = now
        local list = FindAllOf(N.NpcClass.name) or {}
        local seen, order = {}, {}
        for _, a in ipairs(list) do
            if a:IsValid() then
                local addr = a:GetAddress()
                local c = S.cand[addr] or { addr = addr, nextEval = 0, holdUntil = 0 }
                c.actor = a
                seen[addr] = c
                order[#order + 1] = c
                -- Left disabled by a run before a hot reload.
                if savedOff[addr] and not S.sims[addr] then
                    local cm = try(function() return a[N.MovementProperty.name] end)
                    if cm and cm:IsValid() then pcall(cm.SetComponentTickEnabled, cm, true) end
                    savedOff[addr] = nil
                end
            end
        end
        S.cand, S.order = seen, order
        S.cursor = 1
        -- A scripted task controller moves its one NPC on its own schedule. That NPC is left alone, and when a
        -- controller's NPC cannot be read the simulation waits while the controller exists.
        S.taskControllers, S.controlled = false, {}
        for _, tc in ipairs(FindAllOf(N.TaskControllerClass.name) or {}) do
            local npc = try(function() return tc[N.TaskControllerNpc.name] end)
            if npc and npc:IsValid() then S.controlled[npc:GetAddress()] = true else S.taskControllers = true end
        end
    end

    local M2 = { state = S }

    -- Called once per frame by SNMAS_Perf's loop with the local player's position, the other players' positions and
    -- whether this machine decides the AI. The work per frame is bounded by NpcSimPerFrame and the due simulations.
    function M2.Step(px, py, pz, locs, allowed)
        if allowed and d.pauseFile then
            local t = clock()
            if t - S.pauseChecked >= 1 then
                S.pauseChecked = t
                local f = io.open(d.pauseFile, "r")
                S.paused = f ~= nil
                if f then f:close() end
            end
            allowed = not S.paused
        end
        if S.disabled or not allowed then
            if S.nSims + S.nStand > 0 then ReleaseAll() end
            return
        end
        local now = clock()
        if now - S.lastScan >= Config.NpcSimScanSeconds then Scan(now) end
        for _, s in pairs(S.sims) do
            if s.nextAt <= now then Advance(s, now, px, py, pz, locs) end
        end
        local n = #S.order
        for _ = 1, math.min(n, Config.NpcSimPerFrame) do
            if S.cursor > n then S.cursor = 1 end
            local c = S.order[S.cursor]
            S.cursor = S.cursor + 1
            local a = c.actor
            if not S.sims[c.addr] and now >= c.nextEval and now >= c.holdUntil and a:IsValid() then
                c.nextEval = now + Config.NpcSimEvalSeconds
                local ok, l = pcall(a.K2_GetActorLocation, a)
                if ok and l then TryStart(c, a, now, l.X, l.Y, l.Z, px, py, pz, locs) end
            end
        end
    end

    M2.ReleaseAll = ReleaseAll
    function M2.Report()
        local why = {}
        for k, v in pairs(S.why) do why[#why + 1] = k .. "=" .. v end
        table.sort(why)
        S.why = {}
        return string.format("npc sim: %d walking, %d standing, %d started, %d stood, %d arrived, %d released, skipped %s", S.nSims,
            S.nStand, S.stats.engaged, S.stats.stood, S.stats.arrived, S.stats.released, table.concat(why, " "))
    end
    return M2
end

return M
