-- Benchmark rows on the game's settings page, built from the page's own SettingRow and StyledRadioButton widgets
-- so they match. A button is read by polling it, never through OnClicked:Add, because binding a Lua function to a
-- UMG delegate crashed the game natively. SNMAS_UIScale builds its slider row the same way.
local UI = {}

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or "."
local RR = dofile(here .. "/../../shared/SNMASCommon/RadioRow.lua")
UI.AllVisible = RR.AllVisible
UI.ChoiceGroup = RR.ChoiceGroup

function UI.Install(env)
    local C, N, Config = env.C, env.N, env.Config
    local log, try, UEHelpers = C.log, C.try, C.UEHelpers
    local T = RR.Toolkit(N, C)
    local Name, InnerRoot, FindByName = T.Name, T.InnerRoot, T.FindByName
    local SetLabel, SetButtonText, SetSelected, SetMinWidth = T.SetRowLabel, T.SetButtonText, T.SetSelected, T.SetMinWidth
    local rows = {} -- id -> { row, button, text, wasDown }
    local addedTo = {}
    local pages = {} -- page address -> page, for the visibility probe
    local ctl = {}

    local W = C.Widgets
    local function IsOurLabel(text)
        return text ~= nil and text:upper():find("^BENCHMARK") ~= nil
    end

    local function AddRows(page)
        if not (page and page:IsValid()) then return end
        local key = page:GetAddress()
        if addedTo[key] then return true end
        local root = InnerRoot(page)
        local found = root and W.FindAll(root, N.SettingRowClass.name, { maxDepth = 13 }) or {}
        if #found == 0 then return false end
        -- Rows from before a hot reload are removed and rebuilt, so each page holds one set.
        local natives = {}
        for _, r in ipairs(found) do
            local rr = InnerRoot(r)
            local tb = rr and FindByName(rr, N.SettingRowLabelText.name, 0)
            local text = tb and try(function() return tb:GetText():ToString() end)
            if IsOurLabel(text) then pcall(function() r:RemoveFromParent() end) else natives[#natives + 1] = r end
        end
        if #natives == 0 then return false end
        local anchor = natives[#natives]
        local template = anchor
        for _, r in ipairs(natives) do
            local rr = InnerRoot(r)
            if rr and W.FindAll(rr, N.SliderClass.name, { maxDepth = 13 })[1] then template = r break end
        end
        local tr = InnerRoot(template)
        local cs = tr and FindByName(tr, N.SettingRowContentSize.name, 0)
        local minWidth = cs and try(function() return cs.MinDesiredWidth end)
        local parent = try(function() return anchor:GetParent() end)
        local btnClass = C.LoadObject(Config.ButtonClass)
        local wbl = StaticFindObject(N.WidgetBlueprintLibrary.name)
        local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
        if not (parent and parent:IsValid() and btnClass and wbl and wbl:IsValid()) then return false end
        local layout = W.SlotLayout(anchor)
        local made = {}
        for _, spec in ipairs(env.rows) do
            local row = wbl:Create(world, anchor:GetClass(), pc)
            if not (row and row:IsValid()) then log("could not create the %s row", spec.id) return false end
            SetLabel(row, spec.label)
            SetMinWidth(row, minWidth)
            local slot = try(function() return row[N.SettingRowContent.name] end)
            if not (slot and slot:IsValid()) then log("row has no content slot") return false end
            local buttons = {}
            local content
            if spec.choices then
                local boxClass = StaticFindObject(N.HorizontalBoxClass.name)
                content = boxClass and StaticConstructObject(boxClass, row)
                if not (content and content:IsValid()) then log("no box for the %s choices", spec.id) return false end
                for _ = 1, #spec.choices do
                    local btn = wbl:Create(world, btnClass, pc)
                    if not (btn and btn:IsValid()) then log("could not create a %s choice", spec.id) return false end
                    pcall(function() content:AddChildToHorizontalBox(btn) end)
                    buttons[#buttons + 1] = btn
                end
            else
                local btn = wbl:Create(world, btnClass, pc)
                if not (btn and btn:IsValid()) then log("could not create the %s button", spec.id) return false end
                content = btn
                buttons[1] = btn
            end
            local ok, err = pcall(function() slot:SetContent(content) end)
            if not ok then log("SetContent failed: %s", tostring(err)) return false end
            parent:AddChild(row)
            W.ApplySlotLayout(row, layout)
            local entry = { id = spec.id, row = row, buttons = buttons, label = spec.label, choices = spec.choices }
            if spec.choices then
                entry.group = UI.ChoiceGroup({
                    count = #spec.choices,
                    isDown = function(i) return ctl.IsDown(buttons[i]) end,
                    selected = function() return env.selected(spec.id) end,
                    onChoice = function(i) env.onChoice(spec.id, i) end,
                    apply = function(i, on) SetSelected(buttons[i], on) end,
                })
            else
                entry.wasDown = false
            end
            made[#made + 1] = entry
            rows[spec.id] = entry
        end
        addedTo[key] = true
        pages[key] = page
        local function reapply()
            for _, m in ipairs(made) do
                SetLabel(m.row, m.label)
                SetMinWidth(m.row, minWidth)
                if m.choices then
                    for i, c in ipairs(m.choices) do SetButtonText(m.buttons[i], c) end
                    m.group.Refresh()
                else
                    SetButtonText(m.buttons[1], env.text(m.id))
                end
            end
        end
        ExecuteInGameThreadAfterFrames(1, reapply)
        ExecuteInGameThreadAfterFrames(30, reapply)
        log("added %d benchmark rows to %s", #made, Name(page))
        return true
    end

    local function TryAdd(page)
        -- The class default and the designer template also announce themselves as new objects. Rows added to
        -- those would be copied into every page the game builds later.
        if not (page and page:IsValid() and W.IsLive(page)) then return end
        local tries = 0
        local function attempt()
            tries = tries + 1
            if AddRows(page) == false and tries < 10 then ExecuteInGameThreadAfterFrames(10, attempt) end
        end
        ExecuteInGameThreadAfterFrames(5, attempt)
    end

    -- The page class is not loadable until the game has built its menus, so keep trying for a few minutes.
    local function Hook(attempt)
        local pageClass = C.LoadObject(Config.SettingsPageClass, nil, false, true)
        if not pageClass then
            if attempt == 1 then log("settings page class not found yet, retrying") end
            if attempt < 60 then ExecuteInGameThreadWithDelay(5000, function() Hook(attempt + 1) end) end
            return
        end
        for _, page in ipairs(FindAllOf(Name(pageClass)) or {}) do
            if page:IsValid() and W.IsLive(page) then TryAdd(page) end
        end
        NotifyOnNewObject(Config.SettingsPageClass, TryAdd)
    end
    ExecuteInGameThread(function() Hook(1) end)

    ctl.IsDown = T.IsDown

    -- One line per row with each choice button's selected state, for the "rows" request.
    function ctl.Describe()
        local out = {}
        for id, r in pairs(rows) do
            local parts = {}
            for i, b in ipairs(r.buttons) do
                parts[#parts + 1] = string.format("%d:%s/%s", i, tostring(b:IsValid()), tostring(try(function() return b[N.RadioGetSelected.name](b) end)))
            end
            out[#out + 1] = id .. " " .. table.concat(parts, " ")
        end
        return table.concat(out, " | ")
    end

    -- One line per button describing why a press might not be seen, for the "uidebug" request.
    function ctl.DebugLines()
        local out = {}
        local pc = UEHelpers.GetPlayerController()
        local function Why(w)
            local depth = 0
            while w ~= nil and depth < 40 do
                if not w:IsValid() then return "visible up to the top, " .. depth .. " ancestors" end
                local vis = try(function() return w:IsVisible() end)
                if vis == false then return string.format("hidden %s depth %d", T.Name(w:GetClass()), depth) end
                w = try(function() return w:GetParent() end)
                depth = depth + 1
            end
            return "visible, " .. depth .. " ancestors"
        end
        local ids = {}
        for id in pairs(rows) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            for i, b in ipairs(rows[id].buttons) do
                local valid = b:IsValid()
                local main = valid and try(function() return b[N.RadioButton.name] end)
                local mainOk = main and main:IsValid()
                local inner = mainOk and main or nil
                if not inner and valid then
                    local root = T.InnerRoot(b)
                    inner = root and T.FindByName(root, N.RadioButton.name, 0)
                end
                out[#out + 1] = {
                    key = id .. i,
                    text = string.format("%s[%d] valid=%s %s mainVar=%s inner=%s pressed=%s hovered=%s lmb=%s", id, i, tostring(valid),
                        valid and Why(b) or "-", tostring(mainOk), tostring(inner and T.Name(inner:GetClass())),
                        tostring(inner and try(function() return inner[N.ButtonIsPressed.name](inner) end)),
                        tostring(inner and try(function() return inner[N.WidgetIsHovered.name](inner) end)),
                        tostring(C.KeyDown(pc, "LeftMouseButton"))),
                }
            end
        end
        return out
    end

    -- Redraws every button's text and every choice from env. Call when a value changes.
    function ctl.Refresh()
        for id, r in pairs(rows) do
            if r.group then
                for i, c in ipairs(r.choices) do SetButtonText(r.buttons[i], c) end
                r.group.Refresh()
            elseif r.buttons[1]:IsValid() then
                SetButtonText(r.buttons[1], env.text(id))
            end
        end
    end

    -- Calls onPress(id) once for each button pressed and released since the last poll. Choice rows call
    -- env.onChoice themselves.
    local function PollRows(onPress)
        for id, r in pairs(rows) do
            if r.group then
                r.group.Poll()
            elseif r.buttons[1]:IsValid() then
                local down = ctl.IsDown(r.buttons[1])
                if r.wasDown and not down then onPress(id) end
                r.wasDown = down
            end
        end
    end

    -- True while any page that holds our rows is visible.
    local function AnyPageVisible()
        for key, page in pairs(pages) do
            if not page:IsValid() then pages[key] = nil
            elseif UI.AllVisible(page) then return true end
        end
        return false
    end

    -- Idle cost is the probe once per ProbePolls polls, not a visibility walk for every button on every poll.
    ctl.Poll = C.IdleGate(Config.ProbePolls or 10, AnyPageVisible, PollRows)

    return ctl
end

return UI
