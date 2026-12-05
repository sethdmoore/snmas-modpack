-- Mock test for SNMASCommon KeyWatch and its use by Keys. Run from the repo root: lua5.4 tests/mock_keywatch.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

local SHARED, loops, after, game = {}, {}, {}, {}
ModRef = { SetSharedVariable = function(_, k, v) SHARED[k] = v end, GetSharedVariable = function(_, k) return SHARED[k] end }
function FName(x) return x end
Key = setmetatable({}, { __index = function(_, k) return k end })
ModifierKey = { CONTROL = "CONTROL", SHIFT = "SHIFT", ALT = "ALT" }
function RegisterKeyBind() end
function LoopInGameThreadWithDelay(ms, f) loops[#loops + 1] = { ms = ms, f = f, live = true } return #loops end
function CancelDelayedAction(id) loops[id].live = false end
function ExecuteInGameThread(f) f() end
function ExecuteInGameThreadAfterFrames(_, f) after[#after + 1] = f end
function FText(t) return t end
function FindAllOf() return {} end
function StaticFindObject() return nil end
print = function() end
local pc = { IsValid = function() return true end, IsInputKeyDown = function(_, k) return game[k.KeyName] == true end }
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() return pc end, GetWorld = function() end }
end

local native
local function Fresh(withNative)
    package.loaded["SNMASCommon"] = nil
    SHARED, loops, after, game = {}, {}, {}, {}
    SNMAS_KeyWatch, SNMAS_KeyUnwatch, SNMAS_ModName = nil, nil, nil
    native = { handles = {}, next = 1 }
    if withNative then
        SNMAS_ModName = "SNMAS_Test"
        SNMAS_KeyWatch = function(mod, key, flags)
            if key:find("Gamepad") then return 0 end
            local h = native.next
            native.next = h + 1
            native.handles[h] = { key = key, flags = flags }
            return h
        end
        SNMAS_KeyUnwatch = function(_, h) native.handles[h] = nil end
    end
    local C = require("SNMASCommon")
    C.ShowMessage = function() end
    C.config = {}
    return C
end
local function runAfter() local f = table.remove(after, 1) if f then f() end end

-- Without native every chord is polled and an edge fires on the poll.
local C = Fresh(false)
local KW = C.KeyWatch
local edges = {}
KW.Bind("t:a", { "F9", { key = "F8", ctrl = true } }, function(d) edges[#edges + 1] = d end)
eq(KW.Native(), false, "no native")
eq(KW.NeedsPoll("t"), true, "polled chords need the loop")
KW.Poll(pc, "t") eq(#edges, 0, "nothing held")
SHARED["SNMAS.test.keys"] = "F9"
KW.Poll(pc, "t") KW.Poll(pc, "t")
eq(#edges, 1, "one edge while held") eq(edges[1], true, "press")
SHARED["SNMAS.test.keys"] = "F8"
KW.Poll(pc, "t") eq(edges[2], false, "F8 without Ctrl is not the chord, F9 released")
SHARED["SNMAS.test.keys"] = "F8,LeftControl"
KW.Poll(pc, "t") eq(edges[3], true, "chord with its modifier")
KW.Poll(pc, "other") eq(#edges, 3, "another group is not polled")

-- With native a confirmed press and a release arrive as edges and nothing is polled.
C = Fresh(true)
KW = C.KeyWatch
edges = {}
KW.Bind("t:a", { "F9" }, function(d) edges[#edges + 1] = d end)
eq(KW.Native(), true, "native present")
eq(KW.NeedsPoll("t"), false, "native watches F9")
eq(native.handles[1].key, "F9", "watch key") eq(native.handles[1].flags, 8, "a key name ignores modifiers")
KW.Bind("t:chord", { { key = "G", shift = true, ctrl = false, alt = true } }, function() end)
eq(native.handles[2].flags, 5, "shift and alt flags")
game.F9 = true
SNMAS_OnKey(1, 1) eq(#edges, 1, "press confirmed by the game") eq(edges[1], true, "down")
SNMAS_OnKey(1, 0) eq(edges[2], false, "release")
SNMAS_OnKey(99, 1)

-- The game does not see the key (text box open): no edge, not even on the release.
game.F9 = nil
SNMAS_OnKey(1, 1) eq(#edges, 2, "unconfirmed press makes no edge")
SNMAS_OnKey(1, 0) eq(#edges, 2, "release of an unconfirmed press makes no edge")
runAfter() eq(#edges, 2, "a retry after the release does nothing")
-- PlayerInput lags a frame: the retry confirms.
SNMAS_OnKey(1, 1) eq(#edges, 2, "not yet")
game.F9 = true
runAfter() eq(#edges, 3, "retry confirms the press") eq(edges[3], true, "down after retry")
SNMAS_OnKey(1, 0) eq(edges[4], false, "release")

-- A key native cannot read stays on the poll.
edges = {}
KW.Bind("t:pad", { "F9", "Gamepad_FaceButton_Bottom" }, function(d) edges[#edges + 1] = d end)
eq(KW.NeedsPoll("t"), true, "gamepad key needs the poll")
SHARED["SNMAS.test.keys"] = "Gamepad_FaceButton_Bottom"
KW.Poll(pc, "t") eq(edges[1], true, "polled chord fires")
SHARED["SNMAS.test.keys"] = ""
KW.Poll(pc, "t") eq(edges[2], false, "polled chord releases")

-- Two chords: the subscription is down while either is held.
edges = {}
KW.Bind("t:two", { "H", "J" }, function(d) edges[#edges + 1] = d end)
local hH, hJ = native.next - 2, native.next - 1
game.H, game.J = true, true
SNMAS_OnKey(hH, 1) SNMAS_OnKey(hJ, 1)
eq(#edges, 1, "second chord adds no edge")
SNMAS_OnKey(hH, 0) eq(#edges, 1, "still down on J")
SNMAS_OnKey(hJ, 0) eq(#edges, 2, "up when both are up")

-- Rebinding: the same chords keep the watch, new chords drop the old one.
local n = 0
for _ in pairs(native.handles) do n = n + 1 end
KW.Bind("t:two", { "H", "J" }, function() end)
local m = 0
for _ in pairs(native.handles) do m = m + 1 end
eq(m, n, "same chords keep their watches")
KW.Bind("t:two", { "K" }, function() end)
eq(native.handles[hH], nil, "old watch removed") eq(native.handles[hJ], nil, "old watch removed")

-- Keys.Claim: native alone slows the poll to once a second, a polled key brings back 100 ms.
C = Fresh(true)
local pressed = 0
C.Keys.Claim({ mod = "SNMAS_Test", id = "k", label = "test key", default = "F9", onPress = function() pressed = pressed + 1 end })
eq(loops[#loops].ms, 1000, "keys loop at one second with native")
game.F9 = true
local h = next(native.handles)
SNMAS_OnKey(h, 1) eq(pressed, 1, "the native edge fires the claim")
SNMAS_OnKey(h, 0)
C.KeyWatch.Bind("keys:SNMAS_Test:pad", { "Gamepad_Special_Right" }, function() end)
loops[#loops].f()
eq(loops[#loops].ms, 100, "a polled key restores 100 ms") eq(loops[#loops - 1].live, false, "the old loop is cancelled")
C = Fresh(false)
C.Keys.Claim({ mod = "SNMAS_Test", id = "k", label = "test key", default = "F9", onPress = function() pressed = pressed + 1 end })
eq(loops[#loops].ms, 100, "keys loop at 100 ms without native")
SHARED["SNMAS.test.keys"] = "F9"
loops[#loops].f()
eq(pressed, 2, "the poll still fires the claim")

print = io.write
print(string.format("%d checks passed\n", checks))
