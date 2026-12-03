-- SNMAS_Perf: F9 turns every optimization on or off. Distance-based tick throttling, engine threading
-- switches, streaming budgets, a frame cap and cheaper ghost mode. Turning on and off is spread over
-- frames, so the toggle itself does not hitch.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Perf")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

local opt = {
    on = false, owners = {}, ownerByAddr = {}, seen = {}, count = 0, cursor = 1, pawn = nil,
    classes = {}, scanQueue = {}, pending = nil, restoreQueue = nil,
    hitches = 0, hitchesAfterScan = 0, scannedLastFrame = false,
    rescanIdx = 0, lastRescan = 0, passes = 0, maxStepMs = 0, lastReport = 0, findMs = 0,
}

-- A hot reload wipes this Lua state but not the engine objects it changed. Shared variables survive a
-- reload, so originals that cannot be inferred live there. Tick intervals can be inferred: every managed
-- class ships at 0, so a value matching one this mod sets means the original was 0.
-- The PerfProbe names are kept from the mod's earlier name, so state from a running PerfProbe carries over.
local uroSaved = {}
for k, u, v in C.LoadShared("PerfProbe.uro"):gmatch("(%d+)=(%d),(%d+);") do uroSaved[tonumber(k)] = { u == "1", tonumber(v) } end
-- Objects this mod stopped ticking. After a reload they read as disabled, but they were enabled originally.
local offSaved = {}
for k in C.LoadShared("PerfProbe.off"):gmatch("(%d+);") do offSaved[tonumber(k)] = true end
local uroDirty, uroSavedAt = false, 0
local function PersistURO()
    local parts = {}
    for k, t in pairs(uroSaved) do parts[#parts + 1] = string.format("%d=%d,%d;", k, t[1] and 1 or 0, t[2]) end
    C.SaveShared("PerfProbe.uro", table.concat(parts))
    parts = {}
    for k in pairs(offSaved) do parts[#parts + 1] = string.format("%d;", k) end
    C.SaveShared("PerfProbe.off", table.concat(parts))
    uroDirty = false
end

local ownIntervals = {}
for _, b in ipairs(Config.DistanceBands) do ownIntervals[#ownIntervals + 1] = b[2] end
for _, cap in pairs(Config.ComponentRules) do ownIntervals[#ownIntervals + 1] = cap end
for _, cap in pairs(Config.ActorRules) do ownIntervals[#ownIntervals + 1] = cap end
for _, r in pairs(Config.StopTickBeyond) do
    if r.visibleInterval then ownIntervals[#ownIntervals + 1] = r.visibleInterval end
end
local function SetByUs(iv)
    -- The engine stores intervals as 32-bit floats, so compare with a tolerance.
    for _, v in ipairs(ownIntervals) do if math.abs(iv - v) < 1e-4 then return true end end
    return false
end

local function IntervalFor(dist, cap)
    local iv = 0
    for _, b in ipairs(Config.DistanceBands) do
        if dist >= b[1] then iv = b[2] end
    end
    if cap and iv > cap then iv = cap end
    return iv
end

-- Objects are grouped under their owning actor, so one distance check covers all of an NPC's components.
local function Track(o, mc, pawn, pc)
    local addr = o:GetAddress()
    if opt.seen[addr] then return end
    opt.seen[addr] = true
    local owner = mc.kind == "actor" and o or try(function() return o:GetOwner() end)
    -- Component templates inside Blueprint classes have no owning actor.
    if not owner or not owner:IsValid() or C.OwnedByPlayer(owner, pawn, pc) then return end
    local oc = try(C.ShortClass, owner)
    if oc == N.PlayerPawnClass.name or oc == C.GhostClass then return end
    local orig = mc.kind == "actor" and try(function() return o:GetActorTickInterval() end)
                                     or try(function() return o:GetComponentTickInterval() end)
    local cur = orig or 0
    if SetByUs(cur) then orig = 0 end
    local e = { obj = o, addr = addr, kind = mc.kind, cap = mc.cap, orig = orig or 0, cur = cur,
                off = offSaved[addr] or false, offBeyond = Config.StopTickBeyond[mc.name],
                localOnly = Config.LocalOnlyClasses[mc.name] }
    if Config.SkeletalMeshURO and mc.name == N.SkeletalMeshClass.name then
        local uro, vis
        if uroSaved[addr] then
            uro, vis = uroSaved[addr][1], uroSaved[addr][2]
        else
            uro = try(function() return o.bEnableUpdateRateOptimizations end)
            vis = try(function() return o.VisibilityBasedAnimTickOption end)
            if uro ~= nil and vis ~= nil then
                uroSaved[addr] = { uro, vis }
                uroDirty = true
            end
        end
        if uro ~= nil and vis ~= nil then
            e.uro, e.vis = uro, vis
            pcall(function()
                o.bEnableUpdateRateOptimizations = true
                o.VisibilityBasedAnimTickOption = Config.VisibilityBasedAnimTickOption
            end)
        end
    end
    local oaddr = owner:GetAddress()
    local rec = opt.ownerByAddr[oaddr]
    if not rec then
        rec = { owner = owner, addr = oaddr, items = {} }
        opt.ownerByAddr[oaddr] = rec
        opt.owners[#opt.owners + 1] = rec
    end
    rec.items[#rec.items + 1] = e
    opt.count = opt.count + 1
end

local function SetInterval(e, iv)
    if e.kind == "actor" then
        pcall(e.obj.SetActorTickInterval, e.obj, iv)
    else
        pcall(e.obj.SetComponentTickInterval, e.obj, iv)
    end
    e.cur = iv
end

local function SetOff(e, off)
    pcall(C.SetTickEnabled, e.kind, e.obj, not off)
    if off ~= e.off then
        e.off = off
        offSaved[e.addr] = off or nil
        uroDirty = true
    end
end

local function Restore(e)
    if not e.obj:IsValid() then return end
    if e.off then SetOff(e, false) end
    if e.cur ~= e.orig then SetInterval(e, e.orig) end
    if e.uro ~= nil then
        pcall(function()
            e.obj.bEnableUpdateRateOptimizations = e.uro
            e.obj.VisibilityBasedAnimTickOption = e.vis
        end)
        uroSaved[e.addr] = nil
        uroDirty = true
    end
end

-- Lua-only work, no engine calls, so it is cheap even for thousands of entries.
local function Compact()
    local keep, byAddr, n = {}, {}, 0
    for _, rec in ipairs(opt.owners) do
        if not rec.dead then
            local items = {}
            for _, e in ipairs(rec.items) do
                if not e.dead then items[#items + 1] = e else opt.seen[e.addr] = nil end
            end
            if #items > 0 then
                rec.items = items
                keep[#keep + 1] = rec
                byAddr[rec.addr] = rec
                n = n + #items
            end
        else
            for _, e in ipairs(rec.items) do opt.seen[e.addr] = nil end
        end
    end
    opt.owners, opt.ownerByAddr, opt.count = keep, byAddr, n
end

local function ResetTracking()
    opt.owners, opt.ownerByAddr, opt.seen, opt.count = {}, {}, {}, 0
    opt.cursor, opt.pending, opt.pawn = 1, nil, nil
    opt.scanQueue = {}
    for i, mc in ipairs(opt.classes) do opt.scanQueue[i] = mc end
end

-- Defined further down, next to the toggle code. Declared here because Step calls it.
local OnNewPawn

local function MenuSettings()
    local list = {}
    if Config.MenuFrameCap and Config.MenuFrameCap > 0 then
        list[#list + 1] = { N.FrameCapCVar.name, Config.MenuFrameCap }
    end
    if Config.MenuScreenPercentage then
        list[#list + 1] = { N.ScreenPercentageCVar.name, Config.MenuScreenPercentage }
    end
    return list
end

-- Saved values are read live, so a cap F9 set earlier (FrameCap) is what comes back on leaving the menu.
local function SetMenu(inMenu)
    if inMenu == opt.inMenu then return end
    opt.inMenu = inMenu
    log("main menu map %s", inMenu and "up, limiting frame rate" or "left, settings restored")
    local list = MenuSettings()
    if #list == 0 and inMenu then return end
    C.SetCVars(inMenu and list or { { N.FrameCapCVar.name, 0 }, { N.ScreenPercentageCVar.name, 0 } }, inMenu, "SNMAS.menu")
end

local function IsMenuMap(name)
    if type(name) ~= "string" then return false end
    for _, m in ipairs(Config.MenuMaps) do
        if name:find(m, 1, true) then return true end
    end
    return false
end

local function CheckMenu()
    opt.menuCheck = (opt.menuCheck or 0) + 1
    if opt.menuCheck < Config.MenuCheckFrames then return end
    opt.menuCheck = 0
    SetMenu(IsMenuMap(try(function() return UEHelpers.GetWorld():GetFullName() end)))
end

-- Other players' pawns, found again every PlayerScanSeconds. A single player skips the search.
local function OtherPlayerLocations(pawn)
    local now = os.clock()
    if now - (opt.playerScan or -1e9) >= Config.PlayerScanSeconds then
        opt.playerScan = now
        opt.others = {}
        local gs = try(function() return UEHelpers.GetGameStateBase() end)
        local n = gs and try(function() return #gs.PlayerArray end)
        if n == nil or n > 1 then
            for _, o in ipairs(FindAllOf(N.PlayerPawnClass.name) or {}) do
                if o:IsValid() and o:GetAddress() ~= pawn:GetAddress() and not tostring(try(function() return o:GetFName():ToString() end)):find("Default__", 1, true) then
                    opt.others[#opt.others + 1] = o
                end
            end
        end
    end
    local locs = {}
    for _, o in ipairs(opt.others or {}) do
        if o:IsValid() then
            local ok, l = pcall(o.K2_GetActorLocation, o)
            if ok and l then locs[#locs + 1] = { l.X, l.Y, l.Z } end
        end
    end
    return locs
end

local function Step()
    local t0 = os.clock()

    local q = opt.restoreQueue
    if q then
        local stop = math.min(#q, q.i + Config.MaxRestorePerFrame - 1)
        for i = q.i, stop do Restore(q[i]) end
        q.i = stop + 1
        if q.i > #q then opt.restoreQueue = nil end
    end
    if uroDirty and (os.clock() - uroSavedAt > 5 or not opt.on) then
        uroSavedAt = os.clock()
        PersistURO()
    end

    -- SNMAS_Diagnostics pauses this loop to measure what it costs.
    opt.paused = C.GetFlag(C.Flags.PerfPaused)
    if not opt.on or opt.paused then return end

    CheckMenu()

    -- The world delta of this frame is the length of the previous one, so a scan shows up one frame late.
    local okd, dt = pcall(function() return UEHelpers.GetGameplayStatics():GetWorldDeltaSeconds(UEHelpers.GetWorld()) end)
    if okd and dt and dt * 1000 > Config.HitchMs then
        opt.hitches = opt.hitches + 1
        if opt.scannedLastFrame then opt.hitchesAfterScan = opt.hitchesAfterScan + 1 end
    end
    opt.scannedLastFrame = false

    -- Dying swaps the player to a ghost pawn while the body stays valid, so check which pawn is controlled
    -- every PawnCheckFrames frames instead of only when the old one goes away.
    opt.pawnCheck = (opt.pawnCheck or 0) + 1
    local pawn = opt.pawn
    if not (pawn and pawn:IsValid()) or opt.pawnCheck >= Config.PawnCheckFrames then
        opt.pawnCheck = 0
        local current = C.PlayerObjects()
        if current and (not (pawn and pawn:IsValid()) or current:GetAddress() ~= pawn:GetAddress()) then
            pcall(OnNewPawn, current)
        end
        pawn = current
        opt.pawn = pawn
        if not pawn then return end
    end

    -- Scanning a class is spread over frames too: FindAllOf once, then a fixed number of objects per frame.
    if not opt.pending and #opt.scanQueue > 0 then
        local mc = table.remove(opt.scanQueue, 1)
        local f0 = os.clock()
        opt.pending = { mc = mc, objs = FindAllOf(mc.name) or {}, i = 1 }
        opt.scannedLastFrame = true
        opt.findMs = math.max(opt.findMs, (os.clock() - f0) * 1000)
    end
    local p = opt.pending
    if p then
        local _, pc = C.PlayerObjects()
        local stop = math.min(#p.objs, p.i + Config.MaxRescanPerFrame - 1)
        for i = p.i, stop do
            local o = p.objs[i]
            if o:IsValid() then Track(o, p.mc, pawn, pc) end
        end
        p.i = stop + 1
        if p.i > #p.objs then
            opt.pending = nil
            if uroDirty then PersistURO() end
        end
    end

    local okp, ploc = pcall(pawn.K2_GetActorLocation, pawn)
    if not okp or not ploc then return end
    local px, py, pz = ploc.X, ploc.Y, ploc.Z
    local locs = OtherPlayerLocations(pawn)

    -- os.clock under Wine ticks in whole milliseconds, so the count limit is what actually bounds a step.
    local owners = opt.owners
    local limit = math.min(#owners, Config.MaxActorsPerFrame)
    local visited = 0
    while visited < limit do
        if opt.cursor > #owners then
            opt.cursor = 1
            opt.passes = opt.passes + 1
            Compact()
            owners = opt.owners
            if #owners == 0 then break end
        end
        local rec = owners[opt.cursor]
        opt.cursor = opt.cursor + 1
        visited = visited + 1
        -- Each call into the engine costs far more than Lua math, so owner positions are cached. Owners that
        -- moved since the last look are read every pass, the rest every StaticRecheckPasses passes.
        -- Fixes a crash: a killed NPC is freed at the next garbage collection, and calling into a freed actor
        -- crashes the game outright, past pcall. Check the owner before every call into it.
        local ok, d = rec.owner:IsValid(), nil
        if ok and (not rec.loc or rec.moving or opt.passes - rec.locPass >= Config.StaticRecheckPasses) then
            local okl, l = pcall(rec.owner.K2_GetActorLocation, rec.owner)
            if okl and l then
                local x, y, z = l.X, l.Y, l.Z
                if rec.loc then
                    rec.moving = math.abs(x - rec.loc[1]) + math.abs(y - rec.loc[2]) + math.abs(z - rec.loc[3]) > 10
                end
                rec.loc, rec.locPass = { x, y, z }, opt.passes
            else
                ok = false
            end
        end
        if ok then
            local dx, dy, dz = rec.loc[1] - px, rec.loc[2] - py, rec.loc[3] - pz
            d = math.sqrt(dx * dx + dy * dy + dz * dz)
        end
        if ok and d then
            -- Nearest of all players, for what the server or a guest might be standing next to.
            local dn = d
            for _, l in ipairs(locs) do
                local ex, ey, ez = rec.loc[1] - l[1], rec.loc[2] - l[2], rec.loc[3] - l[3]
                dn = math.min(dn, math.sqrt(ex * ex + ey * ey + ez * ez))
            end
            for _, e in ipairs(rec.items) do
                local d = e.localOnly and d or dn
                if not e.obj:IsValid() then
                    e.dead = true
                elseif e.offBeyond and d >= e.offBeyond.distance then
                    -- Far but on screen: keep animating at a low rate. Far and not drawn recently: stop.
                    local ok2, seen = false, false
                    if e.offBeyond.visibleInterval and d < e.offBeyond.maxVisibleDistance then
                        ok2, seen = pcall(e.obj.WasRecentlyRendered, e.obj, e.offBeyond.renderedWithin)
                    end
                    if ok2 and seen then
                        if e.off then SetOff(e, false) end
                        local want = math.max(e.orig, e.offBeyond.visibleInterval)
                        if want ~= e.cur then SetInterval(e, want) end
                    elseif not e.off or opt.passes - (e.offPass or 0) >= Config.ReassertOffPasses then
                        -- Set again every few passes, because the game re-enables ticking when it reactivates an effect.
                        SetOff(e, true)
                        e.offPass = opt.passes
                    end
                else
                    if e.off then SetOff(e, false) end
                    local want = d < Config.NearDistance and e.orig or math.max(e.orig, IntervalFor(d, e.cap))
                    if want ~= e.cur then SetInterval(e, want) end
                end
            end
        else
            for _, e in ipairs(rec.items) do Restore(e) end
            rec.dead = true
        end
    end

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
        local hist = {}
        for _, rec in ipairs(opt.owners) do
            for _, e in ipairs(rec.items) do
                local k = e.off and "off" or string.format("%.3fs", e.cur)
                hist[k] = (hist[k] or 0) + 1
            end
        end
        local parts = {}
        for k, v in pairs(hist) do parts[#parts + 1] = k .. "=" .. v end
        table.sort(parts)
        log("throttle: %d objects on %d actors, %d passes, worst step %.2f ms, worst FindAllOf %.1f ms, frames over %d ms: %d (%d right after a scan), intervals %s",
            opt.count, #opt.owners, opt.passes, opt.maxStepMs, opt.findMs, Config.HitchMs, opt.hitches, opt.hitchesAfterScan, table.concat(parts, " "))
        opt.maxStepMs, opt.findMs, opt.hitches, opt.hitchesAfterScan = 0, 0, 0, 0
    end
end

-- Ghost mode adds a point light that follows the player. A shadow-casting point light renders the scene six
-- more times per frame, so its shadows are turned off. Values are logged to see what else the ghost costs.
OnNewPawn = function(pawn)
    local name = C.ShortClass(pawn)
    log("player pawn is now %s", name)
    if name ~= C.GhostClass then return end
    local light = C.FindComponent(pawn, N.GhostPointLight.name)
    if light and light:IsValid() then
        log("ghost light: CastShadows=%s Intensity=%s AttenuationRadius=%s",
            tostring(try(function() return light.CastShadows end)), tostring(try(function() return light.Intensity end)),
            tostring(try(function() return light.AttenuationRadius end)))
        if Config.GhostLightShadows == false then
            pcall(function() light:SetCastShadows(false) end)
            log("ghost light shadows off")
        end
    end
    local pp = C.FindComponent(pawn, C.Names.GhostPostProcess.name)
    if pp and pp:IsValid() then
        log("ghost post process: BlendWeight=%s bUnbound=%s", tostring(try(function() return pp.BlendWeight end)),
            tostring(try(function() return pp.bUnbound end)))
        if Config.GhostPostProcessWeight then
            pcall(function() pp.BlendWeight = Config.GhostPostProcessWeight end)
            log("ghost post process weight set to %s", tostring(Config.GhostPostProcessWeight))
        end
    end
end

-- The preset's settings, plus the resolution scale. Layered: performance includes balanced.
local function GpuSettings(all)
    local list = {}
    local function add(entries) for _, e in ipairs(entries or {}) do list[#list + 1] = e end end
    local preset = Config.GpuPreset
    if all or preset == "balanced" or preset == "performance" then add(Config.GpuPresets.balanced) end
    if all or preset == "performance" then add(Config.GpuPresets.performance) end
    if preset and not (preset == "balanced" or preset == "performance") then
        log("unknown GpuPreset %s, use balanced or performance", tostring(preset))
    end
    if all or Config.ScreenPercentage then
        list[#list + 1] = { N.ScreenPercentageCVar.name, Config.ScreenPercentage or 0 }
    end
    -- Listed twice, the later value wins and the first saved original is kept.
    local shadow = Config.ShadowPreset
    if all then
        add(Config.ShadowPresets.balanced) add(Config.ShadowPresets.fast)
    elseif shadow == "balanced" or shadow == "fast" then
        add(Config.ShadowPresets[shadow])
    elseif shadow and shadow ~= "game" then
        log("unknown ShadowPreset %s, use game, balanced or fast", tostring(shadow))
    end
    return list
end

-- Streaming budgets only go up, so a higher value the player set in Engine.ini is not lowered.
local function RaisedOnly(list)
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local out = {}
    for _, e in ipairs(list) do
        local cur = try(function() return KSL:GetConsoleVariableFloatValue(e[1]) end)
        out[#out + 1] = { e[1], (cur and cur > e[2]) and cur or e[2] }
    end
    return out
end

-- A client only throttles what changes its own picture. The host and a solo player throttle everything.
local function BuildClasses()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local server = try(function() return KSL:IsServer(UEHelpers.GetWorld()) end)
    local client = server == false
    if client ~= opt.client then log("playing as %s", client and "a client, throttling local-only classes" or "the host or solo") end
    opt.client = client
    opt.classes = {}
    local function add(kind, rules)
        for k, cap in pairs(rules) do
            if not client or Config.LocalOnlyClasses[k] then
                opt.classes[#opt.classes + 1] = { kind = kind, name = k, cap = cap }
            end
        end
    end
    add("actor", Config.ActorRules)
    add("comp", Config.ComponentRules)
end

local function SetAll(on)
    if C.GetFlag(C.Flags.ProfileRunning) then log("F7 profile still running, press F9 after it finishes") return end
    if on == opt.on then return end
    if on then
        -- A restore still in progress must finish first, or it would undo the new settings.
        if opt.restoreQueue then
            local q = opt.restoreQueue
            for i = q.i, #q do Restore(q[i]) end
            opt.restoreQueue = nil
        end
        BuildClasses()
        ResetTracking()
        opt.passes, opt.lastRescan, opt.lastReport = 0, os.clock(), 0
        C.SetCVars(Config.ThreadingCVars, true, "PerfProbe.cvars")
        C.SetCVars(RaisedOnly(Config.StreamingCVars), true, "PerfProbe.floats")
        if Config.FrameCap and Config.FrameCap > 0 then
            C.SetCVars({ { N.FrameCapCVar.name, Config.FrameCap } }, true, "PerfProbe.floats")
        end
        if Config.IncludeParallelAnim then C.SetCVars(Config.RiskyCVars, true, "PerfProbe.cvars") end
        C.SetCVars(GpuSettings(), true, "SNMAS.gpu")
        opt.on = true
        C.ShowMessage("Performance mod ON", C.Colors.Green)
    else
        SetMenu(false)
        opt.on = false
        local q = { i = 1 }
        for _, rec in ipairs(opt.owners) do
            for _, e in ipairs(rec.items) do q[#q + 1] = e end
        end
        opt.restoreQueue = q
        ResetTracking()
        C.SetCVars(Config.ThreadingCVars, false, "PerfProbe.cvars")
        C.SetCVars(Config.StreamingCVars, false, "PerfProbe.floats")
        -- Restores a cap set earlier even if FrameCap was turned off since. Without a saved value it does nothing.
        C.SetCVars({ { N.FrameCapCVar.name, 0 } }, false, "PerfProbe.floats")
        C.SetCVars(Config.RiskyCVars, false, "PerfProbe.cvars")
        -- Restores values set earlier even if GpuPreset was changed since. Without saved values it does nothing.
        C.SetCVars(GpuSettings(true), false, "SNMAS.gpu")
        C.ShowMessage("Performance mod OFF", C.Colors.Red)
    end
end

-- A new map destroys the tracked objects, so start tracking from scratch.
pcall(function()
    RegisterLoadMapPostHook(function()
        if opt.on then BuildClasses() ResetTracking() end
    end)
end)

LoopInGameThreadAfterFrames(1, Step)

local function LogStreamingSettings()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    for _, name in ipairs(Config.ReportCVars) do
        log("setting %s = %s", name, tostring(try(function() return KSL:GetConsoleVariableFloatValue(name) end)))
    end
    local world = UEHelpers.GetWorld()
    log("net mode: standalone=%s server=%s", tostring(try(function() return KSL:IsStandalone(world) end)),
        tostring(try(function() return KSL:IsServer(world) end)))
end

-- Turn on once a player controller exists (the main menu has one), so the toggle message has somewhere to show.
if Config.StartEnabled then
    local started = false
    LoopInGameThreadWithDelay(1000, function()
        if started then return end
        local pc = UEHelpers.GetPlayerController()
        if pc and pc:IsValid() then
            started = true
            LogStreamingSettings()
            SetAll(true)
        end
    end)
end

-- RegisterKeyBind only sees real keys. The poll also sees the test driver's fake keys, and a press counts once:
-- on the rising edge, and never twice within HotkeyDedupeSeconds.
local lastF9, f9WasDown = nil, false
local function PressF9()
    local now = os.clock()
    if lastF9 and now - lastF9 < Config.HotkeyDedupeSeconds then return end
    lastF9 = now
    local ok, err = pcall(SetAll, not opt.on)
    if not ok then log("error: %s", tostring(err)) end
end
if Config.ToggleKey and Key[Config.ToggleKey] then RegisterKeyBind(Key[Config.ToggleKey], C.OnGameThread(PressF9)) end
LoopInGameThreadWithDelay(100, function()
    local down = Config.ToggleKey and C.KeyDown(UEHelpers.GetPlayerController(), Config.ToggleKey)
    if down and not f9WasDown then PressF9() end
    f9WasDown = down
end)

-- Thousands of short-lived object wrappers make full garbage collections pause the game.
collectgarbage("generational")

log("loaded from %s (%s toggle all)", ROOT, Config.ToggleKey or "no key")
