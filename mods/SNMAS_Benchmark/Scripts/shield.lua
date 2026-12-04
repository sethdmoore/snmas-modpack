-- The spoiler shield: a black full-screen widget with a progress line and a Cancel button, and the polling that
-- turns a Cancel press or Escape into a stop request.
return function(S)
local C, N, Config, ROOT = S.C, S.N, S.Config, S.ROOT
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

-- The loading screen sets a sound mix when it is shown, and nothing in its asset clears it, so this does.
S.RemoveShield = function()
    local live = {}
    if S.shield and S.shield:IsValid() then live[1] = S.shield end
    -- After a hot reload the widget from the old run is still on screen, and only the camera variable remembers it.
    if not S.shield and C.LoadShared(S.CAM_VAR) ~= "" then
        for _, w in ipairs(FindAllOf(N.ShieldClass.name:match("[^.]+$")) or {}) do
            if w:IsValid() then live[#live + 1] = w end
        end
    end
    for _, w in ipairs(live) do try(function() w[N.RemoveFromParent.name](w) end) end
    S.shield, S.shieldText, S.cancelButton, S.shieldBox = nil, nil, nil, nil
    if S.cursorChanged then
        S.cursorChanged = false
        local _, pc = C.PlayerObjects()
        local wbl = StaticFindObject(C.Names.WidgetBlueprintLibrary.name)
        if pc then
            try(function() pc[N.ShowCursor.name] = false end)
            if wbl and wbl:IsValid() then try(function() wbl[N.InputGameOnly.name](wbl, pc) end) end
        end
    end
end

-- The shield is the game's SplashScreen widget, which plays no sound, with its Border turned black and its Image
-- showing the Kindred logo. A TextBlock under the logo shows the progress.
function S.ShowShield(pc)
    local cls = C.LoadObject(N.ShieldClass.name, N.ShieldPackage.name)
    local wbl = StaticFindObject(C.Names.WidgetBlueprintLibrary.name)
    if not (cls and wbl and wbl:IsValid()) then log("spoiler shield unavailable, the world stays visible") return end
    local w = wbl:Create(UEHelpers.GetWorld(), cls, pc)
    if not (w and w:IsValid()) then log("spoiler shield not created, the world stays visible") return end
    local tree = try(function() return w.WidgetTree end)
    local root = tree and try(function() return tree.RootWidget end)
    local borders = root and C.Widgets.FindAll(root, N.BorderClass.name, { maxDepth = 9 }) or {}
    if root and C.ShortClass(root) == N.BorderClass.name then table.insert(borders, 1, root) end
    local images = root and C.Widgets.FindAll(root, N.ImageClass.name, { maxDepth = 9 }) or {}
    local border, image = borders[1], images[1]
    log("shield widget: %d borders, %d images", #borders, #images)
    if border then try(function() border:SetBrushColor({ R = 0, G = 0, B = 0, A = 1 }) end) end
    for _, b in ipairs(borders) do try(function() b:SetBrushColor({ R = 0, G = 0, B = 0, A = 1 }) end) end
    local logo = C.LoadObject(N.ShieldLogo.name .. "." .. N.ShieldLogo.name:match("[^/]+$"), N.ShieldLogo.name)
    if image and logo then
        local ok, err = pcall(function() image:SetBrushFromTexture(logo, true) end)
        if not ok then log("logo not set: %s", tostring(err)) end
    end
    -- A vertical box under the border keeps the progress text in its own row below the logo, at any resolution.
    local boxClass, textClass = StaticFindObject(N.VerticalBoxClass.name), StaticFindObject(N.TextBlockClass.name)
    if border and image and boxClass and textClass then
        local ok, err = pcall(function()
            local box = StaticConstructObject(boxClass, w)
            local text = StaticConstructObject(textClass, w)
            image:RemoveFromParent()
            border:SetContent(box)
            pcall(function() border:SetHorizontalAlignment(0) border:SetVerticalAlignment(0) end)
            pcall(function() image:SetDesiredSizeOverride({ X = 150, Y = 340 }) end)
            local islot = box:AddChildToVerticalBox(image)
            islot:SetSize({ SizeRule = 1, Value = 1 })
            islot:SetHorizontalAlignment(2)
            islot:SetVerticalAlignment(2)
            local tslot = box:AddChildToVerticalBox(text)
            tslot:SetSize({ SizeRule = 0, Value = 1 })
            tslot:SetHorizontalAlignment(2)
            tslot:SetPadding({ Left = 0, Top = 12, Right = 0, Bottom = 24 })
            text:SetText(FText("Benchmark"))
            text:SetJustification(1)
            pcall(function() text:SetColorAndOpacity({ SpecifiedColor = { R = 0.75, G = 0.75, B = 0.75, A = 1 }, ColorUseRule = 0 }) end)
            pcall(function() text.Font.Size = 14 end)
            S.shieldText = text
            S.shieldBox = box
        end)
        if not ok then log("shield text not built: %s", tostring(err)) end
    end
    -- The Cancel button is the game's own styled button, read by polling like the settings buttons.
    local btnClass = C.LoadObject(Config.ButtonClass)
    local btn = btnClass and wbl:Create(UEHelpers.GetWorld(), btnClass, pc)
    if btn and btn:IsValid() then
        S.cancelButton = btn
        if not pcall(function() btn[N.RadioSetLabel.name](btn, FText("Cancel")) end) then
            pcall(function() btn[N.RadioLabel.name] = FText("Cancel") end)
        end
        local broot = try(function() return btn.WidgetTree.RootWidget end)
        local tb = broot and C.Widgets.FindAll(broot, "TextBlock", { maxDepth = 9 })[1]
        if tb then pcall(function() tb:SetText(FText("Cancel")) end) end
        if S.shieldBox then
            local ok, err = pcall(function()
                local slot = S.shieldBox:AddChildToVerticalBox(btn)
                slot:SetSize({ SizeRule = 0, Value = 1 })
                slot:SetHorizontalAlignment(2)
                slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 24 })
            end)
            if not ok then log("cancel button not placed: %s", tostring(err)) end
        end
    end
    local ok, err = pcall(function() w[N.AddToViewport.name](w, Config.ShieldZOrder) end)
    if not ok then log("spoiler shield not shown: %s", tostring(err)) return end
    S.shield = w
    -- A UI-only input mode frees the cursor from the game's mouse look and keeps Escape from opening the pause menu. RemoveShield undoes both.
    local wbl2 = wbl
    if pcall(function()
        pc[N.ShowCursor.name] = true
        wbl2[N.InputUIOnly.name](wbl2, pc, w, 0)
    end) then S.cursorChanged = true end
end

local function Num(v)
    if type(v) == "number" then return v end
    if type(v) == "table" then return tonumber(v.Value or (v.get and v:get())) end
    return nil
end

-- Slate may not have seen a mouse move yet, so IsHovered can lag. This compares the mouse position with the
-- button's rectangle in viewport pixels instead.
local function MouseOver(pc, widget)
    local sbl = StaticFindObject(N.SlateLibrary.name)
    local g = try(function() return widget:GetCachedGeometry() end)
    if not (sbl and sbl:IsValid() and g) then return false end
    local mx, my = {}, {}
    if not pcall(function() pc:GetMousePosition(mx, my) end) then return false end
    local size = try(function() return sbl:GetLocalSize(g) end)
    local px, vp = {}, {}
    if not (size and pcall(function() sbl:LocalToViewport(UEHelpers.GetWorld(), g, { X = 0, Y = 0 }, px, vp) end)) then return false end
    local x0, y0 = tonumber(type(px) == "table" and px.X), tonumber(type(px) == "table" and px.Y)
    local scale = try(function() return StaticFindObject(N.LayoutLibrary.name):GetViewportScale(pc) end) or 1
    local x, y = Num(mx), Num(my)
    if not (x and y and x0 and y0) then
        log("cancel probe: mouse %s,%s top-left %s,%s size %s,%s", tostring(x), tostring(y), tostring(x0), tostring(y0), tostring(size.X), tostring(size.Y))
        return false
    end
    return x >= x0 and x <= x0 + size.X * scale and y >= y0 and y <= y0 + size.Y * scale
end

-- True once for each press and release of the shield's Cancel button, or of Escape.
local cancelWasDown, escWasDown = false, false
function S.CancelRequested(pc)
    local down = false
    local main = S.cancelButton and S.cancelButton:IsValid() and try(function() return S.cancelButton[N.RadioButton.name] end)
    if main and main:IsValid() then
        down = try(function() return main[N.ButtonIsPressed.name](main) end) == true
        if not down and C.KeyDown(pc, "LeftMouseButton") then
            down = try(function() return main[N.WidgetIsHovered.name](main) end) == true or MouseOver(pc, main)
        end
    end
    local clicked = cancelWasDown and not down
    cancelWasDown = down
    local esc = C.KeyDown(pc, "Escape")
    local escPressed = esc and not escWasDown
    escWasDown = esc
    return clicked or escPressed
end

function S.ShieldProgress(text)
    if S.shield and S.shield:IsValid() and S.shieldText and S.shieldText:IsValid() then
        return pcall(function() S.shieldText:SetText(FText(text)) end)
    end
    return false
end
end
