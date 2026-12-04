-- Mock UE4SS environment for the shared widget and basics helpers. Run from the repo root: lua5.4 tests/mock_widgets.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path

local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

local SHARED, objects, loaded, logs = {}, {}, {}, {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(x) return x end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(_, f) f() end
function FText(t) return t end
function StaticFindObject(path) return objects[path] end
function LoadAsset(pkg) loaded[#loaded + 1] = pkg end
print = function(s) logs[#logs + 1] = s end
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() return "pc" end, GetWorld = function() return "world" end }
end

local function Obj(name, class, fullName)
    local o = { name = name, kids = {}, alive = true }
    o.IsValid = function() return o.alive end
    o.GetFName = function() return { ToString = function() return name end } end
    o.GetClass = function() return Obj(class or "Widget") end
    o.GetFullName = function() return (class or "Widget") .. " " .. (fullName or ("/Engine/Transient.Game:" .. name)) end
    o.GetAddress = function() return 1234 end
    return o
end

-- A panel keeps children and fails InsertChildAt when failInsert is set, like a box the game does not expose.
local function Panel(name, class, failInsert)
    local p = Obj(name, class or "Panel")
    p.GetChildrenCount = function() return #p.kids end
    p.GetChildAt = function(_, i) return p.kids[i + 1] end
    p.AddChild = function(_, c) p.kids[#p.kids + 1] = c c.parent = p c.Slot = c.Slot or c.nextSlot end
    p.RemoveChild = function(_, c) for i, k in ipairs(p.kids) do if k == c then table.remove(p.kids, i) end end end
    p.InsertChildAt = function(_, i, c)
        if failInsert then error("not callable") end
        table.insert(p.kids, i + 1, c) c.parent = p
    end
    return p
end
local function Leaf(name, class, slot)
    local l = Obj(name, class or "Leaf")
    l.Slot = slot
    l.RemoveFromParent = function() if l.parent then l.parent:RemoveChild(l) l.parent = nil end end
    return l
end
local function Slot(pad, size)
    local s = { Padding = pad, HorizontalAlignment = 1, VerticalAlignment = 2, Size = size, IsValid = function() return true end, set = {} }
    s.SetPadding = function(_, v) s.Padding = v s.set.pad = true end
    s.SetHorizontalAlignment = function(_, v) s.HorizontalAlignment = v end
    s.SetVerticalAlignment = function(_, v) s.VerticalAlignment = v end
    s.SetSize = function(_, v) s.Size = v s.set.size = true end
    return s
end

package.loaded["SNMASCommon"] = nil
local C = require("SNMASCommon")
local W = C.Widgets

-- Basics
local live, dead = Obj("a"), Obj("b")
dead.alive = false
eq(C.Valid(live), true, "valid live")
eq(C.Valid(dead), false, "valid dead")
eq(C.Valid(nil), false, "valid nil")
eq(C.Valid({}), false, "valid object without IsValid")
eq(C.Name(live), "a", "name")
eq(C.Name(nil), "?", "name fallback")
eq(C.Name(nil, ""), "", "name custom fallback")
eq(C.Addr(live), 1234, "addr")
eq(C.Addr(nil), nil, "addr nil")
eq(C.ModRoot(1), ".", "modroot outside a mod folder is the dot")

local path = os.tmpname()
local f = io.open(path, "wb") f:write("a\r\nb") f:close()
eq(C.ReadFile(path), "a\r\nb", "readfile binary")
eq(C.ReadFile(path .. ".missing"), nil, "readfile missing")
os.remove(path)

objects["/Game/X.X_C"] = Obj("X_C")
eq(C.LoadObject("/Game/X.X_C").name, "X_C", "loadobject found")
eq(#loaded, 0, "loadobject found does not load")
eq(C.LoadObject("/Game/Y.Y_C"), nil, "loadobject missing")
eq(loaded[1], "/Game/Y", "loadobject loads the package from the path")
eq(C.LoadObject("/Game/Z.Z_C", "/Game/Pkg"), nil, "loadobject explicit package")
eq(loaded[2], "/Game/Pkg", "loadobject uses the given package")
eq(C.LoadObject("/Game/Q.Q_C", nil, true), nil, "loadobject quiet")
eq(#loaded, 2, "loadobject quiet does not load")
logs = {}
eq(C.LoadObject("/Game/R.R_C", nil, false, true), nil, "loadobject noLog missing")
eq(loaded[3], "/Game/R", "loadobject noLog still loads the package")
eq(#logs, 0, "loadobject noLog skips the miss log")
eq(C.LoadObject("/Game/R.R_C"), nil, "loadobject default missing again")
eq(#logs, 1, "loadobject default logs a miss")

logs = {}
local ran = 0
local guarded = C.Guard(function(a) ran = a error("boom") end, "label")
guarded(7)
eq(ran, 7, "guard passes arguments")
eq(#logs, 1, "guard logs once")
eq(logs[1]:find("error: label: ", 1, true) ~= nil and logs[1]:find("boom", 1, true) ~= nil, true, "guard log text")
C.Guard(function() end)()
eq(#logs, 1, "guard is silent without an error")

SHARED["w"] = live
eq(C.TakeWidget("w"), live, "takewidget returns the old widget")
eq(SHARED["w"], nil, "takewidget clears the variable")
eq(C.TakeWidget("w"), nil, "takewidget empty")
SHARED["w"] = dead
eq(C.TakeWidget("w"), nil, "takewidget skips a dead widget")
eq(SHARED["w"], nil, "takewidget clears a dead widget")

eq(C.Flags.TestClick, "SNMAS.test.click", "test click flag name")
eq(C.TakeTestClick(), false, "no test click")
SHARED["SNMAS.test.click"] = "1"
eq(C.TakeTestClick(), true, "test click fires")
eq(C.TakeTestClick(), false, "test click fires once")

-- Tree: root > { a > { target }, hostUser (WidgetTree > inner > { treeLeaf }, own child ghost ) , tail }
local root = Panel("root")
local a = Panel("a")
local target = Leaf("target", "TextBlock")
a:AddChild(target)
local user = Panel("user", "UserWidget")
local inner = Panel("inner")
local treeLeaf = Leaf("treeLeaf", "TextBlock")
inner:AddChild(treeLeaf)
user.WidgetTree = { IsValid = function() return true end, RootWidget = inner }
user:AddChild(Leaf("ghost", "TextBlock"))
local tail = Leaf("tail", "Button")
root:AddChild(a) root:AddChild(user) root:AddChild(tail)

eq(W.InnerRoot(user), inner, "innerroot")
eq(W.InnerRoot(a), nil, "innerroot of a plain panel")
eq(W.ClassName(target), "TextBlock", "classname")
eq(W.ClassIs("Button")(tail), true, "classis")

eq(W.Find(root, function(w) return C.Name(w) == "treeLeaf" end), treeLeaf, "find enters the widget tree")
eq(W.Find(root, function(w) return C.Name(w) == "ghost" end), nil, "find skips the user widget's own children")
eq(W.Find(root, function(w) return C.Name(w) == "root" end), nil, "find excludes depth 0")
eq(W.Find(root, function(w) return C.Name(w) == "ghost" end, nil, { tree = false }).name, "ghost", "find without tree sees own children")
eq(W.Find(root, function(w) return C.Name(w) == "treeLeaf" end, nil, { tree = false }), nil, "find without tree skips the tree")
eq(W.Find(root, function(w) return C.Name(w) == "target" end, 1), nil, "find respects maxDepth")
eq(W.Find(root, function(w) return C.Name(w) == "target" end, 2), target, "find at the exact depth")
eq(W.Find(nil, function() return true end), nil, "find nil")
eq(W.FindFirstOfClass(root, "Button"), tail, "findfirstofclass")

local tb = W.FindAll(root, "TextBlock", { tree = true })
eq(#tb, 2, "findall with tree count")
eq(tb[1], target, "findall with tree order 1")
eq(tb[2], treeLeaf, "findall with tree order 2")
local tb2 = W.FindAll(root, "TextBlock")
eq(#tb2, 2, "findall without tree count")
eq(tb2[2].name, "ghost", "findall without tree sees own children")
local outTable = { "x" }
eq(W.FindAll(root, function(w) return C.Name(w) == "tail" end, { out = outTable }), outTable, "findall appends to out")
eq(#outTable, 2, "findall out length")
eq(#W.FindAll(root, "Panel", { maxDepth = 0 }), 0, "findall depth 0 is empty")
eq(#W.FindAll(root, "Panel"), 1, "findall root excluded")
eq(#W.FindAll(root, "Panel", { tree = true }), 2, "findall tree sees the inner root")

eq(W.FindByName(root, "root"), root, "findbyname tests the start widget")
eq(W.FindByName(root, "target"), target, "findbyname child")
eq(W.FindByName(root, "treeLeaf"), treeLeaf, "findbyname through the tree below depth 0")
eq(W.FindByName(user, "treeLeaf"), nil, "findbyname depth 0 skips the tree")
eq(W.FindByName(root, "target", 1), nil, "findbyname depth limit")

local border = Obj("border", "Border")
border.GetContent = function() return target end
eq(W.FindByNameContent(border, "target"), target, "findbynamecontent uses GetContent")
eq(W.FindByNameContent(root, "treeLeaf"), nil, "findbynamecontent never enters the tree")
eq(W.FindByNameContent(root, "target", 1), nil, "findbynamecontent depth limit")
eq(W.FindByNameContent(root, "target", 2), target, "findbynamecontent depth")

-- Slot layout
local row = Leaf("row", "Row", Slot({ Left = 1, Top = 2, Right = 3, Bottom = 4 }, { SizeRule = 1, Value = 0.5 }))
local l = W.SlotLayout(row)
eq(l.pad.Top, 2, "slotlayout padding")
eq(l.h, 1, "slotlayout h")
eq(l.size, nil, "slotlayout default has no size")
eq(W.SlotLayout(row, { size = true }).size.Value, 0.5, "slotlayout size option")
eq(W.SlotLayout(Leaf("noslot")), nil, "slotlayout without a slot")
row.Slot.Padding = { Left = 9, Top = 9, Right = 9, Bottom = 9 }
row.Slot.Size = { SizeRule = 0, Value = 1 }
W.ApplySlotLayout(row, W.SlotLayout(Leaf("t", nil, Slot({ Left = 5, Top = 5, Right = 5, Bottom = 5 }))))
eq(row.Slot.Padding.Left, 5, "applyslotlayout padding")
eq(row.Slot.set.size, nil, "applyslotlayout without size leaves size")
W.ApplySlotLayout(row, { size = { SizeRule = 1, Value = 0.25 } })
eq(row.Slot.Size.Value, 0.25, "applyslotlayout with size")
W.ApplySlotLayout(row, nil)

-- InsertAt
local function Box(failInsert)
    local box = Panel("box", "Box", failInsert)
    local rows = {}
    for i = 1, 3 do
        local r = Leaf("r" .. i, "Row", Slot({ Left = i, Top = 0, Right = 0, Bottom = 0 }, { SizeRule = 1, Value = i }))
        r.nextSlot = r.Slot
        box:AddChild(r)
        rows[i] = r
    end
    return box, rows
end
local function Order(box) local t = {} for i, k in ipairs(box.kids) do t[i] = k.name end return table.concat(t, ",") end

local box = Box(false)
local new = Leaf("new")
eq(W.InsertAt(box, 1, new), "InsertChildAt", "insertat direct")
eq(Order(box), "r1,new,r2,r3", "insertat direct order")

local box2, rows2 = Box(true)
local new2 = Leaf("new2")
eq(W.InsertAt(box2, 1, new2), "reorder", "insertat reorder result")
eq(Order(box2), "r1,new2,r2,r3", "insertat reorder order")
eq(rows2[2].Slot.Padding.Left, 2, "insertat reorder keeps padding")

-- Moved rows lose their slot on re-add in this mock, so the restore is visible. Size restores only on request.
local function Lossy(failInsert)
    local box, rows = Box(failInsert)
    box.AddChild = function(_, c)
        box.kids[#box.kids + 1] = c c.parent = box
        local old = c.Slot
        if old then c.Slot = Slot({ Left = 0, Top = 0, Right = 0, Bottom = 0 }, { SizeRule = 0, Value = 1 }) end
    end
    return box, rows
end
local box3, rows3 = Lossy(true)
W.InsertAt(box3, 1, Leaf("n3"))
eq(rows3[2].Slot.Padding.Left, 2, "lossy default restores padding")
eq(rows3[2].Slot.Size.Value, 1, "lossy default leaves size alone")
local box4, rows4 = Lossy(true)
W.InsertAt(box4, 1, Leaf("n4"), { size = true })
eq(rows4[2].Slot.Padding.Left, 2, "lossy size option restores padding")
eq(rows4[2].Slot.Size.Value, 2, "lossy size option restores size")
eq(rows4[3].Slot.Size.Value, 3, "lossy size option restores every moved row")

local box5 = Box(true)
box5.AddChild = function() error("full") end
eq(W.InsertAt(box5, 1, Leaf("n5")), false, "insertat reports a failed add")

-- Liveness
local liveW = Obj("p", "Page", "/Engine/Transient.Game:p")
local defW = Obj("d", "Page", "/Engine/Transient.Default__Page")
local gameW = Obj("g", "Page", "/Game/UI/Page.Page")
local looseW = Obj("l", "Page", "/Game/X/Engine/Transient/y")
eq(W.IsLive(liveW), true, "islive transient")
eq(W.IsLive(defW), false, "islive skips Default__")
eq(W.IsLive(gameW), false, "islive skips /Game")
eq(W.IsLive(looseW), false, "islive anchors the path")
eq(W.IsLive(nil), false, "islive nil")
eq(W.IsTransient(defW), true, "istransient accepts Default__")
eq(W.IsTransient(looseW), true, "istransient is unanchored")
eq(W.IsTransient(gameW), false, "istransient /Game")

-- Create and NewWidget
local made = {}
objects[C.Names.WidgetBlueprintLibrary.name] = {
    IsValid = function() return true end,
    Create = function(_, world, class, pc) made[#made + 1] = { world, class, pc } return Obj("created") end,
}
local cls = Obj("SomeClass")
eq(W.Create(cls).name, "created", "create")
eq(made[1][1] .. made[1][3], "worldpc", "create passes world and controller")
eq(W.Create(nil), nil, "create without a class")
objects["/Script/UMG.TextBlock"] = Obj("TextBlockClass")
StaticConstructObject = function(c, outer) return Obj("built") end
local host = Obj("host")
host.WidgetTree = { IsValid = function() return true end }
eq(W.NewWidget("TextBlock", host).name, "built", "newwidget")
eq(W.NewWidget("Missing", host), nil, "newwidget without a class")
eq(W.NewWidget("TextBlock", Obj("nohost")), nil, "newwidget without a tree")

print = io.write
io.write(string.format("all widget checks passed (%d)\n", checks))
