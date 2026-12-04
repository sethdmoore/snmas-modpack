-- SNMAS_Diagnostics: tools for finding what loads the game thread. Opt in, not needed to play.
-- F8 dumps tick state per class, F7 measures the top ticking classes, F6 A/B-tests switches,
-- F4 toggles the ghost full-screen effect.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Diagnostics")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

local function IsProtected(name)
    for _, p in ipairs(Config.ProtectedPatterns) do
        if name:find(p, 1, true) then return true end
    end
    return false
end

local bpTickCache = {}
local function HasBlueprintTick(cls)
    local key = cls:GetFullName()
    if bpTickCache[key] ~= nil then return bpTickCache[key] end
    local found, c = false, cls
    while c:IsValid() and c:GetFullName():find("^BlueprintGeneratedClass") do
        c:ForEachFunction(function(f)
            if f:GetFName():ToString() == N.BlueprintTickEvent.name then found = true return true end
        end)
        if found then break end
        c = c:GetSuperStruct()
    end
    bpTickCache[key] = found
    return found
end

-- Collect per-class stats for actors and components.
local function Scan()
    local pawn, pc = C.PlayerObjects()
    local stats = { actor = {}, comp = {} }
    local totals = { actors = 0, actorsTicking = 0, comps = 0, compsTicking = 0, skel = 0, skelURO = 0 }

    local function bucket(kind, obj)
        local name = C.ShortClass(obj)
        local b = stats[kind][name]
        if not b then
            b = { name = name, path = obj:GetClass():GetFullName(), n = 0, canTick = 0, ticking = 0,
                  minInterval = math.huge, near = 0, bpTick = HasBlueprintTick(obj:GetClass()), owners = {} }
            stats[kind][name] = b
        end
        return b
    end

    for _, a in ipairs(FindAllOf(N.ActorClass.name) or {}) do
        if a:IsValid() then
            totals.actors = totals.actors + 1
            local b = bucket("actor", a)
            b.n = b.n + 1
            if try(function() return a.PrimaryActorTick.bCanEverTick end) then b.canTick = b.canTick + 1 end
            if try(function() return a:IsActorTickEnabled() end) then
                b.ticking = b.ticking + 1
                totals.actorsTicking = totals.actorsTicking + 1
                local iv = try(function() return a:GetActorTickInterval() end) or 0
                if iv < b.minInterval then b.minInterval = iv end
            end
            if pawn then
                local d = try(function() return a:GetDistanceTo(pawn) end)
                if d and d < Config.NearDistance then b.near = b.near + 1 end
            end
        end
    end

    local skelClass = StaticFindObject(N.SkeletalMeshClass.name)
    for _, c in ipairs(FindAllOf(N.ComponentClass.name) or {}) do
        if c:IsValid() then
            totals.comps = totals.comps + 1
            local b = bucket("comp", c)
            b.n = b.n + 1
            if try(function() return c.PrimaryComponentTick.bCanEverTick end) then b.canTick = b.canTick + 1 end
            if try(function() return c:IsComponentTickEnabled() end) then
                b.ticking = b.ticking + 1
                totals.compsTicking = totals.compsTicking + 1
                local iv = try(function() return c:GetComponentTickInterval() end) or 0
                if iv < b.minInterval then b.minInterval = iv end
            end
            local owner = try(function() return c:GetOwner() end)
            if owner and owner:IsValid() then
                local on = C.ShortClass(owner)
                b.owners[on] = (b.owners[on] or 0) + 1
            end
            if skelClass:IsValid() and c:IsA(skelClass) then
                totals.skel = totals.skel + 1
                if try(function() return c.bEnableUpdateRateOptimizations end) then totals.skelURO = totals.skelURO + 1 end
            end
        end
    end
    return stats, totals
end

local function Sorted(map)
    local list = {}
    for _, b in pairs(map) do list[#list + 1] = b end
    table.sort(list, function(x, y) if x.ticking ~= y.ticking then return x.ticking > y.ticking end return x.n > y.n end)
    return list
end

local function TopOwner(owners)
    local best, bn = "", 0
    for k, v in pairs(owners) do if v > bn then best, bn = k, v end end
    return best
end

local function Dump()
    local t0 = os.clock()
    local stats, totals = Scan()
    local path = string.format("%s/perfprobe-dump-%d.tsv", ROOT, os.time())
    local f = io.open(path, "w")
    if not f then log("cannot write %s", path) return end
    f:write(string.format("# actors=%d ticking=%d comps=%d ticking=%d skeletalmeshes=%d withURO=%d\n",
        totals.actors, totals.actorsTicking, totals.comps, totals.compsTicking, totals.skel, totals.skelURO))
    f:write("kind\tclass\tinstances\tcan_tick\tticking\tmin_interval\tnear_player\tbp_tick\ttop_owner\tpath\n")
    for _, kind in ipairs({ "actor", "comp" }) do
        for _, b in ipairs(Sorted(stats[kind])) do
            f:write(string.format("%s\t%s\t%d\t%d\t%d\t%s\t%d\t%s\t%s\t%s\n", kind, b.name, b.n, b.canTick, b.ticking,
                b.minInterval == math.huge and "-" or string.format("%.3f", b.minInterval),
                b.near, tostring(b.bpTick), TopOwner(b.owners), b.path))
        end
    end
    f:close()
    log("dump written to %s in %.1fs", path, os.clock() - t0)
end

-- Average frame time over Config.ProfileFrames frames, measured with real (unpaused) time.
local function Measure(cb)
    local GS = UEHelpers.GetGameplayStatics()
    local t0 = GS:GetRealTimeSeconds(UEHelpers.GetWorld())
    ExecuteInGameThreadAfterFrames(Config.ProfileFrames, function()
        local t1 = GS:GetRealTimeSeconds(UEHelpers.GetWorld())
        cb((t1 - t0) * 1000 / Config.ProfileFrames)
    end)
end

local function CollectInstances(kind, className, pawn, pc)
    local out = {}
    local base = kind == "actor" and N.ActorClass.name or N.ComponentClass.name
    for _, o in ipairs(FindAllOf(base) or {}) do
        if o:IsValid() and C.ShortClass(o) == className then
            local owner = kind == "actor" and o or try(function() return o:GetOwner() end)
            if not C.OwnedByPlayer(owner, pawn, pc) then out[#out + 1] = o end
        end
    end
    return out
end

local profiling = false
local abRunning = false

local function SetProfiling(on)
    profiling = on
    -- SNMAS_Perf refuses F9 while ticks are being switched off and on here.
    C.SetFlag(C.Flags.ProfileRunning, on)
end

local function Profile()
    if profiling or abRunning then log("a test is already running") return end
    SetProfiling(true)
    local stats = Scan()
    local pawn, pc = C.PlayerObjects()
    local candidates = {}
    for _, kind in ipairs({ "actor", "comp" }) do
        local picked = 0
        for _, b in ipairs(Sorted(stats[kind])) do
            if picked >= Config.MaxCandidates or b.ticking == 0 then break end
            if not IsProtected(b.name) then
                candidates[#candidates + 1] = { kind = kind, name = b.name, ticking = b.ticking }
                picked = picked + 1
            end
        end
    end
    log("profiling %d classes, stand still for about %d s", #candidates, #candidates * 8)

    local results, i = {}, 0
    local function nextCandidate()
        i = i + 1
        local cand = candidates[i]
        if not cand then
            table.sort(results, function(x, y) return x.savedMs > y.savedMs end)
            local path = string.format("%s/perfprobe-profile-%d.tsv", ROOT, os.time())
            local f = io.open(path, "w")
            if f then
                f:write("kind\tclass\tticking\tbaseline_ms\tdisabled_ms\tsaved_ms\n")
                for _, r in ipairs(results) do
                    f:write(string.format("%s\t%s\t%d\t%.2f\t%.2f\t%.2f\n", r.kind, r.name, r.ticking, r.baseMs, r.offMs, r.savedMs))
                end
                f:close()
            end
            log("profile written to %s", path)
            SetProfiling(false)
            return
        end
        Measure(function(baseMs)
            local objs = CollectInstances(cand.kind, cand.name, pawn, pc)
            local prev = {}
            for k, o in ipairs(objs) do
                if cand.kind == "actor" then prev[k] = o:IsActorTickEnabled() else prev[k] = o:IsComponentTickEnabled() end
                C.SetTickEnabled(cand.kind, o, false)
            end
            ExecuteInGameThreadAfterFrames(Config.SettleFrames, function()
                Measure(function(offMs)
                    for k, o in ipairs(objs) do C.SetTickEnabled(cand.kind, o, prev[k]) end
                    results[#results + 1] = { kind = cand.kind, name = cand.name, ticking = cand.ticking,
                                              baseMs = baseMs, offMs = offMs, savedMs = baseMs - offMs }
                    log("%s %s: %.2f ms -> %.2f ms", cand.kind, cand.name, baseMs, offMs)
                    ExecuteInGameThreadAfterFrames(Config.SettleFrames, nextCandidate)
                end)
            end)
        end)
    end
    -- The Scan above hitches, and without this wait the hitch lands in the first candidate's baseline.
    ExecuteInGameThreadAfterFrames(Config.SettleFrames * 3, nextCandidate)
end

-- F4: the ghost full-screen effect. As a ghost it switches the ghost pawn's own post process. Alive, it
-- blends the same fog material into every unbound post process volume, or the player's cameras if the map
-- has none, so its cost can be seen and measured without dying.
local FOG_PACKAGE, FOG_MATERIAL = N.FogPackage.name, N.FogMaterial.name
local POST_PROCESS = C.Names.GhostPostProcess.name
local fx = { on = false, targets = {} }

local function GhostEffectOn()
    local pawn = C.PlayerObjects()
    if C.IsGhost(pawn) then
        local pp = C.FindComponent(pawn, POST_PROCESS)
        return pp ~= nil and pp:IsValid() and try(function() return pp.bEnabled end) == true
    end
    return fx.on
end

local function SetGhostEffect(on)
    local pawn = C.PlayerObjects()
    if not pawn then return end
    if C.IsGhost(pawn) then
        local pp = C.FindComponent(pawn, POST_PROCESS)
        if pp and pp:IsValid() then pcall(function() pp.bEnabled = on end) end
        return
    end
    local mat = StaticFindObject(FOG_MATERIAL)
    if not (mat and mat:IsValid()) then
        LoadAsset(FOG_PACKAGE)
        mat = StaticFindObject(FOG_MATERIAL)
    end
    if not (mat and mat:IsValid()) then log("ghost fog material not found") return end
    if on then
        fx.targets = {}
        for _, v in ipairs(FindAllOf(N.PostProcessVolumeClass.name) or {}) do
            if v:IsValid() and try(function() return v.bUnbound end) then fx.targets[#fx.targets + 1] = v end
        end
        if #fx.targets == 0 then
            for _, c in ipairs(FindAllOf(N.CameraComponentClass.name) or {}) do
                local owner = c:IsValid() and try(function() return c:GetOwner() end)
                if owner and owner:IsValid() and owner:GetAddress() == pawn:GetAddress() then fx.targets[#fx.targets + 1] = c end
            end
        end
        log("ghost fog on %d targets", #fx.targets)
    end
    for _, t in ipairs(fx.targets) do
        if t:IsValid() then
            local ok, err = pcall(function() t:AddOrUpdateBlendable(mat, on and 1.0 or 0.0) end)
            if not ok then log("AddOrUpdateBlendable failed: %s", tostring(err)) end
        end
    end
    fx.on = on
end

local function ToggleGhostEffect()
    local on = not GhostEffectOn()
    SetGhostEffect(on)
    C.ShowMessage(on and "Ghost effect ON" or "Ghost effect OFF", on and C.Colors.Blue or C.Colors.Red)
end

local Weather = dofile(ROOT .. "/Scripts/weather.lua")({ log = log, try = try, loadShared = C.LoadShared, saveShared = C.SaveShared })
-- A reload during a test leaves the weather changed, so put it back.
Weather.Restore()

local TimeOfDay = dofile(ROOT .. "/Scripts/timeofday.lua")({ log = log, try = try, loadShared = C.LoadShared, saveShared = C.SaveShared }, Config)
TimeOfDay.Restore()

-- A map load while a test runs crashes the game, so a load aborts the test and puts everything back.
local abortGen, abortCleanup = 0, nil

-- Weather sweep: sets each weather in Config.WeatherSweep, waits for its effects to spawn, and averages
-- frame time over Config.WeatherRounds measurements. Stand still. The original weather comes back at the end.
local function WeatherSweep()
    if abRunning or profiling then log("a test is already running") return end
    local orig = Weather.Get()
    if orig == nil then log("weather sweep: no weather manager here") return end
    abRunning = true
    local gen = abortGen
    abortCleanup = function() Weather.Restore() end
    local results, i = {}, 0
    local function finish()
        abortCleanup = nil
        Weather.Restore()
        local path = string.format("%s/perfprobe-weather-%d.tsv", ROOT, os.time())
        local f = io.open(path, "w")
        if f then
            f:write("weather\tms\tfps\n")
            for _, r in ipairs(results) do f:write(string.format("%s\t%.2f\t%.1f\n", r.name, r.ms, 1000 / r.ms)) end
            f:close()
        end
        abRunning = false
        C.ShowMessage("Weather sweep done", C.Colors.Green)
        log("weather sweep written to %s", path)
    end
    local function step()
        if gen ~= abortGen then return end
        i = i + 1
        local name = Config.WeatherSweep[i]
        if not name then return finish() end
        local idx = Weather.IndexOf(name)
        if not idx or not Weather.Set(idx) then log("weather sweep: cannot set %s", tostring(name)) return step() end
        ExecuteInGameThreadAfterFrames(Config.WeatherSettleFrames, function()
            if gen ~= abortGen then return end
            local sum, n = 0, 0
            local function once()
                Measure(function(ms)
                    if gen ~= abortGen then return end
                    sum, n = sum + ms, n + 1
                    if n < Config.WeatherRounds then return once() end
                    results[#results + 1] = { name = name, ms = sum / n }
                    log("weather %s: %.2f ms (%.1f fps)", name, sum / n, 1000 * n / sum)
                    step()
                end)
            end
            once()
        end)
    end
    step()
end

-- F6: A/B-test engine switches. Each candidate alternates between its current value and the test value
-- for Config.ABRounds rounds each, and the average frame time of both is logged and written to a file.
local function ABTest()
    if abRunning or profiling then log("a test is already running") return end
    abRunning = true
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    -- Pseudo switches: "mod:paused" pauses SNMAS_Perf's per-frame loop to measure what it costs.
    -- "mod:hideWidgets" hides every WidgetComponent (NPC health bars and nameplates).
    -- "mod:ghostFog" is the F4 ghost effect.
    local hidden = nil
    local function get(name)
        if name == "mod:paused" then return C.GetFlag(C.Flags.PerfPaused) and 1 or 0 end
        if name == "mod:hideWidgets" then return hidden and 1 or 0 end
        if name == "mod:ghostFog" then return GhostEffectOn() and 1 or 0 end
        -- Read as a float so values like 0.0001 are saved and restored exactly.
        return try(function() return KSL:GetConsoleVariableFloatValue(name) end)
    end
    local function set(name, v)
        if name == "mod:paused" then C.SetFlag(C.Flags.PerfPaused, v == 1) return end
        if name == "mod:ghostFog" then SetGhostEffect(v == 1) return end
        if name == "mod:hideWidgets" then
            if v == 1 and not hidden then
                hidden = {}
                for _, w in ipairs(FindAllOf(N.WidgetComponentClass.name) or {}) do
                    if w:IsValid() and try(function() return w:IsVisible() end) then
                        pcall(function() w:SetVisibility(false, false) end)
                        hidden[#hidden + 1] = w
                    end
                end
            elseif v == 0 and hidden then
                for _, w in ipairs(hidden) do
                    if w:IsValid() then pcall(function() w:SetVisibility(true, false) end) end
                end
                hidden = nil
            end
            return
        end
        try(function() KSL:ExecuteConsoleCommand(world, string.format("%s %g", name, v), pc) end)
    end
    local results, ci = {}, 0
    local gen, cur = abortGen, nil
    abortCleanup = function()
        if cur then set(cur.name, cur.base) end
        if Config.ABWeather then Weather.Restore() end
    end
    local cands = Config.ABCandidates
    local weatherNote = "unchanged"
    if Config.ABWeather then
        local idx = Weather.IndexOf(Config.ABWeather)
        if idx and Weather.Set(idx) then weatherNote = Config.ABWeather .. " (set by the test)"
        else log("A/B: cannot set weather %s", tostring(Config.ABWeather)) end
    else
        local cur = Weather.Get()
        if cur ~= nil then weatherNote = (Weather.Names[cur] or tostring(cur)) .. " (current)" end
    end

    local function finish()
        local path = string.format("%s/perfprobe-ab-%d.tsv", ROOT, os.time())
        local f = io.open(path, "w")
        if f then
            log("A/B weather: %s", weatherNote)
            f:write("# weather: " .. weatherNote .. "\n")
            f:write("cvar\tbase\ttest\tbase_ms\ttest_ms\tdelta_ms\n")
            for _, r in ipairs(results) do
                f:write(string.format("%s\t%g\t%g\t%.2f\t%.2f\t%+.2f\n", r.name, r.base, r.test, r.baseMs, r.testMs, r.testMs - r.baseMs))
            end
            f:close()
        end
        abortCleanup = nil
        if Config.ABWeather then Weather.Restore() end
        abRunning = false
        C.ShowMessage("A/B test done", C.Colors.Green)
        log("A/B results written to %s", path)
    end

    local nextCand
    nextCand = function()
        if gen ~= abortGen then return end
        ci = ci + 1
        local c = cands[ci]
        if not c then return finish() end
        local name, test = c[1], c[2]
        local base = get(name)
        if base == nil then log("A/B %s: not readable, skipped", name) return nextCand() end
        if base == test then log("A/B %s: already %g, skipped", name, test) return nextCand() end
        cur = { name = name, base = base }
        local sum = { [false] = 0, [true] = 0 }
        local round = 0
        local function measureRound()
            if gen ~= abortGen then return end
            round = round + 1
            if round > Config.ABRounds * 2 then
                set(name, base)
                cur = nil
                local r = { name = name, base = base, test = test,
                            baseMs = sum[false] / Config.ABRounds, testMs = sum[true] / Config.ABRounds }
                results[#results + 1] = r
                log("A/B %s %g -> %g: %.2f ms -> %.2f ms (%+.2f)", name, base, test, r.baseMs, r.testMs, r.testMs - r.baseMs)
                ExecuteInGameThreadAfterFrames(Config.SettleFrames, nextCand)
                return
            end
            local useTest = round % 2 == 0
            set(name, useTest and test or base)
            ExecuteInGameThreadAfterFrames(Config.SettleFrames, function()
                Measure(function(ms)
                    if gen ~= abortGen then return end
                    sum[useTest] = sum[useTest] + ms
                    measureRound()
                end)
            end)
        end
        measureRound()
    end

    C.ShowMessage(string.format("A/B test running, stand still about %d s", #cands * Config.ABRounds * 5), C.Colors.Yellow)
    ExecuteInGameThreadAfterFrames(Config.ABWeather and Config.WeatherSettleFrames or 1, nextCand)
end

pcall(function()
    RegisterLoadMapPreHook(function()
        if not abortCleanup then return end
        pcall(abortCleanup)
        abortCleanup, abRunning = nil, false
        abortGen = abortGen + 1
        log("aborted by map load")
    end)
end)

-- Time of day sweep: weather pinned to Clear, then each hour in Config.TimeSweepHours in rising order, so the
-- clock never wraps past midnight. Stand still. The original time and weather come back at the end.
local function TimeSweep()
    if abRunning or profiling then log("a test is already running") return end
    if not Config.TimeProperty then log("time sweep: Config.TimeProperty is not set") return end
    local orig = TimeOfDay.Get()
    if orig == nil then log("time sweep: cannot read the clock %s", tostring(Config.TimeProperty)) return end
    abRunning = true
    local gen = abortGen
    abortCleanup = function() TimeOfDay.Restore() Weather.Restore() end
    local weatherSet = Weather.Get() ~= nil and Weather.Set(0)
    local results, i = {}, 0
    local function finish()
        abortCleanup = nil
        TimeOfDay.Restore()
        Weather.Restore()
        local path = string.format("%s/perfprobe-time-%d.tsv", ROOT, os.time())
        local f = io.open(path, "w")
        if f then
            f:write(string.format("# original time: %.4f, weather pinned: %s\n", orig, tostring(weatherSet)))
            f:write("hour\tms\tfps\n")
            for _, r in ipairs(results) do f:write(string.format("%g\t%.2f\t%.1f\n", r.hour, r.ms, 1000 / r.ms)) end
            f:close()
        end
        abRunning = false
        C.ShowMessage("Time sweep done", C.Colors.Green)
        log("time sweep written to %s", path)
    end
    local function step()
        if gen ~= abortGen then return end
        i = i + 1
        local hour = Config.TimeSweepHours[i]
        if not hour then return finish() end
        if not TimeOfDay.Set(hour * Config.TimeUnitsPerHour) then log("time sweep: cannot set %g", hour) return step() end
        ExecuteInGameThreadAfterFrames(Config.WeatherSettleFrames, function()
            if gen ~= abortGen then return end
            local sum, n = 0, 0
            local function once()
                Measure(function(ms)
                    if gen ~= abortGen then return end
                    sum, n = sum + ms, n + 1
                    if n < Config.WeatherRounds then return once() end
                    results[#results + 1] = { hour = hour, ms = sum / n }
                    log("hour %g: %.2f ms (%.1f fps)", hour, sum / n, 1000 * n / sum)
                    step()
                end)
            end
            once()
        end)
    end
    ExecuteInGameThreadAfterFrames(Config.WeatherSettleFrames, step)
end

-- Growth probe: object counts over time, to find what grows while FPS drifts.
local probePrev = {}
local function GrowthProbe()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local fn = N.HealthTimerFunction.name
    local names, parts = {}, {}
    for k in pairs(Config.GrowthProbeClasses) do names[#names + 1] = k end
    table.sort(names)
    for _, name in ipairs(names) do
        local list = FindAllOf(name) or {}
        parts[#parts + 1] = string.format("%s=%d", name, #list)
        if name == N.HealthbarClass.name then
            local active = 0
            for _, w in ipairs(list) do
                if w:IsValid() and try(function() return KSL:K2_IsTimerActive(w, fn) end) then active = active + 1 end
            end
            parts[#parts + 1] = string.format("healthTimerActive=%d", active)
        end
    end
    local t = try(function()
        local m = FindFirstOf(N.TimeManager.name)
        return m and m[Config.ProbeTimeProperty]
    end)
    parts[#parts + 1] = string.format("clock=%s", type(t) == "number" and string.format("%.2f", t) or "unknown")
    log("growth: %s", table.concat(parts, " "))
    -- SNMAS_Perf publishes its tracked count per class. Only the classes that changed are logged.
    local changed, seen = {}, {}
    for k, v in C.LoadShared("SNMAS.perf.classcounts"):gmatch("([^=;]+)=(%d+);") do
        v = tonumber(v)
        seen[k] = true
        if probePrev[k] ~= nil and probePrev[k] ~= v then changed[#changed + 1] = string.format("%s %d->%d", k, probePrev[k], v) end
        probePrev[k] = v
    end
    table.sort(changed)
    if #changed > 0 then log("growth: tracked by SNMAS_Perf changed: %s", table.concat(changed, ", ")) end
end
if Config.GrowthProbe then LoopInGameThreadWithDelay(Config.GrowthProbeSeconds * 1000, GrowthProbe) end

-- Real key presses come through C.Keys, only when Config.Hotkeys is set. The poll below also sees the TestDriver's fake
-- keys, so a press is acted on once: on the rising edge, and never twice within HotkeyDedupeSeconds.
local hotkeys = { F3 = TimeSweep, F4 = ToggleGhostEffect, F5 = WeatherSweep, F6 = ABTest, F7 = Profile, F8 = Dump }
local lastFired, wasDown = {}, {}
local function Fire(name)
    local now = os.clock()
    if lastFired[name] and now - lastFired[name] < Config.HotkeyDedupeSeconds then return end
    lastFired[name] = now
    local ok, err = pcall(hotkeys[name])
    if not ok then log("error: %s", tostring(err)) end
end
local hotkeyLabels = { F3 = "time sweep", F4 = "ghost effect", F5 = "weather sweep", F6 = "A/B test", F7 = "class profile", F8 = "dump" }
if Config.Hotkeys then
    for name in pairs(hotkeys) do
        C.Keys.Claim({
            mod = "SNMAS_Diagnostics", id = name, label = "diagnostics " .. hotkeyLabels[name], default = name, configured = name,
            configName = "Hotkeys", dedupe = Config.HotkeyDedupeSeconds, onPress = function() Fire(name) end,
        })
    end
end
local function FakeKeyDown(name)
    for k in C.LoadShared(C.Flags.TestKeys):gmatch("[^,]+") do
        if k == name then return true end
    end
    return false
end
LoopInGameThreadWithDelay(100, function()
    local pc = UEHelpers.GetPlayerController()
    for name in pairs(hotkeys) do
        local down = Config.Hotkeys and C.KeyDown(pc, name) or FakeKeyDown(name)
        if down and not wasDown[name] then Fire(name) end
        wasDown[name] = down
    end
end)

log("loaded from %s (F8 dump, F7 profile classes, F6 A/B switches, F4 ghost effect)", ROOT)
