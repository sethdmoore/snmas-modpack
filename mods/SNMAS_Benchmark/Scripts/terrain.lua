-- Turns a route into a flight plan that follows the ground. Pure Lua: the caller passes the traces in probe.
-- probe.ground(x, y) is the ground height under a point or nil. probe.blocked(x1, y1, z1, x2, y2, z2) is true when a
-- wall or cliff stands between two points. The plan flies the route once high above everything, descends, and
-- flies it again close to the ground: forward on a loop, backward on a route that ends elsewhere.
local Path = dofile((debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".") .. "/path.lua")
local T = {}

-- Low-pass filter in both directions that never ends below the floor. Re-applying the floor after each pass
-- spreads a wall's lift over several samples instead of leaving a step.
local function Smooth(z, floor, alpha)
    local n = #z
    local out = {}
    for i = 1, n do out[i] = z[i] end
    for _ = 1, 4 do
        for i = 2, n do out[i] = out[i - 1] + (out[i] - out[i - 1]) * alpha end
        for i = n - 1, 1, -1 do out[i] = out[i + 1] + (out[i] - out[i + 1]) * alpha end
        for i = 1, n do out[i] = math.max(out[i], floor[i]) end
    end
    return out
end

local function Smoothstep(t) t = math.max(0, math.min(1, t)) return t * t * (3 - 2 * t) end

-- Returns { wps, lowStart } where lowStart is the index of the first low waypoint, or nil and a reason.
function T.Plan(rawWps, probe, opt)
    local base, why = Path.Build(rawWps, 32)
    if not base then return nil, why end
    local step = opt.stepCm
    local pts = {}
    for d = 0, base.length, step do pts[#pts + 1] = base.At(d) end
    pts[#pts + 1] = base.At(base.length)
    local n = #pts

    local ground, last = {}, rawWps[1][3] - opt.clearanceCm
    for i, p in ipairs(pts) do
        local g = probe.ground(p[1], p[2])
        if g then last = g end
        -- Water has no blocking collision, so the trace lands on the sea floor. The surface counts as ground.
        ground[i] = opt.seaLevelCm and math.max(last, opt.seaLevelCm) or last
    end
    -- A ground estimate under the camera misses cliffs rising ahead, so look a few samples forward and back.
    local need = {}
    for i = 1, n do
        local m = ground[i]
        for k = -opt.lookSamples, opt.lookSamples do
            local g = ground[i + k]
            if g and g > m then m = g end
        end
        need[i] = m + opt.clearanceCm
    end
    local z = Smooth(need, need, opt.smoothing)
    local ahead = math.max(1, math.ceil(opt.wallLookCm / step))
    for _ = 1, opt.wallPasses do
        local lifted = false
        for i = 1, n - 1 do
            local j = math.min(n, i + ahead)
            if probe.blocked(pts[i][1], pts[i][2], z[i], pts[j][1], pts[j][2], z[j]) then
                for k = math.max(1, i - ahead), j do need[k] = math.max(need[k], z[k] + opt.wallLiftCm) end
                lifted = true
            end
        end
        if not lifted then break end
        z = Smooth(need, need, opt.smoothing)
    end

    local top = -math.huge
    for i = 1, n do top = math.max(top, z[i]) end
    top = top + opt.highClearanceCm

    local first, lastPt = pts[1], pts[n]
    local closed = math.sqrt((first[1] - lastPt[1]) ^ 2 + (first[2] - lastPt[2]) ^ 2) < opt.closedCm
    local wps = {}
    local descend = math.max(1, math.floor(n * opt.descendFraction))
    for i = 1, n do
        local s = Smoothstep((i - (n - descend)) / descend)
        local p = pts[i]
        wps[#wps + 1] = { p[1], p[2], top + (z[i] - top) * s, opt.highPitchDeg + (p[4] - opt.highPitchDeg) * s, p[5], 0 }
    end
    local lowStart = #wps + 1
    if closed then
        for i = 2, n do wps[#wps + 1] = { pts[i][1], pts[i][2], z[i], pts[i][4], pts[i][5], 0 } end
    else
        for i = n - 1, 1, -1 do wps[#wps + 1] = { pts[i][1], pts[i][2], z[i], pts[i][4], pts[i][5] + 180, 0 } end
    end
    return { wps = wps, lowStart = lowStart, topCm = top, closed = closed }
end

-- Distance along the plan's spline at which the low flight starts.
function T.LowStartDistance(plan)
    local d = 0
    for i = 2, plan.lowStart do
        local a, b = plan.wps[i - 1], plan.wps[i]
        d = d + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
    end
    return d
end

return T
