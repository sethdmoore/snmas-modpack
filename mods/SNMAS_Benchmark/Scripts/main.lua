-- SNMAS_Benchmark: camera flyover benchmark. Flies a spawned camera along fixed routes and writes frame times
-- to bench-<route>-<time>-run<n>.tsv. The player pawn is never moved. Routes may show places a player has not
-- reached, so the first run asks for a confirm and a shield hides the world while the flyover runs.
-- Start with the Benchmark row in Video settings or request.txt. Escape aborts. No other key is bound unless
-- Config.StartKey (also aborts) or Config.RecordKey (records a waypoint to routes.txt) is set.
local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Benchmark")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try
local Stats = dofile(ROOT .. "/Scripts/stats.lua")
local Path = dofile(ROOT .. "/Scripts/path.lua")
local Routes = dofile(ROOT .. "/Scripts/routes.lua")
local Terrain = dofile(ROOT .. "/Scripts/terrain.lua")
local State = dofile(ROOT .. "/Scripts/state.lua")

local ROUTES_FILE, REQUEST_FILE, STATE_FILE = ROOT .. "/routes.txt", ROOT .. "/request.txt", ROOT .. "/state.txt"
local SHIPPED_FILE = ROOT .. "/Scripts/routes.shipped.txt"
local CAM_VAR, CVAR_SAVE = "SNMAS.bench.cam", "SNMAS.bench.cvars"
local RUNCVAR_SAVE, RUNCVAR_LIST = "SNMAS.bench.runcvarSaved", "SNMAS.bench.runcvarList"
local WEATHER_VAR = "SNMAS.bench.weather"
local WEATHER_NAMES = { [0] = "Clear", "Rainy", "Stormy", "Snowy", "Blizzard" }
local LOCK_VAR, DAMAGE_VAR = "SNMAS.bench.inputLocked", "SNMAS.bench.damageable"
local LOGGED = { N.MaxFps, N.SsgiEnable, N.SsgiQuality, N.ScreenPercentage, N.ShadowCascades, N.ShadowMaxResolution, N.ViewDistanceScale, N.StreamingPoolSize }

local bench -- the run in progress, nil when idle
local state = {} -- remembered choices, see state.txt
local runWeather -- weather number to pin for each run, nil leaves it alone. See the "runweather" request.
local runCVars = {} -- { name, value } set for each run, restored after. See the "runcvar" request.
local UIControl
local pendingConfirmUntil = 0
local shield, shieldText, cancelButton, cursorChanged, shieldBox
local RemoveShield

local function ReadFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local t = f:read("a")
    f:close()
    return t
end

local function SaveState()
    local f = io.open(STATE_FILE, "w")
    if f then f:write(State.Format(state)) f:close() end
end

local function ShieldOn()
    if state.shield == nil then return Config.Shield end
    return state.shield == "1"
end

local function WeatherManager()
    local m = try(FindFirstOf, N.WeatherManager.name)
    return m and m:IsValid() and m or nil
end

local function Plain(v)
    if type(v) == "number" then return v end
    local n = try(function() return tonumber(v:get()) end)
    return n or tonumber(tostring(v))
end

-- Weather and in-game time, because sun angle and weather change the cost of a frame.
local function ContextSummary()
    local m, t = WeatherManager(), try(FindFirstOf, N.TimeManager.name)
    local weather = m and Plain(try(function() return m[N.CurrentWeather.name] end))
    local minutes = t and t:IsValid() and Plain(try(function() return t[N.TimeValue.name] end))
    return string.format("weather=%s time=%s", weather and (WEATHER_NAMES[weather] or tostring(weather)) or "?",
        minutes and string.format("%02d:%02d", math.floor(minutes / 60) % 24, math.floor(minutes) % 60) or "?")
end

local function SetWeather(n)
    local m = WeatherManager()
    if not m then return false end
    try(function() m[N.CurrentWeather.name] = n end)
    try(function() m[N.OnRepCurrentWeather.name](m) end)
    return true
end

local function CVarSummary()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local parts = {}
    for _, e in ipairs(LOGGED) do
        local v = try(function() return KSL[C.Names.FloatCVarGetter.name](KSL, e.name) end)
        parts[#parts + 1] = string.format("%s=%s", e.name, v and string.format("%g", v) or "?")
    end
    parts[#parts + 1] = ContextSummary()
    return table.concat(parts, " ")
end

local function LoadObject(path, package)
    local o = StaticFindObject(path)
    if not (o and o:IsValid()) then
        pcall(LoadAsset, package or path:match("^(.-)%."))
        o = StaticFindObject(path)
    end
    return o and o:IsValid() and o or nil
end

-- The loading screen sets a sound mix when it is shown, and nothing in its asset clears it, so this does.
RemoveShield = function()
    local live = {}
    if shield and shield:IsValid() then live[1] = shield end
    -- After a hot reload the widget from the old run is still on screen, and only the camera variable remembers it.
    if not shield and C.LoadShared(CAM_VAR) ~= "" then
        for _, w in ipairs(FindAllOf(N.ShieldClass.name:match("[^.]+$")) or {}) do
            if w:IsValid() then live[#live + 1] = w end
        end
    end
    for _, w in ipairs(live) do try(function() w[N.RemoveFromParent.name](w) end) end
    shield, shieldText, cancelButton, shieldBox = nil, nil, nil, nil
    if cursorChanged then
        cursorChanged = false
        local _, pc = C.PlayerObjects()
        local wbl = StaticFindObject(C.Names.WidgetBlueprintLibrary.name)
        if pc then
            try(function() pc[N.ShowCursor.name] = false end)
            if wbl and wbl:IsValid() then try(function() wbl[N.InputGameOnly.name](wbl, pc) end) end
        end
    end
end

local function Descendants(w, className, out, depth)
    if depth > 8 then return out end
    local n = try(function() return w:GetChildrenCount() end)
    for i = 0, (n or 0) - 1 do
        local c = try(function() return w:GetChildAt(i) end)
        if c and c:IsValid() then
            if C.ShortClass(c) == className then out[#out + 1] = c end
            Descendants(c, className, out, depth + 1)
        end
    end
    return out
end

-- The shield is the game's SplashScreen widget, which plays no sound, with its Border turned black and its Image
-- showing the Kindred logo. A TextBlock under the logo shows the progress.
local function ShowShield(pc)
    local cls = LoadObject(N.ShieldClass.name, N.ShieldPackage.name)
    local wbl = StaticFindObject(C.Names.WidgetBlueprintLibrary.name)
    if not (cls and wbl and wbl:IsValid()) then log("spoiler shield unavailable, the world stays visible") return end
    local w = wbl:Create(UEHelpers.GetWorld(), cls, pc)
    if not (w and w:IsValid()) then log("spoiler shield not created, the world stays visible") return end
    local tree = try(function() return w.WidgetTree end)
    local root = tree and try(function() return tree.RootWidget end)
    local borders = root and Descendants(root, N.BorderClass.name, {}, 0) or {}
    if root and C.ShortClass(root) == N.BorderClass.name then table.insert(borders, 1, root) end
    local images = root and Descendants(root, N.ImageClass.name, {}, 0) or {}
    local border, image = borders[1], images[1]
    log("shield widget: %d borders, %d images", #borders, #images)
    if border then try(function() border:SetBrushColor({ R = 0, G = 0, B = 0, A = 1 }) end) end
    for _, b in ipairs(borders) do try(function() b:SetBrushColor({ R = 0, G = 0, B = 0, A = 1 }) end) end
    local logo = LoadObject(N.ShieldLogo.name .. "." .. N.ShieldLogo.name:match("[^/]+$"), N.ShieldLogo.name)
    if image and logo then
        local ok, err = pcall(function() image:SetBrushFromTexture(logo, true) end)
        if not ok then log("logo not set: %s", tostring(err)) end
    end
    -- A vertical box under the border keeps the progress text in its own row below the logo, at any resolution.
    local boxClass, textClass = StaticFindObject(N.VerticalBoxClass.name), StaticFindObject(N.TextBlockClass.name)
    if border and image and boxClass and textClass then
        local ok, err = pcall(function()
            local box = StaticConstructObject(boxClass, w)
            local text = StaticConstructObject(textClass, w)
            image:RemoveFromParent()
            border:SetContent(box)
            pcall(function() border:SetHorizontalAlignment(0) border:SetVerticalAlignment(0) end)
            pcall(function() image:SetDesiredSizeOverride({ X = 150, Y = 340 }) end)
            local islot = box:AddChildToVerticalBox(image)
            islot:SetSize({ SizeRule = 1, Value = 1 })
            islot:SetHorizontalAlignment(2)
            islot:SetVerticalAlignment(2)
            local tslot = box:AddChildToVerticalBox(text)
            tslot:SetSize({ SizeRule = 0, Value = 1 })
            tslot:SetHorizontalAlignment(2)
            tslot:SetPadding({ Left = 0, Top = 12, Right = 0, Bottom = 24 })
            text:SetText(FText("Benchmark"))
            text:SetJustification(1)
            pcall(function() text:SetColorAndOpacity({ SpecifiedColor = { R = 0.75, G = 0.75, B = 0.75, A = 1 }, ColorUseRule = 0 }) end)
            pcall(function() text.Font.Size = 14 end)
            shieldText = text
            shieldBox = box
        end)
        if not ok then log("shield text not built: %s", tostring(err)) end
    end
    -- The Cancel button is the game's own styled button, read by polling like the settings buttons.
    local btnClass = LoadObject(Config.ButtonClass)
    local btn = btnClass and wbl:Create(UEHelpers.GetWorld(), btnClass, pc)
    if btn and btn:IsValid() then
        cancelButton = btn
        if not pcall(function() btn[N.RadioSetLabel.name](btn, FText("Cancel")) end) then
            pcall(function() btn[N.RadioLabel.name] = FText("Cancel") end)
        end
        local broot = try(function() return btn.WidgetTree.RootWidget end)
        local tb = broot and Descendants(broot, "TextBlock", {}, 0)[1]
        if tb then pcall(function() tb:SetText(FText("Cancel")) end) end
        if shieldBox then
            local ok, err = pcall(function()
                local slot = shieldBox:AddChildToVerticalBox(btn)
                slot:SetSize({ SizeRule = 0, Value = 1 })
                slot:SetHorizontalAlignment(2)
                slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 24 })
            end)
            if not ok then log("cancel button not placed: %s", tostring(err)) end
        end
    end
    local ok, err = pcall(function() w[N.AddToViewport.name](w, Config.ShieldZOrder) end)
    if not ok then log("spoiler shield not shown: %s", tostring(err)) return end
    shield = w
    -- A UI-only input mode frees the cursor from the game's mouse look and keeps Escape from opening the pause menu. RemoveShield undoes both.
    local wbl2 = wbl
    if pcall(function()
        pc[N.ShowCursor.name] = true
        wbl2[N.InputUIOnly.name](wbl2, pc, w, 0)
    end) then cursorChanged = true end
end

local function Num(v)
    if type(v) == "number" then return v end
    if type(v) == "table" then return tonumber(v.Value or (v.get and v:get())) end
    return nil
end

-- Slate may not have seen a mouse move yet, so IsHovered can lag. This compares the mouse position with the
-- button's rectangle in viewport pixels instead.
local function MouseOver(pc, widget)
    local sbl = StaticFindObject(N.SlateLibrary.name)
    local g = try(function() return widget:GetCachedGeometry() end)
    if not (sbl and sbl:IsValid() and g) then return false end
    local mx, my = {}, {}
    if not pcall(function() pc:GetMousePosition(mx, my) end) then return false end
    local size = try(function() return sbl:GetLocalSize(g) end)
    local px, vp = {}, {}
    if not (size and pcall(function() sbl:LocalToViewport(UEHelpers.GetWorld(), g, { X = 0, Y = 0 }, px, vp) end)) then return false end
    local x0, y0 = tonumber(type(px) == "table" and px.X), tonumber(type(px) == "table" and px.Y)
    local scale = try(function() return StaticFindObject(N.LayoutLibrary.name):GetViewportScale(pc) end) or 1
    local x, y = Num(mx), Num(my)
    if not (x and y and x0 and y0) then
        log("cancel probe: mouse %s,%s top-left %s,%s size %s,%s", tostring(x), tostring(y), tostring(x0), tostring(y0), tostring(size.X), tostring(size.Y))
        return false
    end
    return x >= x0 and x <= x0 + size.X * scale and y >= y0 and y <= y0 + size.Y * scale
end

-- True once for each press and release of the shield's Cancel button, or of Escape.
local cancelWasDown, escWasDown = false, false
local function CancelRequested(pc)
    local down = false
    local main = cancelButton and cancelButton:IsValid() and try(function() return cancelButton[N.RadioButton.name] end)
    if main and main:IsValid() then
        down = try(function() return main[N.ButtonIsPressed.name](main) end) == true
        if not down and C.KeyDown(pc, "LeftMouseButton") then
            down = try(function() return main[N.WidgetIsHovered.name](main) end) == true or MouseOver(pc, main)
        end
    end
    local clicked = cancelWasDown and not down
    cancelWasDown = down
    local esc = C.KeyDown(pc, "Escape")
    local escPressed = esc and not escWasDown
    escWasDown = esc
    return clicked or escPressed
end

local function ShieldProgress(text)
    if shield and shield:IsValid() and shieldText and shieldText:IsValid() then
        return pcall(function() shieldText:SetText(FText(text)) end)
    end
    return false
end

-- Downward and forward line traces against the visibility channel, for the terrain-following plans.
local function MakeProbe(refZ)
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
local function Restore()
    local pawn, pc = C.PlayerObjects()
    if pc and pawn then
        try(function() pc[N.SetViewTarget.name](pc, pawn, 0.0, 0, 0.0, false) end)
    end
    local camName = C.LoadShared(CAM_VAR)
    local cam = bench and bench.cam
    if not (cam and cam:IsValid()) and camName ~= "" then
        for _, a in ipairs(FindAllOf("CameraActor") or {}) do
            if a:IsValid() and a:GetFullName() == camName then cam = a break end
        end
    end
    if cam and cam:IsValid() then try(function() cam[N.DestroyActor.name](cam) end) end
    RemoveShield()
    -- SetIgnore*Input are counters, so each true gets exactly one false. The flag lives in a shared variable
    -- so a hot reload mid-run still releases it.
    if C.LoadShared(LOCK_VAR) == "1" then
        C.SaveShared(LOCK_VAR, "")
        if pc then
            try(function() pc[N.IgnoreMove.name](pc, false) end)
            try(function() pc[N.IgnoreLook.name](pc, false) end)
        end
    end
    local savedWeather = C.LoadShared(WEATHER_VAR)
    if savedWeather ~= "" then
        C.SaveShared(WEATHER_VAR, "")
        SetWeather(tonumber(savedWeather))
    end
    local saved = C.LoadShared(DAMAGE_VAR)
    if saved ~= "" then
        C.SaveShared(DAMAGE_VAR, "")
        local name, orig = saved:match("^(.*)|(%a+)$")
        if pawn and pawn:GetFullName() == name then
            try(function() pawn[N.CanBeDamaged.name] = orig == "true" end)
        else
            log("the player changed during the run, bCanBeDamaged was not restored")
        end
    end
    C.SaveShared(CAM_VAR, "")
    C.SetCVars({ { N.MaxFps.name, 0 } }, false, CVAR_SAVE)
    local listed = {}
    for name, v in C.LoadShared(RUNCVAR_LIST):gmatch("([%w%._]+)=([%-%d%.]+);") do listed[#listed + 1] = { name, tonumber(v) } end
    if #listed > 0 then
        C.SetCVars(listed, false, RUNCVAR_SAVE)
        C.SaveShared(RUNCVAR_LIST, "")
    end
end

local function Stop(reason, color)
    if not bench then return end
    local b = bench
    bench = nil
    Restore()
    C.ShowMessage("Benchmark " .. reason, color or C.Colors.Yellow)
    return b
end

local function SpawnCamera(pawn, pc)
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
    local path = string.format("%s/bench-%s-%d-run%d.tsv", ROOT, job.route.name, bench.stamp, job.run)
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
    local b = bench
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
            state.last = Stats.Format(overall)
            SaveState()
            if UIControl then UIControl.Refresh() end
        end
        Stop("done", C.Colors.Green)
        return
    end
    b.jobs[b.ji].frames = {}
end

local function Frame()
    local b = bench
    if not b then return end
    local pawn, pc = C.PlayerObjects()
    if not (pawn and pc and b.cam:IsValid()) then Stop("stopped, the player or camera is gone", C.Colors.Red) return end
    if pawn ~= b.pawn then Stop("stopped, the player changed", C.Colors.Red) return end
    local hp = b.health and try(function() return pawn[N.HealthProperty.name] end)
    if hp and hp < b.health - 0.01 then Stop("run stopped: your character took damage", C.Colors.Red) return end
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
        if not ShieldProgress(line) then C.ShowMessage(line, C.Colors.Blue) end
    end
    if dist >= job.path.length then
        FinishJob()
        if not bench then return end
    else
        local at = job.path.At(dist)
        local ok, err = pcall(function()
            b.cam[N.MoveActor.name](b.cam, { X = at[1], Y = at[2], Z = at[3] }, { Pitch = at[4], Yaw = at[5], Roll = at[6] }, false, {}, true)
        end)
        if not ok then Stop("stopped, camera move failed: " .. tostring(err), C.Colors.Red) return end
    end
    ExecuteInGameThreadAfterFrames(1, Frame)
end

local function LoadRoutes()
    local shipped = Routes.Parse(ReadFile(SHIPPED_FILE))
    local localRoutes, bad = Routes.Parse(ReadFile(ROUTES_FILE))
    if bad > 0 then log("routes.txt: skipped %d malformed lines", bad) end
    return Routes.Merge(shipped, localRoutes)
end

-- Writes starter routes around where new players spawn (or around the player) to routes.txt.
-- Dev step: copy the result to Scripts/routes.shipped.txt to ship it.
local function WriteStarterRoutes()
    local pawn = C.PlayerObjects()
    if not pawn then return end
    local spawn = try(function() return FindFirstOf(N.PlayerStartClass.name) end)
    local at = (spawn and spawn:IsValid()) and spawn or pawn
    local loc = at:K2_GetActorLocation()
    local yaw = try(function() return at:K2_GetActorRotation().Yaw end) or 0
    local f = io.open(ROUTES_FILE, "w")
    if not f then return end
    f:write(Routes.Starter({ loc.X, loc.Y, loc.Z }, yaw, {
        heightCm = Config.StarterHeightCm, ringRadiusCm = Config.StarterRingRadiusCm,
        lowPassLengthCm = Config.StarterLowPassLengthCm, pitchDeg = Config.StarterPitchDeg,
    }))
    f:close()
    log("wrote starter routes ring and lowpass around %s to %s", spawn and spawn:IsValid() and "the player start" or "the player", ROUTES_FILE)
end

-- names is a list of route names, or nil for the configured default.
local function Start(names, runs, speed)
    if bench then return end
    local pawn, pc = C.PlayerObjects()
    if not (pawn and pc) then log("no player yet") return end
    -- The title map has a pawn too, and flying over it measures a nearly empty scene.
    if C.ShortClass(pawn) ~= N.PlayerCharacterClass.name and not C.IsGhost(pawn) then
        C.ShowMessage("Benchmark: load into the world first", C.Colors.Red)
        return
    end
    local routes = LoadRoutes()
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
    local probe = MakeProbe(pawn:K2_GetActorLocation().Z)
    local plans = {}
    for _, r in ipairs(chosen) do
        local plan, why = Terrain.Plan(r.wps, probe, Config.Terrain)
        if not plan then log("route %s: %s", r.name, why) return end
        plan.lowStartCm = Terrain.LowStartDistance(plan)
        plans[r.name] = plan
        log("route %s: %d points, flies high at %.0f then low from %.0f cm, %s", r.name, #plan.wps, plan.topCm, plan.lowStartCm,
            plan.closed and "loop" or "there and back")
    end
    local cam, why = SpawnCamera(pawn, pc)
    if not cam then C.ShowMessage("Benchmark: " .. why, C.Colors.Red) return end
    runs = runs or Config.Runs
    local b = {
        cam = cam, GS = UEHelpers.GetGameplayStatics(), runs = runs, speed = speed or Config.SpeedCmPerSec,
        stamp = os.time(), jobs = {}, ji = 1, results = {}, routeOrder = {}, cvars = CVarSummary(), lifted = Config.LiftFrameCap,
    }
    for _, r in ipairs(chosen) do
        b.routeOrder[#b.routeOrder + 1] = r.name
        for run = 1, runs do b.jobs[#b.jobs + 1] = { route = r, run = run, plan = plans[r.name] } end
    end
    b.jobs[1].frames = {}
    bench = b
    C.SaveShared(CAM_VAR, cam:GetFullName())
    b.shielded = ShieldOn()
    if b.shielded then ShowShield(pc) end
    if Config.LiftFrameCap then C.SetCVars({ { N.MaxFps.name, 0 } }, true, CVAR_SAVE) end
    if #runCVars > 0 then
        local list = {}
        for _, e in ipairs(runCVars) do list[#list + 1] = string.format("%s=%g;", e[1], e[2]) end
        C.SaveShared(RUNCVAR_LIST, table.concat(list))
        C.SetCVars(runCVars, true, RUNCVAR_SAVE)
    end
    if runWeather ~= nil then
        local m = WeatherManager()
        local before = m and Plain(try(function() return m[N.CurrentWeather.name] end))
        if before ~= nil then
            C.SaveShared(WEATHER_VAR, tostring(before))
            SetWeather(runWeather)
        end
    end
    b.cvars = CVarSummary()
    pc[N.IgnoreMove.name](pc, true)
    pc[N.IgnoreLook.name](pc, true)
    C.SaveShared(LOCK_VAR, "1")
    local orig = try(function() return pawn[N.CanBeDamaged.name] end)
    if orig ~= nil then
        C.SaveShared(DAMAGE_VAR, pawn:GetFullName() .. "|" .. tostring(orig))
        try(function() pawn[N.CanBeDamaged.name] = false end)
    end
    b.pawn, b.health = pawn, try(function() return pawn[N.HealthProperty.name] end)
    pc[N.SetViewTarget.name](pc, cam, 0.0, 0, 0.0, false)
    C.ShowMessage(string.format("Benchmark started: %d pass(es)", #b.jobs), C.Colors.Blue)
    ExecuteInGameThreadAfterFrames(1, Frame)
end

local function Record(routeName)
    local _, pc = C.PlayerObjects()
    if not pc then return end
    local pcm = pc.PlayerCameraManager
    local loc = try(function() return pcm[N.CameraLocation.name](pcm) end)
    local rot = try(function() return pcm[N.CameraRotation.name](pcm) end)
    if not (loc and rot) then log("camera position unreadable") return end
    local f = io.open(ROUTES_FILE, "a")
    if not f then return end
    f:write(Routes.FormatWaypoint(routeName, { loc.X, loc.Y, loc.Z, rot.Pitch, rot.Yaw, rot.Roll }))
    f:close()
    C.ShowMessage(string.format("Recorded waypoint for %s", routeName), C.Colors.Green)
end

local function Spoiler()
    return string.format("Spoiler warning: the flyover may show places you have not reached. Press Run again within %d seconds to confirm.",
        Config.ConfirmSeconds)
end

-- Every way to start goes through here, so the spoiler confirm cannot be skipped.
local function Request(names, runs, speed)
    if bench then return end
    if state.confirmed ~= "1" then
        if os.time() > pendingConfirmUntil then
            pendingConfirmUntil = os.time() + Config.ConfirmSeconds
            C.ShowMessage(Spoiler(), C.Colors.Red)
            return
        end
        state.confirmed = "1"
        SaveState()
    end
    Start(names, runs, speed)
end

-- request.txt holds one line: "run [route[,route]|all] [runs] [speed]", "record [route]", "abort", "confirm"
-- (the spoiler confirm), "starter" (writes starter routes to routes.txt) or "shield on|off".
local function HandleRequest(line)
    local w = {}
    for x in line:gmatch("%S+") do w[#w + 1] = x end
    if w[1] == "abort" then Stop("aborted")
    elseif w[1] == "record" then Record(w[2] or Config.RecordRoute)
    elseif w[1] == "confirm" then state.confirmed = "1" SaveState()
    elseif w[1] == "runcvar" then
        if w[2] == "clear" then runCVars = {} else table.insert(runCVars, { w[2], tonumber(w[3]) or 0 }) end
        log("run cvars: %d set", #runCVars)
    elseif w[1] == "runweather" then
        runWeather = w[2] and tonumber(w[2]) or nil
        log("run weather: %s", runWeather and (WEATHER_NAMES[runWeather] or runWeather) or "not pinned")
    elseif w[1] == "uidebug" then
        -- Logs a line for each settings button whenever something about it changes, for 60 seconds.
        local last, ticks = {}, 0
        local function tick()
            ticks = ticks + 1
            if UIControl then
                for _, l in ipairs(UIControl.DebugLines()) do
                    if last[l.key] ~= l.text then
                        last[l.key] = l.text
                        log("uidebug %s", l.text)
                    end
                end
            end
            if ticks < 240 then ExecuteInGameThreadWithDelay(250, tick) end
        end
        tick()
    elseif w[1] == "getcvar" then
        local KSL = UEHelpers.GetKismetSystemLibrary()
        log("cvar %s = %s", tostring(w[2]), tostring(try(function() return KSL[C.Names.FloatCVarGetter.name](KSL, w[2]) end)))
    elseif w[1] == "rows" then
        log("rows: %s | shield state %s", UIControl and UIControl.Describe() or "none", tostring(state.shield))
    elseif w[1] == "starter" then WriteStarterRoutes()
    elseif w[1] == "shield" then
        state.shield = w[2] == "off" and "0" or "1"
        SaveState()
        if UIControl then UIControl.Refresh() end
    elseif w[1] == "run" then
        local names
        if w[2] and w[2] ~= "all" then
            names = {}
            for n in w[2]:gmatch("[^,]+") do names[#names + 1] = n end
        end
        Request(names, tonumber(w[3]), tonumber(w[4]), false)
    else log("unknown request: %s", line) end
end

local function OnRowPress(id)
    if id == "run" then Request() end
end

-- Escape is also read as a raw key, so it cancels even when the UI-only mode swallows it before the poll sees it.
RegisterKeyBind(Key.ESCAPE, C.OnGameThread(function()
    if bench then Stop("cancelled") end
end))

local wasStart, wasRecord = false, false
local function Poll()
    local _, pc = C.PlayerObjects()
    local startDown = Config.StartKey and C.KeyDown(pc, Config.StartKey) or false
    local recordDown = Config.RecordKey and C.KeyDown(pc, Config.RecordKey) or false
    if bench and CancelRequested(pc) then Stop("cancelled") end
    if startDown and not wasStart then
        if bench then Stop("aborted") else Request() end
    end
    if recordDown and not wasRecord and not bench then Record(Config.RecordRoute) end
    wasStart, wasRecord = startDown, recordDown
    if UIControl then UIControl.Poll(OnRowPress) end
    local req = ReadFile(REQUEST_FILE)
    if req then
        os.remove(REQUEST_FILE)
        local line = req:match("[^\r\n]+")
        if line then HandleRequest(line) end
    end
end

-- A hot reload while a run was active leaves the camera as the view target and t.MaxFPS at 0.
state = State.Parse(ReadFile(STATE_FILE))
if C.LoadShared(CAM_VAR) ~= "" then Restore() end
if Config.SettingsRows then
    UIControl = dofile(ROOT .. "/Scripts/settingsui.lua").Install({
        C = C, N = N, Config = Config,
        rows = {
            { id = "run", label = "Benchmark" },
            { id = "shield", label = "Benchmark spoiler shield", choices = { "OFF", "ON" } },
            { id = "result", label = "Benchmark last result" },
        },
        selected = function(id) return ShieldOn() and 2 or 1 end,
        onChoice = function(id, index)
            state.shield = index == 2 and "1" or "0"
            SaveState()
        end,
        text = function(id)
            if id == "run" then return "Run" end
            if id == "shield" then return ShieldOn() and "On" or "Off" end
            return state.last or "No result yet"
        end,
    })
end
LoopInGameThreadWithDelay(Config.PollMs, function()
    local ok, err = pcall(Poll)
    if not ok then log("error: %s", tostring(err)) Stop("stopped after an error", C.Colors.Red) end
end)
log("loaded (keys: %s start and abort, %s record, Video settings row, request.txt)", Config.StartKey or "none", Config.RecordKey or "none")
