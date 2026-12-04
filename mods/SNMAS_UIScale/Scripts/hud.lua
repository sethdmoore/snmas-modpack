return function(S)
local C, N, Config = S.C, S.N, S.Config
local log, try, Name = C.log, C.try, C.Name
local W = C.Widgets
local InnerRoot = W.InnerRoot

local function V2(v) return v and string.format("(%.1f,%.1f)", v.X or 0, v.Y or 0) or "nil" end
S.V2 = V2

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
function S.DumpHud(tag, filter)
    local hud, root = HudRoot()
    if not root then log("dump %s: no HUD", tag) return end
    log("dump %s: viewport scale %s", tag, tostring(S.ViewportScale()))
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
function S.FixHud()
    if hudSeen and hudSeen:IsValid() then return end
    local hud, root = HudRoot()
    if not (root and Name(root:GetClass()) == N.CanvasPanelClass.name) then return end
    -- The layout reference is the canvas size at the game's own scale, in Slate units.
    local wll = StaticFindObject(N.WidgetLayoutLibrary.name)
    local world = C.UEHelpers.GetWorld()
    local px = wll and wll:IsValid() and world and world:IsValid() and try(function() return wll:GetViewportSize(world) end)
    local vs = S.ViewportScale()
    local s = S.Settings()
    local app = s and try(function() return s[N.ApplicationScale.name] end)
    if not (px and vs and app and app > 0 and S.original) then return end
    local nativeScale = vs / app * S.original
    local refW, refH = px.X / nativeScale, px.Y / nativeScale
    hudSeen = hud
    if Config.DebugDumpHud then S.DumpHud("before fix") end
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
end
