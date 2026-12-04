-- Mock test for SNMAS_ProfilerOverlay. Run from the repo root: lua5.4 tests/mock_profileroverlay.lua
local function sh(cmd) local p = io.popen(cmd) local out = p:read("*a") p:close() return out end
local tmp = sh("mktemp -d"):gsub("%s+$", "")
sh("cp -r mods/SNMAS_ProfilerOverlay mods/shared " .. tmp .. "/")
local MOD = tmp .. "/SNMAS_ProfilerOverlay"
local checks, fails = 0, 0
local out = print
local function check(cond, msg) checks = checks + 1 out((cond and "ok   " or "FAIL ") .. msg) if not cond then fails = fails + 1 end end
local function write(path, text) local f = assert(io.open(path, "wb")) f:write(text) f:close() end
local function exists(path) local f = io.open(path, "rb") if f then f:close() return true end return false end

-- Defaults ---------------------------------------------------------------------------------------------------------
local cfg = dofile(MOD .. "/Scripts/config.lua")
check(cfg.ToggleKey == nil, "the toggle key is unbound by default")
check(cfg.ShowOnStart == false, "the overlay is hidden at start by default")
check(cfg.Rows <= 8, "the table shows at most the 8 rows the native side writes")
local names = dofile(MOD .. "/Scripts/names.lua")
for k, e in pairs(names) do
    if k ~= "_config" then check(e.kind and e.name and e.how, "names.lua entry " .. k .. " has kind, name and how") end
end

-- Engine mocks -----------------------------------------------------------------------------------------------------
local SHARED, loops, binds, viewport = {}, {}, {}, {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(x) return x end
function FText(t) return { text = t, ToString = function() return t end } end
Key = setmetatable({}, { __index = function(_, k) return k end })
ModifierKey = { CONTROL = "CONTROL", SHIFT = "SHIFT", ALT = "ALT" }
function RegisterKeyBind(k, a, b) binds[k] = b or a end
function LoopInGameThreadWithDelay(ms, f) loops[#loops + 1] = { ms = ms, f = f } end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadWithDelay(_, f) f() end
function LoadAsset() end
local function tick() for _, l in ipairs(loops) do l.f() end end
print = function() end

local nextId = 0
local function Obj(class, t)
    t = t or {}
    nextId = nextId + 1
    t.class, t.id, t.valid = class, nextId, true
    t.IsValid = function(s) return s.valid end
    return t
end
local function Widget(class)
    local w = Obj(class)
    w.children = {}
    w.SetText = function(s, t) s.text = t.text end
    w.SetFont = function(s, f) s.font = f.Size end
    w.SetColorAndOpacity = function() end
    w.SetJustification = function(s, j) s.just = j end
    w.SetBrushColor, w.SetPadding, w.SetVisibility = function() end, function() end, function() end
    w.SetContent = function(s, c) s.children = { c } end
    local slot = function(s, c)
        s.children[#s.children + 1] = c
        return { SetPadding = function() end, SetAnchors = function() end, SetAlignment = function() end,
            SetAutoSize = function() end, SetPosition = function() end }
    end
    w.AddChildToCanvas, w.AddChildToVerticalBox, w.AddChildToHorizontalBox = slot, slot, slot
    return w
end

local classes = {}
local fontCdo = Obj("CDO", { ButtonTextFont = { Size = 30 } })
local hostClass = Obj("HostClass")
local wbl = Obj("WBL")
local host
wbl.Create = function()
    host = Widget("Host")
    host.WidgetTree = Obj("Tree", { RootWidget = nil })
    host.AddToViewport = function(s, z) s.z = z viewport[s] = true end
    host.RemoveFromParent = function(s) viewport[s] = nil s.removed = true end
    return host
end
for _, p in ipairs({ "CanvasPanel", "Border", "VerticalBox", "HorizontalBox", "TextBlock" }) do classes["/Script/UMG." .. p] = Obj(p) end
local fontClass = Obj("FontClass", { GetCDO = function() return fontCdo end })
function StaticFindObject(path)
    if path == names.HostClass.name then return hostClass end
    if path == names.WidgetBlueprintLibrary.name then return wbl end
    if path == names.FontClass.name then return fontClass end
    return classes[path]
end
function StaticConstructObject(cls) return Widget(cls.class) end

local npcs = {}
function FindAllOf(class) if class == "BP_AI_Character_C" then return npcs end return {} end
local function Npc(ticking, visible)
    return Obj("npc", { IsActorTickEnabled = function() return ticking end, WasRecentlyRendered = function() return visible end })
end
npcs[1], npcs[2], npcs[3], npcs[4] = Npc(true, true), Npc(true, false), Npc(false, false), Npc(true, true)

local pc = Obj("PC", { IsInputKeyDown = function() return false end })
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() return pc end, GetWorld = function() return Obj("World") end }
end
package.path = tmp .. "/shared/SNMASCommon/?.lua;" .. package.path

local function Load(userConfig)
    package.loaded["SNMASCommon"] = nil
    loops, binds, viewport, SHARED = {}, {}, {}, {}
    os.remove(MOD .. "/Scripts/config.user.lua")
    if userConfig then write(MOD .. "/Scripts/config.user.lua", userConfig) end
    dofile(MOD .. "/Scripts/main.lua")
end

local STATS = "v=1\nseq=%d\nwindow=1.000\nfps=58.40\nframes=58\nupdates=58\nframe_avg_ms=17.100\nframe_worst_ms=41.500\n"
    .. "game_ms=12.300\ngame_max_ms=20.100\nrender_ms=6.200\nrender_max_ms=8.000\ngpu_ms=9.900\ngpu_max_ms=11.000\nrhi_ms=1.000\nrhi_max_ms=2.000\n"
    .. "cost_ms_s=2.500\nentries=300\ndropped=0\nhooks=1111\n"
    .. "row\tCompTick\tRPGCharacterMovementComponent\t74.123\t2182.0\nrow\tBPFunction\tBuffBar_C.Get_Overweight_Visibility_0\t9.900\t522.0\n"
-- The key helper counts two presses within half a second as one.
local function Press() local t = os.clock() while os.clock() - t < 0.55 do end binds.F10() end
local function Stats(seq) return STATS:format(seq) end

-- Default load: nothing bound, nothing shown ----------------------------------------------------------------------
Load(nil)
check(next(binds) == nil, "no key is bound by default")
check(not exists(MOD .. "/profile.on"), "profile.on does not exist at start")
tick()
check(next(viewport) == nil, "nothing is drawn while hidden")

-- Bound key shows the overlay ---------------------------------------------------------------------------------------
write(MOD .. "/profile.on", "stale")
Load("return { ToggleKey = 'F10' }")
check(binds.F10 ~= nil, "ToggleKey binds the key")
check(not exists(MOD .. "/profile.on"), "a flag left by a crashed run is removed at load")
write(MOD .. "/stats.txt", Stats(1))
binds.F10()
check(exists(MOD .. "/profile.on"), "showing the overlay creates profile.on")
check(host and viewport[host] and host.z == 90, "the host widget is on screen at the configured z order")
local texts = {}
local function collect(w) if w.text then texts[#texts + 1] = w end for _, c in ipairs(w.children) do collect(c) end end
collect(host.WidgetTree.RootWidget)
check(#texts == 4, "one header and three columns")
local header, colNames, colMs, colCalls = texts[1], texts[2], texts[3], texts[4]
check(header.text:find("FPS 58", 1, true) and header.text:find("worst 41.5 ms", 1, true), "header shows FPS and worst frame")
check(header.text:find("Game 12.3   Render 6.2   GPU 9.9 ms", 1, true), "header shows the thread times")
check(header.text:find("NPCs ticking 3 of 4   visible 2", 1, true), "header shows the NPC counts")
check(header.text:find("Profiler cost 2.5 ms/s (0.2% of a second)", 1, true), "header shows the profiler cost")
check(colNames.text:find("CompTick RPGCharacterMovementComponent", 1, true) and colNames.text:find("BPFunction BuffBar_C", 1, true),
    "names column uses the kinds and names prof-analyze prints")
check(colMs.text == "ms/s\n74.12\n9.90" and colCalls.text == "calls/s\n2182\n522", "number columns, no callback section without loop rows")
check(colMs.just == 2 and colCalls.just == 2, "number columns are right aligned")
check(header.font == cfg.FontSize, "the game's font is copied at the configured size")

write(MOD .. "/stats.txt", Stats(2))
colMs.text = nil
tick()
check(colMs.text == "ms/s\n74.12\n9.90", "a new sample redraws")

-- Stale and missing stats -------------------------------------------------------------------------------------------
tick() tick() tick() tick()
check(header.text:find("Waiting for SNMAS_Native stats", 1, true), "an unchanged seq shows the waiting notice")
os.remove(MOD .. "/stats.txt")
tick()
check(header.text:find("overlay = 1", 1, true), "a missing file shows how to enable the stats")
write(MOD .. "/stats.txt", "v=1\nseq=3\nfps=")
tick()
check(header.text:find("FPS 0", 1, true) or header.text:find("overlay = 1", 1, true), "a half written file does not raise an error")

-- Hide --------------------------------------------------------------------------------------------------------------
Press()
check(not exists(MOD .. "/profile.on"), "hiding removes profile.on")
check(next(viewport) == nil and host.removed, "hiding removes the widget")
Press()
check(exists(MOD .. "/profile.on") and viewport[host], "showing again builds a fresh widget")

-- No thread times, no hooks, no NPC counts --------------------------------------------------------------------------
Load("return { ToggleKey = 'F10', NpcCounts = false }")
write(MOD .. "/stats.txt", "v=1\nseq=9\nfps=30\nframe_avg_ms=33.3\nframe_worst_ms=50\ncost_ms_s=0\nhooks=0000\n")
binds.F10()
texts = {}
collect(host.WidgetTree.RootWidget)
check(texts[1].text:find("not found in this build", 1, true), "missing thread times are said so")
check(not texts[1].text:find("NPCs", 1, true), "NpcCounts = false drops the NPC line")
check(texts[1].text:find("no hooks on", 1, true), "no hooks on is said so")
check(texts[2].text:find("no hooks on", 1, true), "the table says no hooks are on")

-- Direct calls: the functions SNMAS_Native registers replace both files ----------------------------------------------
os.remove(MOD .. "/profile.on")
os.remove(MOD .. "/stats.txt")
local profiling, text, calls = nil, "", {}
SNMAS_SetProfiling = function(on) profiling = on calls[#calls + 1] = on return true end
SNMAS_ProfilerStats = function() return profiling and text or "" end
Load("return { ToggleKey = 'F10', NpcCounts = false }")
check(profiling == false, "loading turns profiling off through SNMAS_SetProfiling")
write(MOD .. "/stats.txt", Stats(50))
text = Stats(1)
    .. "loop\tSNMAS_Perf main.lua:912\t4.250\t1.0\nloop\tSNMAS_Diagnostics main.lua:44\t1.100\t60.0\nloop\tA main.lua:1\t0.900\t2.0\n"
    .. "loop\tB main.lua:2\t0.800\t2.0\nloop\tC main.lua:3\t0.700\t2.0\nloop\tD main.lua:4\t0.600\t2.0\n"
binds.F10()
check(profiling == true and not exists(MOD .. "/profile.on"), "showing the overlay calls SNMAS_SetProfiling(true) and writes no flag file")
texts = {}
collect(host.WidgetTree.RootWidget)
check(texts[1].text:find("FPS 58", 1, true), "the header comes from SNMAS_ProfilerStats, not from stats.txt")
check(texts[2].text:find("CompTick RPGCharacterMovementComponent", 1, true), "the table comes from SNMAS_ProfilerStats")
check(texts[2].text:find("Top Lua callbacks (mod file:line)\nSNMAS_Perf main.lua:912\nSNMAS_Diagnostics main.lua:44\nA main.lua:1\nB main.lua:2\nC main.lua:3", 1, true),
    "the top 5 Lua callbacks follow the cost table, with the mod and the line")
check(not texts[2].text:find("D main.lua:4", 1, true), "only 5 callbacks are shown")
check(texts[3].text:find("ms/s\n74.12\n9.90\nms/s\n4.25\n1.10\n0.90", 1, true), "ms column lines up with the names")
check(texts[4].text:find("calls/s\n2182\n522\ncalls/s\n1\n60\n2", 1, true), "calls column lines up with the names")
text = ""
tick()
check(texts[1].text:find("Waiting for SNMAS_Native stats", 1, true), "an empty text shows the waiting notice")
Press()
check(profiling == false and calls[#calls] == false, "hiding calls SNMAS_SetProfiling(false)")
SNMAS_SetProfiling = function() error("native is gone") end
Load("return { ToggleKey = 'F10', NpcCounts = false }")
check(pcall(binds.F10), "a failing SNMAS_SetProfiling does not raise into the key handler")
SNMAS_SetProfiling, SNMAS_ProfilerStats = nil, nil

os.remove(MOD .. "/profile.on")
os.remove(MOD .. "/stats.txt")
os.remove(MOD .. "/Scripts/config.user.lua")
out(string.format("%d checks passed", checks - fails))
if fails > 0 then os.exit(1) end
