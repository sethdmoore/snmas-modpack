-- Mock test for SNMAS_Perf's NPC route simulation. Run from the repo root: lua5.4 tests/mock_npcsim.lua
local checks, fails = 0, 0
local function check(cond, msg) checks = checks + 1 print((cond and "ok   " or "FAIL ") .. msg) if not cond then fails = fails + 1 end end
local function near(a, b, tol) return a ~= nil and math.abs(a - b) <= (tol or 0.01) end

local cfg = dofile("mods/SNMAS_Perf/Scripts/config.lua")
local N = dofile("mods/SNMAS_Perf/Scripts/names.lua")
check(cfg.NpcSimStanding == true, "standing NPCs are frozen when NpcSim is on")
check(cfg.NpcSim == false, "the NPC route simulation is off by default")
for k, e in pairs(N) do
    if k ~= "_config" then check(e.kind and e.name and e.how, "names.lua entry " .. k .. " has kind, name and how") end
end

local NOW, SHARED, LOGS = 0, {}, {}
local C = {
    LoadShared = function(k) return SHARED[k] or "" end,
    SaveShared = function(k, v) SHARED[k] = v end,
}
local nextAddr = 1
local function Valid(t) t.IsValid = function(s) return s.valid end t.GetAddress = function(s) return s.addr end return t end
local function Obj(t)
    t.addr, t.valid = nextAddr, true
    nextAddr = nextAddr + 1
    return Valid(t)
end

-- A straight walk of 3000 units east along y = 0 with a corner: (0,0) to (1000,0) to (1000,2000).
local FLOOR = 100
local function MakePath()
    return { { X = 0, Y = 0, Z = FLOOR }, { X = 1000, Y = 0, Z = FLOOR }, { X = 1000, Y = 2000, Z = FLOOR } }
end
local pathCalls, pathBroken = 0, false
local lib = { GetCurrentPath = function(_, ctl)
    pathCalls = pathCalls + 1
    if pathBroken then error("no such function") end
    return Obj({ PathPoints = ctl.path })
end }

local function MakeNpc(x, y, opts)
    opts = opts or {}
    local cm = Obj({ MaxWalkSpeed = 200, tickOn = true, [N.MovementModeProperty.name] = 1, [N.VelocityProperty.name] = { X = 0, Y = 0, Z = 0 } })
    cm.IsComponentTickEnabled = function(s) return s.tickOn end
    cm.SetComponentTickEnabled = function(s, v) s.tickOn = v s.tickCalls = (s.tickCalls or 0) + 1 end
    local ctl = Obj({ status = 3, path = MakePath() })
    ctl.GetMoveStatus = function(s) return s.status end
    ctl.GetImmediateMoveDestination = function(s) return s.dest or s.path[2] end
    local bt = Obj({}) bt.GetFName = function() return { ToString = function() return opts.tree or "BT_NPC" end } end
    local cap = Obj({}) cap.GetScaledCapsuleHalfHeight = function() return 90 end
    local a = Obj({ x = x, y = y, z = FLOOR + 90, sets = 0, rendered = false, LifeState = 0 })
    a[N.NpcDataAsset.name] = Obj({ [N.NpcBehaviorTree.name] = bt })
    a[N.MovementProperty.name], a[N.CapsuleProperty.name] = cm, cap
    a.cm, a.ctl = cm, ctl
    a.GetController = function(s) if s.noctl then return nil end return ctl end
    a.K2_GetActorLocation = function(s) return { X = s.x, Y = s.y, Z = s.z } end
    a.K2_SetActorLocation = function(s, l) s.x, s.y, s.z, s.sets = l.X, l.Y, l.Z, s.sets + 1 end
    a.WasRecentlyRendered = function(s) return s.rendered end
    return a
end

FindAllOf = function(name)
    if name == N.NpcClass.name then return NPCS end
    if name == N.TaskControllerClass.name then return CONTROLLERS end
    return {}
end

local PLAYERS = {}
local function NewSim(extra, over)
    CONTROLLERS = {}
    local d = {
        C = C, Config = cfg, N = N, try = function(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end,
        log = function(f, ...) LOGS[#LOGS + 1] = string.format(f, ...) end,
        clock = function() return NOW end, world = function() return Obj({}) end,
        isPlayer = function(a) return PLAYERS[a.addr] == true end,
        static = function(path) if path == N.AIHelperLibrary.name then return lib end return nil end,
    }
    for k, v in pairs(extra or {}) do d[k] = v end
    local c = {}
    for k, v in pairs(cfg) do c[k] = v end
    c.NpcSim = true
    c.NpcSimStanding = false
    for k, v in pairs(over or {}) do c[k] = v end
    d.Config = c
    return dofile("mods/SNMAS_Perf/Scripts/npcsim.lua").New(d), c
end

-- Runs the loop for the given seconds at 20 frames a second. The player is at px.
local function Run(sim, secs, px, locs, allowed)
    for _ = 1, math.floor(secs * 20) do
        NOW = NOW + 0.05
        sim.Step(px or -50000, 0, 0, locs or {}, allowed ~= false)
    end
end

-- Qualify and place by elapsed time ---------------------------------------------------------------------------
local npc = MakeNpc(0, 0)
NPCS = { npc }
local sim = NewSim()
Run(sim, 2)
check(not npc.cm.tickOn, "a far, unseen NPC walking a MoveTo loses its movement tick")
local x0, y0 = npc.x, npc.y
local t0 = NOW
Run(sim, 2)
local walked = math.sqrt((npc.x - x0) ^ 2 + (npc.y - y0) ^ 2)
check(near(walked, 400, 120), string.format("2 s at 200 u/s moves it about 400 units along the path (%.0f)", walked))
check(near(npc.z, FLOOR + 90 + cfg.NpcSimLift), "it stays one capsule half height above the path point")
check(npc.sets >= 3 and npc.sets <= 10, "it is placed about every half second, not every frame (" .. npc.sets .. ")")
Run(sim, 4)
check(near(npc.x, 1000, 1) and npc.y > 400, "it follows the corner of the path")

-- Arrival -----------------------------------------------------------------------------------------------------
for _ = 1, 20 * 30 do
    if sim.state.stats.arrived == 1 then break end
    Run(sim, 0.05)
end
check(near(npc.x, 1000, 1) and near(npc.y, 2000, 1), "it ends on the last path point")
check(npc.cm.tickOn, "movement is back on after the arrival, so path following sees the goal")
local setsAfter = npc.sets
Run(sim, 0.5)
check(npc.sets == setsAfter, "no placement once the walk is over")

-- The status is still Moving right after the arrival, and a new MoveTo may follow at once. The hold keeps the
-- NPC out until path following has finished the old request.
npc.ctl.path = { { X = 1000, Y = 2000, Z = FLOOR }, { X = 1000, Y = 6000, Z = FLOOR } }
npc.ctl.dest = nil
Run(sim, 0.5)
check(npc.cm.tickOn, "an NPC that just arrived is not simulated again at once")
Run(sim, 3)
check(not npc.cm.tickOn, "a new MoveTo is simulated after the hold")

-- Hysteresis and handing movement back -------------------------------------------------------------------------
-- The player keeps a fixed distance south of the NPC, so only the number under test changes.
local function RunRel(secs, dist)
    for _ = 1, math.floor(secs * 20) do
        NOW = NOW + 0.05
        sim.Step(npc.x, npc.y - dist, 0, {}, true)
    end
end
RunRel(1, 5500)
check(not npc.cm.tickOn, "a player at 5500 units does not stop it")
RunRel(2, 4500)
check(not npc.cm.tickOn, "inside the hysteresis band (4500 units) it keeps walking")
RunRel(1, 3900)
check(npc.cm.tickOn, "a player closer than distance minus hysteresis gives movement back")
local ox, oy, oz, sets = npc.x, npc.y, npc.z, npc.sets
RunRel(2, 3900)
check(npc.x == ox and npc.y == oy and npc.z == oz and npc.sets == sets, "handing back places nothing, no teleport")
local ticks = npc.cm.tickCalls
RunRel(3, 4500)
check(npc.cm.tickCalls == ticks and npc.cm.tickOn, "at 4500 units it is not taken again, because qualifying needs 5000")
RunRel(3, 5500)
check(not npc.cm.tickOn, "it is taken again once every player is farther than 5000")

-- Players beyond the second pawn, nearest of all counted ---------------------------------------------------------
local npc2 = MakeNpc(0, 0)
NPCS = { npc2 }
sim = NewSim()
Run(sim, 2, -50000, { { 3000, 0, 0 } })
check(npc2.cm.tickOn and sim.state.nSims == 0, "a co-op player 3000 units away keeps an NPC out, though the host is far")
Run(sim, 2, -50000, { { -40000, 0, 0 } })
check(not npc2.cm.tickOn, "with both players far it qualifies")
Run(sim, 2, -50000, { { npc2.x + 3000, npc2.y, 0 } })
check(npc2.cm.tickOn, "a guest walking up to the NPC gives movement back")
Run(sim, 2, -50000, { { -40000, 0, 0 } }, false)
check(npc2.cm.tickOn and sim.state.nSims == 0, "nothing is simulated when this machine does not decide the AI")
Run(sim, 4, -50000, { { -40000, 0, 0 } })
check(not npc2.cm.tickOn, "it starts again once allowed")
Run(sim, 1, -50000, { { -40000, 0, 0 } }, false)
check(npc2.cm.tickOn, "turning allowed off gives movement back")

-- Exclusions ---------------------------------------------------------------------------------------------------
local function Excl(label, mut)
    local n = MakeNpc(0, 0)
    mut(n)
    NPCS = { n }
    local s = NewSim()
    Run(s, 3)
    check(n.cm.tickOn and s.state.nSims == 0, label .. " is not simulated")
    return n, s
end
Excl("an NPC with a combat target", function(n) n[N.TargetProperty.name] = Obj({}) end)
Excl("an NPC in dialogue", function(n) n[N.DialogueProperty.name] = Obj({}) end)
Excl("an unconscious NPC", function(n) n[N.LifeStateProperty.name] = 2 end)
Excl("an NPC drawn recently", function(n) n.rendered = true end)
local other = MakeNpc(0, 0, { tree = "BT_Fighter_Humanoid" })
NPCS = { other }
local so = NewSim()
Run(so, 3)
check(other.cm.tickOn and so.state.nSims == 0, "an NPC not running BT_NPC is not simulated")
Excl("an NPC whose MoveTo is not running", function(n) n.ctl.status = 0 end)
Excl("an NPC with a short walk left", function(n) n.ctl.path = { { X = 0, Y = 0, Z = FLOOR }, { X = 200, Y = 0, Z = FLOOR } } end)
Excl("an NPC whose data asset is unloaded", function(n) n[N.NpcDataAsset.name] = nil end)
local pl = MakeNpc(0, 0)
PLAYERS[pl.addr] = true
NPCS = { pl }
local sp = NewSim()
Run(sp, 3)
check(pl.cm.tickCalls == nil and pl.sets == 0 and sp.state.nSims == 0, "a player's pawn is never touched")
PLAYERS = {}

-- Combat starts mid-walk ---------------------------------------------------------------------------------------
local fighter = MakeNpc(0, 0)
NPCS = { fighter }
local sf = NewSim()
Run(sf, 3)
check(not fighter.cm.tickOn, "walking")
fighter[N.TargetProperty.name] = Obj({})
Run(sf, 1)
check(fighter.cm.tickOn, "a combat target gives movement back within a step")

-- The MoveTo is replaced mid-walk -------------------------------------------------------------------------------
local mover = MakeNpc(0, 0)
NPCS = { mover }
local sm = NewSim()
Run(sm, 3)
check(not mover.cm.tickOn, "walking before the target changes")
mover.ctl.dest = { X = -3000, Y = 4000, Z = FLOOR }
Run(sm, 1)
check(mover.cm.tickOn, "a waypoint off the replayed path means a new MoveTo, so movement returns")

-- Task controllers ---------------------------------------------------------------------------------------------
local scripted, free = MakeNpc(0, 0), MakeNpc(0, 100)
NPCS = { scripted, free }
local st = NewSim()
CONTROLLERS = { Obj({ [N.TaskControllerNpc.name] = scripted }) }
Run(st, 3)
check(scripted.cm.tickOn and scripted.sets == 0, "the NPC a task controller scripts is left alone")
check(not free.cm.tickOn, "another NPC is still simulated while a controller exists")
local stuck = MakeNpc(0, 0)
NPCS = { stuck }
local sk = NewSim()
CONTROLLERS = { Obj({}) }
Run(sk, 3)
check(stuck.cm.tickOn and sk.state.nSims == 0, "when a controller's NPC cannot be read nothing is simulated")
local late = MakeNpc(0, 0)
NPCS = { late }
local sl = NewSim()
Run(sl, 3)
check(not late.cm.tickOn, "walking before a controller appears")
CONTROLLERS = { Obj({ [N.TaskControllerNpc.name] = late }) }
Run(sl, cfg.NpcSimScanSeconds + 1)
check(late.cm.tickOn, "a controller that takes the NPC over gives movement back at the next scan")
CONTROLLERS = {}
local lateStand = MakeNpc(0, 0)
lateStand.ctl.status = 0
NPCS = { lateStand }
local sls = NewSim(nil, { NpcSimStanding = true })
CONTROLLERS = { Obj({ [N.TaskControllerNpc.name] = lateStand }) }
Run(sls, 3)
check(lateStand.cm.tickOn and sls.state.nStand == 0, "a standing NPC that a task controller scripts is not frozen")

-- Standing NPCs --------------------------------------------------------------------------------------------------
local function Stand(extra, mut)
    local n = MakeNpc(0, 0)
    n.ctl.status = 0
    if mut then mut(n) end
    NPCS = { n }
    return n, NewSim(nil, extra or { NpcSimStanding = true })
end
local stood, ss = Stand()
Run(ss, 3)
check(not stood.cm.tickOn and ss.state.nStand == 1 and ss.state.nSims == 0, "a far, unseen, idle NPC loses its movement tick")
Run(ss, 20)
check(stood.sets == 0 and stood.x == 0 and stood.y == 0 and stood.z == FLOOR + 90, "a standing NPC is never moved")
check(not stood.cm.tickOn, "it stays frozen")
check(SHARED["SNMAS.npcsim.off"] == stood.addr .. ";", "a frozen standing NPC is recorded for a hot reload")
check(ss.Report():find("1 standing", 1, true) ~= nil, "the report counts standing NPCs")
sim = ss
npc = stood
RunRel(2, 3000)
check(stood.cm.tickOn and ss.state.nStand == 0, "a player coming within range gives movement back")
check(stood.sets == 0 and stood.x == 0 and stood.z == FLOOR + 90, "handing back changes nothing about its position")
RunRel(3, 3000)
check(stood.cm.tickOn, "it stays free while the player is near")

local sr2n, sr2 = Stand()
Run(sr2, 3)
sr2n.rendered = true
Run(sr2, 2)
check(sr2n.cm.tickOn, "a standing NPC that is drawn gets movement back")

local mv, smv = Stand()
Run(smv, 3)
check(not mv.cm.tickOn, "frozen before its AI starts a move")
mv.ctl.status = 3
Run(smv, 1.2)
check(smv.state.nStand == 0, "a new MoveTo ends the freeze within a step")
check(smv.state.why["released active"] == 1, "released as active")
Run(smv, 2)
check(not mv.cm.tickOn and smv.state.nSims == 1, "the new walk is then replayed along its path")
mv.ctl.status = 0
mv.x, mv.y = 500, 0
Run(smv, 3)
check(smv.state.nSims == 0 and smv.state.nStand == 1, "a walk whose MoveTo ended is frozen as a standing NPC")

local dl, sdl = Stand()
Run(sdl, 3)
dl[N.DialogueProperty.name] = Obj({})
Run(sdl, 1.2)
check(dl.cm.tickOn, "dialogue gives a standing NPC movement back")
local tg, stg = Stand()
Run(stg, 3)
tg[N.TargetProperty.name] = Obj({})
Run(stg, 1.2)
check(tg.cm.tickOn, "a combat target gives a standing NPC movement back")

local off, soff = Stand({ NpcSimStanding = false })
Run(soff, 3)
check(off.cm.tickOn and soff.state.nStand == 0, "with NpcSimStanding off an idle NPC is left alone")
local fl, sfl = Stand(nil, function(n) n.cm[N.MovementModeProperty.name] = 3 end)
Run(sfl, 3)
check(fl.cm.tickOn, "a falling NPC is not frozen")
local sl2, ssl = Stand(nil, function(n) n.cm[N.VelocityProperty.name] = { X = 150, Y = 0, Z = 0 } end)
Run(ssl, 3)
check(sl2.cm.tickOn, "an NPC still sliding is not frozen")
local wt, swt = Stand(nil, function(n) n.ctl.status = 1 end)
Run(swt, 3)
check(wt.cm.tickOn, "an NPC whose move request is still waiting is not frozen")

-- Not yet set up by the game: no data asset and no controller.
local dm, sdm = Stand(nil, function(n) n[N.NpcDataAsset.name] = nil n.noctl = true end)
Run(sdm, 3)
check(not dm.cm.tickOn and sdm.state.nStand == 1, "an NPC the game has not set up is frozen")
Run(sdm, 5)
check(not dm.cm.tickOn, "it stays frozen while it has no data and no controller")
local bt = Obj({}) bt.GetFName = function() return { ToString = function() return "BT_NPC" end } end
dm[N.NpcDataAsset.name] = Obj({ [N.NpcBehaviorTree.name] = bt })
Run(sdm, 1.2)
check(sdm.state.why["released woke"] == 1, "it is given movement back when the game gives it a data asset")
local dc, sdc = Stand(nil, function(n) n[N.NpcDataAsset.name] = nil n.noctl = true end)
Run(sdc, 3)
dc.noctl = false
Run(sdc, 1.2)
check(sdc.state.why["released woke"] == 1, "or a controller")
local nc, snc = Stand(nil, function(n) n.noctl = true end)
Run(snc, 3)
check(not nc.cm.tickOn and snc.state.nStand == 1, "an NPC with data but no controller is frozen too")
nc.noctl = false
Run(snc, 1.2)
check(snc.state.why["released woke"] == 1, "and released when a controller appears")
local nd = MakeNpc(0, 0)
nd[N.NpcDataAsset.name] = nil
NPCS = { nd }
local snd = NewSim(nil, { NpcSimStanding = true })
Run(snd, 3)
check(nd.cm.tickOn and snd.state.nStand == 0, "an NPC with a controller and no data asset is not frozen")
local ob = MakeNpc(0, 0, { tree = "BT_Fighter_Humanoid" })
ob.ctl.status = 0
NPCS = { ob }
local sob = NewSim(nil, { NpcSimStanding = true })
Run(sob, 3)
check(ob.cm.tickOn and sob.state.nStand == 0, "an idle NPC that does not run BT_NPC is not frozen")

local b1, sb1 = Stand()
local b2 = MakeNpc(0, 200) b2.ctl.status = 0
NPCS = { b1, b2 }
Run(sb1, 3)
check(sb1.state.nStand == 2, "two idle NPCs are frozen")
sb1.ReleaseAll()
check(b1.cm.tickOn and b2.cm.tickOn and sb1.state.nStand == 0 and SHARED["SNMAS.npcsim.off"] == "", "ReleaseAll gives standing NPCs back")
Run(sb1, 3, -50000, {}, false)
check(b1.cm.tickOn, "nothing is frozen when this machine does not decide the AI")
b1.valid = false
Run(sb1, 3)
check(sb1.state.nStand == 1 and not b2.cm.tickOn, "a destroyed standing NPC is dropped")

-- Pause file -----------------------------------------------------------------------------------------------------
local pauseName = os.tmpname()
os.remove(pauseName)
local pn = MakeNpc(0, 0)
NPCS = { pn }
local sps = NewSim({ pauseFile = pauseName })
Run(sps, 3)
check(not pn.cm.tickOn, "walking with no pause file")
local pf = io.open(pauseName, "w") pf:close()
Run(sps, 2)
check(pn.cm.tickOn and sps.state.nSims == 0, "a pause file gives every NPC back")
Run(sps, 4)
check(pn.cm.tickOn, "and nothing is taken while it exists")
os.remove(pauseName)
Run(sps, 4)
check(not pn.cm.tickOn, "removing it resumes the simulation")

-- Invalid actors and a hot reload ---------------------------------------------------------------------------
local gone = MakeNpc(0, 0)
NPCS = { gone }
local sg = NewSim()
Run(sg, 3)
check(SHARED["SNMAS.npcsim.off"] == gone.addr .. ";", "stopped movement components are recorded for a hot reload")
gone.valid = false
Run(sg, 2)
check(sg.state.nSims == 0, "a destroyed NPC is dropped without a call into it")
local reloaded = MakeNpc(0, 0)
reloaded.addr = tonumber(SHARED["SNMAS.npcsim.off"]) or 0
reloaded.cm.tickOn = false
SHARED["SNMAS.npcsim.off"] = reloaded.addr .. ";"
NPCS = { reloaded }
reloaded.ctl.status = 0
local sr = NewSim()
Run(sr, 1)
check(reloaded.cm.tickOn, "a movement tick left off before a reload is turned back on")

-- ReleaseAll, as when F9 turns off ----------------------------------------------------------------------------
local a1, a2 = MakeNpc(0, 0), MakeNpc(0, 100)
NPCS = { a1, a2 }
local sa = NewSim()
Run(sa, 3)
check(not a1.cm.tickOn and not a2.cm.tickOn and sa.state.nSims == 2, "two NPCs walking")
sa.ReleaseAll()
check(a1.cm.tickOn and a2.cm.tickOn and sa.state.nSims == 0 and SHARED["SNMAS.npcsim.off"] == "", "ReleaseAll gives every one back")

-- No navmesh path from Lua -------------------------------------------------------------------------------------
pathBroken, pathCalls = true, 0
local nb = MakeNpc(0, 0)
NPCS = { nb }
local sb = NewSim()
Run(sb, 30)
check(nb.cm.tickOn and sb.state.disabled, "when the path cannot be read the feature turns itself off")
check(LOGS[#LOGS] and LOGS[#LOGS]:find("navmesh path could not be read", 1, true), "and logs why")
check(pathCalls > 0 and pathCalls <= cfg.NpcSimMaxFailures, "after at most NpcSimMaxFailures tries")

print(string.format("%d checks passed, %d failed", checks - fails, fails))
os.exit(fails == 0 and 0 or 1)
