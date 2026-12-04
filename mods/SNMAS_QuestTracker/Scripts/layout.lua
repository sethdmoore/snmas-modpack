-- The scroll area around the tracker, its hint line, height fitting and layout invalidation.
return function(S)
    local Config, N = S.Config, S.N
    local log, try, valid, name = S.log, S.try, S.valid, S.name
    local FindChild = S.FindChild
    local VISIBLE, COLLAPSED, HIDDEN = S.VISIBLE, S.COLLAPSED, S.HIDDEN

    -- Scrolling: VerticalBox_79 moves into a ScrollBox under SizeBox_73, whose MaxDesiredHeight caps the tracker.
    -- The entries stay in VerticalBox_79, so InitTracker and the extra entries keep working unchanged.

    -- The game's styled scroll box widget holds a plain ScrollBox template with the game's scrollbar look.
    local function GameScrollStyle()
        local function find()
            local marker = N("ScrollStylePackage"):match("[^/]+$")
            for _, s in ipairs(FindAllOf(N("ScrollBoxClass"):match("[^.]+$")) or {}) do
                if valid(s) and (try(function() return s:GetFullName() end) or ""):find(marker, 1, true) then return s end
            end
        end
        local s = find()
        if not s then
            pcall(function() LoadAsset(N("ScrollStylePackage")) end)
            s = find()
        end
        return s
    end

    local function StyleScroll(scroll)
        local tmpl = GameScrollStyle()
        if tmpl then
            for _, key in ipairs({ "ScrollWidgetStyle", "ScrollBarStyle", "ScrollbarPadding" }) do
                local prop = N(key)
                local ok = pcall(function() scroll[prop] = tmpl[prop] end)
                if not ok then log("could not copy %s from the game's scroll box", prop) end
            end
        else
            log("game scroll box style not found, using the engine default")
        end
        pcall(function() scroll:SetScrollbarThickness({ X = Config.ScrollbarThickness, Y = Config.ScrollbarThickness }) end)
        pcall(function() scroll:SetAlwaysShowScrollbar(false) end)
        pcall(function() scroll:SetVisibility(VISIBLE) end)
    end

    -- Layout after wrapping: SizeBox_73 > VerticalBox > [ SizeBox (cap) > ScrollBox > VerticalBox_79, hint TextBlock ].
    -- The cap's MaxDesiredHeight is measured from the entries, and the hint sits under the scroll area.
    local layouts = {}
    local restyled = {}
    local HALIGN_RIGHT, JUSTIFY_RIGHT, HIT_TEST_INVISIBLE = 3, 2, 3
    local BUILTIN_ENTRIES = 3

    local function Construct(classPath, outer)
        local cls = StaticFindObject(classPath)
        if not valid(cls) then log("%s not found", classPath) return nil end
        local o = try(function() return StaticConstructObject(cls, outer) end)
        if not valid(o) then log("could not create %s", classPath) return nil end
        return o
    end

    local function EntryInfo(box)
        local entry = try(function() return box:GetChildAt(0) end)
        return valid(entry) and FindChild(try(function() return entry.WidgetTree.RootWidget end), N("EntryInfo")) or nil
    end

    -- The hint is a RichTextBlock that copies the entries' Info block (text style table, decorators and default
    -- style), so it renders at the objective lines' size. A plain TextBlock came out about a quarter smaller on screen
    -- at the same Font.Size. If the Info block is not found the hint falls back to a TextBlock with the style copied.
    local function NewHint(tree, box)
        local info = EntryInfo(box)
        local hint = info and Construct(N("RichTextBlockClass"), tree)
        if hint then
            for _, key in ipairs({ "TextStyleSet", "DecoratorClasses", "DefaultTextStyleOverride", "OverrideDefaultStyle" }) do
                local prop = N(key)
                if not pcall(function() hint[prop] = info[prop] end) then log("could not copy %s to the hint", prop) end
            end
        else
            hint = Construct(N("TextBlockClass"), tree)
            if not hint then return nil end
            local style = info and try(function() return info[N("DefaultTextStyleOverride")] end)
            if style then
                for _, f in ipairs({ "Font", "ColorAndOpacity", "ShadowOffset", "ShadowColorAndOpacity" }) do
                    if not pcall(function() hint[f] = style[f] end) then log("could not copy %s to the hint", f) end
                end
                pcall(function() hint:SetFont(hint.Font) end)
            else
                log("tracker text style not found, hint uses the default font")
            end
            pcall(function() hint:SetColorAndOpacity({ SpecifiedColor = Config.HintColor, ColorUseRule = 0 }) end)
        end
        pcall(function() hint:SetRenderOpacity(1) end)
        pcall(function() hint:SetJustification(JUSTIFY_RIGHT) end)
        pcall(function() hint:SetVisibility(COLLAPSED) end)
        return hint
    end

    local function IsOurOuter(w)
        if not valid(w) or name(w:GetClass()) ~= N("VerticalBoxClass"):match("[^.]+$") then return false end
        local cap = try(function() return w:GetChildAt(0) end)
        local inner = valid(cap) and try(function() return cap:GetContent() end)
        return valid(inner) and name(inner:GetClass()) == N("ScrollBoxClass"):match("[^.]+$")
    end

    local function EnsureLayout(tracker, box)
        local root = try(function() return tracker.WidgetTree.RootWidget end)
        if not valid(root) then return nil end
        local key = tracker:GetAddress()
        local content = try(function() return root:GetContent() end)
        if IsOurOuter(content) then
            local cap = content:GetChildAt(0)
            local l = { outer = content, cap = cap, scroll = cap:GetContent(), hint = try(function() return content:GetChildAt(1) end) }
            layouts[key] = l
            -- A hint from an earlier version is a TextBlock, which renders smaller, so swap it once per load.
            if not restyled[key] and valid(l.hint) and name(l.hint:GetClass()) ~= N("RichTextBlockClass"):match("[^.]+$") then
                restyled[key] = true
                local fresh = NewHint(tracker.WidgetTree, box)
                if fresh then
                    pcall(function() l.hint:RemoveFromParent() end)
                    local slot = try(function() return content:AddChildToVerticalBox(fresh) end)
                    if slot then pcall(function() slot:SetHorizontalAlignment(HALIGN_RIGHT) end) end
                    l.hint = fresh
                    log("replaced the hint line")
                end
            end
            return l
        end

        local tree = tracker.WidgetTree
        -- An earlier version put the ScrollBox straight into SizeBox_73 with a fixed cap. Reuse it.
        local scroll = valid(content) and name(content:GetClass()) == N("ScrollBoxClass"):match("[^.]+$") and content or nil
        if scroll then pcall(function() root:ClearMaxDesiredHeight() end) end
        scroll = scroll or Construct(N("ScrollBoxClass"), tree)
        local outer = Construct(N("VerticalBoxClass"), tree)
        local cap = Construct(N("SizeBoxClass"), tree)
        local hint = NewHint(tree, box)
        if not (scroll and outer and cap and hint) then return nil end
        StyleScroll(scroll)
        -- AddChild takes a widget out of its old parent first, so VerticalBox_79 and the old ScrollBox move cleanly.
        pcall(function() scroll:AddChild(box) end)
        pcall(function() cap:SetContent(scroll) end)
        pcall(function() outer:AddChild(cap) end)
        local hintSlot = try(function() return outer:AddChildToVerticalBox(hint) end)
        if hintSlot then pcall(function() hintSlot:SetHorizontalAlignment(HALIGN_RIGHT) end) end
        pcall(function() root:SetContent(outer) end)
        local l = { outer = outer, cap = cap, scroll = scroll, hint = hint }
        layouts[key] = l
        log("tracker wrapped in a scroll area with a hint line")
        return l
    end

    -- Sums the measured height of the first VisibleEntries shown entries, so exactly that many fit and
    -- scrolling starts at the next one. Render scale shrinks the cap and the entries alike, so layout units work.
    local function FitHeight(l, box, trackedCount)
        if not (l and valid(l.cap) and valid(box)) then return end
        pcall(function() box:ForceLayoutPrepass() end)
        local shown, height = 0, 0
        for i = 0, (try(function() return box:GetChildrenCount() end) or 0) - 1 do
            local c = try(function() return box:GetChildAt(i) end)
            local vis = valid(c) and try(function() return c:GetVisibility() end)
            if vis ~= nil and vis ~= COLLAPSED and vis ~= HIDDEN then
                shown = shown + 1
                if shown <= Config.VisibleEntries then
                    local size = try(function() return c:GetDesiredSize() end)
                    local pad = try(function() return c.Slot.Padding end)
                    height = height + (size and size.Y or 0) + (pad and (pad.Top + pad.Bottom) or 0)
                end
            end
        end
        local overflow = shown > Config.VisibleEntries and height > 0
        if overflow then
            pcall(function() l.cap:SetMaxDesiredHeight(height) end)
        else
            pcall(function() l.cap:ClearMaxDesiredHeight() end)
        end
        if valid(l.hint) then
            local text = string.format(Config.HintCountText, trackedCount)
            local show = overflow or (Config.ShowTrackedCount and trackedCount > BUILTIN_ENTRIES)
            pcall(function() l.hint:SetText(FText(text)) end)
            pcall(function() l.hint:SetVisibility(show and HIT_TEST_INVISIBLE or COLLAPSED) end)
        end
        return shown, height, overflow
    end

    local function ScrollTrackers(direction)
        for key, l in pairs(layouts) do
            local s = l.scroll
            if valid(s) then
                local now = try(function() return s:GetScrollOffset() end) or 0
                local stop = try(function() return s:GetScrollOffsetOfEnd() end) or 0
                local target = math.max(0, math.min(stop, now + direction * Config.ScrollStep))
                pcall(function() s:SetScrollOffset(target) end)
            else
                layouts[key] = nil
            end
        end
    end

    -- Slate global invalidation (PerfProbe turns it on) repaints a widget only when it is invalidated. Entries
    -- added at runtime, and a SetVisibility that does not change the value, do not invalidate anything, so the
    -- tracker showed stale entries until the next full rebuild.
    local function Invalidate(...)
        for _, w in ipairs({ ... }) do
            if valid(w) then pcall(function() w:InvalidateLayoutAndVolatility() end) end
        end
    end

    S.EnsureLayout, S.FitHeight, S.ScrollTrackers, S.Invalidate = EnsureLayout, FitHeight, ScrollTrackers, Invalidate
end
