-- Helpers for rows built from the game's own SettingRow and StyledRadioButton widgets, so they match the settings
-- page. A button is read by polling it, never through OnClicked:Add, because binding a Lua function to a UMG
-- delegate crashed the game natively. Load with dofile from a mod's Scripts, see SNMAS_ModManager.
local UI = {}

-- True when the widget and every widget above it is visible. UE4SS returns an invalid object, not nil, above the
-- top of a tree, so an invalid ancestor ends the walk. Only the widget itself must be valid.
function UI.AllVisible(w)
    if w == nil or not w:IsValid() then return false end
    for _ = 1, 40 do
        local ok, visible = pcall(function() return w:IsVisible() end)
        if ok and visible == false then return false end
        local ok2, parent = pcall(function() return w:GetParent() end)
        if not ok2 or parent == nil or not parent:IsValid() then return true end
        w = parent
    end
    return true
end

-- A row of mutually exclusive choices, like the game's own option rows. opts.count choices, opts.isDown(i) says
-- whether choice i is held, opts.selected() is the active index, opts.onChoice(i) stores a new one and
-- opts.apply(i, on) draws choice i as selected or not. Poll() calls onChoice once for each press and release.
function UI.ChoiceGroup(opts)
    local g, wasDown = {}, {}
    function g.Refresh()
        local active = opts.selected()
        for i = 1, opts.count do opts.apply(i, i == active) end
    end
    function g.Poll()
        for i = 1, opts.count do
            local down = opts.isDown(i)
            if wasDown[i] and not down then
                opts.onChoice(i)
                g.Refresh()
            end
            wasDown[i] = down
        end
    end
    return g
end

-- Widget helpers that read their game names from n, a mod's names.lua table with SettingRowLabel,
-- SettingRowLabelText, SettingRowMinWidth, SettingRowContentSize, RadioSetLabel, RadioLabel, RadioLabelText,
-- RadioSetSelected, RadioButton, ButtonIsPressed and WidgetIsHovered. c is SNMASCommon.
function UI.Toolkit(n, c)
    local T = {}
    local try = c.try
    function T.Name(o) return try(function() return o:GetFName():ToString() end) or "?" end
    function T.InnerRoot(w)
        local tree = try(function() return w.WidgetTree end)
        if not (tree and tree:IsValid()) then return nil end
        local r = try(function() return tree.RootWidget end)
        return r and r:IsValid() and r or nil
    end
    function T.FindByName(w, name, depth)
        if not w or depth > 12 then return nil end
        if T.Name(w) == name then return w end
        local inner = T.InnerRoot(w)
        if inner and depth > 0 then
            local f = T.FindByName(inner, name, depth + 1)
            if f then return f end
        end
        local count = try(function() return w:GetChildrenCount() end)
        for i = 0, (count or 0) - 1 do
            local child = try(function() return w:GetChildAt(i) end)
            if child and child:IsValid() then
                local f = T.FindByName(child, name, depth + 1)
                if f then return f end
            end
        end
        return nil
    end
    function T.SetRowLabel(row, text)
        if not (row and row:IsValid()) then return end
        pcall(function() row[n.SettingRowLabel.name] = FText(text) end)
        local root = T.InnerRoot(row)
        local tb = root and T.FindByName(root, n.SettingRowLabelText.name, 0)
        if tb and tb:IsValid() then pcall(function() tb:SetText(FText(text)) end) end
    end
    -- SetLabel is the AutoSettings radio button's own function. The Label variable and the TextBlock are fallbacks.
    function T.SetButtonText(btn, text)
        if not (btn and btn:IsValid()) then return end
        if not pcall(function() btn[n.RadioSetLabel.name](btn, FText(text)) end) then
            pcall(function() btn[n.RadioLabel.name] = FText(text) end)
        end
        local root = T.InnerRoot(btn)
        local tb = root and T.FindByName(root, n.RadioLabelText.name, 0)
        if tb and tb:IsValid() then pcall(function() tb:SetText(FText(text)) end) end
    end
    function T.SetSelected(btn, on)
        if btn and btn:IsValid() then pcall(function() btn[n.RadioSetSelected.name](btn, on) end) end
    end
    function T.SetMinWidth(row, width)
        if not (row and row:IsValid() and width) then return end
        pcall(function() row[n.SettingRowMinWidth.name] = width end)
        local root = T.InnerRoot(row)
        local cs = root and T.FindByName(root, n.SettingRowContentSize.name, 0)
        if cs and cs:IsValid() then pcall(function() cs:SetMinDesiredWidth(width) end) end
    end
    -- True while the radio button is pressed. A mouse press over a hovered button counts too, in case IsPressed
    -- does not report it.
    function T.IsDown(btn)
        if not (btn and btn:IsValid() and UI.AllVisible(btn)) then return false end
        local main = try(function() return btn[n.RadioButton.name] end)
        if not (main and main:IsValid()) then return false end
        if try(function() return main[n.ButtonIsPressed.name](main) end) == true then return true end
        return c.KeyDown(c.UEHelpers.GetPlayerController(), "LeftMouseButton")
            and try(function() return main[n.WidgetIsHovered.name](main) end) == true
    end
    return T
end

return UI
