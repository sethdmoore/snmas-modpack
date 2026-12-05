return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers

-- A hot reload wipes this Lua state but not the engine objects it changed. Shared variables survive a
-- reload, so originals that cannot be inferred live there. Tick intervals can be inferred: every managed
-- class ships at 0, so a value matching one this mod sets means the original was 0.
-- The PerfProbe names are kept from the mod's earlier name, so state from a running PerfProbe carries over.
local uroSaved = {}
for k, u, v in C.LoadShared("PerfProbe.uro"):gmatch("(%d+)=(%d),(%d+);") do uroSaved[tonumber(k)] = { u == "1", tonumber(v) } end
-- Objects this mod stopped ticking. After a reload they read as disabled, but they were enabled originally.
local offSaved = {}
for k in C.LoadShared("PerfProbe.off"):gmatch("(%d+);") do offSaved[tonumber(k)] = true end
local function PersistURO()
    local parts = {}
    for k, t in pairs(uroSaved) do parts[#parts + 1] = string.format("%d=%d,%d;", k, t[1] and 1 or 0, t[2]) end
    C.SaveShared("PerfProbe.uro", table.concat(parts))
    parts = {}
    for k in pairs(offSaved) do parts[#parts + 1] = string.format("%d;", k) end
    C.SaveShared("PerfProbe.off", table.concat(parts))
    P.uroDirty = false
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
                P.uroDirty = true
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
    if P.nat.mode then P.nat.Add(e, rec, oaddr) end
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
        P.uroDirty = true
    end
end

local function Restore(e)
    -- The native pass keeps the interval, ticking and timer state, so it says what to undo and puts the interval back.
    local bits = e.nh and P.nat.Forget(e)
    if not e.obj:IsValid() then return end
    if bits then
        if bits & 2 ~= 0 then P.SetHealthTimer(e, Config.HealthBarGameInterval) end
        e.hbSlow = false
        if bits & 1 ~= 0 or e.off then SetOff(e, false) end
        e.cur = e.orig
    else
        if e.hbSlow then P.SetHealthTimer(e, Config.HealthBarGameInterval) e.hbSlow = false end
        if e.off then SetOff(e, false) end
        if e.cur ~= e.orig then SetInterval(e, e.orig) end
    end
    if e.uro ~= nil then
        pcall(function()
            e.obj.bEnableUpdateRateOptimizations = e.uro
            e.obj.VisibilityBasedAnimTickOption = e.vis
        end)
        uroSaved[e.addr] = nil
        P.uroDirty = true
    end
end

-- Lua-only work, no engine calls, so it is cheap even for thousands of entries.
-- A dead object's saved URO and off entries are dropped too. Nothing restores them, and a new object
-- that reuses the freed address would otherwise pick up the stale entry in Track.
local function Forget(e)
    if e.nh then P.nat.Free(e) end
    opt.seen[e.addr] = nil
    if uroSaved[e.addr] or offSaved[e.addr] then
        uroSaved[e.addr], offSaved[e.addr] = nil, nil
        P.uroDirty = true
    end
end

local function Compact()
    local keep, byAddr, n = {}, {}, 0
    for _, rec in ipairs(opt.owners) do
        if not rec.dead then
            local items = {}
            for _, e in ipairs(rec.items) do
                if not e.dead then items[#items + 1] = e else Forget(e) end
            end
            if #items > 0 then
                rec.items = items
                keep[#keep + 1] = rec
                byAddr[rec.addr] = rec
                n = n + #items
            end
        else
            for _, e in ipairs(rec.items) do Forget(e) end
        end
    end
    opt.owners, opt.ownerByAddr, opt.count = keep, byAddr, n
end

local function ResetTracking(keepNative)
    if not keepNative then P.nat.Reset() end
    opt.owners, opt.ownerByAddr, opt.seen, opt.count = {}, {}, {}, 0
    opt.cursor, opt.pending, opt.pawn = 1, nil, nil
    opt.scanQueue = {}
    for i, mc in ipairs(opt.classes) do opt.scanQueue[i] = mc end
end

P.SetByUs = SetByUs
P.PersistURO = PersistURO
P.IntervalFor = IntervalFor
P.Track = Track
P.SetInterval = SetInterval
P.SetOff = SetOff
P.Restore = Restore
P.Compact = Compact
P.ResetTracking = ResetTracking
P.uroSaved = uroSaved
P.offSaved = offSaved
end
