-- SNMAS_Perf: F9 turns every optimization on or off. Distance-based tick throttling, engine threading
-- switches, streaming budgets, a frame cap and cheaper ghost mode. Turning on and off is spread over
-- frames, so the toggle itself does not hitch.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_Perf")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

if Config.FarWidgetTick then
    Config.ComponentRules[N.WidgetComponentClass.name] = Config.FarWidgetInterval
    Config.LocalOnlyClasses[N.WidgetComponentClass.name] = true
end

local NpcSim, NavWalk
local opt = {
    playerAddrs = {}, netCur = {}, netObjByAddr = {},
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
if Config.NearTickRate then ownIntervals[#ownIntervals + 1] = 1 / Config.NearTickRate end
if Config.CoopRemoteTickRate then ownIntervals[#ownIntervals + 1] = 1 / Config.CoopRemoteTickRate end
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
    if not owner or not owner:IsValid() then return end
    -- Never touch anything a player is: pawns, ghosts, controllers, and any pawn the player list named.
    local function IsPlayer(a)
        if C.OwnedByPlayer(a, pawn, pc) then return true end
        local ac = try(C.ShortClass, a)
        return ac == N.PlayerPawnClass.name or ac == C.GhostClass or (ac and ac:find("PlayerController", 1, true))
            or opt.playerAddrs[a:GetAddress()] or false
    end
    if IsPlayer(owner) then return end
    -- An AI controller stays where it spawned (bAttachToPawn is false), so its path following and behavior tree
    -- components are banded by the pawn it drives. Banded by the controller, path following slowed next to the
    -- player while the pawn's movement ran every frame, and the pawn braked between requests: slow motion walking.
    local driven = try(function() return owner:K2_GetPawn() end)
    if driven and driven:IsValid() then
        if IsPlayer(driven) then return end
        owner = driven
    end
    local orig = mc.kind == "actor" and try(function() return o:GetActorTickInterval() end)
                                     or try(function() return o:GetComponentTickInterval() end)
    local cur = orig or 0
    if SetByUs(cur) then orig = 0 end
    local e = { obj = o, addr = addr, name = mc.name, kind = mc.kind, cap = mc.cap, orig = orig or 0, cur = cur,
                off = offSaved[addr] or false, offBeyond = Config.StopTickBeyond[mc.name],
                localOnly = Config.LocalOnlyClasses[mc.name] }
    if Config.SkeletalMeshURO and not opt.coop and mc.name == N.SkeletalMeshClass.name then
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

local function RearmHealthTimer(w, rate)
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local fn = N.HealthTimerFunction.name
    if not try(function() return KSL:K2_IsTimerActive(w, fn) end) then return end
    -- K2_SetTimer on the same object and function replaces the running timer. It makes a new handle, so the
    -- widget's own handle variable is updated, or its later ClearTimer would miss the new one.
    local ok, h = pcall(function() return KSL:K2_SetTimer(w, fn, rate, true, 0, 0) end)
    if ok and h then pcall(function() w.HealthChangeTimer = h end) end
end

local function SetHealthTimer(e, rate)
    local w = try(function() return e.obj:GetUserWidgetObject() end)
    if not (w and w:IsValid()) or try(C.ShortClass, w) ~= N.HealthbarClass.name then return end
    RearmHealthTimer(w, rate)
end

local function Restore(e)
    if not e.obj:IsValid() then return end
    if e.hbSlow then SetHealthTimer(e, Config.HealthBarGameInterval) e.hbSlow = false end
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
        local f0 = os.clock()
        opt.others = {}
        local gs = try(function() return UEHelpers.GetGameStateBase() end)
        local arr = gs and try(function() return gs.PlayerArray end)
        local n = arr and try(function() return #arr end)
        local mine = pawn:GetAddress()
        local function add(o)
            if o and o:IsValid() and o:GetAddress() ~= mine then opt.others[#opt.others + 1] = o end
        end
        if n ~= nil and n > 0 then
            -- Each player state knows its pawn, so no search through every object is needed.
            for k = 1, n do
                local ps = try(function() return arr[k] end)
                if ps and ps:IsValid() then
                    -- The server also knows each player's controller, which knows the pawn.
                    local p = try(function() return ps:GetPawn() end)
                        or try(function() return ps.PawnPrivate end)
                        or try(function() return ps:GetOwner():K2_GetPawn() end)
                    add(p)
                end
            end
            -- The list has more players than pawns found: search for them, but only every ScanFallbackSeconds.
            if #opt.others + 1 < n and now - (opt.lastFallback or -1e9) >= Config.ScanFallbackSeconds then
                opt.lastFallback = now
                for _, o in ipairs(FindAllOf(N.PlayerPawnClass.name) or {}) do
                    local seen = false
                    for _, e in ipairs(opt.others) do if e:GetAddress() == o:GetAddress() then seen = true end end
                    if not seen and not tostring(try(function() return o:GetFName():ToString() end)):find("Default__", 1, true) then add(o) end
                end
                opt.viaSearch = true
            end
        elseif n == nil then
            -- The player list cannot be read, so search for the pawns the slow way. Rare, because it costs a few ms.
            for _, o in ipairs(FindAllOf(N.PlayerPawnClass.name) or {}) do
                if o:IsValid() and not tostring(try(function() return o:GetFName():ToString() end)):find("Default__", 1, true) then add(o) end
            end
        end
        local known = { [mine] = true }
        local _, localPc = C.PlayerObjects()
        if localPc then known[localPc:GetAddress()] = true end
        for _, o in ipairs(opt.others) do
            known[o:GetAddress()] = true
            local c = try(function() return o:GetController() end)
            if c and c:IsValid() then known[c:GetAddress()] = true end
        end
        opt.playerAddrs = known
        opt.players = (n or 0)
        opt.scanMs = math.max(opt.scanMs or 0, (os.clock() - f0) * 1000)
    end
    local locs = {}
    for _, o in ipairs(opt.others or {}) do
        if o:IsValid() then
            local ok, l = pcall(o.K2_GetActorLocation, o)
            if ok and l then locs[#locs + 1] = { l.X, l.Y, l.Z } end
        end
    end
    opt.otherLocs = locs
    return locs
end

-- Solo, co-op host, or client. Changing mode moves the settings that only suit one player, and turns off the
-- skeletal mesh animation changes on a host with company, whose guest sees those meshes through the network.
local BuildClasses
local function RevertURO()
    for _, rec in ipairs(opt.owners) do
        for _, e in ipairs(rec.items) do
            if e.uro ~= nil and e.obj:IsValid() then
                pcall(function()
                    e.obj.bEnableUpdateRateOptimizations = e.uro
                    e.obj.VisibilityBasedAnimTickOption = e.vis
                end)
                uroSaved[e.addr] = nil
                e.uro = nil
                uroDirty = true
            end
        end
    end
end

local function UpdateMode(others)
    local mode = opt.client and "client" or ((others > 0 or (opt.players or 0) > 1) and "coop" or "solo")
    if mode == opt.mode then return end
    opt.mode = mode
    opt.coop = mode == "coop"
    log("mode is now %s", mode)
    C.SetCVars(Config.SoloOnlyCVars, mode == "solo", "SNMAS.solo")
    if opt.coop then RevertURO() end
    -- Which classes are tracked depends on the mode, so rebuild the list and search again.
    BuildClasses()
    -- Whatever the new class list no longer covers goes back to the game's values and stops being tracked.
    -- Going back to solo needs nothing here: BuildClasses lists the classes again and the search finds them.
    local managed = {}
    for _, mc in ipairs(opt.classes) do managed[mc.name] = true end
    for _, rec in ipairs(opt.owners) do
        for _, e in ipairs(rec.items) do
            if not managed[e.name] then Restore(e) e.dead = true end
        end
    end
    Compact()
    opt.pending = nil
    opt.scanQueue = {}
    for i, mc in ipairs(opt.classes) do opt.scanQueue[i] = mc end
end

-- Co-op host only, and off unless Config.NetUpdateByDistance is true. NPCs far from every player send fewer network
-- updates. The game's own values are kept in a shared variable too, so a reload cannot lose them.
local netSaved = {}
for k, f, m in C.LoadShared("PerfProbe.netfreq"):gmatch("(%d+)=([%d%.]+),([%d%.]+);") do netSaved[tonumber(k)] = { tonumber(f), tonumber(m) } end
local netDirty, netSavedAt = false, 0
local function PersistNet()
    local parts = {}
    for k, t in pairs(netSaved) do parts[#parts + 1] = string.format("%d=%g,%g;", k, t[1], t[2]) end
    C.SaveShared("PerfProbe.netfreq", table.concat(parts))
    netDirty = false
end

local function RestoreNetActor(addr, t, o)
    if o and o:IsValid() then
        pcall(function()
            o.NetUpdateFrequency = t[1]
            o.MinNetUpdateFrequency = t[2]
        end)
    end
    opt.netCur[addr] = nil
    opt.netObjByAddr[addr] = nil
    netSaved[addr] = nil
    netDirty = true
end

local function RestoreNet()
    for addr, o in pairs(opt.netObjByAddr) do
        if netSaved[addr] then RestoreNetActor(addr, netSaved[addr], o) end
    end
    if netDirty then PersistNet() end
end

local function NetUpdatePass(px, py, pz, locs)
    local want = Config.NetUpdateByDistance and opt.mode == "coop"
    if not want and next(netSaved) == nil then return end
    local now = os.clock()
    if not opt.netObjs or now - (opt.netScanAt or -1e9) >= Config.NetScanSeconds then
        opt.netScanAt = now
        opt.netObjs, opt.netCursor = {}, 1
        for name in pairs(Config.NetUpdateClasses) do
            for _, o in ipairs(FindAllOf(name) or {}) do opt.netObjs[#opt.netObjs + 1] = o end
        end
    end
    local list = opt.netObjs
    for _ = 1, math.min(#list, Config.NetActorsPerFrame) do
        if opt.netCursor > #list then opt.netCursor = 1 end
        local o = list[opt.netCursor]
        opt.netCursor = opt.netCursor + 1
        if o:IsValid() then
            local addr = o:GetAddress()
            local oc = try(C.ShortClass, o)
            if not opt.playerAddrs[addr] and oc ~= N.PlayerPawnClass.name and oc ~= C.GhostClass then
                if not want then
                    if netSaved[addr] then RestoreNetActor(addr, netSaved[addr], o) end
                else
                    local orig = netSaved[addr]
                    if not orig then
                        local f, m = try(function() return o.NetUpdateFrequency end), try(function() return o.MinNetUpdateFrequency end)
                        if f and m then orig = { f, m } netSaved[addr] = orig netDirty = true end
                    end
                    local ok, l = pcall(o.K2_GetActorLocation, o)
                    if orig and ok and l then
                        local d = math.sqrt((l.X - px) ^ 2 + (l.Y - py) ^ 2 + (l.Z - pz) ^ 2)
                        for _, pl in ipairs(locs) do
                            d = math.min(d, math.sqrt((l.X - pl[1]) ^ 2 + (l.Y - pl[2]) ^ 2 + (l.Z - pl[3]) ^ 2))
                        end
                        local rate = Config.NetUpdateBands[1][2]
                        for _, b in ipairs(Config.NetUpdateBands) do if d >= b[1] then rate = b[2] end end
                        -- Never above what the game gave the actor.
                        rate = math.min(rate, orig[1])
                        if opt.netCur[addr] ~= rate then
                            pcall(function()
                                o.NetUpdateFrequency = rate
                                o.MinNetUpdateFrequency = math.min(orig[2], rate)
                            end)
                            opt.netCur[addr] = rate
                            opt.netObjByAddr[addr] = o
                        end
                    end
                end
            end
        end
    end
    if netDirty and now - netSavedAt > 5 then netSavedAt = now PersistNet() end
end

local function Step()
    local t0 = os.clock()
    opt.cost = opt.cost or { frames = 0 }
    opt.cost.frames = opt.cost.frames + 1
    -- os.clock ticks in whole milliseconds under Wine, so one lap is 0 or 1 ms. Summed over many frames the
    -- average is still right, because the tick lands at a random point of the frame.
    local mark = t0
    local function Lap(name)
        local n = os.clock()
        local d, c = (n - mark) * 1000, opt.cost
        mark = n
        c[name] = (c[name] or 0) + d
        if d > (c["w_" .. name] or 0) then c["w_" .. name] = d end
    end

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

    -- The flag and the frame time are read every HousekeepingFrames frames, because each read is an engine call.
    -- Counts of slow frames are then scaled up to the whole window.
    opt.hk = (opt.hk or 0) + 1
    local sample = opt.hk >= Config.HousekeepingFrames
    if sample then
        opt.hk = 0
        -- SNMAS_Diagnostics pauses this loop to measure what it costs.
        opt.paused = C.GetFlag(C.Flags.PerfPaused)
    end
    if not opt.on or opt.paused then return end

    CheckMenu()

    if sample then
        -- The world delta of this frame is the length of the previous one, so a scan shows up one frame late.
        local okd, dt = pcall(function() return UEHelpers.GetGameplayStatics():GetWorldDeltaSeconds(UEHelpers.GetWorld()) end)
        if okd and dt and dt * 1000 > Config.HitchMs then
            opt.hitches = opt.hitches + Config.HousekeepingFrames
            if opt.scannedLastFrame then opt.hitchesAfterScan = opt.hitchesAfterScan + Config.HousekeepingFrames end
        end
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
            if uroDirty then PersistURO() end
        end
    end

    Lap("rescan")
    local okp, ploc = pcall(pawn.K2_GetActorLocation, pawn)
    if not okp or not ploc then return end
    local px, py, pz = ploc.X, ploc.Y, ploc.Z
    local locs = OtherPlayerLocations(pawn)
    UpdateMode(#locs)
    NetUpdatePass(px, py, pz, locs)
    if NpcSim then
        -- Only the machine that decides the AI, and only when every other player's position is known.
        NpcSim.Step(px, py, pz, locs, not opt.client and (opt.players or 0) <= #locs + 1)
    end
    if NavWalk then NavWalk.Step(not opt.client and (opt.players or 0) <= #locs + 1) end
    Lap("players")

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
            local dn, dr = d, math.huge
            for _, l in ipairs(locs) do
                local ex, ey, ez = rec.loc[1] - l[1], rec.loc[2] - l[2], rec.loc[3] - l[3]
                local dl = math.sqrt(ex * ex + ey * ey + ez * ez)
                dn = math.min(dn, dl)
                dr = math.min(dr, dl)
            end
            local dh = d
            for _, e in ipairs(rec.items) do
                local d = e.localOnly and dh or dn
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
                    -- With company on the host, replicated classes tick fully near any player. Near stays near until
                    -- CoopHysteresis farther away.
                    local near, cap, isNear, inRemote = Config.NearDistance, e.cap, false, false
                    local zone = opt.coop and not e.localOnly and Config.CoopRemoteTickRate and not Config.CoopRemoteExempt[e.name]
                    if opt.coop and not e.localOnly then
                        near = Config.CoopNearDistance
                        if Config.CoopMaxInterval then cap = math.min(cap or Config.CoopMaxInterval, Config.CoopMaxInterval) end
                        -- With a remote zone, only the host's own radius counts as near. The guest's surroundings get the zone rate.
                        local dd = zone and dh or d
                        isNear = dd < near or (e.nearCoop == true and dd < near + Config.CoopHysteresis)
                        e.nearCoop = isNear
                        if zone and not isNear then
                            local rn = Config.CoopRemoteDistance or Config.CoopNearDistance
                            inRemote = dr < rn or (e.nearRemote == true and dr < rn + Config.CoopHysteresis)
                            e.nearRemote = inRemote
                        end
                    else
                        isNear = d < near
                    end
                    local floor = Config.NearTickRate and 1 / Config.NearTickRate or 0
                    local want
                    if isNear then
                        want = math.max(e.orig, floor)
                    elseif inRemote then
                        want = math.max(e.orig, floor, 1 / Config.CoopRemoteTickRate)
                    else
                        want = math.max(e.orig, floor, IntervalFor(d, cap))
                    end
                    if want ~= e.cur then SetInterval(e, want) end
                    if Config.HealthBarTimer and e.name == N.WidgetComponentClass.name then
                        local far = d >= Config.HealthBarFarDistance
                            or (e.hbSlow == true and d >= Config.HealthBarFarDistance - Config.HealthBarHysteresis)
                        -- Far ones are checked again every few passes, because the game re-arms the timer at its own rate on damage.
                        if far ~= (e.hbSlow == true) or (far and opt.passes - (e.hbPass or 0) >= Config.ReassertOffPasses) then
                            e.hbPass = opt.passes
                            SetHealthTimer(e, far and Config.HealthBarTimerInterval or Config.HealthBarGameInterval)
                            e.hbSlow = far
                        end
                    end
                end
            end
        else
            for _, e in ipairs(rec.items) do Restore(e) end
            rec.dead = true
        end
    end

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
        if NpcSim then log("%s", NpcSim.Report()) end
        if NavWalk then log("%s", NavWalk.Report()) end
        if (opt.players or 0) > 1 or #(opt.otherLocs or {}) > 0 then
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
BuildClasses = function()
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local server = try(function() return KSL:IsServer(UEHelpers.GetWorld()) end)
    local client = server == false
    if client ~= opt.client then log("playing as %s", client and "a client, throttling local-only classes" or "the host or solo") end
    opt.client = client
    opt.classes = {}
    local function add(kind, rules)
        for k, cap in pairs(rules) do
            -- With another player in the game, health bar widgets keep the game's tick on every machine.
            local keep = not ((client or opt.coop) and k == N.WidgetComponentClass.name)
            if keep and (not (client or (opt.coop and not Config.CoopThrottleReplicated)) or Config.LocalOnlyClasses[k]) then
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
        opt.mode = nil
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
        if NpcSim then NpcSim.ReleaseAll() end
        if NavWalk then NavWalk.Restore() end
        local q = { i = 1 }
        for _, rec in ipairs(opt.owners) do
            for _, e in ipairs(rec.items) do q[#q + 1] = e end
        end
        opt.restoreQueue = q
        ResetTracking()
        C.SetCVars(Config.ThreadingCVars, false, "PerfProbe.cvars")
        RestoreNet()
        C.SetCVars(Config.SoloOnlyCVars, false, "SNMAS.solo")
        opt.mode, opt.coop = nil, false
        C.SetCVars(Config.StreamingCVars, false, "PerfProbe.floats")
        -- Restores a cap set earlier even if FrameCap was turned off since. Without a saved value it does nothing.
        C.SetCVars({ { N.FrameCapCVar.name, 0 } }, false, "PerfProbe.floats")
        C.SetCVars(Config.RiskyCVars, false, "PerfProbe.cvars")
        -- Restores values set earlier even if GpuPreset was changed since. Without saved values it does nothing.
        C.SetCVars(GpuSettings(true), false, "SNMAS.gpu")
        C.ShowMessage("Performance mod OFF", C.Colors.Red)
    end
end

-- Health bar timer. UE4SS v4.0.0 never runs the post callback of a script hook on this Blueprint event, but the
-- pre callback runs. So the hook only records the widget. The one second loop re-arms the timer after the event has
-- finished, and clears it HealthBarIdleSeconds after the last change. Turning F9 off restores nothing: the next
-- health change re-arms the timer at the game's rate, and the hook does nothing while off.
local hb = { pending = {}, hooked = false, rearmed = 0, cleared = 0, snapped = 0, lastLog = os.clock() }

local function HealthbarDistance(w)
    local t = try(function() return w.TargetActor end)
    if not (t and t:IsValid()) then return nil end
    local l = try(function() return t:K2_GetActorLocation() end)
    if not l then return nil end
    local best = math.huge
    local function consider(x, y, z)
        best = math.min(best, math.sqrt((l.X - x) ^ 2 + (l.Y - y) ^ 2 + (l.Z - z) ^ 2))
    end
    local pawn = opt.pawn
    if pawn and pawn:IsValid() then
        local p = try(function() return pawn:K2_GetActorLocation() end)
        if p then consider(p.X, p.Y, p.Z) end
    end
    for _, o in ipairs(opt.otherLocs or {}) do consider(o[1], o[2], o[3]) end
    return best < math.huge and best or nil
end

-- Snap mode: the pre hook runs before the event arms its timer, so the final values are written a moment later,
-- after the event has run. One write per health change, no timer, no damage trail.
local function SnapHealthBar(w, health, maxHealth)
    if not (w and w:IsValid()) then return end
    pcall(function() UEHelpers.GetKismetSystemLibrary():K2_ClearTimer(w, N.HealthTimerFunction.name) end)
    local pct
    if health and maxHealth and maxHealth > 0 then pct = health / maxHealth end
    pct = pct or try(function() return w[N.HealthPercentProperty.name] end)
    if type(pct) ~= "number" then return end
    pcall(function() w[N.HealthBarWidget.name]:SetPercent(pct) end)
    pcall(function() w[N.HealthTrailWidget.name]:SetPercent(pct) end)
    if health then pcall(function() w[N.HealthTextWidget.name]:SetText(FText(tostring(math.floor(health)))) end) end
    hb.snapped = hb.snapped + 1
end

local function OnHealthChange(ctx, healthParam, maxParam)
    if not (opt.on and Config.HealthBarIdleClear) or opt.client or opt.coop then return end
    local w = try(function() return ctx:get() end)
    if not (w and w:IsValid()) then return end
    if Config.HealthBarSnap then
        local health = try(function() return healthParam:get() end)
        local maxHealth = try(function() return maxParam:get() end)
        if type(health) ~= "number" then health = nil end
        if type(maxHealth) ~= "number" then maxHealth = nil end
        ExecuteInGameThreadWithDelay(Config.HealthBarSnapDelayMs, function()
            if opt.on and not (opt.client or opt.coop) then SnapHealthBar(w, health, maxHealth) end
        end)
        return
    end
    hb.pending[w:GetAddress()] = { w = w, t = os.clock(), armed = false }
end

local function HookHealthbar()
    if hb.hooked or not Config.HealthBarIdleClear then return end
    if not FindFirstOf(N.HealthbarClass.name) then return end
    local ok, err = pcall(function() RegisterHook(N.HealthbarClassPath.name .. ":" .. N.HealthEventFunction.name, OnHealthChange) end)
    hb.hooked = ok
    log("health bar hook %s", ok and "registered" or ("failed: " .. tostring(err)))
end

local function ArmHealthTimer(w)
    local rate = Config.HealthBarRate
    local d = HealthbarDistance(w)
    if d and d >= Config.CoopNearDistance then rate = Config.HealthBarFarRate end
    if rate and rate > 0 then
        RearmHealthTimer(w, rate)
    else
        pcall(function() UEHelpers.GetKismetSystemLibrary():K2_ClearTimer(w, N.HealthTimerFunction.name) end)
    end
    hb.rearmed = hb.rearmed + 1
end

LoopInGameThreadWithDelay(1000, function()
    HookHealthbar()
    local now = os.clock()
    if not opt.on then hb.pending = {} end
    if opt.client or opt.coop then
        -- A timer this mod slowed goes back to the game's rate. One it cleared stays cleared until the next health change.
        for _, p in pairs(hb.pending) do
            if p.w:IsValid() and p.armed then RearmHealthTimer(p.w, Config.HealthBarGameInterval) end
        end
        hb.pending = {}
    end
    for addr, p in pairs(hb.pending) do
        if not p.w:IsValid() then
            hb.pending[addr] = nil
        elseif not p.armed then
            p.armed = true
            ArmHealthTimer(p.w)
        elseif now - p.t >= Config.HealthBarIdleSeconds then
            hb.pending[addr] = nil
            pcall(function() UEHelpers.GetKismetSystemLibrary():K2_ClearTimer(p.w, N.HealthTimerFunction.name) end)
            hb.cleared = hb.cleared + 1
        end
    end
    if now - hb.lastLog >= 60 then
        hb.lastLog = now
        local n = 0
        for _ in pairs(hb.pending) do n = n + 1 end
        log("health bar timers: rearmed=%d cleared=%d waiting=%d snapped=%d", hb.rearmed, hb.cleared, n, hb.snapped)
    end
end)

-- A new map destroys the tracked objects, so start tracking from scratch.
pcall(function()
    RegisterLoadMapPostHook(function()
        hb.pending = {}
        if opt.on then BuildClasses() ResetTracking() end
    end)
end)

if Config.NpcSim then
    local ok, mod = pcall(dofile, ROOT .. "/Scripts/npcsim.lua")
    if ok then
        NpcSim = mod.New({
            C = C, Config = Config, N = N, log = log, try = try, world = UEHelpers.GetWorld,
            isPlayer = function(a) return opt.playerAddrs[a:GetAddress()] == true end,
            pauseFile = Config.NpcSimPauseFile and (ROOT .. "/" .. Config.NpcSimPauseFile),
        })
    else
        log("npc sim not loaded: %s", tostring(mod))
    end
end

if Config.NpcNavWalk then
    local ok, mod = pcall(dofile, ROOT .. "/Scripts/navwalk.lua")
    if ok then
        NavWalk = mod.New({
            Config = Config, N = N, log = log, try = try, world = UEHelpers.GetWorld,
            isPlayer = function(a) return opt.playerAddrs[a:GetAddress()] == true end,
            pauseFile = Config.NpcNavWalkPauseFile and (ROOT .. "/" .. Config.NpcNavWalkPauseFile),
        })
    else
        log("npc navwalk not loaded: %s", tostring(mod))
    end
end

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

local toggleKey = C.Keys.Claim({
    mod = "SNMAS_Perf", id = "Toggle", label = "performance toggle", default = "F9",
    configured = Config.ToggleKey, configName = "ToggleKey", dedupe = Config.HotkeyDedupeSeconds,
    onPress = function() local ok, err = pcall(SetAll, not opt.on) if not ok then log("error: %s", tostring(err)) end end,
})

-- Thousands of short-lived object wrappers make full garbage collections pause the game.
collectgarbage("generational")

log("loaded from %s (%s toggle all)", ROOT, toggleKey.chord or "no key")
