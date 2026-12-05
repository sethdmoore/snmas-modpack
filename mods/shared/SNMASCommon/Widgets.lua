-- Widget tree helpers shared by the SNMAS mods. Every walk reads the engine through try, because a widget can die
-- between two calls. A walk that enters a user widget goes through its WidgetTree, and skips the user widget's own
-- children list, which is empty or unrelated.
return function(C)
local Names, log, try, Valid, Name = C.Names, C.log, C.try, C.Valid, C.Name
local UEHelpers = C.UEHelpers
local W = {}

function W.InnerRoot(w)
    local tree = try(function() return w.WidgetTree end)
    if not Valid(tree) then return nil end
    local r = try(function() return tree.RootWidget end)
    return Valid(r) and r or nil
end

function W.ClassName(w) return Name(try(function() return w:GetClass() end)) end

function W.ClassIs(className)
    return function(w) return W.ClassName(w) == className end
end

local function child(w, i) return try(function() return w:GetChildAt(i) end) end

-- First descendant for which pred is true. w itself is never tested. opts.tree (default true) enters user widgets
-- through their WidgetTree. opts.tree = false walks only GetChildAt. maxDepth defaults to 14 with the tree and 12 without.
function W.Find(w, pred, maxDepth, opts)
    local tree = not (opts and opts.tree == false)
    local limit = maxDepth or (tree and 14 or 12)
    local function walk(x, depth)
        if depth > limit or not Valid(x) then return nil end
        if depth > 0 and pred(x) then return x end
        if tree then
            local inner = W.InnerRoot(x)
            if inner then return walk(inner, depth + 1) end
        end
        local n = try(function() return x:GetChildrenCount() end) or 0
        for i = 0, n - 1 do
            local found = walk(child(x, i), depth + 1)
            if found then return found end
        end
        return nil
    end
    return walk(w, 0)
end

function W.FindFirstOfClass(w, className, maxDepth)
    return W.Find(w, W.ClassIs(className), maxDepth, { tree = false })
end

-- Every descendant that matches, in walk order. match is a class name or a predicate. w itself is never tested.
-- opts: tree (default false, see Find), maxDepth, out (a table to append to).
function W.FindAll(w, match, opts)
    opts = opts or {}
    local tree = opts.tree == true
    local limit = opts.maxDepth or (tree and 14 or 12)
    local pred = type(match) == "function" and match or W.ClassIs(match)
    local out = opts.out or {}
    local function walk(x, depth)
        if depth > limit or not Valid(x) then return end
        if depth > 0 and pred(x) then out[#out + 1] = x end
        if tree then
            local inner = W.InnerRoot(x)
            if inner then return walk(inner, depth + 1) end
        end
        local n = try(function() return x:GetChildrenCount() end) or 0
        for i = 0, n - 1 do walk(child(x, i), depth + 1) end
    end
    walk(w, 0)
    return out
end

-- Finds w or a descendant by object name. Unlike Find, w is tested too, and a user widget's WidgetTree is searched
-- only below depth 0, so a settings row's own root is not mistaken for its inner root.
function W.FindByName(w, name, maxDepth)
    local limit = maxDepth or 12
    local function walk(x, depth)
        if not x or depth > limit then return nil end
        if Name(x) == name then return x end
        local inner = depth > 0 and W.InnerRoot(x)
        if inner then
            local f = walk(inner, depth + 1)
            if f then return f end
        end
        local n = try(function() return x:GetChildrenCount() end)
        for i = 0, (n or 0) - 1 do
            local c = child(x, i)
            if Valid(c) then
                local f = walk(c, depth + 1)
                if f then return f end
            end
        end
        return nil
    end
    return walk(w, 0)
end

-- Finds w or a descendant by object name through GetChildAt, and through GetContent for a widget that has one
-- child (a border or a button). It never enters a WidgetTree. maxDepth defaults to 6.
function W.FindByNameContent(w, name, maxDepth)
    local limit = maxDepth or 6
    local function walk(x, depth)
        if not Valid(x) or depth > limit then return nil end
        if Name(x) == name then return x end
        local n = try(function() return x:GetChildrenCount() end)
        if n then
            for i = 0, n - 1 do
                local hit = walk(child(x, i), depth + 1)
                if hit then return hit end
            end
            return nil
        end
        return walk(try(function() return x:GetContent() end), depth + 1)
    end
    return walk(w, 0)
end

-- opts.size also reads the slot's Size, which only box slots have.
function W.SlotLayout(w, opts)
    local sl = try(function() return w.Slot end)
    if not Valid(sl) then return nil end
    local pad = try(function() return sl.Padding end)
    local l = {
        pad = pad and { Left = pad.Left, Top = pad.Top, Right = pad.Right, Bottom = pad.Bottom },
        h = try(function() return sl.HorizontalAlignment end),
        v = try(function() return sl.VerticalAlignment end),
    }
    if opts and opts.size then
        local size = try(function() return sl.Size end)
        l.size = size and { SizeRule = size.SizeRule, Value = size.Value }
    end
    return l
end

function W.ApplySlotLayout(w, l)
    local sl = l and try(function() return w.Slot end)
    if not Valid(sl) then return end
    if l.pad then pcall(function() sl:SetPadding(l.pad) end) end
    if l.h then pcall(function() sl:SetHorizontalAlignment(l.h) end) end
    if l.v then pcall(function() sl:SetVerticalAlignment(l.v) end) end
    if l.size then pcall(function() sl:SetSize(l.size) end) end
end

-- Puts widget into parent at child index idx. When InsertChildAt is not callable, it takes the later children out,
-- adds widget, and puts them back with their padding and alignment. opts.size restores each moved child's slot
-- size too. Returns "InsertChildAt" or "reorder" on success, and false when widget could not be added.
function W.InsertAt(parent, idx, widget, opts)
    local ok, err = pcall(function() parent:InsertChildAt(idx, widget) end)
    if ok then return "InsertChildAt" end
    log("InsertChildAt failed, reordering instead: %s", tostring(err))
    local n = try(function() return parent:GetChildrenCount() end) or 0
    local kids, layouts = {}, {}
    for i = idx, n - 1 do
        local c = child(parent, i)
        if Valid(c) then kids[#kids + 1] = c end
    end
    for k, c in ipairs(kids) do
        layouts[k] = W.SlotLayout(c, opts)
        pcall(function() c:RemoveFromParent() end)
    end
    local added = pcall(function() parent:AddChild(widget) end)
    for k, c in ipairs(kids) do
        if Valid(c) then
            pcall(function() parent:AddChild(c) end)
            W.ApplySlotLayout(c, layouts[k])
        end
    end
    return added and "reorder" or false
end

-- Adds clone to template's parent (an Overlay, else any panel with AddChild) with the template's slot padding and
-- alignment. Returns false when the parent could not take it.
function W.AddBeside(template, clone)
    local parent = try(function() return template:GetParent() end)
    if not Valid(parent) then return false end
    local l = W.SlotLayout(template)
    local slot = try(function() return parent:AddChildToOverlay(clone) end) or try(function() return parent:AddChild(clone) end)
    if not slot then return false end
    W.ApplySlotLayout(clone, l)
    return true
end

-- Live widgets sit under the transient game instance. Class defaults and designer templates live under /Game or
-- carry Default__ in their path.
function W.IsLive(w)
    local full = try(function() return w:GetFullName() end) or ""
    local path = full:match(" (.+)$") or full
    return path:find("^/Engine/Transient") ~= nil and not path:find("Default__", 1, true)
end

-- The looser test some mods use: the path mentions the transient package anywhere, Default__ objects included.
function W.IsTransient(w)
    local full = try(function() return w:GetFullName() end) or ""
    return full:find("/Engine/Transient", 1, true) ~= nil
end

function W.Create(class)
    local wbl = StaticFindObject(Names.WidgetBlueprintLibrary.name)
    if not (Valid(wbl) and Valid(class)) then return nil end
    local w = try(function() return wbl:Create(UEHelpers.GetWorld(), class, UEHelpers.GetPlayerController()) end)
    return Valid(w) and w or nil
end

-- A widget made inside host's WidgetTree. className is a /Script/UMG class such as "TextBlock".
function W.NewWidget(className, host)
    local cls = StaticFindObject("/Script/UMG." .. className)
    local tree = try(function() return host.WidgetTree end)
    if not (Valid(cls) and Valid(tree)) then return nil end
    local w = try(function() return StaticConstructObject(cls, tree) end)
    return Valid(w) and w or nil
end

-- Runs fn(widget) once for every live widget of a class: the ones that exist now, and each new one after delayMs.
-- The class is loaded first, because NotifyOnNewObject needs it to exist. Returns false when the class cannot be
-- found yet, so the caller can try again from a map load. Event driven, no polling. A new widget is only a
-- constructed object at the hook, so fn runs after the delay, only if the widget is still alive, and waits
-- (at most 10 times 250 ms) while the game has not put the widget on screen.
function W.OnLive(classPath, delayMs, fn)
    local cls = C.LoadObject(classPath, nil, false, true)
    if not cls then return false end
    local function run(w, tries)
        if not (Valid(w) and W.IsLive(w)) then return end
        local shown = try(function() return w:IsInViewport() end)
        if shown == false and tries < 10 then
            ExecuteInGameThreadWithDelay(250, function() run(w, tries + 1) end)
            return
        end
        C.Guard(fn, "OnLive")(w)
    end
    for _, w in ipairs(FindAllOf(Name(cls)) or {}) do run(w, 10) end
    NotifyOnNewObject(classPath, function(w)
        -- May run outside the game thread, so only schedule here.
        ExecuteInGameThreadWithDelay(delayMs, function() run(w, 0) end)
    end)
    return true
end

-- Presses the menu button inside host whose label or name contains text, case blind, through the same path the
-- TestDriver's pressbtn takes. Menu buttons are UI_Button_C wrappers. UE4SS cannot read the wrapper's OnClicked
-- dispatcher on some builds, but its inner Button OnPressed runs it. Returns true when a press went through.
function W.PressButton(host, text)
    local hostPath = (try(function() return host:GetFullName() end) or ""):match(" (.+)$")
    if not hostPath then return false end
    local q = text:lower()
    for _, b in ipairs(try(FindAllOf, "UI_Button_C") or {}) do
        local full = try(function() return b:GetFullName() end) or ""
        local label = try(function() return b.BTNText:GetText():ToString() end) or ""
        if Valid(b) and full:find(hostPath, 1, true) and not full:find("Default__", 1, true)
            and (label:lower():find(q, 1, true) or full:lower():find(q, 1, true)) then
            if pcall(function() b.OnClicked:Broadcast() end) then return true end
            return pcall(function() b.Button.OnPressed:Broadcast() end)
        end
    end
    return false
end

return W
end
