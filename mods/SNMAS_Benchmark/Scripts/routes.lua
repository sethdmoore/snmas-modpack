-- routes.txt: one waypoint per line, "name x y z pitch yaw roll", centimeters and degrees. # starts a comment.
local R = {}

-- Returns the routes in file order, { { name, wps } }, and the number of lines that were skipped.
function R.Parse(text)
    local order, byName, bad = {}, {}, 0
    for raw in (text or ""):gmatch("[^\n]+") do
        local line = raw:gsub("#.*", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" then
            local name, rest = line:match("^(%S+)%s+(.+)$")
            local nums = {}
            for v in (rest or ""):gmatch("%S+") do nums[#nums + 1] = tonumber(v) end
            local ok = name ~= nil and #nums == 6
            for i = 1, #nums do ok = ok and nums[i] ~= nil end
            if ok then
                if not byName[name] then
                    byName[name] = { name = name, wps = {} }
                    order[#order + 1] = byName[name]
                end
                local wps = byName[name].wps
                wps[#wps + 1] = nums
            else
                bad = bad + 1
            end
        end
    end
    return order, bad
end

-- Routes from the shipped file, with any route of the same name in the local file replacing it.
function R.Merge(shipped, localRoutes)
    local out = {}
    for _, r in ipairs(shipped) do out[#out + 1] = r end
    for _, r in ipairs(localRoutes) do
        local replaced = false
        for i, o in ipairs(out) do
            if o.name == r.name then out[i] = r replaced = true break end
        end
        if not replaced then out[#out + 1] = r end
    end
    return out
end

function R.Find(routes, name)
    for _, r in ipairs(routes) do if r.name == name then return r end end
    return nil
end

function R.FormatWaypoint(name, w)
    return string.format("%s %.1f %.1f %.1f %.1f %.1f %.1f\n", name, w[1], w[2], w[3], w[4], w[5], w[6])
end

-- Routes around an origin, so the file works before anything is recorded. origin is { x, y, z }, yawDeg the
-- direction the player faces. heightCm lifts the camera above the player's capsule center.
function R.Starter(origin, yawDeg, opt)
    local out = { "# Starter routes built around the position where the mod first ran. Record your own with the record key.\n" }
    local z = origin[3] + opt.heightCm
    local n = 12
    for i = 0, n do
        local a = math.rad(yawDeg) + 2 * math.pi * i / n
        local x, y = origin[1] + opt.ringRadiusCm * (math.cos(a) - math.cos(math.rad(yawDeg))), origin[2] + opt.ringRadiusCm * (math.sin(a) - math.sin(math.rad(yawDeg)))
        local heading = math.deg(a) + 90
        out[#out + 1] = R.FormatWaypoint("ring", { x, y, z, opt.pitchDeg, heading, 0 })
    end
    local fx, fy = math.cos(math.rad(yawDeg)), math.sin(math.rad(yawDeg))
    for i = 0, 6 do
        local d = opt.lowPassLengthCm * i / 6
        out[#out + 1] = R.FormatWaypoint("lowpass", { origin[1] + fx * d, origin[2] + fy * d, z, opt.pitchDeg, yawDeg, 0 })
    end
    return table.concat(out)
end

return R
