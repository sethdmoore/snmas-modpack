-- Experimental: townspeople move in MOVE_NavWalking instead of MOVE_Walking. NavWalking projects the character
-- onto the navmesh and skips the per-step floor sweep (CharacterMovementComponent.cpp PhysNavWalking, line 5065 in
-- UE 4.26). Off the navmesh the engine drops back to Walking by itself.
-- Loaded by main.lua only when Config.NpcNavWalk is true, and only while F9 is on.
local M = {}

-- EMovementMode: None 0, Walking 1, NavWalking 2, Falling 3.
local WALKING, NAVWALKING = 1, 2

function M.New(d)
    local Config, N, log, try = d.Config, d.N, d.log, d.try
    local clock = d.clock or os.clock
    local S = { done = {}, orig = {}, lastScan = -1e9, paused = false, pauseChecked = -1e9, applied = false, active = false,
                modes = {}, defaults = {}, grounds = {}, probe = nil }

    local function Hist(t, k) k = tostring(k) t[k] = (t[k] or 0) + 1 end

    local function Apply(a, cm)
        local addr = a:GetAddress()
        if not S.orig[addr] then
            S.orig[addr] = { cm = cm, default = try(function() return cm[N.DefaultLandModeProperty.name] end),
                             ground = try(function() return cm[N.GroundModeProperty.name] end),
                             mode = try(function() return cm[N.MovementModeProperty.name] end) }
        end
        pcall(function() cm[N.DefaultLandModeProperty.name] = NAVWALKING end)
        pcall(function() cm[N.GroundModeProperty.name] = NAVWALKING end)
        local mode = try(function() return cm[N.MovementModeProperty.name] end)
        if mode == WALKING then pcall(cm.SetMovementMode, cm, NAVWALKING, 0) end
        S.done[addr] = true
    end

    -- Puts every touched component back the way it was found.
    local function Restore()
        for addr, o in pairs(S.orig) do
            if o.cm:IsValid() then
                if o.default ~= nil then pcall(function() o.cm[N.DefaultLandModeProperty.name] = o.default end) end
                if o.ground ~= nil then pcall(function() o.cm[N.GroundModeProperty.name] = o.ground end) end
                local mode = try(function() return o.cm[N.MovementModeProperty.name] end)
                if mode == NAVWALKING and o.mode == WALKING then pcall(o.cm.SetMovementMode, o.cm, WALKING, 0) end
            end
        end
        S.orig, S.done, S.applied = {}, {}, false
    end

    -- Counts the NPCs by mode, and with Config.NpcNavWalkProbe how many stand on the navmesh.
    local function Census(list)
        S.modes, S.defaults, S.grounds = {}, {}, {}
        local nav, onMesh, offMesh, ncm = nil, 0, 0, 0
        local world = d.world()
        local probe = Config.NpcNavWalkProbe and world
        if probe then nav = try(function() return StaticFindObject(N.NavigationSystem.name) end) end
        for _, a in ipairs(list) do
            if a:IsValid() and not d.isPlayer(a) then
                local cm = try(function() return a[N.MovementProperty.name] end)
                if cm and cm:IsValid() then
                    ncm = ncm + 1
                    Hist(S.modes, try(function() return cm[N.MovementModeProperty.name] end))
                    Hist(S.defaults, try(function() return cm[N.DefaultLandModeProperty.name] end))
                    Hist(S.grounds, try(function() return cm[N.GroundModeProperty.name] end))
                    if nav then
                        local l = try(function() return a:K2_GetActorLocation() end)
                        local out = {}
                        local ok = l and try(function()
                            return nav:K2_ProjectPointToNavigation(world, { X = l.X, Y = l.Y, Z = l.Z }, out, nil, nil, { X = 0, Y = 0, Z = 0 })
                        end)
                        if ok then onMesh = onMesh + 1 else offMesh = offMesh + 1 end
                    end
                end
            end
        end
        S.ncm = ncm
        S.onMesh, S.offMesh = onMesh, offMesh
    end

    local M2 = { state = S }

    local function Fmt(t)
        local p = {}
        for k, v in pairs(t) do p[#p + 1] = k .. "=" .. v end
        table.sort(p)
        return table.concat(p, " ")
    end

    -- Called once per frame by SNMAS_Perf's loop. allowed is false on a machine that does not decide the AI.
    function M2.Step(allowed)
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
        if not allowed and not S.paused then
            if S.applied then Restore() end
            S.active = false
            return
        end
        if S.paused and S.applied then Restore() end
        local now = clock()
        if now - S.lastScan < Config.NpcNavWalkScanSeconds then return end
        S.lastScan = now
        S.active = not S.paused
        S.applied = S.applied or not S.paused
        local list = FindAllOf(N.NpcClass.name) or {}
        local newly = 0
        for _, a in ipairs(list) do
            if not S.paused and a:IsValid() and not d.isPlayer(a) and not S.done[a:GetAddress()] then
                local cm = try(function() return a[N.MovementProperty.name] end)
                if cm and cm:IsValid() then Apply(a, cm) newly = newly + 1 end
            end
        end
        S.newly = newly
        Census(list)
    end

    M2.Restore = Restore
    function M2.Report()
        return string.format("npc navwalk: %s, %d NPC movement components, %d newly set, MovementMode %s, DefaultLand %s, Ground %s%s",
            S.active and "on" or "off", S.ncm or 0, S.newly or 0, Fmt(S.modes), Fmt(S.defaults), Fmt(S.grounds),
            Config.NpcNavWalkProbe and string.format(", navmesh under NPC: %d yes %d no", S.onMesh or 0, S.offMesh or 0) or "")
    end
    return M2
end

return M
