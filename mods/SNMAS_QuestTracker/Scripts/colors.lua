-- Per-quest colors for the tracker trophy and the zone map markers.
return function(S)
    local Config, N = S.Config, S.N
    local try, valid = S.try, S.valid
    local FindChild = S.FindChild
    local Invalidate = S.Invalidate

    -- Quest colors --------------------------------------------------------------------------------------------
    -- The game tints the tracker trophy (QuestTrackerEntry.ChaliceIcon, SetBrushTintColor in InitTracker) and the
    -- zone map marker (QuestMarkers[i].Icon, SetColorAndOpacity in InitQuestMarker) from a switch on the position i:
    -- 0 red, 1 orange, 2 blue, anything else the default. The mod gives each quest a slot instead, so a quest keeps
    -- its color while other quests come and go. Slots 1 to 3 are the game's colors, 4 to 6 are bright, and 7 and up
    -- step the hue by the golden angle at a lower value, so any count works.

    local GOLDEN_ANGLE = 137.508
    local FIXED_COLORS = {
        { 1.0, 0.1222, 0.0824 }, { 1.0, 0.6679, 0.0662 }, { 0.1456, 0.3592, 1.0 },
        { 0.2, 0.9, 0.25 }, { 0.75, 0.3, 1.0 }, { 0.1, 0.85, 0.9 },
    }

    local function HsvToRgb(h, s, v)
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

    local function SlotColor(slot)
        local fixed = FIXED_COLORS[slot]
        if fixed then return { R = fixed[1], G = fixed[2], B = fixed[3], A = 1.0 } end
        local r, g, b = HsvToRgb(330 + (slot - #FIXED_COLORS - 1) * GOLDEN_ANGLE, 0.9, Config.DarkColorValue)
        return { R = r, G = g, B = b, A = 1.0 }
    end

    local slotOf, holder = {}, {}

    -- Slots are saved, so a quest keeps its color across game restarts too. Without it the slots would be handed
    -- out again in quest log order, and a quest tracked after the others could take red from an older one.
    local SLOT_FILE = S.ROOT .. "/slots.txt"
    pcall(function()
        for line in io.lines(SLOT_FILE) do
            local id, slot = line:match("^(%S+)=(%d+)$")
            if id then slotOf[id] = tonumber(slot) end
        end
    end)
    local function SaveSlots()
        pcall(function()
            local f = assert(io.open(SLOT_FILE, "w"))
            for id, slot in pairs(slotOf) do f:write(id, "=", slot, "\n") end
            f:close()
        end)
    end

    -- A tracked quest keeps its slot for as long as it stays tracked. A quest tracked again later asks for its old
    -- slot first and takes the lowest free one if another quest holds it.
    local function AssignColors(list)
        local current = {}
        for _, q in ipairs(list) do current[q.id] = true end
        for slot, id in pairs(holder) do
            if not current[id] then holder[slot] = nil end
        end
        local changed = false
        for _, q in ipairs(list) do
            if holder[slotOf[q.id] or 0] ~= q.id then
                local s = slotOf[q.id]
                if not (s and holder[s] == nil) then
                    s = 1
                    while holder[s] do s = s + 1 end
                end
                if slotOf[q.id] ~= s then changed = true end
                slotOf[q.id] = s
                holder[s] = q.id
            end
        end
        if changed then SaveSlots() end
    end

    local function ColorOf(id)
        local slot = id and slotOf[id]
        return slot and SlotColor(slot) or nil
    end

    local function TintTrophy(entry, id)
        local color = Config.QuestColors and ColorOf(id)
        if not color then return end
        local icon = try(function() return entry[N("ChaliceIcon")] end)
        if not valid(icon) then icon = FindChild(try(function() return entry.WidgetTree.RootWidget end), N("ChaliceIcon")) end
        if valid(icon) then
            pcall(function() icon[N("SetBrushTintColor")](icon, { SpecifiedColor = color, ColorUseRule = 0 }) end)
            Invalidate(icon)
        end
    end


    S.AssignColors, S.ColorOf, S.TintTrophy = AssignColors, ColorOf, TintTrophy
end
