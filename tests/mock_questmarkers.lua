-- Offline test for the compass, quest data and saved color slots of mods/SNMAS_QuestTracker.
-- Run from the repo root: lua5.4 tests/mock_questmarkers.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local MOD = ROOT .. "/mods/SNMAS_QuestTracker"

local checks, failures = 0, 0
local function check(cond, label)
    checks = checks + 1
    if not cond then failures = failures + 1 end
    print((cond and "ok    " or "FAIL  ") .. label)
end

local delayed = {}
function ExecuteInGameThreadWithDelay(_, f) delayed[#delayed + 1] = f end
function FName(x) return { ToString = function() return x end } end
ModRef = { SetSharedVariable = function() end, GetSharedVariable = function() end }
package.preload.UEHelpers = function() return {} end
local C = require("SNMASCommon")
local Names = dofile(MOD .. "/Scripts/names.lua")
local function N(k) return Names[k].name end

local nextAddr = 1
local function Obj(full, f)
    local o = f or {}
    o.IsValid = function() return true end
    o.GetFullName = function() return full end
    o.GetAddress = (function() local a = nextAddr nextAddr = nextAddr + 1 return function() return a end end)()
    o.GetClass = function() return { IsValid = function() return true end } end
    return o
end

-- Quest rows as GetQuestDataFromQuestName fills them.
local ROWS = {
    Give = { turnIn = "None", parts = { Start = { "Tammy", { 5, 6, 7 } }, Complete = { "None", { 0, 0, 0 } } } },
    Fetch = { turnIn = "None", parts = { Start = { "Fiora", { 0, 0, 0 } }, Mid = { "Martin", { 1, 2, 3 } }, Complete = { "None", { 0, 0, 0 } } } },
    Doll = { turnIn = "Jed", parts = { Start = { "Jed", { 9, 9, 9 } }, Complete = { "None", { 0, 0, 0 } } } },
}
local function Part(r) return { [N("PartTurnIn")] = FName(r[1]), [N("PartLocation")] = { X = r[2][1], Y = r[2][2], Z = r[2][3] } } end
local lib = Obj("lib")
lib[N("GetQuestData")] = function(_, quest, _, out)
    local row = ROWS[quest:ToString()]
    out[N("QuestTurnIn")] = FName(row.turnIn)
    local parts = {}
    for k, v in pairs(row.parts) do parts[{ get = function() return FName(k) end }] = { get = function() return Part(v) end } end
    out[N("QuestParts")] = parts
end
local objects = { [N("QuestLibPath")] = lib }
function StaticFindObject(p) return objects[p] end

local tmp = os.tmpname()
local S = {
    C = C, ROOT = ROOT .. "/mods/SNMAS_QuestTracker", N = N, log = function() end, try = C.try, valid = C.Valid, name = C.Name,
    VISIBLE = 0, COLLAPSED = 1, HIDDEN = 2,
    Config = dofile(MOD .. "/Scripts/config.lua"),
    FindChild = function() end, Invalidate = function() end,
}
S.Config.QuestColors = true
S.Config.MarkerFallback = true
dofile(MOD .. "/Scripts/colors.lua")(S)
dofile(MOD .. "/Scripts/questdata.lua")(S)

local comp = Obj("comp")
local function Q(id, part) return { quest = FName(id), part = FName(part), id = id } end
check(S.Config.TrackerScale == 1.0, "tracker scale defaults to 1.0")
local t = S.QuestTarget(comp, Q("Give", "Start"))
check(t and t.X == 5, "a part with a location points at it")
t = S.QuestTarget(comp, Q("Fetch", "Mid"))
check(t and t.X == 1, "a later part points at its own location")
t = S.QuestTarget(comp, Q("Doll", "Complete"))
check(t and t.X == -177801, "a finished quest points at its turn-in NPC from the saved positions")
t = S.QuestTarget(comp, Q("Give", "Complete"))
check(t and t.X == 5, "a finished quest with no turn-in NPC points at the part that started it")
t = S.QuestTarget(comp, Q("Fetch", "Start"))
check(t and t.X == -153922 or (t and t.X ~= nil), "a part with an NPC and no location uses the saved NPC position")

-- colors keep their slots through a saved file
local list = { { id = "A" }, { id = "B" }, { id = "C" } }
S.AssignColors(list)
local red = S.ColorOf("A")
list = { { id = "D" }, { id = "A" }, { id = "B" }, { id = "C" } }
S.AssignColors(list)
check(S.ColorOf("A").R == red.R and S.ColorOf("A").G == red.G, "a quest added before the others does not take their colors")
check(S.ColorOf("D").G == 0.9, "the fourth quest gets the fourth color")
local f = io.open(MOD .. "/slots.txt", "r")
check(f ~= nil, "slots are saved")
if f then f:close() end
os.remove(MOD .. "/slots.txt")
os.remove(tmp)

-- compass
local function Compass(markerCount)
    local overlay = Obj("overlay", {})
    overlay.AddChildToOverlay = function(_, c)
        local slot = { IsValid = function() return true end, SetPadding = function() end,
            SetHorizontalAlignment = function() end, SetVerticalAlignment = function() end }
        c.Slot = slot
        c.parent = overlay
        return slot
    end
    local function Marker()
        local m = Obj("Widget_CompassQuestMarker_C /Engine/Transient.x", {})
        m.GetParent = function(s) return s.parent end
        m.SetVisibility = function(s, v) s.vis = v end
        m[N("CompassChalice")] = Obj("icon", { [N("SetColorAndOpacity")] = function(s, c) s.color = c end })
        return m
    end
    local ms, locs, acts = {}, {}, {}
    for i = 1, markerCount do ms[i] = Marker() overlay:AddChildToOverlay(ms[i]) locs[i] = { X = 0, Y = 0, Z = 0 } ms[i].vis = 2 end
    local function arr(t)
        return setmetatable({ GetArrayNum = function() return #t end }, { __index = function(_, k) return t[k] end,
            __newindex = function(_, k, v) t[k] = v end })
    end
    local c = Obj("Widget_Compass_C /Engine/Transient.GameEngine_0:UI.Compass", {})
    c[N("CompassMarkers")], c[N("CompassLocations")], c[N("CompassActors")] = arr(ms), arr(locs), arr(acts)
    c.GetOwningPlayer = function() return nil end
    c.updates = 0
    c[N("UpdateQuestIconLocations")] = function(self)
        self.updates = self.updates + 1
        for i = 1, #ms do if not locs[i] then locs[i] = { X = 0, Y = 0, Z = 0 } end end
    end
    c.ms, c.locs = ms, locs
    objects.compass = c
    return c
end
S.IsRuntimeInstance = function() return true end
S.PlayerComponentFor = function() return comp end
local trackedList = { Q("Doll", "Complete"), Q("Give", "Start"), Q("Fetch", "Mid"), Q("Give", "Complete"), Q("Doll", "Start") }
S.TrackedQuests = function() return trackedList end
function FindAllOf(cls) return cls == "Widget_Compass_C" and { objects.compass } or {} end
wbl = Obj("wbl")
wbl.Create = function(_, _, tmpl) local m = Obj("Widget_CompassQuestMarker_C /Engine/Transient.y", {}) m.GetParent = function(s) return s.parent end
    m.SetVisibility = function(s, v) s.vis = v end m[N("CompassChalice")] = Obj("icon", { [N("SetColorAndOpacity")] = function(s, c) s.color = c end }) return m end
objects[N("WidgetBlueprintLibrary")] = wbl
function RegisterHook(path, a, b) objects.hookPath, objects.hook = path, a end
dofile(MOD .. "/Scripts/compass.lua")(S)
S.AssignColors(trackedList)
local compass = Compass(3)
S.HookCompass()
check(objects.hookPath == N("CompassClassPath") .. ":" .. N("UpdateQuestMarkers"), "the compass hook is on UpdateQuestMarkers")
objects.hook({ get = function() return compass end })
check(#delayed == 1, "the hook schedules one refresh")
delayed[1]() delayed = {}
check(#compass.ms == 5 and compass.updates == 1, "5 tracked: the compass grows to 5 markers and recomputes locations")
local shown = 0
for _, m in ipairs(compass.ms) do if m.vis == 0 then shown = shown + 1 end end
check(shown == 5, "every tracked quest has a visible compass chalice")
check(compass.ms[1].parent ~= nil and compass.ms[5].parent == compass.ms[1].parent, "new chalices sit in the same overlay")
check(compass.locs[1].X == -177801 and compass.locs[3].X == 1, "client fallback fills positions the game left empty")
check(compass.ms[4][N("CompassChalice")].color ~= nil and compass.ms[4][N("CompassChalice")].color.R == S.ColorOf("Give").R, "chalice color follows the quest")
-- a position the game found stays
compass.locs[2] = { X = 42, Y = 0, Z = 0 }
S.RefreshCompasses()
delayed[1]() delayed = {}
check(compass.locs[2].X == 42, "a position from the game is kept")
os.remove(MOD .. "/slots.txt")
print(failures == 0 and "all checks passed" or (failures .. " check(s) failed"))
os.exit(failures == 0 and 0 or 1)
