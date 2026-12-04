-- Mock UE4SS environment for SNMAS_Benchmark. Run from the repo root: lua5.4 tests/mock_benchmark.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
local MOD = ROOT .. "/mods/SNMAS_Benchmark"
local function clean()
    os.remove(MOD .. "/routes.txt") os.remove(MOD .. "/request.txt") os.remove(MOD .. "/state.txt")
    local p = io.popen('ls "' .. MOD .. '" 2>/dev/null')
    for name in p:lines() do if name:match("^bench%-.*%.tsv$") then os.remove(MOD .. "/" .. name) end end
    p:close()
end
clean()

local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end
local function near(a, b, tol, what)
    checks = checks + 1
    if math.abs(a - b) > tol then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

local S = dofile(MOD .. "/Scripts/stats.lua")
local P = dofile(MOD .. "/Scripts/path.lua")
local R = dofile(MOD .. "/Scripts/routes.lua")

-- Stats: 98 frames at 10 ms, one at 20 ms, one at 100 ms.
local ms = {}
for i = 1, 98 do ms[i] = 10 end
ms[99], ms[100] = 20, 100
local s = S.Summarize(ms, 50)
near(s.avgFps, 100 * 1000 / 1100, 1e-9, "avg fps")
near(s.low1, 10, 1e-9, "1% low is the worst frame of 100") -- ceil(100 * 0.01) = 1 frame
near(s.low01, 10, 1e-9, "0.1% low uses one frame")
eq(s.worstMs, 100, "worst") eq(s.hitches, 1, "hitches")
local ms2 = {}
for i = 1, 1000 do ms2[i] = 10 end
for i = 1, 10 do ms2[i] = 30 end
ms2[11] = 200
local s2 = S.Summarize(ms2, 50)
near(s2.low1, 1000 / ((200 + 9 * 30) / 10), 1e-9, "1% low of 1000 frames averages the worst 10")
near(s2.low01, 5, 1e-9, "0.1% low of 1000 frames is the worst frame")
eq(S.Summarize({}, 50), nil, "empty")
local m = S.Mean({ { frames = 10, avgFps = 100, low1 = 50, low01 = 40, worstMs = 30, hitches = 1 },
    { frames = 20, avgFps = 120, low1 = 70, low01 = 60, worstMs = 90, hitches = 3 } })
eq(m.avgFps, 110, "mean avg") eq(m.worstMs, 90, "mean keeps the worst") eq(m.hitches, 2, "mean hitches")

-- Path: constant speed along a straight line.
local line = P.Build({ { 0, 0, 0, 0, 0, 0 }, { 500, 0, 0, 0, 45, 0 }, { 1000, 0, 0, 0, 90, 0 } })
near(line.length, 1000, 1e-6, "line length")
near(line.At(0)[1], 0, 1e-9, "start") near(line.At(1000)[1], 1000, 1e-9, "end") near(line.At(5000)[1], 1000, 1e-9, "clamped")
near(line.At(500)[1], 500, 1.0, "passes the second waypoint at its distance")
near(line.At(500)[1] - line.At(400)[1], 100, 1.0, "constant speed")
near(line.At(1000)[5], 90, 1e-9, "end yaw")
local wrap = P.Build({ { 0, 0, 0, 0, 350, 0 }, { 10, 0, 0, 0, 10, 0 } })
near(wrap.At(wrap.length / 2)[5], 360, 1e-6, "yaw crosses 360 the short way")
eq(P.Build({ { 0, 0, 0, 0, 0, 0 } }), nil, "one waypoint is not a path")
local square = P.Build({ { 0, 0, 0, 0, 0, 0 }, { 100, 0, 0, 0, 0, 0 }, { 100, 100, 0, 0, 0, 0 }, { 0, 100, 0, 0, 0, 0 } })
local a, b = square.At(square.length * 0.5), square.At(square.length * 0.5)
eq(a[1], b[1], "same distance, same point")

-- Terrain plan over a hill 1000 cm high at x = 5000 with 2 to 1 slopes, with a wall at x = 9000.
local T = dofile(MOD .. "/Scripts/terrain.lua")
local opt = { stepCm = 400, clearanceCm = 250, lookSamples = 3, smoothing = 0.35, wallLookCm = 1600, wallLiftCm = 600,
    wallPasses = 4, highClearanceCm = 4000, highPitchDeg = -30, descendFraction = 0.2, closedCm = 300 }
local probe = {
    ground = function(x) return math.max(0, 1000 - math.abs(x - 5000) / 2) end,
    blocked = function(x1, _, z1, x2) return x1 < 9000 and x2 >= 9000 and z1 < 500 end,
}
local open = T.Plan({ { 0, 0, 100, -8, 0, 0 }, { 6000, 0, 100, -8, 0, 0 }, { 12000, 0, 100, -8, 0, 0 } }, probe, opt)
eq(open.closed, false, "straight route is not a loop")
local lowZ, minClear, maxStep = {}, 1e9, 0
for i = open.lowStart, #open.wps do
    local w = open.wps[i]
    local g = probe.ground(w[1])
    minClear = math.min(minClear, w[3] - g)
    lowZ[#lowZ + 1] = w[3]
    if #lowZ > 1 then maxStep = math.max(maxStep, math.abs(lowZ[#lowZ] - lowZ[#lowZ - 1])) end
end
eq(minClear >= 250, true, "low flight keeps the clearance above the ground")
eq(maxStep < 300, true, "low flight height changes smoothly")
eq(open.topCm > 1000 + 4000, true, "high flight is above the hill and its clearance")
eq(open.wps[#open.wps][1] < 1, true, "an open route returns to its start")
local over = false
for i = open.lowStart, #open.wps do
    local w = open.wps[i]
    if math.abs(w[1] - 9000) < 400 and w[3] >= 500 then over = true end
end
eq(over, true, "low flight lifts over the wall")
local ring = {}
for i = 0, 12 do local a = i * math.pi / 6 ring[#ring + 1] = { 3000 * math.cos(a), 3000 * math.sin(a), 100, -8, 0, 0 } end
local loop = T.Plan(ring, probe, opt)
eq(loop.closed, true, "ring is a loop")
near(T.LowStartDistance(loop), (function()
    local d = 0
    for i = 2, loop.lowStart do local a, b = loop.wps[i - 1], loop.wps[i] d = d + math.sqrt((b[1]-a[1])^2 + (b[2]-a[2])^2 + (b[3]-a[3])^2) end
    return d
end)(), 1e-6, "low start distance")

-- Water counts as ground: a sea floor under the route never pulls the camera below the surface.
local seaOpt = {}
for k, v in pairs(opt) do seaOpt[k] = v end
seaOpt.seaLevelCm = 300
local seaProbe = { ground = function() return -5000 end, blocked = function() return false end }
local sea = T.Plan({ { 0, 0, 100, -8, 0, 0 }, { 6000, 0, 100, -8, 0, 0 } }, seaProbe, seaOpt)
local lowest = 1e9
for i = sea.lowStart, #sea.wps do lowest = math.min(lowest, sea.wps[i][3]) end
eq(lowest >= 300 + 250 - 1e-6, true, "low flight stays above the sea surface plus clearance")

-- Settings rows: visibility walk and the OFF/ON choice group.
local UI = dofile(MOD .. "/Scripts/settingsui.lua")
local function widget(visible, parent, valid)
    return { IsValid = function() return valid ~= false end, IsVisible = function() return visible end, GetParent = function() return parent end }
end
local top = widget(true, nil)
eq(UI.AllVisible(widget(true, widget(true, top))), true, "a visible chain up to the top is showing")
eq(UI.AllVisible(widget(true, widget(false, top))), false, "a hidden ancestor hides the button")
eq(UI.AllVisible(widget(true, widget(true, widget(true, nil, false)))), true, "an invalid ancestor is the null above the top of the tree")
eq(UI.AllVisible(widget(true, widget(true, top), false)), false, "a dead button is never showing")
local held, chosen, drawn, selected = { false, false }, {}, {}, 2
local group = UI.ChoiceGroup({
    count = 2,
    isDown = function(i) return held[i] end,
    selected = function() return selected end,
    onChoice = function(i) chosen[#chosen + 1] = i selected = i end,
    apply = function(i, on) drawn[i] = on end,
})
group.Refresh()
eq(drawn[2], true, "ON drawn selected at first") eq(drawn[1], false, "OFF drawn unselected at first")
held[1] = true group.Poll()
eq(#chosen, 0, "a held press changes nothing yet")
held[1] = false group.Poll()
eq(chosen[1], 1, "releasing OFF chooses it") eq(drawn[1], true, "OFF highlighted") eq(drawn[2], false, "ON no longer highlighted")
held[2] = true group.Poll() held[2] = false group.Poll()
eq(chosen[2], 2, "releasing ON chooses it") eq(drawn[2], true, "ON highlighted again") eq(drawn[1], false, "OFF no longer highlighted")

-- Route file.
local routes, bad = R.Parse("# c\r\nring 1 2 3 4 5 6\r\nring 7 8 9 10 11 12  # tail\r\nbroken 1 2\r\nx 1 2 3 4 5 six\r\nlow 0 0 0 0 0 0\r\n")
eq(#routes, 2, "two routes") eq(routes[1].name, "ring", "file order") eq(#routes[1].wps, 2, "ring waypoints")
eq(routes[1].wps[2][6], 12, "waypoint field") eq(bad, 2, "malformed lines counted") eq(R.Find(routes, "low").name, "low", "find")
local again = R.Parse(R.FormatWaypoint("r", { 1.5, -2.5, 3, 4, 5, 6 }))
eq(again[1].wps[1][2], -2.5, "format round trip")
local starter = R.Parse(R.Starter({ 1000, 2000, 100 }, 90, { heightCm = 300, ringRadiusCm = 6000, lowPassLengthCm = 30000, pitchDeg = -8 }))
eq(#starter, 2, "starter has ring and lowpass") eq(#starter[1].wps, 13, "ring points")
near(starter[1].wps[1][1], 1000, 1e-6, "ring starts at the player") near(starter[1].wps[1][3], 400, 1e-6, "ring height")
near(starter[2].wps[7][2], 32000, 1e-6, "low pass runs along the player's facing")

-- Mod, against a mock game.
local SHARED, frames, loop, viewLog, cvars, keys, now = {}, {}, nil, {}, { ["t.MaxFPS"] = 140, ["r.ScreenPercentage"] = 100, ["r.SSGI.Enable"] = 1 }, {}, 0
local printed = {}
local realPrint = print
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(x) return x end
local loops = {}
function LoopInGameThreadWithDelay(_, f)
    loops[#loops + 1] = f
    loop = function() for _, g in ipairs(loops) do g() end end
end
Key = setmetatable({}, { __index = function(_, k) return k end })
local binds = {}
function RegisterKeyBind(k, f) binds[k] = f end
function ExecuteInGameThreadAfterFrames(_, f) frames[#frames + 1] = f end
function ExecuteInGameThread(f) f() end
local cams = {}
local shields, delays = {}, {}
function NotifyOnNewObject() end
local weatherMgr, timeMgr
function FindFirstOf(cls)
    if cls == "BP_WeatherManager_C" then return weatherMgr end
    if cls == "NewTimeManager_C" then return timeMgr end
    return nil
end
function ExecuteInGameThreadWithDelay(_, f) delays[#delays + 1] = f end
function FindAllOf(cls)
    local out = {}
    if cls == "CameraActor" then for _, c in ipairs(cams) do if c.valid then out[#out + 1] = c end end return out end
    if cls == "SplashScreen_C" then for _, w in ipairs(shields) do if w.valid then out[#out + 1] = w end end return out end
end
local function Obj(name, t)
    t = t or {}
    t.valid = true
    t.IsValid = function(o) return o.valid end
    t.GetFullName = function() return name end
    return t
end
local ignoreMove, ignoreLook
local pawnClass = "BP_PlayerCharacter_C"
local pawn = Obj("Pawn", { bCanBeDamaged = true, HealthLastTick = 60, GetClass = function() return { GetFName = function() return { ToString = function() return pawnClass end } end } end,
    K2_GetActorLocation = function() return { X = 1000, Y = 2000, Z = 100 } end,
    K2_GetActorRotation = function() return { Yaw = 90 } end })
local camLoc = { X = 5, Y = 6, Z = 7 }
ignoreMove, ignoreLook = 0, 0
local pc = Obj("PC", {
    IsInputKeyDown = function(_, k) return keys[k.KeyName] == true end,
    bShowMouseCursor = false,
    SetIgnoreMoveInput = function(_, on) ignoreMove = ignoreMove + (on and 1 or -1) end,
    SetIgnoreLookInput = function(_, on) ignoreLook = ignoreLook + (on and 1 or -1) end,
    SetViewTargetWithBlend = function(_, target) viewLog[#viewLog + 1] = target:GetFullName() end,
    PlayerCameraManager = { GetCameraLocation = function() return camLoc end,
        GetCameraRotation = function() return { Pitch = -5, Yaw = 45, Roll = 0 } end, GetFOVAngle = function() return 90 end },
})
local camCount = 0
local world = { SpawnActor = function()
    camCount = camCount + 1
    local cam = Obj("Cam" .. camCount)
    cam.K2_SetActorLocationAndRotation = function(_, loc) cam.at = loc end
    cam.K2_DestroyActor = function() cam.valid = false end
    cam.GetComponentByClass = function() return nil end
    cams[#cams + 1] = cam
    return cam
end }
local KSL = {
    ExecuteConsoleCommand = function(_, _, cmd) local k, v = cmd:match("^(%S+)%s+(%S+)") cvars[k] = tonumber(v) end,
    GetConsoleVariableFloatValue = function(_, name) return cvars[name] end,
    GetConsoleVariableIntValue = function(_, name) return cvars[name] end,
    LineTraceSingle = function(_, _, a, b, _, _, _, _, hit)
        if a.Z > b.Z and a.X == b.X and a.Y == b.Y then hit.ImpactPoint = { Z = -50 } return true end
        return false
    end,
}
local soundCleared = 0
local GS = { GetRealTimeSeconds = function() return now end, ClearSoundMixClassOverride = function() soundCleared = soundCleared + 1 end }
local uehCalls = 0
package.preload.UEHelpers = function() return {
    GetPlayer = function() uehCalls = uehCalls + 1 return pawn end, GetPlayerController = function() uehCalls = uehCalls + 1 return pc end,
    GetWorld = function() return world end, GetKismetSystemLibrary = function() return KSL end,
    GetGameplayStatics = function() return GS end,
} end
function LoadAsset() end
function FText(t) return t end
local classes, inputModes, buttonDown = {}, {}, false
local buttons = {}
function StaticFindObject(path)
    if not classes[path] then
        local c = Obj("class")
        c.path = path
        if path:find("Default__InputSettings", 1, true) then c.bF11TogglesFullscreen = false end
        c.Create = function(_, _, cls)
            if cls.path:find("RadioButton", 1, true) then
                local b = Obj("Button")
                b.MainButton = Obj("Main", { IsPressed = function() return buttonDown end, IsHovered = function() return false end })
                buttons[#buttons + 1] = b
                return b
            end
            local w = Obj("Shield")
            w.AddToViewport = function() w.shown = true end
            w.RemoveFromParent = function() w.valid = false end
            shields[#shields + 1] = w
            return w
        end
        c.SetInputMode_UIOnlyEx = function() inputModes[#inputModes + 1] = "ui" end
        c.SetInputMode_GameOnly = function() inputModes[#inputModes + 1] = "game" end
        classes[path] = c
    end
    return classes[path]
end
package.path = ROOT .. "/mods/shared/SNMASCommon/?.lua;" .. package.path

local C = require("SNMASCommon")
local messages = {}
C.ShowMessage = function(text) messages[#messages + 1] = text end

local function pump(max, hitchAt)
    local n = 0
    while #frames > 0 and n < max do
        n = n + 1
        now = now + (n == hitchAt and 0.08 or 0.01)
        table.remove(frames, 1)()
    end
    return n
end
local clockOffset, realClock = 0, os.clock
os.clock = function() return realClock() + clockOffset end
local function tap(key) clockOffset = clockOffset + 1 keys[key] = true loop() keys[key] = nil loop() end
local function printedMatch(p) for _, l in ipairs(printed) do if l:find(p) then return l end end end
local function request(text) local f = io.open(MOD .. "/request.txt", "w") f:write(text .. "\n") f:close() loop() end
local function lastView() return viewLog[#viewLog] end

dofile(MOD .. "/Scripts/main.lua")
local boundKeys = {}
for k in pairs(binds) do boundKeys[#boundKeys + 1] = k end
table.sort(boundKeys)
eq(table.concat(boundKeys, ","), "ESCAPE", "only Escape is bound by default")
pawnClass = "BP_TitlePawn_C"
request("run")
eq(#viewLog, 0, "a run request on the title screen starts nothing")
eq(messages[#messages], "Benchmark: load into the world first", "the title screen shows a notice")
eq(io.open(MOD .. "/state.txt") == nil, true, "no spoiler confirm on the title screen")
pawnClass = "BP_PlayerCharacter_C"
tap("F11") tap("End") tap("Delete")
eq(#viewLog + #messages, 1, "F11, End and Delete do nothing by default (the one message is the title notice)")
local realDofile = dofile
function dofile(path)
    local cfg = realDofile(path)
    if path:find("config.lua", 1, true) then cfg.RecordKey = "Delete" end
    return cfg
end
loops = {}
C.Keys.Reset()
dofile(MOD .. "/Scripts/main.lua")
eq(#viewLog, 0, "an idle load leaves the view alone")

-- A full run through both starter routes.
request("starter")
request("run")
eq(#viewLog, 0, "the first start only shows the spoiler warning") eq(cvars["t.MaxFPS"], 140, "warning leaves the cap alone")
eq(messages[#messages]:find("Spoiler warning", 1, true) ~= nil, true, "spoiler warning message")
eq(#cams, 0, "no camera before the confirm")
request("run")
eq(viewLog[1], "Cam1", "view switches to the camera") eq(cvars["t.MaxFPS"], 0, "frame cap lifted")
eq(ignoreMove, 1, "move input ignored once") eq(ignoreLook, 1, "look input ignored once") eq(pawn.bCanBeDamaged, false, "player invulnerable during the run")
eq(#shields, 1, "shield shown") eq(shields[1].shown, true, "shield added to the viewport")
local sf = io.open(MOD .. "/state.txt") local st = sf:read("a") sf:close()
eq(st:find("confirmed=1", 1, true) ~= nil, true, "confirm remembered")
local ran = pump(60000, 1500)
eq(#frames, 0, "run ends") eq(lastView(), "Pawn", "view restored to the pawn at the end")
eq(ignoreMove, 0, "move input released once") eq(ignoreLook, 0, "look input released once") eq(pawn.bCanBeDamaged, true, "damage setting restored")
eq(cams[1].valid, false, "camera destroyed") eq(cvars["t.MaxFPS"], 140, "frame cap restored")
eq(messages[#messages], "Benchmark done", "done message")
local ring = printedMatch("ring run 1/1")
eq(ring ~= nil, true, "ring summary logged") eq(ring:find("hitches over 50 ms 1", 1, true) ~= nil, true, "the 80 ms frame is a hitch")
eq(shields[1].valid, false, "shield removed at the end") eq(ring:find("shield on", 1, true) ~= nil, true, "summary says the shield was on")
sf = io.open(MOD .. "/state.txt") st = sf:read("a") sf:close()
eq(st:find("last=avg ", 1, true) ~= nil, true, "last result remembered")
eq(ring:find("t.MaxFPS=0", 1, true) ~= nil, true, "summary shows the cap in effect")
eq(ring:find("r.ScreenPercentage=100", 1, true) ~= nil, true, "summary shows the screen percentage")
eq(printedMatch("lowpass run 1/1") ~= nil, true, "lowpass summary logged")
local ls = io.popen('ls "' .. MOD .. '"')
local tsvs = {}
for name in ls:lines() do if name:match("^bench%-.*%.tsv$") then tsvs[#tsvs + 1] = name end end
ls:close()
eq(#tsvs, 7, "one file per route, shipped and starter")
local f = io.open(MOD .. "/" .. tsvs[1])
local header = f:read("l")
eq(header, "frame\ttime_s\tms\tx\ty\tz\twarmup", "tsv header")
local row = f:read("l")
f:close()
eq(select(2, row:gsub("\t", "")), 6, "tsv row has 7 columns")

pawnClass = "BP_MenuPawn_C"
local camsBefore = #cams
request("run sea-ring")
eq(#cams, camsBefore, "no run on a pawn that is not the player character")
pawnClass = "BP_PlayerCharacter_C"

-- Abort restores the view, the camera and the cap, and stops the frame loop.
printed = {}
request("shield off")
request("run lowpass 2 6000")
eq(#shields, 1, "no shield when it is off")
eq(cvars["t.MaxFPS"], 0, "cap lifted again") eq(lastView(), "Cam2", "second run uses a new camera")
pump(50)
request("abort")
eq(lastView(), "Pawn", "abort restores the view target to the pawn") eq(cams[2].valid, false, "abort destroys the camera")
eq(cvars["t.MaxFPS"], 140, "abort restores the cap") eq(messages[#messages], "Benchmark aborted", "abort message")
pump(50)
eq(#frames, 0, "no frame callbacks after an abort")
eq(printedMatch("run 1/2"), nil, "an aborted run logs no summary")

-- Cancel by the shield's button and by Escape restore everything and record nothing.
local function cancelCheck(how)
    request("shield on")
    local nb = #cams
    request("run sea-ring")
    eq(#cams, nb + 1, "run starts for " .. how)
    eq(pc.bShowMouseCursor, true, "cursor shown with the shield") eq(inputModes[#inputModes], "ui", "UI input mode with the shield")
    eq(ignoreMove, 1, how .. " locks move input")
    pump(30)
    local tsvBefore = io.popen('ls "' .. MOD .. '" | grep -c "^bench-"'):read("n")
    if how == "button" then buttonDown = true loop() buttonDown = false loop() elseif how == "raw escape" then binds.ESCAPE() else tap("Escape") end
    eq(cams[#cams].valid, false, how .. " cancel destroys the camera") eq(lastView(), "Pawn", how .. " cancel restores the view")
    eq(cvars["t.MaxFPS"], 140, how .. " cancel restores the cap") eq(messages[#messages], "Benchmark cancelled", how .. " cancel message")
    eq(pc.bShowMouseCursor, false, how .. " cancel hides the cursor") eq(inputModes[#inputModes], "game", how .. " cancel restores game input")
    eq(shields[#shields].valid, false, how .. " cancel removes the shield")
    eq(ignoreMove, 0, how .. " cancel releases move input") eq(ignoreLook, 0, how .. " cancel releases look input") eq(pawn.bCanBeDamaged, true, how .. " cancel restores damage")
    eq(io.popen('ls "' .. MOD .. '" | grep -c "^bench-"'):read("n"), tsvBefore, how .. " cancel writes no file")
    pump(30)
    eq(#frames, 0, "no frames after " .. how .. " cancel")
end
cancelCheck("button")
cancelCheck("escape")
cancelCheck("raw escape")
request("shield off")

-- A run cvar is applied for the run and restored after.
request("runcvar r.SSGI.Enable 0")
request("run sea-ring")
eq(cvars["r.SSGI.Enable"], 0, "run cvar applied") eq(printedMatch("r.SSGI.Enable=0") == nil, true, "summary comes after the run")
pump(30)
request("abort")
eq(cvars["r.SSGI.Enable"], 1, "run cvar restored on abort")
request("runcvar clear")

-- The result line carries weather and time, and a pinned weather is restored.
weatherMgr = Obj("Weather", { CurrentWeather = 4 })
weatherMgr.OnRep_CurrentWeather = function() weatherMgr.repCalls = (weatherMgr.repCalls or 0) + 1 end
timeMgr = Obj("Time", { Time = 20 * 60 + 48.5 })
request("runweather 0")
printed = {}
request("run sea-pass")
eq(weatherMgr.CurrentWeather, 0, "weather pinned to Clear for the run")
pump(60000)
eq(printedMatch("sea%-pass run 1/1") ~= nil, true, "run finished")
eq(printedMatch("weather=Clear time=20:48") ~= nil, true, "result line shows the pinned weather and the time")
eq(weatherMgr.CurrentWeather, 4, "weather restored after the run") eq(weatherMgr.repCalls >= 2, true, "replication hook called for both changes")
request("runweather")
request("uidebug")
eq(true, true, "uidebug request does not crash")

-- Damage stops the run.
request("run sea-ring")
pump(30)
pawn.HealthLastTick = 50
pump(5)
eq(messages[#messages], "Benchmark run stopped: your character took damage", "damage message")
eq(lastView(), "Pawn", "damage stop restores the view") eq(ignoreMove, 0, "damage stop releases input") eq(pawn.bCanBeDamaged, true, "damage stop restores damage")
pawn.HealthLastTick = 60

-- Two passes report a mean.
request("run lowpass 2 8000")
pump(5000)
eq(printedMatch("shield off") ~= nil, true, "summary says the shield was off")
eq(printedMatch("lowpass run 2/2") ~= nil, true, "second pass summary") eq(printedMatch("lowpass mean of 2 runs") ~= nil, true, "mean line")

-- The record key appends the camera to routes.txt.
tap("Delete")
local rf = io.open(MOD .. "/routes.txt") local text = rf:read("a") rf:close()
eq(text:find("recorded 5.0 6.0 7.0 -5.0 45.0 0.0", 1, true) ~= nil, true, "recorded waypoint")

-- A hot reload during a run puts the view and the cap back.
request("shield on")
request("run ring")
eq(cvars["t.MaxFPS"], 0, "cap lifted for the reload case") eq(shields[#shields].valid, true, "second shield up")
local liveShield = shields[#shields]
local liveCam = cams[#cams]
frames = {}
loops = {}
C.Keys.Reset()
dofile(MOD .. "/Scripts/main.lua")
eq(liveShield.valid, false, "reload removes the shield")
eq(lastView(), "Pawn", "reload restores the view") eq(liveCam.valid, false, "reload destroys the camera") eq(cvars["t.MaxFPS"], 140, "reload restores the cap") eq(ignoreMove, 0, "reload releases input") eq(pawn.bCanBeDamaged, true, "reload restores damage")

-- Idle Benchmark polls (the last loop registered, the shared key poll is another) reach no game object.
os.remove(MOD .. "/request.txt")
local findAll = FindAllOf
local findCalls = 0
function FindAllOf(...) findCalls = findCalls + 1 return findAll(...) end
uehCalls = 0
local benchPoll = loops[#loops]
for _ = 1, 200 do benchPoll() end
eq(uehCalls, 0, "200 idle polls look up no player")
eq(findCalls, 0, "200 idle polls call no FindAllOf")
FindAllOf = findAll

-- The menu button starts after a countdown.
local before = #cams
request("run lowpass")
eq(#cams, before + 1, "request run starts at once")
pump(5000)
print = realPrint
clean()
print(checks .. " checks passed")
