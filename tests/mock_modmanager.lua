-- Mock test for SNMAS_ModManager. Run from the repo root: lua5.4 tests/mock_modmanager.lua
local function sh(cmd) local p = io.popen(cmd) local out = p:read("*a") p:close() return out end
local tmp = sh("mktemp -d"):gsub("%s+$", "")
sh("cp -r mods/SNMAS_ModManager mods/shared " .. tmp .. "/")
local MOD = tmp .. "/SNMAS_ModManager"
local fails = 0
local function check(cond, msg) print((cond and "ok   " or "FAIL ") .. msg) if not cond then fails = fails + 1 end end

-- mods.txt rewrite -------------------------------------------------------------------------------------------
local M = dofile(MOD .. "/Scripts/modstxt.lua")
local sample = "ConsoleEnablerMod : 1\r\nBPModLoaderMod : 1\r\n\r\nPerfProbe : 1\nSNMAS_UIScale : 1\r\nSNMAS_Benchmark : 1\r\n; Built-in keybinds, do not move up!\r\nKeybinds : 1\r\n"
check(M.State(sample, "SNMAS_Benchmark") == true and M.State(sample, "SNMAS_Perf") == nil, "State reads a line, nil when missing")
local off = M.Set(sample, "SNMAS_Benchmark", false)
check(off == sample:gsub("SNMAS_Benchmark : 1", "SNMAS_Benchmark : 0"), "turning a mod off changes one digit and nothing else")
check(M.Set(off, "SNMAS_Benchmark", true) == sample, "turning it back on restores the exact bytes")
local added = M.Set(sample, "SNMAS_Perf", true)
check(added == sample:gsub("; Built%-in", "SNMAS_Perf : 1\r\n; Built-in"), "a missing line goes before the built-in keybinds comment, with CRLF")
local noComment = "A : 1\r\nKeybinds : 1\r\n"
check(M.Set(noComment, "SNMAS_Perf", false) == "A : 1\r\nSNMAS_Perf : 0\r\nKeybinds : 1\r\n", "without the comment it goes before Keybinds")
check(M.Set("A : 1", "SNMAS_Perf", true) == "A : 1\r\nSNMAS_Perf : 1\r\n", "without either it goes at the end")
check(M.Set(sample, "SNMAS_Benchmark", true) == sample, "setting the current state changes nothing")
local cfg = dofile(MOD .. "/Scripts/config.lua")
local listed = M.List({ { name = "SNMAS_Perf" }, { name = "SNMAS_TestDriver" }, { name = "SNMAS_ModManager" }, { name = "shared" }, { name = "SNMAS_UIScale" } }, cfg.Hidden)
check(#listed == 2 and listed[1].name == "SNMAS_Perf" and listed[2].name == "SNMAS_UIScale", "list drops TestDriver, ModManager and shared")
local shipped = M.List(cfg.Mods, cfg.Hidden)
local bad = false
for _, m in ipairs(shipped) do if m.name:find("TestDriver") or m.name:find("ModManager") or (m.text or "") == "" then bad = true end end
check(#shipped == #cfg.Mods and not bad, "the configured list has a description for each shipped mod")
local f = io.open(tmp .. "/w.txt", "wb") f:write(sample) f:close()
M.Write(tmp .. "/w.txt", off) M.Write(tmp .. "/w.txt", sample)
check(M.Read(tmp .. "/w.txt.bak") == sample and M.Read(tmp .. "/w.txt") == sample, "the backup is taken once, from the original")

-- quest limit pak ---------------------------------------------------------------------------------------------
local Pak = dofile(MOD .. "/Scripts/pak.lua")
local function put(path, s2) local fh = assert(io.open(path, "wb")) fh:write(s2) fh:close() end
local function has(path) local fh = io.open(path, "rb") if fh then fh:close() return true end return false end
local PAKDIR = tmp .. "/Game/Content/Paks/~mods"
sh("mkdir -p '" .. PAKDIR .. "'")
local PAK, PAKOFF = PAKDIR .. "/SNMAS_QuestLimit_P.pak", PAKDIR .. "/SNMAS_QuestLimit_P.pak.off"
put(PAK, "pakbytes")
check(Pak.Folder({ Game = { Content = { Paks = { ["~mods"] = { __absolute_path = PAKDIR } } } } }) == PAKDIR, "the pak folder comes from the Game directory UE4SS reports")
check(Pak.Folder({ Other = { Content = { Paks = { ["~mods"] = { __absolute_path = "X:\\g\\~mods" } } } } }) == "X:\\g\\~mods",
    "a game folder not named Game is found by its Content/Paks, on any drive")
check(Pak.Folder({ Game = { Content = { Paks = {} } } }) == nil and Pak.Folder(nil) == nil and Pak.Folder({}) == nil, "no ~mods folder gives nil")
check(Pak.Find(nil) == nil and Pak.Find(tmp .. "/nowhere") == nil, "no pak in the folder gives nil")
local info = Pak.Find(PAKDIR)
check(info and info.state == true and info.on == PAK, "a pak is found as on")
check(Pak.Set(info, false) and not has(PAK) and has(PAKOFF) and info.state == false, "off renames the pak to .pak.off")
check(Pak.Find(PAKDIR).state == false, "a .pak.off alone is found as off")
check(Pak.Set(info, true) and has(PAK) and not has(PAKOFF) and M.Read(PAK) == "pakbytes", "on renames it back, bytes intact")
put(PAKOFF, "stale")
local clash = Pak.Find(PAKDIR)
local okSet, errSet = Pak.Set(clash, false)
check(okSet == nil and errSet:find("already exists", 1, true) and M.Read(PAK) == "pakbytes" and M.Read(PAKOFF) == "stale", "a rename never overwrites a file")
os.remove(PAKOFF)

-- Engine mocks -----------------------------------------------------------------------------------------------
local nextAddr = 1000
local function Obj(cls, t)
    t = t or {}
    nextAddr = nextAddr + 1
    t.__addr, t.__cls, t.__valid = nextAddr, cls, true
    t.IsValid = function(s) return s.__valid end
    t.GetAddress = function(s) return s.__addr end
    t.GetClass = function(s) return s.__class or { __cls = s.__cls, IsValid = function() return true end,
        GetFName = function() return { ToString = function() return s.__cls end } end } end
    t.GetFName = function(s) return { ToString = function() return s.__name or s.__cls end } end
    t.GetFullName = function(s) return "X /Engine/Transient.Menu:" .. s.__cls end
    return t
end
function FName(s) return { ToString = function() return s end } end
function FText(s) return { text = s, ToString = function() return s end } end
local loops = {}
function LoopInGameThreadWithDelay(ms, fn) loops[#loops + 1] = fn return #loops end
function ExecuteInGameThread(fn) fn() end
function ExecuteInGameThreadAfterFrames(_, fn) fn() end
-- Async callbacks wait in a queue until runAsync, so the test decides when the update check's thread runs.
local asyncQ = {}
function ExecuteWithDelay(_, fn) asyncQ[#asyncQ + 1] = fn end
local function runAsync(max)
    for _ = 1, max or 50 do
        if #asyncQ == 0 then return end
        table.remove(asyncQ, 1)()
    end
end
local function tick(n) for _ = 1, n or 1 do for _, f in ipairs(loops) do f() end end end
local shared = {}
ModRef = { SetSharedVariable = function(_, k, v) shared[k] = v end, GetSharedVariable = function(_, k) return shared[k] end }

local function Panel(cls)
    local p = Obj(cls, { children = {} })
    p.GetChildrenCount = function(s) return #s.children end
    p.GetChildAt = function(s, i) return s.children[i + 1] end
    p.GetChildIndex = function(s, c) for i, k in ipairs(s.children) do if k == c then return i - 1 end end return -1 end
    p.AddChild = function(s, c) s.children[#s.children + 1] = c c.parent = s return {} end
    p.SetContent = function(s, c) s.children = { c } c.parent = s end
    p.RemoveFromParent = function(s)
        local pr = s.parent
        if pr then for i, c in ipairs(pr.children) do if c == s then table.remove(pr.children, i) break end end s.parent = nil end
        s.removed = true
    end
    local slot = function(s, c) p.AddChild(s, c) return { SetAnchors = function() end, SetOffsets = function() end } end
    p.AddChildToCanvas, p.AddChildToVerticalBox, p.AddChildToHorizontalBox = slot, slot, slot
    p.GetParent = function(s) return s.parent end
    p.SetBrushColor, p.SetPadding, p.SetVisibility = function() end, function() end, function() end
    return p
end
local function Text(cls)
    local w = Obj(cls or "TextBlock", { Font = { Size = 12 } })
    w.SetText = function(s, t) s.text = t.text end
    w.GetText = function(s) return FText(s.text or "") end
    w.SetFont, w.SetShadowOffset = function() end, function() end
    w.GetChildrenCount = function() return 0 end
    w.GetParent = function(s) return s.parent end
    return w
end
local function UserWidget(cls, root)
    local w = Obj(cls)
    w.WidgetTree = Obj("WidgetTree", { RootWidget = root })
    w.GetChildrenCount = function() return 0 end
    w.GetParent = function(s) return s.parent end
    w.AddToViewport = function(s) s.onScreen = true end
    w.RemoveFromParent = function(s) s.onScreen = false s.removed = true if s.parent then Panel("x").RemoveFromParent(s) end end
    return w
end

local down = {}
local pc = Obj("PlayerController", { IsInputKeyDown = function(_, k) return down[k.KeyName:ToString()] == true end })
package.preload.UEHelpers = function() return { GetPlayerController = function() return pc end, GetWorld = function() return Obj("World") end } end
package.path = tmp .. "/shared/SNMASCommon/?.lua;" .. package.path

-- A UI_Button_C with an inner Button, a label and a slot, like the menu's.
local function UIButton(name, label)
    local b = UserWidget("UI_Button_C", Panel("SizeBox"))
    b.__name = name
    local tb = Text("TextBlock") tb.__name = "BTNText" tb.text = label
    b.WidgetTree.RootWidget:AddChild(tb)
    b.ButtonText = FText(label)
    b.ButtonStyle = { style = name }
    b.ButtonTextFont = { Size = 30 }
    b.Slot = { Padding = { Left = 1, Top = 2, Right = 3, Bottom = 4 }, HorizontalAlignment = 0, VerticalAlignment = 0,
               SetPadding = function(s, p) s.Padding = p end, SetHorizontalAlignment = function() end, SetVerticalAlignment = function() end }
    b.Button = Obj("Button", { pressed = false })
    b.Button.IsPressed = function(s) return s.pressed end
    b.Button.IsHovered = function(s) return false end
    b.IsVisible = function() return true end
    return b
end
local UIButtonClass = { __cls = "UI_Button_C", IsValid = function() return true end, GetFName = function() return FName("UI_Button_C") end }
local function MakeUIButton() return UIButton("Created", "") end

local menuBox = Panel("VerticalBox")
local play, options, quit = UIButton("BtnPlay", "PLAY"), UIButton("BtnSettings", "OPTIONS"), UIButton("BTNQuit", "QUIT")
for _, b in ipairs({ play, options, quit }) do menuBox:AddChild(b) b.__class = UIButtonClass end
local menu = UserWidget("CharacterSelect_Main_C", menuBox)
local made = {}
local gameStyle = { style = "game" }
local function MakeCheckBox()
    local c = Obj("CheckBox", { checked = false, hovered = false })
    c.IsChecked = function(s) return s.checked end
    c.SetIsChecked = function(s, v) s.checked = v end
    c.IsHovered = function(s) return s.hovered end
    c.IsVisible = function() return true end
    c.GetParent = function(s) return s.parent end
    return c
end
local function MakeRow()
    local r = UserWidget("SettingRow_C", Panel("HorizontalBox"))
    r.SettingContent = Panel("NamedSlot")
    r.SettingContent.SetContent = function(s, c) s.content = c end
    local label = Text("TextBlock") label.__name = "LabelText"
    r.WidgetTree.RootWidget:AddChild(label)
    r.IsVisible = function() return true end
    return r
end
local wbl = Obj("WidgetBlueprintLibrary", {
    Create = function(_, _, cls)
        local n = cls.__cls
        local w
        if n == "UI_Button_C" then w = MakeUIButton() w.__class = UIButtonClass
        elseif n == "SettingRow_C" then w = MakeRow()
        else w = UserWidget(n, Panel("SizeBox")) end
        made[#made + 1] = w
        return w
    end,
})
function IterateGameDirectories() return { Game = { Content = { Paks = { ["~mods"] = { __absolute_path = PAKDIR } } } } } end
function LoadAsset() end
function StaticFindObject(path)
    if path == "/Script/UMG.Default__WidgetBlueprintLibrary" then return wbl end
    if path:find("^/Script/UMG%.") then return { __cls = path:match("%.(.*)$"), IsValid = function() return true end } end
    if path:find("GameplaySettingsPage_C:WidgetTree.ArachnCheckbox", 1, true) then
        return { IsValid = function() return true end, WidgetStyle = gameStyle }
    end
    local short = path:match("%.([%w_]+)$")
    if short == "WBP_HotSlot_Icon_C" or short == "SettingRow_C" or short == "GameplaySettingsPage_C" then
        return { __cls = short, IsValid = function() return true end }
    end
    return { IsValid = function() return false end }
end
function StaticConstructObject(cls)
    local n = cls.__cls
    if n == "TextBlock" then return Text() end
    if n == "CheckBox" then return MakeCheckBox() end
    if n == "HorizontalBox" or n == "VerticalBox" or n == "Border" or n == "CanvasPanel" then return Panel(n) end
    return Obj(n)
end
function FindAllOf(name) if name == "CharacterSelect_Main_C" then return { menu } end return nil end

-- mods.txt next to the mod folder, as in ue4ss/Mods
local f2 = io.open(tmp .. "/mods.txt", "wb") f2:write(sample) f2:close()
local ok, err = pcall(dofile, MOD .. "/Scripts/main.lua")
check(ok, "mod loads " .. tostring(err or ""))
tick(40)
local names = {}
for i, c in ipairs(menuBox.children) do names[i] = c.__name end
check(#menuBox.children == 4 and menuBox.children[2] ~= play and menuBox.children[3] == options, "the Mods button sits between Play and Options (" .. table.concat(names, ",") .. ")")
local modsBtn = menuBox.children[2]
check(modsBtn.WidgetTree.RootWidget.children[1].text == "MODS", "its label is MODS")
check(modsBtn.ButtonStyle and modsBtn.ButtonStyle.style == "BtnSettings" and modsBtn.ButtonTextFont.Size == 30, "it copies the Options button's style and font")
tick(60)
check(#menuBox.children == 4, "the button is added once")

-- Open the page
local function press(btn) btn.pressed = true tick() btn.pressed = false tick() end
local function onScreen() for i = #made, 1, -1 do local w = made[i] if w.__cls == "WBP_HotSlot_Icon_C" and w.onScreen then return w end end end
check(onScreen() == nil, "no page before the click")
press(modsBtn.Button)
local host = onScreen()
check(host ~= nil, "clicking Mods opens the page")
local rows = {}
for _, w in ipairs(made) do if w.__cls == "SettingRow_C" then rows[#rows + 1] = w end end
check(#rows == #cfg.Mods, "one row per listed mod except the absent Native one, plus the pak row (" .. #rows .. ")")
local function labelOf(row) return row.WidgetTree.RootWidget.children[1].text end
local function rowFor(label, list) for _, r in ipairs(list or rows) do if labelOf(r) == label then return r end end end
check(rowFor("Native") == nil, "Native has no row while mods.txt does not name it and its dll is missing")
local pakRow = rowFor("Quest limit patch (more than 3 tracked quests)")
check(pakRow and #rows == 11, "the quest limit pak has a row after the mods")
local function boxOf(row) return row.SettingContent.content end
local bench, perf
for i, m in ipairs(cfg.Mods) do
    if m.name == "SNMAS_Benchmark" then bench = boxOf(rows[i]) end
    if m.name == "SNMAS_Perf" then perf = boxOf(rows[i]) end
end
check(bench.__cls == "CheckBox" and bench.checked == true, "Benchmark starts checked, as in mods.txt")
check(perf.checked == false, "a mod missing from mods.txt starts unchecked")
check(bench.WidgetStyle == gameStyle and perf.WidgetStyle == gameStyle, "each box copies the game's checkbox style")
local vbox = host.WidgetTree.RootWidget.children[1].children[1]
local function noteText() for _, c in ipairs(vbox.children) do if c.text and c.text:find("Restart") then return c.text end end end
check(noteText() == nil, "no restart note before a change")

-- Toggle. The game flips the box on a click, and the mod finds the change by polling.
local function click(cb) cb.checked = not cb.checked tick() end
click(bench)
check(M.Read(tmp .. "/mods.txt") == off, "unchecking writes mods.txt with one digit changed")
check(M.Read(tmp .. "/mods.txt.bak") == sample, "mods.txt.bak holds the original")
check(noteText() == "Restart the game to apply", "the restart note appears")
tick(5)
check(M.Read(tmp .. "/mods.txt") == off, "a steady box writes nothing more")
click(bench)
check(M.Read(tmp .. "/mods.txt") == sample and noteText() == nil, "checking it again restores the file and clears the note")
click(perf)
check(M.Read(tmp .. "/mods.txt") == added and noteText() ~= nil, "checking a missing mod adds its line before the keybinds comment")
-- The test driver's click flag toggles the hovered box, once.
perf.hovered = true
shared["SNMAS.test.click"] = "1"
tick()
check(perf.checked == false and shared["SNMAS.test.click"] == "" and M.Read(tmp .. "/mods.txt"):find("SNMAS_Perf : 0", 1, true),
    "the test click flag toggles the hovered box and clears itself")
perf.hovered = false
shared["SNMAS_Perf"] = nil
click(perf)

-- The pak row renames the file and leaves mods.txt alone.
local pakBox = boxOf(pakRow)
local txtBefore = M.Read(tmp .. "/mods.txt")
check(pakBox.checked == true, "the pak row starts checked while the .pak exists")
click(pakBox)
check(not has(PAK) and has(PAKOFF) and M.Read(PAKDIR .. "/SNMAS_QuestLimit_P.pak.off") == "pakbytes", "unchecking renames the pak to .pak.off")
check(M.Read(tmp .. "/mods.txt") == txtBefore, "the pak switch does not touch mods.txt")
check(noteText() == "Restart the game to apply", "the pak switch shows the restart note")
click(pakBox)
check(has(PAK) and not has(PAKOFF), "checking it renames the pak back")
click(pakBox)
check(pakBox.checked == false and not has(PAK) and has(PAKOFF), "unchecking again leaves the pak off")
-- A leftover file under the target name blocks the rename. The box goes back, the files stay, nothing is retried.
put(PAK, "leftover")
click(pakBox)
tick(3)
check(pakBox.checked == false and M.Read(PAK) == "leftover" and M.Read(PAKOFF) == "pakbytes", "a blocked rename leaves both files and unchecks the box again")
local function hasText(t) for _, c in ipairs(vbox.children) do if c.text == t then return true end end return false end
check(hasText("Could not rename the quest limit pak"), "a blocked rename says so")
os.remove(PAK)
put(PAK, "pakbytes") os.remove(PAKOFF)

-- Leave the page: Esc, then Back
down.Escape = true tick() down.Escape = false tick()
check(onScreen() == nil and host.removed, "Esc removes the page")
press(modsBtn.Button)
local host2 = onScreen()
check(host2 ~= nil and host2 ~= host, "the page opens again as a new widget")
local back
for _, c in ipairs(host2.WidgetTree.RootWidget.children[1].children[1].children) do if c.__cls == "UI_Button_C" then back = c end end
check(back and back.WidgetTree.RootWidget.children[1].text == "BACK", "there is a Back button")
press(back.Button)
check(onScreen() == nil and host2.removed, "Back removes the page")
local count = 0
for _, w in ipairs(made) do if w.__cls == "WBP_HotSlot_Icon_C" and w.onScreen then count = count + 1 end end
check(count == 0, "no page is left behind")

-- Hot reload with the page open: the old page goes, and the menu keeps one Mods button
press(modsBtn.Button)
local host3 = onScreen()
loops = {}
check(pcall(dofile, MOD .. "/Scripts/main.lua"), "reload works")
check(host3.removed and onScreen() == nil, "reload removes the open page")
tick(40)
local mine = 0
for _, c in ipairs(menuBox.children) do if c.WidgetTree.RootWidget.children[1].text == "MODS" then mine = mine + 1 end end
check(mine == 1 and #menuBox.children == 4, "reload leaves one Mods button (" .. mine .. ")")

-- All mods off, with Native listed in mods.txt and its dll present ------------------------------------------------
local function currentModsButton()
    for _, c in ipairs(menuBox.children) do
        if c.WidgetTree.RootWidget.children[1].text == "MODS" then return c end
    end
end
local function pageRows(host)
    local out = {}
    for _, c in ipairs(host.WidgetTree.RootWidget.children[1].children[1].children) do
        if c.__cls == "SettingRow_C" then out[#out + 1] = c end
    end
    return out
end
sh("mkdir -p '" .. tmp .. "/SNMAS_Native/dlls'")
put(tmp .. "/SNMAS_Native/dlls/main.dll", "dll")
local allOnTxt = sample:gsub("; Built", "SNMAS_Perf : 1\r\nSNMAS_ModManager : 1\r\nSNMAS_Native : 1\r\n; Built")
put(tmp .. "/mods.txt", allOnTxt)
press(currentModsButton().Button)
local host4 = onScreen()
local rows4 = pageRows(host4)
check(host4 ~= nil and #rows4 == 12 and rowFor("Native", rows4) ~= nil, "Native has a row once mods.txt names it (" .. #rows4 .. " rows)")
local allOffBtn, back4
for _, c in ipairs(host4.WidgetTree.RootWidget.children[1].children[1].children) do
    if c.__cls == "UI_Button_C" then
        local t = c.WidgetTree.RootWidget.children[1].text
        if t == "ALL MODS OFF" then allOffBtn = c elseif t == "BACK" then back4 = c end
    end
end
check(allOffBtn ~= nil and back4 ~= nil, "the page has an All mods off button next to Back")
check(boxOf(rowFor("Quest limit patch (more than 3 tracked quests)", rows4)).checked == true, "the pak row starts on")
press(allOffBtn.Button)
local after = M.Read(tmp .. "/mods.txt")
local stillOn = {}
for name in after:gmatch("(SNMAS_[%w_]+)%s*:%s*1") do stillOn[#stillOn + 1] = name end
check(#stillOn == 1 and stillOn[1] == "SNMAS_ModManager", "All mods off writes 0 for every SNMAS mod and keeps the Mods page on (" .. table.concat(stillOn, ",") .. ")")
check(after:find("SNMAS_Native : 0", 1, true) and after:find("SNMAS_Perf : 0", 1, true), "Native and Perf are off")
check(after:gsub("SNMAS_%w+ : [01]", "") == allOnTxt:gsub("SNMAS_%w+ : [01]", ""), "All mods off changes nothing but the digits")
check(not has(PAK) and has(PAKOFF), "All mods off renames the quest limit pak")
local anyChecked = false
for _, r in ipairs(rows4) do if boxOf(r).checked then anyChecked = true end end
check(not anyChecked, "every box shows off")
local note4
for _, c in ipairs(host4.WidgetTree.RootWidget.children[1].children[1].children) do if c.text and c.text:find("Restart") then note4 = c.text end end
check(note4 == "Restart the game to apply", "All mods off shows the restart note")
press(allOffBtn.Button)
check(M.Read(tmp .. "/mods.txt") == after, "pressing it again changes nothing")
click(boxOf(rowFor("Native", rows4)))
check(M.Read(tmp .. "/mods.txt"):find("SNMAS_Native : 1", 1, true) ~= nil, "a row can be switched back on after All mods off")
check(onScreen() == host4, "the page stays open")
press(back4.Button)
check(onScreen() == nil, "Back closes it")

-- Without the pak file there is no pak row.
os.remove(PAKOFF)
press(currentModsButton().Button)
local host5 = onScreen()
check(host5 ~= nil and #pageRows(host5) == 11 and rowFor("Quest limit patch (more than 3 tracked quests)", pageRows(host5)) == nil,
    "without the pak there are 11 rows and no pak row")
down.Escape = true tick() down.Escape = false tick()
put(PAK, "pakbytes")
put(tmp .. "/mods.txt", sample)

-- Update check -----------------------------------------------------------------------------------------------
local U = dofile(MOD .. "/Scripts/update.lua")
check(U.Newer("v0.1.5", "0.1.4") and U.Newer("0.1.10", "0.1.9") and U.Newer("0.2.0", "0.1.9") and U.Newer("v1.0.0", "0.9.9"),
    "newer tags win, 0.1.10 beats 0.1.9")
check(not U.Newer("0.1.4", "0.1.4") and not U.Newer("0.1.3", "0.1.4") and not U.Newer("0.1.9", "0.1.10"),
    "the same or an older tag is not newer")
check(not U.Newer("nightly", "0.1.4") and not U.Newer(nil, "0.1.4"), "a tag that is not three numbers is ignored")
local function release(tag) return '[{"url":"https://example.invalid/r","tag_name":"' .. tag .. '","prerelease":true}]' end
check(U.TagName(release("v0.1.5")) == "v0.1.5" and U.TagName("[{}]") == nil and U.TagName(nil) == nil,
    "TagName reads tag_name and gives nil when it is missing")

local UPDATE = MOD .. "/update-check.json"
local CONFIG_USER = MOD .. "/Scripts/config.user.lua"
local function write(path, s) local f = io.open(path, "wb") f:write(s) f:close() end
local function exists(path) local f = io.open(path, "rb") if f then f:close() return true end return false end
local MODS_TXT = tmp .. "/mods.txt"
local realExecute = os.execute
local execs = {}
-- The update check must not start a process, since that flashes a console on Windows.
os.execute = function(cmd) execs[#execs + 1] = cmd return true end
-- Native mods start before Lua mods, so the file can already exist at load. The case writes it after the check starts.
local function runUpdateCase(body, stale, native)
    execs = {}
    write(MODS_TXT, sample .. (native == false and "" or "SNMAS_Native : 1\r\n"))
    for i = #asyncQ, 1, -1 do asyncQ[i] = nil end
    if stale then write(UPDATE, stale) else os.remove(UPDATE) end
    local lines, atLoad = {}, nil
    local realPrint = print
    print = function(s) lines[#lines + 1] = s end
    local ok, err = pcall(function()
        loops = {}
        dofile(MOD .. "/Scripts/main.lua")
        atLoad = exists(UPDATE)
        tick(40)
        runAsync(1)
        if body then write(UPDATE, body) end
        runAsync()
    end)
    print = realPrint
    assert(ok, err)
    return { out = table.concat(lines, "\n"), execs = execs, atLoad = atLoad }
end
local function modsLabel()
    for _, c in ipairs(menuBox.children) do
        local tb = c.WidgetTree and c.WidgetTree.RootWidget.children[1]
        if tb and tb.text and tb.text:find("^MODS") then return tb.text end
    end
end
local LABEL = "MODS (update recommended)"

local r = runUpdateCase(release("v0.1.5"))
check(not r.atLoad, "the file is not there at load, so nothing is read before the native thread writes it")
check(#r.execs == 0, "a newer release starts no process")
check(r.out:find("Mod pack update v0.1.5 is out. You have 0.1.4.", 1, true) ~= nil, "newer: the notice names both versions")
check(modsLabel() == LABEL, "newer: the Mods button says MODS (update recommended)")
check(#asyncQ == 0, "newer: the poll stops once the file is read")

r = runUpdateCase(release("v0.1.4"))
check(#r.execs == 0 and not r.out:find("Mod pack update", 1, true) and modsLabel() == "MODS", "same version: no notice, label stays MODS")
r = runUpdateCase(release("v0.1.3"))
check(#r.execs == 0 and not r.out:find("Mod pack update", 1, true) and modsLabel() == "MODS", "older release: no notice, label stays MODS")

r = runUpdateCase(nil, release("v0.1.5"))
check(r.atLoad and r.out:find("Mod pack update v0.1.5 is out", 1, true) ~= nil and modsLabel() == LABEL,
    "a file written before the mod loaded is read and not deleted")

r = runUpdateCase(nil)
check(#r.execs == 0 and not r.out:find("Mod pack update", 1, true), "no response: no notice")
check(not exists(UPDATE) and modsLabel() == "MODS", "no response: nothing is shown and the button is unchanged")
check(#asyncQ == 0, "no response: the poll gives up instead of looping")

r = runUpdateCase(release("v0.1.5"), nil, false)
check(#r.execs == 0 and #asyncQ == 0 and not r.out:find("Mod pack update", 1, true) and modsLabel() == "MODS",
    "SNMAS_Native off in mods.txt: nothing is polled and there is no notice")
check(select(2, r.out:gsub("the update check needs SNMAS_Native", "")) == 1, "SNMAS_Native off: one log line says the check needs it")

write(CONFIG_USER, "return { UpdateCheck = false }")
r = runUpdateCase(release("v0.1.5"))
os.remove(CONFIG_USER)
check(#r.execs == 0 and #asyncQ == 0 and not r.out:find("Mod pack update", 1, true) and modsLabel() == "MODS", "UpdateCheck = false polls nothing")

write(MODS_TXT, sample)
os.execute = realExecute
os.remove(UPDATE)

sh("rm -rf " .. tmp)
if fails > 0 then print(fails .. " check(s) failed") os.exit(1) end
print("all ModManager checks passed")
