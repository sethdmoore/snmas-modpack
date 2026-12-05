-- Color helpers shared by mods that tint widgets. C.Colors holds the named message colors, this is C.Palette.
return function()
    local M = {}

    local GOLDEN_ANGLE = 137.508

    function M.HsvToRgb(h, s, v)
        local c = v * s
        local hp = (h % 360) / 60
        local x = c * (1 - math.abs(hp % 2 - 1))
        local sector = math.floor(hp)
        local r, g, b = 0, 0, 0
        if sector == 0 then r, g = c, x
        elseif sector == 1 then r, g = x, c
        elseif sector == 2 then g, b = c, x
        elseif sector == 3 then g, b = x, c
        elseif sector == 4 then r, b = x, c
        else r, b = c, x end
        local m = v - c
        return r + m, g + m, b + m
    end

    -- Color number n (1, 2, 3, ...) of a series whose hues step by the golden angle, so any count stays apart.
    function M.Series(n, hueStart, saturation, value)
        local r, g, b = M.HsvToRgb(hueStart + (n - 1) * GOLDEN_ANGLE, saturation, value)
        return { R = r, G = g, B = b, A = 1.0 }
    end

    -- The struct a SlateColor property takes, for widgets such as TextBlock.SetColorAndOpacity.
    function M.Slate(color) return { SpecifiedColor = color, ColorUseRule = 0 } end

    return M
end
