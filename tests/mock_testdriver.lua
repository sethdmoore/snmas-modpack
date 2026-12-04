-- Mock UE4SS environment for SNMAS_TestDriver. Run from the repo root: lua5.4 tests/mock_testdriver.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
local MOD = ROOT .. "/mods/SNMAS_TestDriver"
os.remove(MOD .. "/cmd.txt") os.remove(MOD .. "/result.txt")

local SHARED, calls, loop = {}, {}, nil
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(s) return "FN(" .. s .. ")" end
function LoopInGameThreadWithDelay(ms, f) loop = f end

local pc = { IsValid = function() return true end,
    SetMouseLocation = function(_, x, y) calls[#calls + 1] = "mouse " .. x .. "," .. y end,
    GetViewportSize = function(_, x, y) x.Value, y.Value = 1920, 1080 end,
    IsInputKeyDown = function() return false end }
local KSL = { ExecuteConsoleCommand = function(_, _, cmd) calls[#calls + 1] = "console " .. cmd end }
package.preload.UEHelpers = function() return {
    GetPlayer = function() return { IsValid = function() return true end } end,
    GetPlayerController = function() return pc end,
    GetKismetSystemLibrary = function() return KSL end,
    GetWorld = function() return {} end,
} end
package.path = ROOT .. "/mods/shared/SNMASCommon/?.lua;" .. package.path

local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

local P = dofile(MOD .. "/Scripts/parse.lua")
local id, cmds = P.ParseBatch("id 42\nwait 100\n\n  console stat fps \n")
eq(id, "42", "batch id") eq(#cmds, 2, "command count") eq(cmds[2], "console stat fps", "trimmed command")
eq(P.ParseBatch("wait 1\n"), nil, "no id")
local verb, rest, words = P.ParseCommand("mouse 10 20")
eq(verb, "mouse", "verb") eq(rest, "10 20", "rest") eq(words[2], "20", "words")
eq(P.FormatResult("7", { "a -> ok" }), "result 7 a -> ok\ndone 7\n", "result format")
eq(P.EncodeKeys({ G = true, B = true }), "B,G", "encoded keys")
local t = P.ParseTable("{X=1,Y=-2.5,Z=3}")
eq(t.X, 1, "table X") eq(t.Y, -2.5, "table Y") eq(next(P.ParseTable("{}")), nil, "empty table")
eq(P.ParseTable("{On=true,Name=abc}").On, true, "table bool") eq(P.ParseTable("{Name=abc}").Name, "abc", "table word")
eq(P.ParseTable("{X=os.exit()}"), nil, "no evaluation") eq(P.ParseTable("X=1"), nil, "needs braces")
local fn = function(s) return "FN(" .. s .. ")" end
eq(P.ParseTable("{TagName=n:Item.Slot.Left,X=2}", fn).TagName, "FN(Item.Slot.Left)", "fname in table") eq(P.ParseTable("{TagName=n:A}").TagName, "n:A", "no converter keeps text")
eq(P.FormatParam("Index", "IntProperty", 0x80 | 0x100), "Index:IntProperty[out]", "out param")
eq(P.FormatParam("R", "BoolProperty", 0x80 | 0x400 | 0x2), "R:BoolProperty[return,const]", "return const") eq(P.FormatParam("N", "NameProperty", 0x80), "N:NameProperty", "plain param")
eq(P.FormatOut({ X = 1, Y = 2 }), "{X=1,Y=2}", "struct out") eq(P.FormatOut({ get = function() return 7 end }), "7", "out get")

local thing = { IsValid = function() return true end, GetFullName = function() return "Thing" end }
function thing.Move(_, v, rot, out) calls[#calls + 1] = "move " .. v.X .. "," .. v.Y .. "," .. v.Z .. " " .. rot.Yaw out.Value = 42 return true end
function FindAllOf(cls) if cls == "Thing" then return { thing } end return nil end

dofile(MOD .. "/Scripts/main.lua")
local C = require("SNMASCommon")
eq(C.KeyDown(pc, "G"), false, "no key down")

local function send(text) local f = io.open(MOD .. "/cmd.txt", "w") f:write(text) f:close() end
local function results() local f = io.open(MOD .. "/result.txt") local t = f and f:read("a") or "" if f then f:close() end return t end

send("id 1\nconsole stat fps\nmousecenter\nmouse 5 6\nbogus\nkey G down\nclick\n")
loop()
eq(calls[1], "console stat fps", "console call") eq(calls[2], "mouse 960,540", "center") eq(calls[3], "mouse 5,6", "mouse")
eq(C.KeyDown(pc, "G"), true, "fake key down")
eq(C.KeyDown(pc, "B"), false, "other key up")
eq(SHARED["SNMAS.test.click"], "1", "click sets the shared flag")
local r = results()
eq(r:find("result 1 bogus -> unknown command", 1, true) ~= nil, true, "unknown command result")
eq(r:find("click -> click flag set", 1, true) ~= nil, true, "click result")
eq(r:find("done 1\n", 1, true) ~= nil, true, "done line")
loop()
eq(select(2, results():gsub("done 1", "")), 1, "batch runs once")

send("id 2\nkey G up\nkey B tap\nwait 300\n")
loop()
eq(C.KeyDown(pc, "G"), false, "key up") eq(C.KeyDown(pc, "B"), true, "tap down")
eq(results():find("done 2", 1, true), nil, "waiting")
for _ = 1, 10 do loop() end
eq(C.KeyDown(pc, "B"), false, "tap released")
eq(results():find("done 2\n", 1, true) ~= nil, true, "second batch done")

send("id 3\ncall Thing#1 Move {X=1,Y=2,Z=3} {Yaw=90} {}\ncall Thing#1 Move {X=os.exit()} {} {}\n")
loop()
local r3 = results()
eq(r3:find("result 3 call Thing#1 Move {X=1,Y=2,Z=3} {Yaw=90} {} -> ok true arg1={X=1,Y=2,Z=3} arg2={Yaw=90} arg3=42", 1, true) ~= nil, true, "struct and out args")
eq(calls[#calls], "move 1,2,3 90", "struct passed to the function")
send("id 5\ncall Thing#1 Move {X=1,Y=1,Z=1} {Yaw=1} {}\ncall Thing#1 Echo n:Bruiser 3\n")
function thing.Echo(_, name, n) calls[#calls + 1] = "echo " .. tostring(name) .. " " .. n end
loop()
eq(calls[#calls], "echo FN(Bruiser) 3", "n: argument becomes an FName")
eq(r3:find("bad argument {X=os.exit()}", 1, true) ~= nil, true, "bad table rejected")

local function prop(n, c, f) return { GetFName = function() return { ToString = function() return n end } end, GetPropertyFlags = function() return f end,
    GetClass = function() return { GetFName = function() return { ToString = function() return c end } end } end } end
thing.GetClass = function() return { GetFullName = function() return "BlueprintGeneratedClass /Game/T.T_C" end } end
function StaticFindObject(p)
    if p ~= "/Game/T.T_C:Move" then return nil end
    return { IsValid = function() return true end, ForEachProperty = function(_, cb)
        cb(prop("Name", "NameProperty", 0x80)) cb(prop("Result", "BoolProperty", 0x80 | 0x100)) cb(prop("Temp_int", "IntProperty", 0)) end }
end
thing.Hour = 9.5 thing.Label = { ToString = function() return "Bruiser" end }
send("id 6\nget Thing#1 Hour\nget Thing#1 Label\nget Thing#1 Missing\nget\n")
loop()
local r6 = results()
eq(r6:find("get Thing#1 Hour -> 9.5", 1, true) ~= nil, true, "get number") eq(r6:find("get Thing#1 Label -> Bruiser", 1, true) ~= nil, true, "get name")
eq(r6:find("get Thing#1 Missing -> nil", 1, true) ~= nil, true, "get missing") eq(r6:find("get -> usage: get", 1, true) ~= nil, true, "get usage")
send("id 7\nset Thing#1 Hour 12\nset Thing#1 Flag true\nset Thing#1 Hour abc\nset\n")
loop()
local r7 = results()
eq(thing.Hour, 12, "set number") eq(thing.Flag, true, "set bool") eq(r7:find("value must be a number", 1, true) ~= nil, true, "set rejects text")
send("id 4\nsig Thing#1 Move\nsig Thing#1 Nope\nsig\n")
loop()
local r4 = results()
eq(r4:find("sig Thing#1 Move -> Move(Name:NameProperty, Result:BoolProperty[out])", 1, true) ~= nil, true, "sig lists parameters only")
eq(r4:find("sig Thing#1 Nope -> no function Nope", 1, true) ~= nil, true, "sig unknown function")
eq(r4:find("sig -> usage: sig", 1, true) ~= nil, true, "sig usage")

local pressed = {}
local function button(name, label)
    return { IsValid = function() return true end, IsVisible = function() return true end, BTNText = { ToString = function() return label end },
        GetFullName = function() return "UI_Button_C /Engine/Transient.NewsPopup_C_1.WidgetTree_0." .. name end,
        OnClicked = { Broadcast = function() pressed[#pressed + 1] = name end } }
end
local btns = { button("Continue", "CONTINUE"), button("BTN_SP", "Play") }
local oldFind = FindAllOf
function FindAllOf(cls) if cls == "UI_Button_C" then return btns end return oldFind(cls) end
send("id 9\nbuttons\npressbtn continue\npressbtn nothing\npressbtn play 1\n")
loop() while not results():find("done 9", 1, true) do loop() end
local r9 = results()
eq(r9:find("buttons -> #1 UI_Button_C owner=NewsPopup_C_1 name=Continue text=CONTINUE | #2", 1, true) ~= nil, true, "buttons list")
eq(pressed[1], "Continue", "pressbtn by text") eq(pressed[2], "BTN_SP", "pressbtn by label")
eq(r9:find("pressbtn nothing -> no visible button", 1, true) ~= nil, true, "pressbtn no match")

os.remove(MOD .. "/cmd.txt") os.remove(MOD .. "/result.txt")
-- A null object field must not reach GetClass or GetFullName, which read the null object and crash the real game.
local touched = {}
local function trap(name) return function() touched[#touched + 1] = name error("access violation") end end
local propCls = { IsValid = function() return true end }
function propCls.ForEachProperty(_, f) for _, n in ipairs({ "Alpha", "Beta" }) do f({ GetFName = function() return { ToString = function() return n end } end }) end end
thing.NullObj = { IsValid = function() return false end, GetClass = trap("GetClass"), GetFullName = trap("GetFullName"), ForEachProperty = trap("ForEachProperty") }
thing.LiveObj = { IsValid = function() return true end, GetClass = function() return propCls end }
thing.StructVal = { ForEachProperty = propCls.ForEachProperty }
send("id 20\nget Thing#1 NullObj.?\nget Thing#1 NullObj\nget Thing#1 LiveObj.?\nget Thing#1 StructVal.?\nget Thing#1 Hour.?\n")
loop()
local r20 = results()
eq(#touched, 0, "null object never touched")
eq(r20:find("get Thing#1 NullObj.? -> invalid object", 1, true) ~= nil, true, "null object field list")
eq(r20:find("get Thing#1 NullObj -> invalid object", 1, true) ~= nil, true, "null object value")
eq(r20:find("get Thing#1 LiveObj.? -> Alpha Beta", 1, true) ~= nil, true, "live object field list")
eq(r20:find("get Thing#1 StructVal.? -> Alpha Beta", 1, true) ~= nil, true, "struct field list")
eq(r20:find("get Thing#1 Hour.? -> not an object", 1, true) ~= nil, true, "number field list")

-- A struct array element has IsValid and a GetClass for the wrong struct. Its own fields must win.
local function props(...) local l = { ... } return function(_, f) for _, n in ipairs(l) do f({ GetFName = function() return { ToString = function() return n end } end }) end end end
local wrongCls = { IsValid = function() return true end, ForEachProperty = props("Status", "Guid") }
thing.Items = { { IsValid = function() return true end, GetClass = function() return wrongCls end,
    ForEachProperty = props("Count_1", "ItemID_7", "Slot_2"), ItemID_7 = { ToString = function() return "Weapon_Whistle" end } } }
send("id 21\nget Thing#1 Items[1].?\nget Thing#1 Items[1].ItemID_\n")
loop()
local r21 = results()
eq(r21:find("get Thing#1 Items[1].? -> Count_1 ItemID_7 Slot_2", 1, true) ~= nil, true, "struct element field list")
eq(r21:find("get Thing#1 Items[1].ItemID_ -> Weapon_Whistle", 1, true) ~= nil, true, "struct element prefix field")

-- prof: absent native module, then a fake bridge.
send("id 22\nprof on\nprof dump\nprof\n")
loop()
local r22 = results()
eq(r22:find("prof on -> SNMAS_Native is not loaded", 1, true) ~= nil, true, "prof without native")
eq(r22:find("prof -> usage: prof", 1, true) ~= nil, true, "prof usage")
local profOn = false
function SNMAS_SetProfiling(on) profOn = on return on end
function SNMAS_IsProfiling() return profOn end
function SNMAS_ProfilerStats() return "v=1\nfps=60\nrow\tAT\tX\t1.0\t2.0\nloop\tSNMAS_Perf main.lua:10\t0.250\t60.0\nloop\tSNMAS_UIScale hud.lua:5\t1.500\t10.0\n" end
send("id 23\nprof on\nprof status\nprof dump\nprof off\n")
loop()
local r23 = results()
eq(r23:find("prof on -> profiling true", 1, true) ~= nil, true, "prof on")
eq(r23:find("prof status -> profiling true", 1, true) ~= nil, true, "prof status")
eq(r23:find("prof dump -> 1. SNMAS_UIScale hud.lua:5 1.500 ms/s 10.0 calls/s | 2. SNMAS_Perf main.lua:10 0.250 ms/s 60.0 calls/s", 1, true) ~= nil, true, "prof dump ranked")
eq(r23:find("prof off -> profiling false", 1, true) ~= nil, true, "prof off")

print(checks .. " checks passed")
