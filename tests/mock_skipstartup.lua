-- Offline test for mods/SNMAS_SkipStartup. Run from the repo root: lua5.4 tests/mock_skipstartup.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local MOD = ROOT .. "/mods/SNMAS_SkipStartup/Scripts"

local checks, failures = 0, 0
local out = print
local function check(cond, label)
    checks = checks + 1
    if not cond then failures = failures + 1 end
    out((cond and "ok    " or "FAIL  ") .. label)
end

local cfg = dofile(MOD .. "/config.lua")
local names = dofile(MOD .. "/names.lua")
check(cfg.NewsPopup == true, "the news popup is skipped by default")
for k, e in pairs(names) do check(e.kind and e.name and e.how, "names.lua entry " .. k .. " has kind, name and how") end

local CLASS = names.NewsPopupClass.name
local objects, notify, loadMap, delayed, logs, assets = {}, {}, {}, {}, {}, {}
ModRef = { SetSharedVariable = function() end, GetSharedVariable = function() end }
function FName(x) return x end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(ms, f) delayed[#delayed + 1] = { ms = ms, f = f } end
function StaticFindObject(p) return objects[p] end
function LoadAsset(p) assets[#assets + 1] = p end
function NotifyOnNewObject(p, f) notify[p] = f end
function RegisterLoadMapPostHook(f) loadMap[#loadMap + 1] = f end
local existing, buttons = {}, {}
function FindAllOf(n) if n == "NewsPopup_C" then return existing end if n == "UI_Button_C" then return buttons end end
print = function(s) logs[#logs + 1] = s end
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() end, GetWorld = function() end }
end

local function flush()
    local batch = delayed
    delayed = {}
    for _, d in ipairs(batch) do d.f() end
end
local function Popup(opts)
    opts = opts or {}
    local w = { clicks = 0, alive = true, inViewport = opts.inViewport ~= false }
    w.IsValid = function() return w.alive end
    w.GetFullName = function() return "NewsPopup_C " .. (opts.full or ("/Engine/Transient.Game:" .. (opts.path or "NewsPopup_0"))) end
    w.GetClass = function() return { IsValid = function() return true end, GetFName = function() return { ToString = function() return "NewsPopup_C" end } end } end
    w.IsInViewport = function() return w.inViewport end
    local path = "/Engine/Transient.Game:" .. (opts.path or "NewsPopup_0")
    if not opts.noButton then
        local btn = { full = "UI_Button_C " .. path .. ".WidgetTree.Continue", fail = opts.pressedOnly }
        btn.IsValid = function() return w.alive end
        btn.GetFullName = function() return btn.full end
        btn.BTNText = { GetText = function() return { ToString = function() return "Continue" end } end }
        if opts.pressedOnly then
            btn.OnClicked = setmetatable({}, { __index = function() error("unreadable") end })
            btn.Button = { OnPressed = { Broadcast = function() w.clicks = w.clicks + 1 end } }
        else
            btn.OnClicked = { Broadcast = function() w.clicks = w.clicks + 1 end }
        end
        buttons[#buttons + 1] = btn
    end
    return w
end
local classObj = Popup({ noButton = true, path = "Class" })
classObj.GetFName = function() return { ToString = function() return "NewsPopup_C" end } end


-- The class loads at start and a new popup is clicked once, after the delay.
objects[CLASS] = classObj
package.loaded["SNMASCommon"] = nil
dofile(MOD .. "/main.lua")
check(notify[CLASS] ~= nil, "a new-object hook is registered for the popup class")
local p = Popup({ path = "NewsPopup_0" })
notify[CLASS](p)
check(p.clicks == 0, "the click waits for the delay")
check(delayed[1] and delayed[1].ms == cfg.DelayMs, "the delay is the configured one")
flush()
check(p.clicks == 1, "the Continue button was pressed once")

-- Not on screen yet: it waits, then clicks.
local q = Popup({ inViewport = false, path = "NewsPopup_2" })
notify[CLASS](q)
flush() -- first run waits, queues a retry
check(q.clicks == 0, "a popup not in the viewport is not clicked")
q.inViewport = true
flush()
check(q.clicks == 1, "it is clicked once it is in the viewport")

-- Dead widgets, class defaults and widgets without the button are left alone.
local dead = Popup({ path = "NewsPopup_1" })
notify[CLASS](dead)
dead.alive = false
flush()
check(dead.clicks == 0, "a destroyed widget is not clicked")
local pr = Popup({ path = "NewsPopup_9", pressedOnly = true })
notify[CLASS](pr)
flush()
check(pr.clicks == 1, "the inner Button OnPressed is the fallback")
local cdo = Popup({ path = "Default__NewsPopup_C", full = "/Game/UI/Menu/PlayMenu/Default__NewsPopup_C" })
notify[CLASS](cdo)
flush()
check(cdo.clicks == 0, "the class default object is not clicked")
local bare = Popup({ noButton = true, path = "NewsPopup_8" })
notify[CLASS](bare)
flush()
local sawMissing = false
for _, l in ipairs(logs) do if l:find("has no button", 1, true) then sawMissing = true end end
check(sawMissing, "a popup without the button is logged, not an error")

-- Never in the viewport: gives up after 10 tries.
local never = Popup({ inViewport = false, path = "NewsPopup_3" })
notify[CLASS](never)
for _ = 1, 15 do flush() end
check(never.clicks == 1, "after 10 waits it clicks anyway so the screen cannot stay up")

-- The popup that exists at start (hot reload) is clicked too.
local old = Popup({ path = "NewsPopup_4" })
existing[1] = old
objects[CLASS] = classObj
for k in pairs(notify) do notify[k] = nil end
loadMap, delayed = {}, {}
package.loaded["SNMASCommon"] = nil
dofile(MOD .. "/main.lua")
flush()
check(old.clicks == 1, "a popup that already exists is clicked")

-- A class that is not loadable at start is hooked at the next map load.
objects[CLASS] = nil
existing = {}
for k in pairs(notify) do notify[k] = nil end
loadMap, delayed = {}, {}
package.loaded["SNMASCommon"] = nil
dofile(MOD .. "/main.lua")
check(notify[CLASS] == nil, "no hook while the class is missing")
objects[CLASS] = classObj
loadMap[1]()
check(notify[CLASS] ~= nil, "the hook is registered at the next map load")
loadMap[1]()
check(true, "a second map load does not fail")

-- The switch: NewsPopup = false registers nothing.
local f = assert(io.open(MOD .. "/config.user.lua", "w"))
f:write("return { NewsPopup = false }\n")
f:close()
for k in pairs(notify) do notify[k] = nil end
loadMap, delayed = {}, {}
package.loaded["SNMASCommon"] = nil
local ok, err = pcall(dofile, MOD .. "/main.lua")
os.remove(MOD .. "/config.user.lua")
check(ok, "main.lua loads with the setting off" .. (ok and "" or (": " .. tostring(err))))
check(next(notify) == nil, "NewsPopup = false registers no hook")

print = out
out(string.format("%d checks passed", checks))
os.exit(failures == 0 and 0 or 1)
