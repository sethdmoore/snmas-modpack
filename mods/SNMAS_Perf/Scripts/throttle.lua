return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers
local Restore, SetOff, SetInterval, IntervalFor, Compact = P.Restore, P.SetOff, P.SetInterval, P.IntervalFor, P.Compact

-- The pause flag, the slow frame count and the throttle pass. Step calls these three and nothing else in
-- this file. With the native module, nativestep.lua takes over once at startup and these stay as the fallback.

-- The flag and the frame time are read every HousekeepingFrames frames, because each read is an engine call.
-- Counts of slow frames are then scaled up to the whole window. Returns true on a frame that samples.
local function Housekeeping()
    if P.nat.mode then
        -- The native pass is paused straight away by SetFlag. Lua notices within a second.
        local now = os.clock()
        if now - (opt.hkAt or -1e9) >= 1 then
            opt.hkAt = now
            opt.paused = C.GetFlag(C.Flags.PerfPaused)
        end
        return false
    end
    opt.hk = (opt.hk or 0) + 1
    local sample = opt.hk >= Config.HousekeepingFrames
    if sample then
        opt.hk = 0
        -- SNMAS_Diagnostics pauses this loop to measure what it costs.
        opt.paused = C.GetFlag(C.Flags.PerfPaused)
    end
    return sample
end

local function SampleHitch()
    -- The world delta of this frame is the length of the previous one, so a scan shows up one frame late.
    local okd, dt = pcall(function() return UEHelpers.GetGameplayStatics():GetWorldDeltaSeconds(UEHelpers.GetWorld()) end)
    if okd and dt and dt * 1000 > Config.HitchMs then
        opt.hitches = opt.hitches + Config.HousekeepingFrames
        if opt.scannedLastFrame then opt.hitchesAfterScan = opt.hitchesAfterScan + Config.HousekeepingFrames end
    end
end

local function ThrottlePass(px, py, pz, locs)
    if P.nat.mode then return P.nat.Frame() end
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
                            P.SetHealthTimer(e, far and Config.HealthBarTimerInterval or Config.HealthBarGameInterval)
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

end

P.Housekeeping, P.SampleHitch, P.ThrottlePass = Housekeeping, SampleHitch, ThrottlePass
end
