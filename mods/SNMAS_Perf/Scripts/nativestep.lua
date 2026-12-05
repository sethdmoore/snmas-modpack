return function(P)
local C, N, Config, opt, log = P.C, P.N, P.Config, P.opt, P.log

-- The throttle pass in native code (native/SNMAS_Native/src/perfstep.c), with the Lua pass in throttle.lua as the
-- fallback. mode is picked once, on the first step with a player pawn: nil until then, then true (native) or false.
-- Native finds the position of each tracked actor and writes the tick interval. Anything that needs an engine call
-- comes back through Drain: ticking on and off, health bar timers, WasRecentlyRendered, and dead objects.
local S = { mode = nil, tokens = {} }
P.nat = S
local byHandle, ruleIds, nrules, verified = {}, {}, 0, {}
local sentOn, sentCoop, sentPawn, sentOthers
local noOthers = {}
-- Each token is an engine call, so a burst is spread over frames.
local APPLY_PER_FRAME = 60

local function ConfigString()
    local bands = {}
    for _, b in ipairs(Config.DistanceBands) do bands[#bands + 1] = string.format("%.17g:%.17g", b[1], b[2]) end
    local f = "%.17g"
    local function n(k, v) return k .. "=" .. string.format(f, v) .. ";" end
    return "bands=" .. table.concat(bands, ",") .. ";" .. n("near", Config.NearDistance)
        .. n("floor", Config.NearTickRate and 1 / Config.NearTickRate or 0)
        .. n("coopNear", Config.CoopNearDistance) .. n("coopHyst", Config.CoopHysteresis)
        .. n("coopMax", Config.CoopMaxInterval or -1) .. n("remoteRate", Config.CoopRemoteTickRate or 0)
        .. n("remoteDist", Config.CoopRemoteDistance or 0) .. n("hitchMs", Config.HitchMs)
        .. n("hbFar", Config.HealthBarFarDistance) .. n("hbHyst", Config.HealthBarHysteresis)
        .. n("perFrame", Config.MaxActorsPerFrame) .. n("recheck", Config.StaticRecheckPasses)
        .. n("reassert", Config.ReassertOffPasses)
end

function S.Pick(pawn)
    if S.mode ~= nil then return end
    S.mode = false
    if Config.NativeThrottle == false then log("throttle: Lua path (NativeThrottle is off)") return end
    if type(SNMAS_PerfReady) ~= "function" then log("throttle: Lua path (native module missing or older)") return end
    local ok, why = pcall(function()
        if not SNMAS_PerfReady() then return "native layout not ready" end
        local l = pawn:K2_GetActorLocation()
        if not SNMAS_PerfCalibrate(pawn:GetAddress(), l.X, l.Y, l.Z) then return "native position not calibrated" end
    end)
    if not ok or why then log("throttle: Lua path (%s)", tostring(why or "error")) return end
    SNMAS_PerfConfig(ConfigString())
    SNMAS_PerfReset()
    S.mode = true
    log("throttle: native pass")
end

local function RuleId(e)
    local id = ruleIds[e.name]
    if id then return id end
    nrules = nrules + 1
    id = nrules
    ruleIds[e.name] = id
    local ob = e.offBeyond
    local s = string.format("cap=%.17g;", e.cap or -1)
    if ob then
        s = s .. string.format("offDist=%.17g;visInt=%.17g;maxVis=%.17g;", ob.distance, ob.visibleInterval or 0, ob.maxVisibleDistance or 0)
    end
    if e.localOnly then s = s .. "local=1;" end
    if Config.CoopRemoteExempt[e.name] then s = s .. "exempt=1;" end
    if Config.HealthBarTimer and e.name == N.WidgetComponentClass.name then s = s .. "health=1;" end
    SNMAS_PerfRule(id, s)
    return id
end

function S.Break(why)
    log("throttle: native pass stopped (%s), back to the Lua path", why)
    SNMAS_PerfSet(0, 0)
    sentOn = false
    local list = {}
    for _, e in pairs(byHandle) do list[#list + 1] = e end
    S.mode = false
    for _, e in ipairs(list) do P.Restore(e) end
    byHandle = {}
    SNMAS_PerfReset()
end

-- The first item of each kind proves the interval offset: write a test value through the engine and read it back natively.
local function Verify(e, kind)
    if verified[kind] then return true end
    local set = e.kind == "actor" and e.obj.SetActorTickInterval or e.obj.SetComponentTickInterval
    -- Put back what memory held, not what Lua read: the two can differ.
    local before = SNMAS_PerfProbeTick(e.addr, kind)
    pcall(set, e.obj, 0.0123)
    local seen = SNMAS_PerfProbeTick(e.addr, kind)
    pcall(set, e.obj, before >= 0 and before or e.cur)
    if math.abs(seen - 0.0123) > 1e-6 then S.Break("interval offset check read " .. tostring(seen)) return false end
    verified[kind] = true
    return true
end

-- Ticking off and on once through the engine proves where native finds the tick state byte. With it native sees a
-- re-enabled object for itself instead of switching every hidden one off again every few passes (each is an engine call).
local stateTried = {}
local function VerifyState(e, kind)
    if stateTried[kind] or kind ~= 0 or not e.offBeyond then return end
    local b0 = SNMAS_PerfProbeState(e.addr, kind)
    if b0 <= 0 then return end
    stateTried[kind] = true
    pcall(C.SetTickEnabled, e.kind, e.obj, false)
    local b1 = SNMAS_PerfProbeState(e.addr, kind)
    pcall(C.SetTickEnabled, e.kind, e.obj, true)
    local b2 = SNMAS_PerfProbeState(e.addr, kind)
    if b1 == 0 and b2 > 0 then
        SNMAS_PerfConfig("stateOk" .. kind .. "=1;")
        log("throttle: native reads the tick state of %s", e.name)
    else
        log("throttle: tick state byte not confirmed (%s, %s, %s), native asks again every few passes", tostring(b0), tostring(b1), tostring(b2))
    end
end

local mismatches = 0
function S.Add(e, rec, oaddr)
    local kind = e.kind == "actor" and 1 or 0
    if not Verify(e, kind) then return end
    VerifyState(e, kind)
    -- Memory is the truth once the offset is proved. Lua can read 0 for an object whose interval is already set.
    local mem = SNMAS_PerfProbeTick(e.addr, kind)
    if mem >= 0 and math.abs(mem - e.cur) > 1e-4 then
        mismatches = mismatches + 1
        if mismatches <= 5 then log("throttle: %s interval Lua read %s, memory %s, using memory", e.name, tostring(e.cur), tostring(mem)) end
        e.cur = mem
        e.orig = P.SetByUs(mem) and 0 or mem
    end
    local h = SNMAS_PerfAdd(oaddr, e.addr, kind, RuleId(e), e.orig, e.cur, e.off and 1 or 0)
    if h > 0 then
        e.nh, e.rec = h, rec
        byHandle[h] = e
    end
end

-- Returns the bits to undo: 1 ticking is off, 2 the health bar timer is slow.
function S.Forget(e)
    local h = e.nh
    e.nh = nil
    byHandle[h] = nil
    return SNMAS_PerfForget(h, e.obj:IsValid() and 1 or 0)
end

function S.Free(e)
    SNMAS_PerfFree(e.nh)
    byHandle[e.nh] = nil
    e.nh = nil
end

function S.Reset()
    if S.mode then SNMAS_PerfReset() end
    byHandle = {}
end

function S.Off()
    if S.mode and sentOn then SNMAS_PerfSet(0, 0) end
    sentOn = false
end

local function Handle(s)
    local asks
    for kind, h, b in s:gmatch("(%a)(%d+):?(%d*);") do
        h = tonumber(h)
        S.tokens[kind] = (S.tokens[kind] or 0) + 1
        local e = byHandle[h]
        if kind == "P" then
            opt.passes = h
            -- Compact walks every item in Lua, so only when something died.
            if S.dirty then S.dirty = false P.Compact() end
        elseif e and e.obj:IsValid() then
            if kind == "a" then
                b = tonumber(b)
                if b & 4 ~= 0 then P.SetOff(e, b & 1 ~= 0) end
                if b & 8 ~= 0 then
                    e.hbSlow = b & 2 ~= 0
                    P.SetHealthTimer(e, e.hbSlow and Config.HealthBarTimerInterval or Config.HealthBarGameInterval)
                end
            elseif kind == "o" then
                P.Restore(e)
                S.dirty = true
                if e.rec then e.rec.dead = true end
            elseif kind == "r" then
                local ok2, seen = pcall(e.obj.WasRecentlyRendered, e.obj, e.offBeyond.renderedWithin)
                asks = asks or {}
                asks[#asks + 1] = h .. ":" .. ((ok2 and seen) and "1" or "0") .. ";"
            end
        elseif e and kind == "d" then
            e.dead, S.dirty = true, true
        elseif e and kind == "o" then
            S.dirty = true
            P.Restore(e)
            if e.rec then e.rec.dead = true end
        end
    end
    if asks then SNMAS_PerfRendered(table.concat(asks)) end
end

-- Called every frame in place of the Lua pass. Native does the pass itself in its frame hook.
function S.Frame()
    local coop = opt.coop and 1 or 0
    if not sentOn or sentCoop ~= coop then
        SNMAS_PerfSet(1, coop)
        sentOn, sentCoop = true, coop
    end
    if opt.pawn ~= sentPawn then
        sentPawn = opt.pawn
        SNMAS_PerfPawn(opt.pawn:GetAddress())
    end
    local others = opt.others or noOthers
    if others ~= sentOthers then
        sentOthers = others
        local list = {}
        for _, o in ipairs(others) do list[#list + 1] = string.format("%d;", o:GetAddress()) end
        SNMAS_PerfPlayers(table.concat(list))
    end
    local s = SNMAS_PerfDrain(APPLY_PER_FRAME, opt.scannedLastFrame and 1 or 0)
    if s ~= "" then Handle(s) end
end

function S.Stats()
    local ns = { hist = {}, tokens = S.tokens }
    S.tokens = {}
    local head, hist = SNMAS_PerfStats():match("^(.-) hist=(.*)$")
    for k, v in (head or ""):gmatch("(%a+)=([%d%.]+)") do ns[k] = tonumber(v) end
    for k, v in (hist or ""):gmatch("([%w%.]+):(%d+),") do
        ns.hist[#ns.hist + 1] = (k == "off" and k or k .. "s") .. "=" .. v
    end
    return ns
end
end
