-- Smooth camera path through waypoints. Pure Lua so the mock test can check it.
-- A waypoint is { x, y, z, pitch, yaw, roll }. The path is a Catmull-Rom spline, sampled and measured so
-- At(distance) moves at constant speed whatever the spacing of the waypoints.
local P = {}

local function CatmullRom(p0, p1, p2, p3, t)
    local t2, t3 = t * t, t * t * t
    return 0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
end

-- Angles are unwrapped so a yaw going from 350 to 10 turns 20 degrees, not 340 back.
local function Unwrap(wps)
    local out = {}
    for i, w in ipairs(wps) do
        local o = { w[1], w[2], w[3], w[4], w[5], w[6] }
        if i > 1 then
            for k = 4, 6 do
                while o[k] - out[i - 1][k] > 180 do o[k] = o[k] - 360 end
                while o[k] - out[i - 1][k] < -180 do o[k] = o[k] + 360 end
            end
        end
        out[i] = o
    end
    return out
end

-- Returns { length, At }, or nil and a reason. perSegment is the number of samples per waypoint gap.
function P.Build(wps, perSegment)
    if #wps < 2 then return nil, "a route needs at least 2 waypoints" end
    perSegment = perSegment or 32
    local w = Unwrap(wps)
    local samples, cum = {}, {}
    local len = 0
    for i = 1, #w - 1 do
        local a, b = w[math.max(1, i - 1)], w[i]
        local c, d = w[i + 1], w[math.min(#w, i + 2)]
        for s = (i == 1 and 0 or 1), perSegment do
            local t = s / perSegment
            local pt = {}
            for k = 1, 6 do pt[k] = CatmullRom(a[k], b[k], c[k], d[k], t) end
            local prev = samples[#samples]
            if prev then
                local dx, dy, dz = pt[1] - prev[1], pt[2] - prev[2], pt[3] - prev[3]
                len = len + math.sqrt(dx * dx + dy * dy + dz * dz)
            end
            samples[#samples + 1] = pt
            cum[#cum + 1] = len
        end
    end
    local function At(dist)
        if dist <= 0 then return samples[1] end
        if dist >= len then return samples[#samples] end
        local lo, hi = 1, #cum
        while hi - lo > 1 do
            local mid = (lo + hi) // 2
            if cum[mid] <= dist then lo = mid else hi = mid end
        end
        local span = cum[hi] - cum[lo]
        local f = span > 0 and (dist - cum[lo]) / span or 0
        local a, b, out = samples[lo], samples[hi], {}
        for k = 1, 6 do out[k] = a[k] + (b[k] - a[k]) * f end
        return out
    end
    return { length = len, At = At }
end

return P
