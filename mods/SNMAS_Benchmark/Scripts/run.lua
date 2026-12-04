-- Starting a flyover, flying it frame by frame, writing the results, and putting everything back afterwards.
return function(S)
local C, N, Config, ROOT = S.C, S.N, S.Config, S.ROOT
local UEHelpers, log, try = C.UEHelpers, C.log, C.try
local Stats, Path, Routes, Terrain = S.Stats, S.Path, S.Routes, S.Terrain

-- Downward and forward line traces against the visibility channel, for the terrain-following plans.
function S.MakeProbe(refZ)
    local KSL, world = UEHelpers.GetKismetSystemLibrary(), UEHelpers.GetWorld()
    local T = Config.Terrain
    local color = { R = 0, G = 0, B = 0, A = 0 }
    local function trace(a, b)
        local hit = {}
        local ok, res = pcall(function()
            return KSL[N.LineTrace.name](KSL, world, a, b, 0, false, {}, 0, hit, true, color, color, 0.0)
        end)
        return ok and res == true, hit
    end
    return {
        ground = function(x, y)
            local blocked, hit = trace({ X = x, Y = y, Z = refZ + T.traceTopCm }, { X = x, Y = y, Z = refZ - T.traceDepthCm })
            if not blocked then return nil end
            return try(function() return hit.ImpactPoint.Z end) or try(function() return hit.Location.Z end)
        end,
        blocked = function(x1, y1, z1, x2, y2, z2)
            return (trace({ X = x1, Y = y1, Z = z1 }, { X = x2, Y = y2, Z = z2 }))
        end,
    }
end

-- Puts the view back on the player, removes the camera and restores t.MaxFPS. Safe to call when idle.
function S.Restore()
    local pawn, pc = C.PlayerObjects()
    if pc and pawn then
        try(function() pc[N.SetViewTarget.name](pc, pawn, 0.0, 0, 0.0, false) end)
    end
    local camName = C.LoadShared(S.CAM_VAR)
    local cam = S.bench and S.bench.cam
    if not (cam and cam:IsValid()) and camName ~= "" then
        for _, a in ipairs(FindAllOf("CameraActor") or {}) do
            if a:IsValid() and a:GetFullName() == camName then cam = a break end
        end
    end
    if cam and cam:IsValid() then try(function() cam[N.DestroyActor.name](cam) end) end
    S.RemoveShield()
    -- SetIgnore*Input are counters, so each true gets exactly one false. The flag lives in a shared variable
    -- so a hot reload mid-run still releases it.
    if C.LoadShared(S.LOCK_VAR) == "1" then
        C.SaveShared(S.LOCK_VAR, "")
        if pc then
            try(function() pc[N.IgnoreMove.name](pc, false) end)
            try(function() pc[N.IgnoreLook.name](pc, false) end)
        end
    end
    local savedWeather = C.LoadShared(S.WEATHER_VAR)
    if savedWeather ~= "" then
        C.SaveShared(S.WEATHER_VAR, "")
        S.SetWeather(tonumber(savedWeather))
    end
    local saved = C.LoadShared(S.DAMAGE_VAR)
    if saved ~= "" then
        C.SaveShared(S.DAMAGE_VAR, "")
        local name, orig = saved:match("^(.*)|(%a+)$")
        if pawn and pawn:GetFullName() == name then
            try(function() pawn[N.CanBeDamaged.name] = orig == "true" end)
        else
            log("the player changed during the run, bCanBeDamaged was not restored")
        end
    end
    C.SaveShared(S.CAM_VAR, "")
    C.SetCVars({ { N.MaxFps.name, 0 } }, false, S.CVAR_SAVE)
    local listed = {}
    for name, v in C.LoadShared(S.RUNCVAR_LIST):gmatch("([%w%._]+)=([%-%d%.]+);") do listed[#listed + 1] = { name, tonumber(v) } end
    if #listed > 0 then
        C.SetCVars(listed, false, S.RUNCVAR_SAVE)
        C.SaveShared(S.RUNCVAR_LIST, "")
    end
end

function S.Stop(reason, color)
    if not S.bench then return end
    local b = S.bench
    S.bench = nil
    S.Restore()
    C.ShowMessage("Benchmark " .. reason, color or C.Colors.Yellow)
    return b
end

function S.SpawnCamera(pawn, pc)
    local cls = StaticFindObject(N.CameraActorClass.name)
    if not (cls and cls:IsValid()) then return nil, "CameraActor class not found" end
    local loc = pawn:K2_GetActorLocation()
    local cam = UEHelpers.GetWorld():SpawnActor(cls, loc, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not (cam and cam:IsValid()) then return nil, "camera spawn failed" end
    local comp = try(function() return cam:GetComponentByClass(StaticFindObject(N.CameraComponentClass.name)) end)
    if comp and comp:IsValid() then
        try(function() comp.bConstrainAspectRatio = false end)
        local fov = try(function() return pc.PlayerCameraManager[N.CameraFov.name](pc.PlayerCameraManager) end)
        if fov then try(function() comp.FieldOfView = fov end) end
    end
    return cam
end

local function WriteTsv(job, frames)
    local path = string.format("%s/bench-%s-%d-run%d.tsv", ROOT, job.route.name, S.bench.stamp, job.run)
    local f = io.open(path, "w")
    if not f then return nil end
    f:write("frame\ttime_s\tms\tx\ty\tz\twarmup\n")
    for i, fr in ipairs(frames) do
        f:write(string.format("%d\t%.4f\t%.3f\t%.1f\t%.1f\t%.1f\t%d\n", i, fr.t, fr.ms, fr.x, fr.y, fr.z, fr.warm and 1 or 0))
    end
    f:close()
    return path
end

local function FinishJob()
    local b = S.bench
    local job = b.jobs[b.ji]
    local ms = {}
    for _, fr in ipairs(job.frames) do if not fr.warm then ms[#ms + 1] = fr.ms end end
    local s = Stats.Summarize(ms, Config.HitchMs)
    local path = WriteTsv(job, job.frames)
    if s then
        b.results[job.route.name] = b.results[job.route.name] or {}
        table.insert(b.results[job.route.name], s)
        log("%s run %d/%d at %g cm/s: %s | %s%s", job.route.name, job.run, b.runs, b.speed, Stats.Format(s),
            b.cvars, (b.shielded and " shield on" or " shield off"))
    else
        log("%s run %d: no frames after the %g s warm-up", job.route.name, job.run, Config.WarmupSeconds)
    end
    if path then log("frames written to %s", path) end
    b.ji = b.ji + 1
    if b.ji > #b.jobs then
        if b.runs > 1 then
            for _, r in ipairs(b.routeOrder) do
                local m = Stats.Mean(b.results[r] or {})
                if m then log("%s mean of %d runs: %s", r, #b.results[r], Stats.Format(m)) end
            end
        end
        local all = {}
        for _, list in pairs(b.results) do for _, r in ipairs(list) do all[#all + 1] = r end end
        local overall = Stats.Mean(all)
        if overall then
            S.state.last = Stats.Format(overall)
            S.SaveState()
            if S.UIControl then S.UIControl.Refresh() end
        end
        S.Stop("done", C.Colors.Green)
        return
    end
    b.jobs[b.ji].frames = {}
end

local function Frame()
    local b = S.bench
    if not b then return end
    local pawn, pc = C.PlayerObjects()
    if not (pawn and pc and b.cam:IsValid()) then S.Stop("stopped, the player or camera is gone", C.Colors.Red) return end
    if pawn ~= b.pawn then S.Stop("stopped, the player changed", C.Colors.Red) return end
    local hp = b.health and try(function() return pawn[N.HealthProperty.name] end)
    if hp and hp < b.health - 0.01 then S.Stop("run stopped: your character took damage", C.Colors.Red) return end
    local job = b.jobs[b.ji]
    local now = b.GS[N.RealTime.name](b.GS, UEHelpers.GetWorld())
    if not job.t0 then job.t0 = now job.path = assert(Path.Build(job.plan.wps, 4)) end
    local elapsed = now - job.t0
    local dist = elapsed * b.speed
    if job.last then
        local at = job.path.At(dist)
        job.frames[#job.frames + 1] = {
            t = elapsed, ms = (now - job.last) * 1000, x = at[1], y = at[2], z = at[3], warm = dist < job.plan.lowStartCm + Config.WarmupSeconds * b.speed,
        }
    end
    job.last = now
    if now - (b.lastProgress or -1e9) >= Config.ProgressSeconds then
        b.lastProgress = now
        local line = string.format("Benchmark pass %d of %d, %s, %s, %d%%", b.ji, #b.jobs, job.route.name,
            dist < job.plan.lowStartCm and "high" or "low", math.min(100, math.floor(dist / job.path.length * 100)))
        if not S.ShieldProgress(line) then C.ShowMessage(line, C.Colors.Blue) end
    end
    if dist >= job.path.length then
        FinishJob()
        if not S.bench then return end
    else
        local at = job.path.At(dist)
        local ok, err = pcall(function()
            b.cam[N.MoveActor.name](b.cam, { X = at[1], Y = at[2], Z = at[3] }, { Pitch = at[4], Yaw = at[5], Roll = at[6] }, false, {}, true)
        end)
        if not ok then S.Stop("stopped, camera move failed: " .. tostring(err), C.Colors.Red) return end
    end
    ExecuteInGameThreadAfterFrames(1, Frame)
end

-- names is a list of route names, or nil for the configured default.
function S.Start(names, runs, speed)
    if S.bench then return end
    local pawn, pc = C.PlayerObjects()
    if not (pawn and pc) then log("no player yet") return end
    local routes = S.LoadRoutes()
    names = names or Config.Routes
    local chosen = {}
    if names then
        for _, n in ipairs(names) do
            local r = Routes.Find(routes, n)
            if r then chosen[#chosen + 1] = r else log("no route named %s in routes.txt", n) end
        end
    else
        chosen = routes
    end
    if #chosen == 0 then C.ShowMessage("Benchmark: no routes to run", C.Colors.Red) return end
    local probe = S.MakeProbe(pawn:K2_GetActorLocation().Z)
    local plans = {}
    for _, r in ipairs(chosen) do
        local plan, why = Terrain.Plan(r.wps, probe, Config.Terrain)
        if not plan then log("route %s: %s", r.name, why) return end
        plan.lowStartCm = Terrain.LowStartDistance(plan)
        plans[r.name] = plan
        log("route %s: %d points, flies high at %.0f then low from %.0f cm, %s", r.name, #plan.wps, plan.topCm, plan.lowStartCm,
            plan.closed and "loop" or "there and back")
    end
    local cam, why = S.SpawnCamera(pawn, pc)
    if not cam then C.ShowMessage("Benchmark: " .. why, C.Colors.Red) return end
    runs = runs or Config.Runs
    local b = {
        cam = cam, GS = UEHelpers.GetGameplayStatics(), runs = runs, speed = speed or Config.SpeedCmPerSec,
        stamp = os.time(), jobs = {}, ji = 1, results = {}, routeOrder = {}, cvars = S.CVarSummary(), lifted = Config.LiftFrameCap,
    }
    for _, r in ipairs(chosen) do
        b.routeOrder[#b.routeOrder + 1] = r.name
        for run = 1, runs do b.jobs[#b.jobs + 1] = { route = r, run = run, plan = plans[r.name] } end
    end
    b.jobs[1].frames = {}
    S.bench = b
    C.SaveShared(S.CAM_VAR, cam:GetFullName())
    b.shielded = S.ShieldOn()
    if b.shielded then S.ShowShield(pc) end
    if Config.LiftFrameCap then C.SetCVars({ { N.MaxFps.name, 0 } }, true, S.CVAR_SAVE) end
    if #S.runCVars > 0 then
        local list = {}
        for _, e in ipairs(S.runCVars) do list[#list + 1] = string.format("%s=%g;", e[1], e[2]) end
        C.SaveShared(S.RUNCVAR_LIST, table.concat(list))
        C.SetCVars(S.runCVars, true, S.RUNCVAR_SAVE)
    end
    if S.runWeather ~= nil then
        local m = S.WeatherManager()
        local before = m and S.Plain(try(function() return m[N.CurrentWeather.name] end))
        if before ~= nil then
            C.SaveShared(S.WEATHER_VAR, tostring(before))
            S.SetWeather(S.runWeather)
        end
    end
    b.cvars = S.CVarSummary()
    pc[N.IgnoreMove.name](pc, true)
    pc[N.IgnoreLook.name](pc, true)
    C.SaveShared(S.LOCK_VAR, "1")
    local orig = try(function() return pawn[N.CanBeDamaged.name] end)
    if orig ~= nil then
        C.SaveShared(S.DAMAGE_VAR, pawn:GetFullName() .. "|" .. tostring(orig))
        try(function() pawn[N.CanBeDamaged.name] = false end)
    end
    b.pawn, b.health = pawn, try(function() return pawn[N.HealthProperty.name] end)
    pc[N.SetViewTarget.name](pc, cam, 0.0, 0, 0.0, false)
    C.ShowMessage(string.format("Benchmark started: %d pass(es)", #b.jobs), C.Colors.Blue)
    ExecuteInGameThreadAfterFrames(1, Frame)
end
end
