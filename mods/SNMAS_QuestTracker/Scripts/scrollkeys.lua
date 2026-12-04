-- Scroll keys: default mappings, polling, and the Options > Input rows. Rows copy the page's own rebind row, as
-- SNMAS_LoadoutWheel does.
return function(S)
    local C, Config, N = S.C, S.Config, S.N
    local log, try, valid = S.log, S.try, S.valid
    local ScrollTrackers = S.ScrollTrackers
    local UEHelpers, Keys = C.UEHelpers, C.Keys

    local scrollActions = {
        { dir = -1, action = Config.ScrollUpAction, label = Config.ScrollUpLabel, default = Config.ScrollUpKey },
        { dir = 1, action = Config.ScrollDownAction, label = Config.ScrollDownLabel, default = Config.ScrollDownKey },
    }
    -- Each action holds a list of chords, { key = "LeftBracket", shift = false, ctrl = false, alt = false }.
    local scrollKeys, wanted = {}, {}
    for _, a in ipairs(scrollActions) do
        a.chord = { key = a.default, shift = false, ctrl = false, alt = false }
        scrollKeys[a.action] = { a.chord }
        wanted[a.action] = true
    end
    local keysReadAt, keySource = -math.huge, nil

    function S.RegisterActions()
        for _, a in ipairs(scrollActions) do
            local ok, err = Keys.AddDefaultMapping(a.action, a.chord)
            if not ok and err == "InputSettings not found" then log("InputSettings not found") return end
            if not ok then log("action %s failed: %s", a.action, tostring(err)) end
        end
    end

    -- AutoSettings stores a rebind in InputSettings.ActionMappings. PlayerInput.ActionMappings is not readable in this build.
    local function ReadKeys()
        local found, source = Keys.ReadActionMappings(wanted)
        if not found then
            if keySource ~= "none" then keySource = "none" log("no readable action mapping list, keeping the default scroll keys") end
            return
        end
        if keySource ~= source then keySource = source log("scroll keys read from %s", source) end
        for action, list in pairs(found) do scrollKeys[action] = list end
    end

    local wasDown = {}
    function S.PollKeys()
        local pc = UEHelpers.GetPlayerController()
        if not valid(pc) then return end
        local now = os.clock()
        if now - keysReadAt > Config.KeyRefreshSeconds then
            keysReadAt = now
            ReadKeys()
        end
        for _, a in ipairs(scrollActions) do
            local down = false
            for _, chord in ipairs(scrollKeys[a.action]) do
                if C.ChordDown(pc, chord) then down = true break end
            end
            if down and not wasDown[a.action] then pcall(ScrollTrackers, a.dir) end
            wasDown[a.action] = down
        end
    end

    -- Returns true once the rows are on a live Input page. The settings UI may not exist yet at startup.
    function S.AddInputRows()
        local done = false
        for _, page in ipairs(FindAllOf(N("InputPageClass")) or {}) do
            if valid(page) and C.Widgets.IsTransient(page) then
                local all = true
                for _, a in ipairs(scrollActions) do
                    all = Keys.AddInputRow(page, a.action, a.label, { verbose = true }) and all
                end
                done = done or all
            end
        end
        return done
    end
end
