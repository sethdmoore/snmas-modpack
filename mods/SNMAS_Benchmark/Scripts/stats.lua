-- Frame time statistics. Pure Lua so the mock test can check the math.
local S = {}

-- Average FPS of the slowest `frac` of frames, at least one frame.
local function Low(sorted, frac)
    local k = math.max(1, math.ceil(#sorted * frac))
    local sum = 0
    for i = 1, k do sum = sum + sorted[i] end
    return 1000 / (sum / k)
end

-- ms is a list of frame times in milliseconds. Returns nil for an empty list.
function S.Summarize(ms, hitchMs)
    local n = #ms
    if n == 0 then return nil end
    local sorted, total, hitches = {}, 0, 0
    for i, v in ipairs(ms) do
        sorted[i] = v
        total = total + v
        if v > hitchMs then hitches = hitches + 1 end
    end
    table.sort(sorted, function(a, b) return a > b end)
    return {
        frames = n,
        avgFps = n * 1000 / total,
        low1 = Low(sorted, 0.01),
        low01 = Low(sorted, 0.001),
        worstMs = sorted[1],
        hitches = hitches,
    }
end

local FIELDS = { "frames", "avgFps", "low1", "low01", "worstMs", "hitches" }

-- Mean of each field over several summaries, except worstMs which keeps the maximum.
function S.Mean(list)
    if #list == 0 then return nil end
    local out = {}
    for _, f in ipairs(FIELDS) do
        local sum, max = 0, 0
        for _, s in ipairs(list) do sum = sum + s[f] max = math.max(max, s[f]) end
        out[f] = f == "worstMs" and max or sum / #list
    end
    return out
end

function S.Format(s)
    return string.format("avg %.1f fps, 1%% low %.1f, 0.1%% low %.1f, worst %.1f ms, hitches over 50 ms %g, frames %d",
        s.avgFps, s.low1, s.low01, s.worstMs, s.hitches, math.floor(s.frames + 0.5))
end

return S
