-- Routes, waypoint recording, and the ways to start a run: the settings row and request.txt.
return function(S)
local C, N, Config, ROOT = S.C, S.N, S.Config, S.ROOT
local UEHelpers, log, try = C.UEHelpers, C.log, C.try
local Routes = S.Routes

function S.LoadRoutes()
    local shipped = Routes.Parse(C.ReadFile(S.SHIPPED_FILE))
    local localRoutes, bad = Routes.Parse(C.ReadFile(S.ROUTES_FILE))
    if bad > 0 then log("routes.txt: skipped %d malformed lines", bad) end
    return Routes.Merge(shipped, localRoutes)
end

-- Writes starter routes around where new players spawn (or around the player) to routes.txt.
-- Dev step: copy the result to Scripts/routes.shipped.txt to ship it.
function S.WriteStarterRoutes()
    local pawn = C.PlayerObjects()
    if not pawn then return end
    local spawn = try(function() return FindFirstOf(N.PlayerStartClass.name) end)
    local at = (spawn and spawn:IsValid()) and spawn or pawn
    local loc = at:K2_GetActorLocation()
    local yaw = try(function() return at:K2_GetActorRotation().Yaw end) or 0
    local f = io.open(S.ROUTES_FILE, "w")
    if not f then return end
    f:write(Routes.Starter({ loc.X, loc.Y, loc.Z }, yaw, {
        heightCm = Config.StarterHeightCm, ringRadiusCm = Config.StarterRingRadiusCm,
        lowPassLengthCm = Config.StarterLowPassLengthCm, pitchDeg = Config.StarterPitchDeg,
    }))
    f:close()
    log("wrote starter routes ring and lowpass around %s to %s", spawn and spawn:IsValid() and "the player start" or "the player", S.ROUTES_FILE)
end

-- The title map has a pawn too, and flying over it measures a nearly empty scene.
function S.InWorld()
    local pawn = C.PlayerObjects()
    return pawn ~= nil and (C.ShortClass(pawn) == N.PlayerCharacterClass.name or C.IsGhost(pawn))
end

function S.Record(routeName)
    local _, pc = C.PlayerObjects()
    if not pc then return end
    local pcm = pc.PlayerCameraManager
    local loc = try(function() return pcm[N.CameraLocation.name](pcm) end)
    local rot = try(function() return pcm[N.CameraRotation.name](pcm) end)
    if not (loc and rot) then log("camera position unreadable") return end
    local f = io.open(S.ROUTES_FILE, "a")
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
function S.Request(names, runs, speed)
    if S.bench then return end
    if not S.InWorld() then
        C.ShowMessage("Benchmark: load into the world first", C.Colors.Red)
        return
    end
    if S.state.confirmed ~= "1" then
        if os.time() > S.pendingConfirmUntil then
            S.pendingConfirmUntil = os.time() + Config.ConfirmSeconds
            C.ShowMessage(Spoiler(), C.Colors.Red)
            return
        end
        S.state.confirmed = "1"
        S.SaveState()
    end
    S.Start(names, runs, speed)
end

-- request.txt holds one line: "run [route[,route]|all] [runs] [speed]", "record [route]", "abort", "confirm"
-- (the spoiler confirm), "starter" (writes starter routes to routes.txt) or "shield on|off".
function S.HandleRequest(line)
    local w = {}
    for x in line:gmatch("%S+") do w[#w + 1] = x end
    if w[1] == "abort" then S.Stop("aborted")
    elseif w[1] == "record" then S.Record(w[2] or Config.RecordRoute)
    elseif w[1] == "confirm" then S.state.confirmed = "1" S.SaveState()
    elseif w[1] == "runcvar" then
        if w[2] == "clear" then S.runCVars = {} else table.insert(S.runCVars, { w[2], tonumber(w[3]) or 0 }) end
        log("run cvars: %d set", #S.runCVars)
    elseif w[1] == "runweather" then
        S.runWeather = w[2] and tonumber(w[2]) or nil
        log("run weather: %s", S.runWeather and (S.WEATHER_NAMES[S.runWeather] or S.runWeather) or "not pinned")
    elseif w[1] == "uidebug" then
        -- Logs a line for each settings button whenever something about it changes, for 60 seconds.
        local last, ticks = {}, 0
        local function tick()
            ticks = ticks + 1
            if S.UIControl then
                for _, l in ipairs(S.UIControl.DebugLines()) do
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
        log("rows: %s | shield state %s", S.UIControl and S.UIControl.Describe() or "none", tostring(S.state.shield))
    elseif w[1] == "starter" then S.WriteStarterRoutes()
    elseif w[1] == "shield" then
        S.state.shield = w[2] == "off" and "0" or "1"
        S.SaveState()
        if S.UIControl then S.UIControl.Refresh() end
    elseif w[1] == "run" then
        local names
        if w[2] and w[2] ~= "all" then
            names = {}
            for n in w[2]:gmatch("[^,]+") do names[#names + 1] = n end
        end
        S.Request(names, tonumber(w[3]), tonumber(w[4]), false)
    else log("unknown request: %s", line) end
end

function S.OnRowPress(id)
    if id == "run" then S.Request() end
end
end
