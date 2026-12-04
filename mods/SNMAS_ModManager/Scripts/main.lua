-- SNMAS_ModManager: a "Mods" button in the title screen's main menu, before Options. It opens a page that switches
-- the SNMAS mods on and off by rewriting ue4ss/Mods/mods.txt, and the quest limit pak by renaming it to .pak.off.
-- UE4SS reads mods.txt and the engine mounts paks at startup, so a change needs a restart. Buttons are polled,
-- never bound with OnClicked:Add, which crashed the game.

local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("ModManager")
local UEHelpers = C.UEHelpers
local ModsTxt = dofile(ROOT .. "/Scripts/modstxt.lua")
local Update = dofile(ROOT .. "/Scripts/update.lua")
local Pak = dofile(ROOT .. "/Scripts/pak.lua")
local Radio = dofile(ROOT .. "/../shared/SNMASCommon/RadioRow.lua")
local T = Radio.Toolkit(N, C)
local MODS_FILE = ROOT .. "/../mods.txt"

local log, try = C.log, C.try
local function Valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
local function Addr(o) return try(function() return o:GetAddress() end) end
local function Str(v) return v and (try(function() return v:ToString() end) or (type(v) == "string" and v)) or nil end

local VISIBLE, COLLAPSED, SELF_HIT_TEST_INVISIBLE = 0, 1, 4
local SHARED_PAGE = "ModManagerPage"
local TEST_CLICK = "SNMAS.test.click" -- set by the dev-only test driver, see SNMAS_TestDriver
local mods = ModsTxt.List(Config.Mods, Config.Hidden)
local PAK_ENTRY = "QuestLimitPak"

local function LoadClass(path, asset)
    local c = StaticFindObject(path)
    if not Valid(c) then
        pcall(LoadAsset, asset or path:match("^(.-)%."))
        c = StaticFindObject(path)
    end
    return Valid(c) and c or nil
end
local function Create(class)
    local wbl = StaticFindObject(N.WidgetBlueprintLibrary.name)
    if not (Valid(wbl) and Valid(class)) then return nil end
    local w = try(function() return wbl:Create(UEHelpers.GetWorld(), class, UEHelpers.GetPlayerController()) end)
    return Valid(w) and w or nil
end
local function IsLive(w)
    local full = try(function() return w:GetFullName() end) or ""
    local path = full:match(" (.+)$") or full
    return path:find("^/Engine/Transient") ~= nil and not path:find("Default__", 1, true)
end

-- Menu button ----------------------------------------------------------------------------------------------

local function TextOf(btn)
    local root = T.InnerRoot(btn)
    return root and T.FindByName(root, N.MenuButtonTextBlock.name, 0)
end
local function SetButtonLabel(btn, text)
    pcall(function() btn[N.MenuButtonText.name] = FText(text) end)
    local tb = TextOf(btn)
    if Valid(tb) then pcall(function() tb:SetText(FText(text)) end) end
end

local function Layout(w)
    local sl = try(function() return w.Slot end)
    if not Valid(sl) then return nil end
    local pad = try(function() return sl.Padding end)
    return {
        pad = pad and { Left = pad.Left, Top = pad.Top, Right = pad.Right, Bottom = pad.Bottom },
        h = try(function() return sl.HorizontalAlignment end),
        v = try(function() return sl.VerticalAlignment end),
    }
end
local function ApplyLayout(w, l)
    local sl = l and try(function() return w.Slot end)
    if not Valid(sl) then return end
    if l.pad then pcall(function() sl:SetPadding(l.pad) end) end
    if l.h then pcall(function() sl:SetHorizontalAlignment(l.h) end) end
    if l.v then pcall(function() sl:SetVerticalAlignment(l.v) end) end
end

-- Puts widget into parent at child index idx, by removing and re-adding the later children when InsertChildAt fails.
local function InsertAt(parent, idx, widget)
    if pcall(function() parent:InsertChildAt(idx, widget) end) then return true end
    local n = try(function() return parent:GetChildrenCount() end) or 0
    local kids = {}
    for i = idx, n - 1 do
        local c = try(function() return parent:GetChildAt(i) end)
        if Valid(c) then kids[#kids + 1] = c end
    end
    for _, c in ipairs(kids) do pcall(function() c:RemoveFromParent() end) end
    local ok = pcall(function() parent:AddChild(widget) end)
    for _, c in ipairs(kids) do pcall(function() parent:AddChild(c) end) end
    return ok
end

local menus = {} -- address of a live main menu -> { menu, button }
local latest = nil -- tag of a newer mod pack release, once the update check finds one
local UPDATE_FILE = ROOT .. "/update-check.json"

local function ButtonLabel()
    return latest and Config.UpdateButtonLabel or Config.MenuButtonLabel
end
local function RefreshLabels()
    for _, e in pairs(menus) do
        if Valid(e.button) then SetButtonLabel(e.button, ButtonLabel()) end
    end
end

-- True while the button is pressed.
local function ButtonDown(btn)
    if not (Valid(btn) and Radio.AllVisible(btn)) then return false end
    local inner = try(function() return btn[N.MenuButtonInner.name] end)
    if not Valid(inner) then return false end
    if try(function() return inner[N.ButtonIsPressed.name](inner) end) == true then return true end
    if C.LoadShared(TEST_CLICK) == "1" and try(function() return inner[N.WidgetIsHovered.name](inner) end) == true then
        C.SaveShared(TEST_CLICK, "")
        return true
    end
    return false
end

local function NewMenuButton(anchor, label)
    local btn = Create(anchor:GetClass())
    if not btn then return nil end
    for _, field in ipairs({ N.MenuButtonStyle.name, N.MenuButtonFont.name }) do
        local v = try(function() return anchor[field] end)
        if v ~= nil then pcall(function() btn[field] = v end) end
    end
    SetButtonLabel(btn, label)
    return btn
end

local function AddMenuButton(menu)
    local key = Addr(menu)
    local entry = menus[key]
    if entry and Valid(entry.button) then return end
    local root = T.InnerRoot(menu)
    local anchor = root and T.FindByName(root, N.AnchorButton.name, 0)
    local parent = Valid(anchor) and try(function() return anchor:GetParent() end)
    if not (Valid(parent) and Valid(anchor)) then return end
    -- A button left by an earlier load of this mod is removed, so the menu holds one.
    local count = try(function() return parent:GetChildrenCount() end) or 0
    for i = count - 1, 0, -1 do
        local c = try(function() return parent:GetChildAt(i) end)
        if Valid(c) and c ~= anchor and T.Name(c:GetClass()) == N.MenuButtonClass.name then
            local tb = TextOf(c)
            local text = tb and try(function() return tb:GetText():ToString() end)
            if text == Config.MenuButtonLabel or text == Config.UpdateButtonLabel then
                pcall(function() c:RemoveFromParent() end)
            end
        end
    end
    local layout = Layout(anchor)
    local btn = NewMenuButton(anchor, ButtonLabel())
    if not btn then log("could not create the Mods button") return end
    local idx = try(function() return parent:GetChildIndex(anchor) end) or 0
    if not InsertAt(parent, idx, btn) then log("could not insert the Mods button") return end
    ApplyLayout(btn, layout)
    menus[key] = { menu = menu, button = btn, wasDown = false }
    log("added the Mods button to %s", T.Name(menu))
    ExecuteInGameThreadAfterFrames(5, function() if Valid(btn) then SetButtonLabel(btn, ButtonLabel()) end end)
end

local function ScanMenus()
    for _, menu in ipairs(FindAllOf(N.MenuClass.name) or {}) do
        if Valid(menu) and IsLive(menu) then AddMenuButton(menu) end
    end
end

-- Mods page ------------------------------------------------------------------------------------------------

local page = nil -- { host, back, allOff, rows = { { mod, box } }, note, state, escWasDown, backWasDown, allOffWasDown, menuButton }
local baseline = {} -- the state of each row when the game started, to know when a restart is due
local pakFolder = nil

-- The pak folder comes from the game directories UE4SS reports. The path relative to this mod is the fallback
-- (Win64/ue4ss/Mods/<mod> up to the game folder), for a UE4SS that cannot report them.
local function PakFolder()
    if pakFolder then return pakFolder end
    local ok, dirs = pcall(IterateGameDirectories)
    pakFolder = ok and Pak.Folder(dirs) or nil
    if not pakFolder then
        pakFolder = ROOT .. "/../../../../../Content/Paks/~mods"
        log("IterateGameDirectories gave no Paks/~mods folder, trying %s", pakFolder)
    end
    return pakFolder
end

local function ExistsFile(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

-- The rows for this page: the listed mods that are present, then the quest limit pak if it is installed.
local function PageEntries(text)
    local out = {}
    for _, m in ipairs(mods) do
        if not m.file or ModsTxt.State(text, m.name) ~= nil or ExistsFile(ROOT .. "/../" .. m.file) then
            out[#out + 1] = { name = m.name, label = (m.name:gsub("^SNMAS_", "")), text = m.text }
        end
    end
    local pak = Pak.Find(PakFolder())
    if pak then
        out[#out + 1] = { name = PAK_ENTRY, label = Config.QuestPak.label, text = Config.QuestPak.text, pak = pak }
    end
    return out
end

local function NewWidget(className, host)
    local cls = StaticFindObject("/Script/UMG." .. className)
    local tree = try(function() return host.WidgetTree end)
    if not (Valid(cls) and Valid(tree)) then return nil end
    local w = try(function() return StaticConstructObject(cls, tree) end)
    return Valid(w) and w or nil
end
local function MakeText(host, text, size)
    local tb = NewWidget("TextBlock", host)
    if not tb then return nil end
    pcall(function() tb:SetText(FText(text)) end)
    if size then pcall(function() local f = tb.Font f.Size = size tb:SetFont(f) end) end
    return tb
end

local function ClosePage()
    if not page then return end
    local p = page
    page = nil
    if Valid(p.host) then pcall(function() p.host:RemoveFromParent() end) end
    pcall(function() ModRef:SetSharedVariable(SHARED_PAGE, nil) end)
end

local function RestartDue()
    for _, r in ipairs(page.rows) do
        if page.state[r.mod.name] ~= baseline[r.mod.name] then return true end
    end
    return false
end

local function ShowNote(text)
    if not page then return end
    pcall(function() page.note:SetText(FText(text or "")) end)
end

local function DrawBox(r, on)
    pcall(function() r.box[N.CheckBoxSetChecked.name](r.box, on) end)
end

-- Switches one row. A failure puts the box back to the stored state, so the poll does not retry every tick.
local function OnChoice(r, on)
    if not page then return end
    local entry = r.mod
    if entry.pak then
        local ok, err = Pak.Set(entry.pak, on)
        if not ok then
            ShowNote("Could not rename the quest limit pak")
            log("%s", tostring(err))
            DrawBox(r, page.state[entry.name])
            return
        end
        page.state[entry.name] = on
        ShowNote(RestartDue() and Config.RestartNote or "")
        log("%s set to %s", entry.pak.on, on and "ON" or "OFF")
        return
    end
    local text = ModsTxt.Read(MODS_FILE)
    if not text then ShowNote("Could not read mods.txt") log("cannot read %s", MODS_FILE) DrawBox(r, page.state[entry.name]) return end
    local ok, err = ModsTxt.Write(MODS_FILE, ModsTxt.Set(text, entry.name, on))
    if not ok then ShowNote("Could not write mods.txt") log("%s", tostring(err)) DrawBox(r, page.state[entry.name]) return end
    page.state[entry.name] = on
    ShowNote(RestartDue() and Config.RestartNote or "")
    log("%s set to %s in mods.txt", entry.name, on and "ON" or "OFF")
end

-- Switches every row off. The Mods page's own mod is not a row, so it stays on.
local function AllOff()
    if not page then return end
    local changed = 0
    for _, r in ipairs(page.rows) do
        if page.state[r.mod.name] == true then
            OnChoice(r, false)
            if page.state[r.mod.name] == false then DrawBox(r, false) changed = changed + 1 end
        end
    end
    log("all mods off: %d switched", changed)
end

local function OpenPage(menuButton)
    if page then return end
    local text = ModsTxt.Read(MODS_FILE)
    if not text then log("cannot read %s", MODS_FILE) return end
    local hostClass = LoadClass(N.HostClass.name, N.HostClass.asset)
    local rowClass = LoadClass(N.SettingRowClass.name, N.SettingRowClass.asset)
    local pageClass = LoadClass(N.OptionsPageClass.name, N.OptionsPageClass.asset)
    local styleSource = Valid(pageClass) and StaticFindObject(N.OptionsPageClass.name .. ":WidgetTree." .. N.OptionsPageCheckBox.name)
    local style = Valid(styleSource) and try(function() return styleSource[N.CheckBoxStyle.name] end)
    if not style then log("the game's checkbox style was not found, the boxes keep the engine default") end
    local backClass = menuButton and menuButton:GetClass()
    local host = hostClass and Create(hostClass)
    if not (host and rowClass and Valid(backClass)) then log("could not build the Mods page") return end
    local tree = try(function() return host.WidgetTree end)
    local canvas = Valid(tree) and try(function() return StaticConstructObject(StaticFindObject("/Script/UMG.CanvasPanel"), tree) end)
    if not (Valid(canvas) and pcall(function() tree.RootWidget = canvas end)) then log("could not build the Mods page canvas") return end
    local p = { host = host, rows = {}, state = {}, escWasDown = true, backWasDown = false, allOffWasDown = false, menuButton = menuButton }
    page = p

    local border, box = NewWidget("Border", host), NewWidget("VerticalBox", host)
    if not (border and box) then ClosePage() log("could not build the Mods page layout") return end
    pcall(function() border:SetBrushColor({ R = 0.03, G = 0.025, B = 0.02, A = 0.97 }) end)
    pcall(function() border:SetPadding({ Left = 40, Top = 30, Right = 40, Bottom = 30 }) end)
    pcall(function() border:SetContent(box) end)
    local slot = try(function() return canvas:AddChildToCanvas(border) end)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
    local title = MakeText(host, Config.PageTitle, 36)
    if title then pcall(function() box:AddChildToVerticalBox(title) end) end

    for _, m in ipairs(PageEntries(text)) do
        local on
        if m.pak then on = m.pak.state else on = ModsTxt.State(text, m.name) == true end
        p.state[m.name] = on
        if baseline[m.name] == nil then baseline[m.name] = on end
        local row = Create(rowClass)
        local cb = row and NewWidget("CheckBox", host)
        local slotC = row and try(function() return row[N.SettingRowContent.name] end)
        if not (row and cb and Valid(slotC)) then ClosePage() log("could not build the row for %s", m.name) return end
        T.SetRowLabel(row, m.label)
        T.SetMinWidth(row, Config.RowMinWidth)
        if style then pcall(function() cb[N.CheckBoxStyle.name] = style end) end
        pcall(function() cb[N.CheckBoxSetChecked.name](cb, on) end)
        pcall(function() slotC:SetContent(cb) end)
        pcall(function() box:AddChildToVerticalBox(row) end)
        local desc = MakeText(host, m.text, 16)
        if desc then pcall(function() box:AddChildToVerticalBox(desc) end) end
        p.rows[#p.rows + 1] = { mod = m, box = cb }
    end
    p.note = MakeText(host, "", 22)
    if p.note then pcall(function() box:AddChildToVerticalBox(p.note) end) end
    p.allOff = NewMenuButton(menuButton, Config.AllOffLabel)
    if p.allOff then pcall(function() box:AddChildToVerticalBox(p.allOff) end) end
    p.back = NewMenuButton(menuButton, Config.BackLabel)
    if p.back then pcall(function() box:AddChildToVerticalBox(p.back) end) end
    pcall(function() host:AddToViewport(100) end)
    pcall(function() ModRef:SetSharedVariable(SHARED_PAGE, host) end)
    ShowNote(RestartDue() and Config.RestartNote or "")
    log("Mods page opened with %d mods", #p.rows)
end

-- Reads the checkbox. The game toggles it on a click, so a difference from the stored state is a click. The test
-- driver's click flag toggles the box under the mouse instead, since a fake mouse cannot press a CheckBox.
local function PollRow(p, r)
    local cb = r.box
    if not Valid(cb) then return end
    local checked = try(function() return cb[N.CheckBoxIsChecked.name](cb) end)
    if checked == nil then return end
    if C.LoadShared(TEST_CLICK) == "1" and Radio.AllVisible(cb)
        and try(function() return cb[N.WidgetIsHovered.name](cb) end) == true then
        C.SaveShared(TEST_CLICK, "")
        checked = not checked
        pcall(function() cb[N.CheckBoxSetChecked.name](cb, checked) end)
    end
    if checked ~= p.state[r.mod.name] then OnChoice(r, checked) end
end

local function PollPage()
    local p = page
    if not Valid(p.host) or not Radio.AllVisible(p.menuButton) then ClosePage() return end
    for _, r in ipairs(p.rows) do PollRow(p, r) end
    local esc = C.KeyDown(UEHelpers.GetPlayerController(), "Escape")
    local backDown = p.back and ButtonDown(p.back) or false
    local allOffDown = p.allOff and ButtonDown(p.allOff) or false
    if (p.escWasDown == false and esc) or (p.backWasDown and not backDown) then ClosePage() return end
    if p.allOffWasDown and not allOffDown then AllOff() end
    p.escWasDown, p.backWasDown, p.allOffWasDown = esc, backDown, allOffDown
end

local function Poll()
    if page then PollPage() return end
    for key, e in pairs(menus) do
        if not (Valid(e.menu) and Valid(e.button)) then
            menus[key] = nil
        else
            local down = ButtonDown(e.button)
            if e.wasDown and not down then OpenPage(e.button) end
            e.wasDown = down
        end
    end
end

-- Startup --------------------------------------------------------------------------------------------------

-- Update check. SNMAS_Native does the HTTP request and writes update-check.json. This waits for that file on
-- UE4SS's async thread, so the game thread never waits on the network. SNMAS_Native deletes any old file when it
-- loads, which happens before this mod starts, so this must not delete the file itself.

local function AnnounceUpdate(tag)
    latest = tag
    RefreshLabels()
    C.ShowMessage(string.format(Config.UpdateMessage, tag, Config.Version), C.Colors.Yellow)
end

local function CheckForUpdate()
    local text = ModsTxt.Read(MODS_FILE)
    if not (text and ModsTxt.State(text, "SNMAS_Native") == true) then
        log("the update check needs SNMAS_Native, which is not enabled in mods.txt, skipping")
        return
    end
    local waited = 0
    local function Poll()
        local tag = Update.TagName(Update.Read(UPDATE_FILE))
        if tag then
            if Update.Newer(tag, Config.Version) then
                ExecuteInGameThread(function() pcall(AnnounceUpdate, tag) end)
            end
            return
        end
        waited = waited + 1
        if waited < Config.UpdateCheckSeconds then ExecuteWithDelay(1000, Poll) end
    end
    ExecuteWithDelay(1000, Poll)
end

local old = try(function() return ModRef:GetSharedVariable(SHARED_PAGE) end)
if Valid(old) then
    pcall(function() old:RemoveFromParent() end)
    pcall(function() ModRef:SetSharedVariable(SHARED_PAGE, nil) end)
    log("removed the page from before the reload")
end

ExecuteInGameThread(ScanMenus)
local scanned = 0
LoopInGameThreadWithDelay(Config.PollMs, function()
    scanned = scanned + Config.PollMs
    if scanned >= Config.MenuScanSeconds * 1000 then
        scanned = 0
        if not page then pcall(ScanMenus) end
    end
    local ok, err = pcall(Poll)
    if not ok then log("poll failed: %s", tostring(err)) end
end)
if Config.UpdateCheck then ExecuteWithDelay(0, function() pcall(CheckForUpdate) end) end
log("loaded, %d mods listed", #mods)
