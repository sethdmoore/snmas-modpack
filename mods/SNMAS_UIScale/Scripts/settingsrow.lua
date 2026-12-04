return function(S)
local C, N, Config = S.C, S.N, S.Config
local log, try, Name, Valid = C.log, C.try, C.Name, C.Valid
local W = C.Widgets
local InnerRoot, V2 = W.InnerRoot, S.V2
local Round, Clamp, Save, Apply = S.Round, S.Clamp, S.Save, S.Apply

-- A "UI Scale" row on the game's settings page, built from the page's own SettingRow and StyledSliderSetting
-- widgets so it matches. The slider is bound to no AutoSettings cvar. The mod polls it while the page is open and
-- applies the scale on release, because applying mid-drag rescales the menu under the cursor.
local menu = { page = nil, slider = nil, inner = nil, label = nil, last = nil, loop = nil }

local function ToSlider(scale) return (scale - Config.MinScale) / (Config.MaxScale - Config.MinScale) end
local function FromSlider(v) return Round(Clamp(Config.MinScale + v * (Config.MaxScale - Config.MinScale))) end
local function Snap(scale) return Round(math.floor(scale / Config.Step + 0.5) * Config.Step) end

local function SetSliderText(scale)
    if menu.label and menu.label:IsValid() then
        pcall(function() menu.label:SetText(FText(string.format("%d%%", math.floor(scale * 100 + 0.5)))) end)
    end
end

-- AutoSettings resets the slider from its (unbound) cvar when the row is first drawn, so a value change only
-- counts when the player dragged or focused the slider. Any other change is put back.
local function PollSlider()
    if not (menu.page and menu.page:IsValid() and menu.inner and menu.inner:IsValid()) then
        if menu.loop then CancelDelayedAction(menu.loop) end
        menu.loop, menu.page, menu.inner, menu.label = nil, nil, nil, nil
        return
    end
    local v = try(function() return menu.inner:GetValue() end)
    if not v then return end
    local scale = Snap(FromSlider(v))
    local captured = try(function() return menu.inner:HasMouseCapture() end)
    if captured then menu.dragged = true end
    if scale ~= menu.last then
        if captured then
            SetSliderText(scale)
        elseif menu.dragged or try(function() return menu.inner:HasAnyUserFocus() end) then
            menu.dragged = false
            menu.last = scale
            SetSliderText(scale)
            Save(scale)
            Apply(scale, false)
        else
            pcall(function() menu.inner:SetValue(ToSlider(menu.last)) end)
            SetSliderText(menu.last)
        end
    elseif S.current and S.current ~= menu.last and not captured then
        -- The scale changed through the keys while the page was open.
        menu.last = S.current
        pcall(function() menu.inner:SetValue(ToSlider(S.current)) end)
        SetSliderText(S.current)
    else
        -- The slider's own Blueprint rewrites the label on every change, so keep it showing the percentage.
        SetSliderText(menu.last)
    end
end

-- In SettingRow, "Label" is the FText variable and "LabelText" is the TextBlock. PreConstruct copies the
-- variable into the TextBlock, whose designer text is "SETTING LABEL".
local function RowTextBlock(row)
    local root = InnerRoot(row)
    return root and W.FindByName(root, N.SettingRowLabelText.name)
end

local function RowLabel(row)
    local tb = RowTextBlock(row)
    return tb and try(function() return tb:GetText():ToString() end)
end

local function SetRowLabel(row)
    if not (row and row:IsValid()) then return end
    local ok, err = pcall(function() row[N.SettingRowLabel.name] = FText(Config.SettingLabel) end)
    if not ok then log("Label variable not set: %s", tostring(err)) end
    local tb = RowTextBlock(row)
    if not (tb and tb:IsValid()) then log("row has no LabelText TextBlock") return end
    ok, err = pcall(function() tb:SetText(FText(Config.SettingLabel)) end)
    if not ok then log("LabelText SetText failed: %s", tostring(err)) end
end

-- Rows this mod added, from this or an earlier Lua state. Earlier versions left the placeholder label.
local function IsOurRow(row)
    local text = RowLabel(row)
    if not text then return false end
    text = text:upper()
    return text == Config.SettingLabel:upper() or text == N.SettingRowPlaceholder.name
end

-- The page designer gives each row's ContentSize SizeBox a min width (200 on the Video page). A row made at
-- runtime gets 0, which squeezes the slider to almost nothing.
local function ContentMinWidth(row)
    local root = InnerRoot(row)
    local cs = root and W.FindByName(root, N.SettingRowContentSize.name)
    return cs and try(function() return cs.MinDesiredWidth end)
end

local function SetContentMinWidth(row, width)
    if not (row and row:IsValid() and width) then return end
    pcall(function() row[N.SettingRowMinWidth.name] = width end)
    local root = InnerRoot(row)
    local cs = root and W.FindByName(root, N.SettingRowContentSize.name)
    if cs and cs:IsValid() then
        local ok, err = pcall(function() cs:SetMinDesiredWidth(width) end)
        if not ok then log("ContentSize SetMinDesiredWidth failed: %s", tostring(err)) end
    end
end

-- Logs a row's widget tree with the layout values that decide the slider's width.
local function DumpRow(tag, row)
    local sbl = StaticFindObject(N.SlateBlueprintLibrary.name)
    local function sizeOf(w)
        local d = try(function() return w:GetDesiredSize() end)
        local g = try(function() return w:GetCachedGeometry() end)
        local l = g and sbl and sbl:IsValid() and try(function() return sbl:GetLocalSize(g) end)
        return V2(d), V2(l)
    end
    local function slotText(w)
        local sl = try(function() return w.Slot end)
        if not (sl and sl:IsValid()) then return "no slot" end
        local cls = Name(sl:GetClass())
        local parts = { cls }
        local size = try(function() return sl.Size end)
        if size then parts[#parts + 1] = string.format("size rule %s value %s", tostring(try(function() return size.SizeRule end)), tostring(try(function() return size.Value end))) end
        local pad = try(function() return sl.Padding end)
        if pad then parts[#parts + 1] = string.format("pad %s,%s,%s,%s", tostring(try(function() return pad.Left end)), tostring(try(function() return pad.Top end)), tostring(try(function() return pad.Right end)), tostring(try(function() return pad.Bottom end))) end
        parts[#parts + 1] = "halign " .. tostring(try(function() return sl.HorizontalAlignment end))
        return table.concat(parts, " ")
    end
    local function extra(w)
        local cls = Name(w:GetClass())
        if cls == "SizeBox" then
            return string.format(" width override %s (%s) min width %s (%s)", tostring(try(function() return w.WidthOverride end)), tostring(try(function() return w.bOverride_WidthOverride end)), tostring(try(function() return w.MinDesiredWidth end)), tostring(try(function() return w.bOverride_MinDesiredWidth end)))
        elseif cls == "TextBlock" then
            return string.format(" min width %s text '%s'", tostring(try(function() return w.MinDesiredWidth end)), tostring(try(function() return w:GetText():ToString() end)))
        end
        return ""
    end
    local function walk(w, path, depth)
        if depth > 10 then return end
        local d, l = sizeOf(w)
        log("  %s %s [%s] desired %s geometry %s %s%s", tag, path, Name(w:GetClass()), d, l, slotText(w), extra(w))
        local inner = InnerRoot(w)
        if inner then return walk(inner, path .. ">" .. Name(inner), depth + 1) end
        local n = try(function() return w:GetChildrenCount() end)
        for i = 0, (n or 0) - 1 do
            local c = try(function() return w:GetChildAt(i) end)
            if c and c:IsValid() then walk(c, path .. "/" .. Name(c), depth + 1) end
        end
    end
    log("row dump %s: label '%s'", tag, tostring(RowLabel(row)))
    walk(row, Name(row), 0)
end


-- The slider's Blueprint writes the raw value into TextLabel on every change, so the poll alone shows it for
-- up to one poll interval of a drag. This post hook writes the percentage right after each native write.
local sliderHooked = false
local function HookSliderLabel()
    if sliderHooked then return end
    local ok, err = pcall(function()
        RegisterHook(Config.SliderClass .. ":" .. N.SliderChangedEvent.name, function() end, function(ctx)
            local w = try(function() return ctx:get() end)
            if not (w and menu.slider and menu.inner and menu.inner:IsValid() and menu.last) then return end
            if w:GetAddress() ~= menu.slider:GetAddress() then return end
            local v = try(function() return menu.inner:GetValue() end)
            SetSliderText(v and Snap(FromSlider(v)) or menu.last)
        end)
    end)
    sliderHooked = ok
    log("slider label hook %s", ok and "registered" or ("failed: " .. tostring(err)))
end

local function BindSlider(page, slider)
    HookSliderLabel()
    menu.page, menu.slider, menu.dragged = page, slider, false
    menu.inner = try(function() return slider[N.SliderInner.name] end)
    menu.label = try(function() return slider[N.SliderTextLabel.name] end)
    local scale = S.current or S.LoadSaved() or Config.Scale
    menu.last = scale
    pcall(function() menu.inner:SetStepSize(Config.Step / (Config.MaxScale - Config.MinScale)) end)
    pcall(function() menu.inner:SetValue(ToSlider(scale)) end)
    SetSliderText(scale)
    if menu.loop then CancelDelayedAction(menu.loop) end
    menu.loop = LoopInGameThreadWithDelay(Config.SliderPollMs, function() pcall(PollSlider) end)
end

local addedTo = {}

local function AddSettingsRow(page)
    if not (page and page:IsValid()) then return end
    local key = page:GetAddress()
    if addedTo[key] then return true end
    local root = InnerRoot(page)
    local rows = root and W.FindAll(root, N.SettingRowClass.name, { maxDepth = 13 }) or {}
    if #rows == 0 then log("settings page has no SettingRow yet") return false end

    -- Rows from an earlier Lua state (hot reload) or an earlier version are removed and rebuilt, so each page
    -- holds exactly one.
    local natives, removed = {}, 0
    for _, r in ipairs(rows) do
        if IsOurRow(r) then
            pcall(function() r:RemoveFromParent() end)
            removed = removed + 1
        else
            natives[#natives + 1] = r
        end
    end
    if removed > 0 then log("removed %d old %s row(s)", removed, Config.SettingLabel) end
    if #natives == 0 then return false end

    local anchorRow = natives[1]
    local template = anchorRow
    for _, r in ipairs(natives) do
        local rr = InnerRoot(r)
        if rr and W.FindAll(rr, N.SliderClass.name, { maxDepth = 13 })[1] then template = r break end
    end
    local minWidth = ContentMinWidth(template)
    local parent = try(function() return anchorRow:GetParent() end)
    local rowClass = anchorRow:GetClass()
    local sliderClass = C.LoadObject(Config.SliderClass)
    if not (Valid(parent) and sliderClass) then return false end

    local row = W.Create(rowClass)
    local slider = W.Create(sliderClass)
    if not (row and slider) then log("could not create the settings row") return false end
    SetRowLabel(row)
    SetContentMinWidth(row, minWidth)
    -- SettingContent is the row's NamedSlot. Fall back to finding it in the row's tree if it is not a variable.
    local slot = try(function() return row[N.SettingRowContent.name] end)
    if not (slot and slot:IsValid()) then
        local rr = InnerRoot(row)
        slot = rr and W.FindFirstOfClass(rr, N.NamedSlotClass.name, 13)
    end
    if not (slot and slot:IsValid()) then log("row has no NamedSlot for the slider") return false end
    local ok, err = pcall(function() slot:SetContent(slider) end)
    if not ok then log("SetContent failed: %s", tostring(err)) return false end
    local idx = try(function() return parent:GetChildIndex(anchorRow) end)
    local how = idx and idx >= 0 and W.InsertAt(parent, idx, row, { size = true }) or (parent:AddChild(row) and "AddChild")
    addedTo[key] = true

    BindSlider(page, slider)
    log("added %s slider to %s via %s, content min width %s", Config.SettingLabel, Name(page), tostring(how), tostring(minWidth))
    -- PreConstruct and Construct run when the row is first drawn and copy the row's variables over the
    -- widgets, so apply the label and width again after that.
    local function reapply()
        SetRowLabel(row)
        SetContentMinWidth(row, minWidth)
    end
    ExecuteInGameThreadAfterFrames(1, reapply)
    ExecuteInGameThreadAfterFrames(30, function()
        reapply()
        if Config.DebugDumpSettings then
            DumpRow("native", template)
            DumpRow("ours", row)
        end
    end)
    return true
end

local function TryAddRow(page)
    local tries = 0
    local function attempt()
        tries = tries + 1
        if AddSettingsRow(page) == false and tries < 10 then ExecuteInGameThreadAfterFrames(10, attempt) end
    end
    ExecuteInGameThreadAfterFrames(5, attempt)
end


-- The settings page class is not loaded at a cold start, so it is looked up again every few seconds until the game
-- has loaded it. NotifyOnNewObject needs the class to exist when it is registered.
local function SetupSettingsRow(quiet)
    local pageClass = C.LoadObject(Config.SettingsPageClass, nil, quiet)
    if not pageClass then return false end
    -- The game builds the settings menu once and reuses it, so pages that already exist get the row now.
    local found = 0
    for _, page in ipairs(FindAllOf(Name(pageClass)) or {}) do
        if page:IsValid() and W.IsLive(page) then
            found = found + 1
            TryAddRow(page)
        end
    end
    log("found %d live settings page(s)", found)
    NotifyOnNewObject(Config.SettingsPageClass, function(page) TryAddRow(page) end)
    return true
end
S.SetupSettingsRow = SetupSettingsRow
end
