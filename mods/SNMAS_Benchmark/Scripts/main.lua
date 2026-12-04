-- SNMAS_Benchmark: camera flyover benchmark. Flies a spawned camera along fixed routes and writes frame times
-- to bench-<route>-<time>-run<n>.tsv. The player pawn is never moved. Routes may show places a player has not
-- reached, so the first run asks for a confirm and a shield hides the world while the flyover runs.
-- Start with the Benchmark row in Video settings or request.txt. Escape or the shield's Cancel button aborts. The
-- record key, unbound by default, records a waypoint to routes.txt.
local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Benchmark")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try
local State = dofile(ROOT .. "/Scripts/state.lua")

-- Shared by the modules below. Mutable run state lives here so every file sees the same values.
local S = {
    C = C, N = N, Config = Config, ROOT = ROOT,
    Stats = dofile(ROOT .. "/Scripts/stats.lua"),
    Path = dofile(ROOT .. "/Scripts/path.lua"),
    Routes = dofile(ROOT .. "/Scripts/routes.lua"),
    Terrain = dofile(ROOT .. "/Scripts/terrain.lua"),
    ROUTES_FILE = ROOT .. "/routes.txt",
    REQUEST_FILE = ROOT .. "/request.txt",
    STATE_FILE = ROOT .. "/state.txt",
    SHIPPED_FILE = ROOT .. "/Scripts/routes.shipped.txt",
    CAM_VAR = "SNMAS.bench.cam",
    CVAR_SAVE = "SNMAS.bench.cvars",
    RUNCVAR_SAVE = "SNMAS.bench.runcvarSaved",
    RUNCVAR_LIST = "SNMAS.bench.runcvarList",
    WEATHER_VAR = "SNMAS.bench.weather",
    WEATHER_NAMES = { [0] = "Clear", "Rainy", "Stormy", "Snowy", "Blizzard" },
    LOCK_VAR = "SNMAS.bench.inputLocked",
    DAMAGE_VAR = "SNMAS.bench.damageable",
    LOGGED = { N.MaxFps, N.SsgiEnable, N.SsgiQuality, N.ScreenPercentage, N.ShadowCascades, N.ShadowMaxResolution, N.ViewDistanceScale, N.StreamingPoolSize },
    bench = nil, -- the run in progress, nil when idle
    state = {}, -- remembered choices, see state.txt
    runWeather = nil, -- weather number to pin for each run, nil leaves it alone. See the "runweather" request.
    runCVars = {}, -- { name, value } set for each run, restored after. See the "runcvar" request.
    UIControl = nil,
    pendingConfirmUntil = 0,
    shield = nil, shieldText = nil, cancelButton = nil, cursorChanged = nil, shieldBox = nil,
}

function S.SaveState()
    local f = io.open(S.STATE_FILE, "w")
    if f then f:write(State.Format(S.state)) f:close() end
end

function S.ShieldOn()
    if S.state.shield == nil then return Config.Shield end
    return S.state.shield == "1"
end

function S.WeatherManager()
    local m = try(FindFirstOf, N.WeatherManager.name)
    return m and m:IsValid() and m or nil
end

function S.Plain(v)
    if type(v) == "number" then return v end
    local n = try(function() return tonumber(v:get()) end)
    return n or tonumber(tostring(v))
end

-- Weather and in-game time, because sun angle and weather change the cost of a frame.
function S.ContextSummary()
    local m, t = S.WeatherManager(), try(FindFirstOf, N.TimeManager.name)
    local weather = m and S.Plain(try(function() return m[N.CurrentWeather.name] end))
    local minutes = t and t:IsValid() and S.Plain(try(function() return t[N.TimeValue.name] end))
    return string.format("weather=%s time=%s", weather and (S.WEATHER_NAMES[weather] or tostring(weather)) or "?",
        minutes and string.format("%02d:%02d", math.floor(minutes / 60) % 24, math.floor(minutes) % 60) or "?")
end

function S.SetWeather(n)
    local m = S.WeatherManager()
    if not m then return false end
    try(function() m[N.CurrentWeather.name] = n end)
    try(function() m[N.OnRepCurrentWeather.name](m) end)
    return true
end

function S.CVarSummary()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local parts = {}
    for _, e in ipairs(S.LOGGED) do
        local v = try(function() return KSL[C.Names.FloatCVarGetter.name](KSL, e.name) end)
        parts[#parts + 1] = string.format("%s=%s", e.name, v and string.format("%g", v) or "?")
    end
    parts[#parts + 1] = S.ContextSummary()
    return table.concat(parts, " ")
end
for _, name in ipairs({ "shield", "run", "requests" }) do dofile(ROOT .. "/Scripts/" .. name .. ".lua")(S) end

-- Escape is also read as a raw key, so it cancels even when the UI-only mode swallows it before the poll sees it.
RegisterKeyBind(Key.ESCAPE, C.OnGameThread(function()
    if S.bench then S.Stop("cancelled") end
end))

local recordKey = Config.RecordKey and C.Keys.Claim({
    mod = "SNMAS_Benchmark", id = "Record", label = "benchmark waypoint", configured = Config.RecordKey, configName = "RecordKey",
    onPress = function() if not S.bench then S.Record(Config.RecordRoute) end end,
})

local function Poll()
    if S.bench then
        local _, pc = C.PlayerObjects()
        if S.CancelRequested(pc) then S.Stop("cancelled") end
    end
    if S.UIControl then S.UIControl.Poll(S.OnRowPress) end
    local req = C.ReadFile(S.REQUEST_FILE)
    if req then
        os.remove(S.REQUEST_FILE)
        local line = req:match("[^\r\n]+")
        if line then S.HandleRequest(line) end
    end
end

-- A hot reload while a run was active leaves the camera as the view target and t.MaxFPS at 0.
S.state = State.Parse(C.ReadFile(S.STATE_FILE))
if C.LoadShared(S.CAM_VAR) ~= "" then S.Restore() end
if Config.SettingsRows then
    S.UIControl = dofile(ROOT .. "/Scripts/settingsui.lua").Install({
        C = C, N = N, Config = Config,
        rows = {
            { id = "run", label = "Benchmark" },
            { id = "shield", label = "Benchmark spoiler shield", choices = { "OFF", "ON" } },
            { id = "result", label = "Benchmark last result" },
        },
        selected = function(id) return S.ShieldOn() and 2 or 1 end,
        onChoice = function(id, index)
            S.state.shield = index == 2 and "1" or "0"
            S.SaveState()
        end,
        text = function(id)
            if id == "run" then return "Run" end
            if id == "shield" then return S.ShieldOn() and "On" or "Off" end
            return S.state.last or "No result yet"
        end,
    })
end
LoopInGameThreadWithDelay(Config.PollMs, function()
    local ok, err = pcall(Poll)
    if not ok then log("error: %s", tostring(err)) S.Stop("stopped after an error", C.Colors.Red) end
end)
log("loaded (record key: %s, Video settings row, request.txt)", recordKey and recordKey.chord or "none")
