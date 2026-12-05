return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers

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

P.hb, P.RearmHealthTimer, P.SetHealthTimer = hb, RearmHealthTimer, SetHealthTimer
end
