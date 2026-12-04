-- SNMAS_UIScale: scales the whole game UI through UserInterfaceSettings.ApplicationScale.
-- PageUp and PageDown step the scale, Home restores the game's own value. The choice is saved in uiscale.txt.

local UEHelpers = require("UEHelpers")

local function ModRoot()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
end
local ROOT = ModRoot()
local Config = dofile(ROOT .. "/Scripts/config.lua")
-- Every game name this mod depends on, checked against the game files by `just verify`.
local N = dofile(ROOT .. "/Scripts/names.lua")
local SAVE_FILE = ROOT .. "/uiscale.txt"

local function log(fmt, ...) print(string.format("[UIScale] " .. fmt .. "\n", ...)) end
local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local function Round(x) return math.floor(x * 100 + 0.5) / 100 end
local function Clamp(x) return math.max(Config.MinScale, math.min(Config.MaxScale, x)) end

local function LoadSaved()
    local f = io.open(SAVE_FILE, "r")
    if not f then return nil end
    local v = tonumber(f:read("l") or "")
    f:close()
    return v
end

local function Save(scale)
    local f = io.open(SAVE_FILE, "w")
    if not f then log("cannot write %s", SAVE_FILE) return end
    f:write(string.format("%.2f\n", scale))
    f:close()
end

-- The CDO's value before this mod changed it. A hot reload sees the changed value, so the first one read
-- is kept in a UE4SS shared variable, which survives reloads.
local function LoadShared(name)
    local ok, v = pcall(function() return ModRef:GetSharedVariable(name) end)
    if ok then return v end
    return nil
end
local function SaveShared(name, v) pcall(function() ModRef:SetSharedVariable(name, v) end) end

local function Settings()
    local s = StaticFindObject(N.UserInterfaceSettings.name)
    if s and s:IsValid() then return s end
    return nil
end

local function ViewportScale()
    local wll = StaticFindObject(N.WidgetLayoutLibrary.name)
    local world = UEHelpers.GetWorld()
    if not (wll and wll:IsValid() and world and world:IsValid()) then return nil end
    return try(function() return wll:GetViewportScale(world) end)
end

local original = LoadShared("UIScale.original")
local current = nil

-- On-screen status through the game's own message widget, as in PerfProbe.
-- SetErrorMessage takes (Message, ErrorColorOverride, Duration).
local msg = { widget = nil, gen = 0 }
local MSG_PACKAGE = N.MessagePackage.name
local MSG_CLASS = N.MessageClass.name
local function ShowMessage(text)
    log("%s", text)
    if not Config.ShowMessages then return end
    local ok, err = pcall(function()
        local cls = StaticFindObject(MSG_CLASS)
        if not (cls and cls:IsValid()) then
            LoadAsset(MSG_PACKAGE)
            cls = StaticFindObject(MSG_CLASS)
        end
        if not (cls and cls:IsValid()) then error("message widget class not found") end
        if not (msg.widget and msg.widget:IsValid()) then
            local wbl = StaticFindObject(N.WidgetBlueprintLibrary.name)
            msg.widget = wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController())
            msg.widget:AddToViewport(1000)
        end
        msg.widget[N.MessageFunction.name](msg.widget, text, { R = 0.6, G = 0.8, B = 1.0, A = 1.0 }, Config.MessageSeconds)
        msg.gen = msg.gen + 1
        local gen = msg.gen
        ExecuteInGameThreadWithDelay(Config.MessageSeconds * 1000 + 500, function()
            if gen == msg.gen and msg.widget and msg.widget:IsValid() then
                pcall(function() msg.widget:RemoveFromParent() end)
                msg.widget = nil
            end
        end)
    end)
    if not ok then log("message failed: %s", tostring(err)) end
end

-- Slate may hold the old DPI scale until the viewport changes size. Re-applying the current resolution
-- forces that layout pass.
local function RefreshLayout()
    local gus = try(function() return StaticFindObject(N.GameUserSettings.name):GetGameUserSettings() end)
    if gus and gus:IsValid() then
        pcall(function() gus:ApplyResolutionSettings(false) end)
        log("re-applied resolution to refresh the UI layout")
    end
end

local function Apply(scale, announce)
    local s = Settings()
    if not s then log("UserInterfaceSettings not found") return end
    if original == nil then
        original = try(function() return s[N.ApplicationScale.name] end) or 1.0
        SaveShared("UIScale.original", original)
        log("game's own ApplicationScale is %.2f", original)
    end
    scale = Round(Clamp(scale))
    local previous = try(function() return s[N.ApplicationScale.name] end)
    local before = ViewportScale()
    local ok, err = pcall(function() s[N.ApplicationScale.name] = scale end)
    if not ok then log("setting ApplicationScale failed: %s", tostring(err)) return end
    current = scale
    if announce then ShowMessage(string.format("UI scale %d%%", math.floor(scale * 100 + 0.5))) end
    ExecuteInGameThreadAfterFrames(2, function()
        local after = ViewportScale()
        log("ApplicationScale %s -> %.2f, viewport scale %s -> %s", tostring(previous), scale, tostring(before), tostring(after))
        local scaleChanged = previous and math.abs(previous - scale) > 1e-4
        if Config.RefreshIfUnchanged and scaleChanged and before and after and math.abs(before - after) < 1e-4 then
            RefreshLayout()
        end
    end)
end

local function Name(o) return try(function() return o:GetFName():ToString() end) or "?" end
local function V2(v) return v and string.format("(%.1f,%.1f)", v.X or 0, v.Y or 0) or "nil" end

-- The HUD anchors some parts to the top-left corner with offsets laid out for a 1080-unit-tall canvas, which is
-- what the game's curve gives at its own scale. A smaller scale makes the canvas taller, so a bar placed at the
-- bottom of 1080 units ends up above the bottom edge. Each top-left-anchored part inside a canvas that covers the
-- whole screen is re-anchored to the nearest edge or center, keeping its distance from that edge. At the game's
-- own scale nothing moves.

local function SlotText(slot)
    local a = try(function() return slot:GetAnchors() end)
    return string.format("anchors %s-%s pos %s size %s align %s autosize %s",
        V2(a and a.Minimum), V2(a and a.Maximum), V2(try(function() return slot:GetPosition() end)),
        V2(try(function() return slot:GetSize() end)), V2(try(function() return slot:GetAlignment() end)),
        tostring(try(function() return slot:GetAutoSize() end)))
end

local function InnerRoot(w)
    local tree = try(function() return w.WidgetTree end)
    if not (tree and tree:IsValid()) then return nil end
    local r = try(function() return tree.RootWidget end)
    if r and r:IsValid() then return r end
    return nil
end

local function IsFullStretch(slot)
    local a = try(function() return slot:GetAnchors() end)
    local p = try(function() return slot:GetPosition() end)
    local z = try(function() return slot:GetSize() end)
    return a and p and z and a.Minimum.X == 0 and a.Minimum.Y == 0 and a.Maximum.X == 1 and a.Maximum.Y == 1
        and p.X == 0 and p.Y == 0 and z.X == 0 and z.Y == 0
end

-- Calls visit(child, canvasSlot, full, path) for every child of every panel under w, entering nested user widgets.
-- full is true while every canvas above the child covers the whole screen.
local function Walk(w, full, depth, path, visit)
    if depth > 8 then return end
    local inner = InnerRoot(w)
    if inner then return Walk(inner, full, depth + 1, path .. ">" .. Name(inner), visit) end
    local n = try(function() return w:GetChildrenCount() end)
    if not n then return end
    local cls = Name(w:GetClass())
    local isCanvas = cls == N.CanvasPanelClass.name
    -- Fixes the health bar staying put: the HUD's alive screen sits two single-child containers below the
    -- full-screen PlayerUI slot, so full passes through every panel except those that size or stack children.
    local fillsChildren = not ({ SizeBox = true, ScaleBox = true, VerticalBox = true, HorizontalBox = true,
        ScrollBox = true, GridPanel = true, UniformGridPanel = true, WrapBox = true })[cls]
    for i = 0, n - 1 do
        local c = try(function() return w:GetChildAt(i) end)
        if c and c:IsValid() then
            local slot = try(function() return c.Slot end)
            local cslot = nil
            if isCanvas and slot and slot:IsValid() and Name(slot:GetClass()) == N.CanvasPanelSlotClass.name then cslot = slot end
            local childPath = path .. "/" .. Name(c)
            visit(c, cslot, full and cslot ~= nil, childPath)
            local childFull = false
            if cslot then childFull = full and IsFullStretch(cslot) elseif fillsChildren then childFull = full end
            Walk(c, childFull, depth + 1, childPath, visit)
        end
    end
end

local function HudRoot()
    local hud = FindFirstOf(N.HudClass.name)
    if not (hud and hud:IsValid()) then return nil end
    return hud, InnerRoot(hud)
end

local function DumpHud(tag, filter)
    local hud, root = HudRoot()
    if not root then log("dump %s: no HUD", tag) return end
    log("dump %s: viewport scale %s", tag, tostring(ViewportScale()))
    Walk(root, true, 0, Name(root), function(c, cslot, full, path)
        if cslot and (not filter or path:find(filter)) then
            log("  %s%s: %s", path, full and " [full]" or "", SlotText(cslot))
        end
    end)
end

local anchored = {}

local function SlotBox(child, slot)
    local pos = slot:GetPosition()
    local size = slot:GetSize()
    if try(function() return slot:GetAutoSize() end) then
        local d = try(function() return child:GetDesiredSize() end)
        if d then size = d end
    end
    local al = slot:GetAlignment()
    return pos.X - al.X * size.X, pos.Y - al.Y * size.Y, size.X, size.Y, pos
end

local function Side(lo, len, ref)
    local center = lo + len / 2
    if center < ref / 3 then return 0 end
    if center > ref * 2 / 3 then return 1 end
    return 0.5
end

local hudSeen = nil
local function FixHud()
    if hudSeen and hudSeen:IsValid() then return end
    local hud, root = HudRoot()
    if not (root and Name(root:GetClass()) == N.CanvasPanelClass.name) then return end
    -- The layout reference is the canvas size at the game's own scale, in Slate units.
    local wll = StaticFindObject(N.WidgetLayoutLibrary.name)
    local world = UEHelpers.GetWorld()
    local px = wll and wll:IsValid() and world and world:IsValid() and try(function() return wll:GetViewportSize(world) end)
    local vs = ViewportScale()
    local s = Settings()
    local app = s and try(function() return s[N.ApplicationScale.name] end)
    if not (px and vs and app and app > 0 and original) then return end
    local nativeScale = vs / app * original
    local refW, refH = px.X / nativeScale, px.Y / nativeScale
    hudSeen = hud
    if Config.DebugDumpHud then DumpHud("before fix") end
    log("fixing HUD anchors, reference canvas %.0f x %.0f", refW, refH)
    Walk(root, true, 0, Name(root), function(c, cslot, full, path)
        if not (cslot and full) or anchored[c:GetAddress()] then return end
        local a = cslot:GetAnchors()
        -- The R hotbar ring stretches to the screen minus fixed margins, and its inner circle sits in a ScaleBox
        -- that fits that area. Its size in pixels then stays the same at any UI scale while its icons scale.
        -- Pinning the ring to its size at the game's own scale makes both scale together.
        if Config.FixedSizeWidgets[Name(c)] and a.Minimum.X == 0 and a.Minimum.Y == 0 and a.Maximum.X == 1 and a.Maximum.Y == 1 then
            anchored[c:GetAddress()] = true
            local lt, rb = cslot:GetPosition(), cslot:GetSize()
            local w, h = refW - lt.X - rb.X, refH - lt.Y - rb.Y
            cslot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
            cslot:SetAlignment({ X = 0.5, Y = 0.5 })
            cslot:SetPosition({ X = (lt.X - rb.X) / 2, Y = (lt.Y - rb.Y) / 2 })
            cslot:SetSize({ X = w, Y = h })
            log("pinned %s to %.0f x %.0f, was margins %s %s", path, w, h, V2(lt), V2(rb))
            return
        end
        if not (a.Minimum.X == 0 and a.Minimum.Y == 0 and a.Maximum.X == 0 and a.Maximum.Y == 0) then return end
        anchored[c:GetAddress()] = true
        local x, y, w, h, pos = SlotBox(c, cslot)
        local ax, ay = Side(x, w, refW), Side(y, h, refH)
        if ax == 0 and ay == 0 then return end
        cslot:SetAnchors({ Minimum = { X = ax, Y = ay }, Maximum = { X = ax, Y = ay } })
        cslot:SetPosition({ X = pos.X - ax * refW, Y = pos.Y - ay * refH })
        log("re-anchored %s to (%.1f,%.1f), was %s", path, ax, ay, V2(pos))
    end)
end

local function Step(delta)
    local base = current or LoadSaved() or Config.Scale
    local scale = Round(Clamp(base + delta))
    Save(scale)
    Apply(scale, true)
    if Config.DebugDumpHud then ExecuteInGameThreadAfterFrames(3, function() pcall(DumpHud, "after step", Config.DumpFilter) end) end
end

local function Reset()
    local scale = original or 1.0
    os.remove(SAVE_FILE)
    Apply(scale, false)
    ShowMessage(string.format("UI scale reset to %d%%", math.floor(scale * 100 + 0.5)))
end

-- A "UI Scale" row on the game's settings page, built from the page's own SettingRow and StyledSliderSetting
-- widgets so it matches. The slider is bound to no AutoSettings cvar. The mod polls it while the page is open and
-- applies the scale on release, because applying mid-drag rescales the menu under the cursor.
local menu = { page = nil, slider = nil, inner = nil, label = nil, last = nil, loop = nil }

-- quiet skips the log line and the LoadAsset, for the retries that wait for the game to load a class.
local function LoadClass(path, quiet)
    local c = StaticFindObject(path)
    if not (c and c:IsValid()) and not quiet then
        pcall(LoadAsset, path:match("^(.-)%."))
        c = StaticFindObject(path)
    end
    if c and c:IsValid() then return c end
    if not quiet then log("class not found: %s", path) end
    return nil
end

local function FindChildOfClass(w, className, depth)
    if depth > 12 then return nil end
    local n = try(function() return w:GetChildrenCount() end)
    if not n then return nil end
    for i = 0, n - 1 do
        local c = try(function() return w:GetChildAt(i) end)
        if c and c:IsValid() then
            if Name(c:GetClass()) == className then return c end
            local found = FindChildOfClass(c, className, depth + 1)
            if found then return found end
        end
    end
    return nil
end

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
    elseif current and current ~= menu.last and not captured then
        -- The scale changed through the keys while the page was open.
        menu.last = current
        pcall(function() menu.inner:SetValue(ToSlider(current)) end)
        SetSliderText(current)
    else
        -- The slider's own Blueprint rewrites the label on every change, so keep it showing the percentage.
        SetSliderText(menu.last)
    end
end

local function FindAllOfClassIn(w, className, out, depth)
    if depth > 12 then return out end
    local n = try(function() return w:GetChildrenCount() end)
    if not n then return out end
    for i = 0, n - 1 do
        local c = try(function() return w:GetChildAt(i) end)
        if c and c:IsValid() then
            if Name(c:GetClass()) == className then out[#out + 1] = c end
            FindAllOfClassIn(c, className, out, depth + 1)
        end
    end
    return out
end

local function FindByName(w, name, depth)
    if not w or depth > 12 then return nil end
    if Name(w) == name then return w end
    local inner = InnerRoot(w)
    if inner and depth > 0 then
        local f = FindByName(inner, name, depth + 1)
        if f then return f end
    end
    local n = try(function() return w:GetChildrenCount() end)
    for i = 0, (n or 0) - 1 do
        local c = try(function() return w:GetChildAt(i) end)
        if c and c:IsValid() then
            local f = FindByName(c, name, depth + 1)
            if f then return f end
        end
    end
    return nil
end

-- In SettingRow, "Label" is the FText variable and "LabelText" is the TextBlock. PreConstruct copies the
-- variable into the TextBlock, whose designer text is "SETTING LABEL".
local function RowTextBlock(row)
    local root = InnerRoot(row)
    return root and FindByName(root, N.SettingRowLabelText.name, 0)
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
    local cs = root and FindByName(root, N.SettingRowContentSize.name, 0)
    return cs and try(function() return cs.MinDesiredWidth end)
end

local function SetContentMinWidth(row, width)
    if not (row and row:IsValid() and width) then return end
    pcall(function() row[N.SettingRowMinWidth.name] = width end)
    local root = InnerRoot(row)
    local cs = root and FindByName(root, N.SettingRowContentSize.name, 0)
    if cs and cs:IsValid() then
        local ok, err = pcall(function() cs:SetMinDesiredWidth(width) end)
        if not ok then log("ContentSize SetMinDesiredWidth failed: %s", tostring(err)) end
    end
end

local function SlotLayout(w)
    local sl = try(function() return w.Slot end)
    if not (sl and sl:IsValid()) then return nil end
    local pad = try(function() return sl.Padding end)
    local size = try(function() return sl.Size end)
    return {
        pad = pad and { Left = pad.Left, Top = pad.Top, Right = pad.Right, Bottom = pad.Bottom },
        h = try(function() return sl.HorizontalAlignment end),
        v = try(function() return sl.VerticalAlignment end),
        size = size and { SizeRule = size.SizeRule, Value = size.Value },
    }
end

local function ApplySlotLayout(w, l)
    local sl = l and try(function() return w.Slot end)
    if not (sl and sl:IsValid()) then return end
    if l.pad then pcall(function() sl:SetPadding(l.pad) end) end
    if l.h then pcall(function() sl:SetHorizontalAlignment(l.h) end) end
    if l.v then pcall(function() sl:SetVerticalAlignment(l.v) end) end
    if l.size then pcall(function() sl:SetSize(l.size) end) end
end

-- InsertChildAt is not callable on the page's box, so insert by taking the later rows out, adding ours, and
-- putting them back with their slot layout.
local function InsertAt(parent, idx, row)
    local ok, err = pcall(function() parent:InsertChildAt(idx, row) end)
    if ok then return "InsertChildAt" end
    log("InsertChildAt failed, reordering instead: %s", tostring(err))
    local n = try(function() return parent:GetChildrenCount() end) or 0
    local kids, layouts = {}, {}
    for i = idx, n - 1 do
        local c = try(function() return parent:GetChildAt(i) end)
        if c and c:IsValid() then kids[#kids + 1] = c end
    end
    for k, c in ipairs(kids) do
        layouts[k] = SlotLayout(c)
        pcall(function() c:RemoveFromParent() end)
    end
    parent:AddChild(row)
    for k, c in ipairs(kids) do
        if c:IsValid() then
            pcall(function() parent:AddChild(c) end)
            ApplySlotLayout(c, layouts[k])
        end
    end
    return "reorder"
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
    local scale = current or LoadSaved() or Config.Scale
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
    local rows = root and FindAllOfClassIn(root, N.SettingRowClass.name, {}, 0) or {}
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
        if rr and FindAllOfClassIn(rr, N.SliderClass.name, {}, 0)[1] then template = r break end
    end
    local minWidth = ContentMinWidth(template)
    local parent = try(function() return anchorRow:GetParent() end)
    local rowClass = anchorRow:GetClass()
    local sliderClass = LoadClass(Config.SliderClass)
    local wbl = StaticFindObject(N.WidgetBlueprintLibrary.name)
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    if not (parent and parent:IsValid() and sliderClass and wbl and wbl:IsValid()) then return false end

    local row = wbl:Create(world, rowClass, pc)
    local slider = wbl:Create(world, sliderClass, pc)
    if not (row and row:IsValid() and slider and slider:IsValid()) then log("could not create the settings row") return false end
    SetRowLabel(row)
    SetContentMinWidth(row, minWidth)
    -- SettingContent is the row's NamedSlot. Fall back to finding it in the row's tree if it is not a variable.
    local slot = try(function() return row[N.SettingRowContent.name] end)
    if not (slot and slot:IsValid()) then
        local rr = InnerRoot(row)
        slot = rr and FindChildOfClass(rr, N.NamedSlotClass.name, 0)
    end
    if not (slot and slot:IsValid()) then log("row has no NamedSlot for the slider") return false end
    local ok, err = pcall(function() slot:SetContent(slider) end)
    if not ok then log("SetContent failed: %s", tostring(err)) return false end
    local idx = try(function() return parent:GetChildIndex(anchorRow) end)
    local how = idx and idx >= 0 and InsertAt(parent, idx, row) or (parent:AddChild(row) and "AddChild")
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

-- Live pages sit under the transient game instance. Class defaults and the settings menu's designer templates
-- live under /Game or Default__ and must not be touched.
local function IsLivePage(page)
    local full = try(function() return page:GetFullName() end) or ""
    local path = full:match(" (.+)$") or full
    return path:find("^/Engine/Transient") ~= nil and not path:find("Default__", 1, true)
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
    local pageClass = LoadClass(Config.SettingsPageClass, quiet)
    if not pageClass then return false end
    -- The game builds the settings menu once and reuses it, so pages that already exist get the row now.
    local found = 0
    for _, page in ipairs(FindAllOf(Name(pageClass)) or {}) do
        if page:IsValid() and IsLivePage(page) then
            found = found + 1
            TryAddRow(page)
        end
    end
    log("found %d live settings page(s)", found)
    NotifyOnNewObject(Config.SettingsPageClass, function(page) TryAddRow(page) end)
    return true
end

if Config.SettingsSlider then
    ExecuteInGameThread(function()
        if SetupSettingsRow(false) then return end
        -- The game may load the page class only when a player first opens Options, so there is no limit.
        local retry
        retry = LoopInGameThreadWithDelay(Config.SettingsPageRetryMs, function()
            local ok, done = pcall(SetupSettingsRow, true)
            if ok and done then CancelDelayedAction(retry) end
        end)
    end)
end

-- The shared library loads only when a key is set, so a default install does not depend on it.
local function ClaimKey(id, label, configName, press)
    if not Config[configName] then return end
    local C = require("SNMASCommon")
    C.Keys.Claim({ mod = "SNMAS_UIScale", id = id, label = label, configured = Config[configName], configName = configName, dedupe = 0.2,
        onPress = function() local ok, err = pcall(press) if not ok then log("error: %s", tostring(err)) end end })
end
ClaimKey("Bigger", "UI scale up", "KeyBigger", function() Step(Config.Step) end)
ClaimKey("Smaller", "UI scale down", "KeySmaller", function() Step(-Config.Step) end)
ClaimKey("Reset", "UI scale reset", "KeyReset", Reset)

-- Apply as early as possible so the main menu already uses the scale.
ExecuteInGameThread(function()
    local ok, err = pcall(Apply, LoadSaved() or Config.Scale, false)
    if not ok then log("startup apply failed: %s", tostring(err)) end
end)

-- The HUD is recreated on respawn and map loads. Checking is cheap while the known HUD is still valid.
if Config.FixHudAnchors then
    LoopInGameThreadWithDelay(2000, function()
        local ok, err = pcall(FixHud)
        if not ok then log("HUD fix failed: %s", tostring(err)) end
    end)
end

log("loaded (keys: %s bigger, %s smaller, %s reset)", Config.KeyBigger or "none", Config.KeySmaller or "none", Config.KeyReset or "none")
