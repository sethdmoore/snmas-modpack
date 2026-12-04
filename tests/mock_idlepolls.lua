-- Idle cost of the polls: the shared IdleGate and the TestDriver load timer loop. Run from the repo root: lua5.4 tests/mock_idlepolls.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/SNMASCommon/?.lua;" .. package.path
local checks = 0
local function eq(a, b, what)
    checks = checks + 1
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

-- IdleGate needs only the one function, so load it without the whole library.
local src = io.open(ROOT .. "/mods/shared/SNMASCommon/SNMASCommon.lua"):read("a")
local body = src:match("(function C%.IdleGate.-\nend\n)")
local C = {}
assert(load("local C = ...\n" .. body))(C)

local visible, probes, polls = false, 0, 0
local gate = C.IdleGate(10, function() probes = probes + 1 return visible end, function() polls = polls + 1 end)
for _ = 1, 100 do gate() end
eq(polls, 0, "no poll while the page is hidden")
eq(probes, 10, "one probe per 10 idle calls")
visible = true
for _ = 1, 10 do gate() end
eq(polls >= 1 and polls <= 10, true, "opening is noticed within 10 calls")
polls = 0
for _ = 1, 20 do gate() end
eq(polls, 20, "every call polls while the page is visible")
visible = false
polls = 0
for _ = 1, 10 do gate() end
eq(polls >= 1, true, "the call that notices the close still polls")
polls = 0
for _ = 1, 50 do gate() end
eq(polls, 0, "no polls after the close")

-- TestDriver load timer: the 1 ms frame loop exists only from possession until the window ends.
local loops, nextHandle, cancelled, preHooks, now = {}, 0, 0, {}, 0
function LoopInGameThreadWithDelay(ms, f) nextHandle = nextHandle + 1 loops[nextHandle] = { ms = ms, f = f } return nextHandle end
function CancelDelayedAction(h) if loops[h] then loops[h] = nil cancelled = cancelled + 1 end return true end
function RegisterLoadMapPreHook(f) preHooks[#preHooks + 1] = f end
function RegisterLoadMapPostHook() end
local pawnName = "BP_CreationDummy_C"
local pawn = { IsValid = function() return true end, GetClass = function() return { GetFName = function() return { ToString = function() return pawnName end } end } end }
local world = { IsValid = function() return true end }
package.preload.UEHelpers = function() return {
    GetPlayerController = function() return { Pawn = pawn } end,
    GetWorld = function() return world end,
    GetGameplayStatics = function() return { GetWorldDeltaSeconds = function() return 0.5 end } end,
    GetKismetSystemLibrary = function() return {} end,
} end
local function count(ms)
    local n = 0
    for _, l in pairs(loops) do if l.ms == ms then n = n + 1 end end
    return n
end
local LT = dofile(ROOT .. "/mods/SNMAS_TestDriver/Scripts/loadtimer.lua")
local out = {}
LT.Start({ SampleSeconds = 2, FrameSeconds = 2, LoadWindowCVars = {} }, function(fmt, ...) out[#out + 1] = string.format(fmt, ...) end)
eq(count(1), 0, "no 1 ms loop at startup")
local function tickPawn() for _, l in pairs(loops) do if l.ms == 100 then l.f() end end end
preHooks[1]()
tickPawn()
eq(count(1), 0, "no 1 ms loop while loading")
pawnName = "BP_PlayerCharacter_C"
tickPawn()
eq(count(1), 1, "possession starts the 1 ms loop")
for _ = 1, 10 do for _, l in pairs(loops) do if l.ms == 1 then l.f() end end end
eq(count(1), 0, "the loop ends with the frame window")
eq(cancelled >= 1, true, "the loop was cancelled")
preHooks[1]()
pawnName = "BP_CreationDummy_C" tickPawn()
pawnName = "BP_PlayerCharacter_C" tickPawn()
eq(count(1), 1, "the next load starts it again")
preHooks[1]()
eq(count(1), 0, "a new load stops a running loop")
print(checks .. " checks passed")
