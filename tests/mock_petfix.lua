-- Offline test for mods/SNMAS_PetFix. Run from the repo root: lua5.4 tests/mock_petfix.lua
local ROOT = arg and arg[0]:match("^(.*)/tests/") or "."
package.path = ROOT .. "/mods/shared/?/?.lua;" .. package.path
local MOD = ROOT .. "/mods/SNMAS_PetFix/Scripts"

local checks, failures = 0, 0
local out = print
local function check(cond, label)
    checks = checks + 1
    if not cond then failures = failures + 1 end
    out((cond and "ok    " or "FAIL  ") .. label)
end

local names = dofile(MOD .. "/names.lua")
for k, e in pairs(names) do check(e.kind and e.name and e.how, "names.lua entry " .. k .. " has kind, name and how") end

local objects, hooks, loadMap, logs, assets = {}, {}, {}, {}, {}
ModRef = { SetSharedVariable = function() end, GetSharedVariable = function() end }
function FName(x) return x end
function ExecuteInGameThread(f) f() end
function StaticFindObject(p) return objects[p] end
function LoadAsset(p) assets[#assets + 1] = p end
function RegisterHook(path, cb) hooks[path] = cb end
function RegisterLoadMapPostHook(f) loadMap[#loadMap + 1] = f end
print = function(s) logs[#logs + 1] = s end
package.preload.UEHelpers = function()
    return { GetPlayer = function() end, GetPlayerController = function() end, GetWorld = function() end }
end

local function Obj(fields)
    local o = fields or {}
    o.IsValid = function() return true end
    o.GetFName = function() return { ToString = function() return o.name or "obj" end } end
    return o
end
local npcClass = Obj({ name = "C_Player_NPC_Component_C" })
local whistleClass = Obj({ name = "Weapon_Whistle_Master_C" })
local function Controller(label)
    local comp = Obj({ name = "C_Player_NPC_Component_" .. label })
    comp.GetOuter = function() return Obj({ name = "PC_" .. label }) end
    local pc = Obj({ name = "PC_" .. label })
    pc.GetComponentByClass = function(_, cls) if cls == npcClass then return comp end end
    return pc, comp
end
local function Whistle(pawn)
    local w = Obj({ name = "Weapon_Whistle_Master_C_0", Instigator = pawn })
    w.IsA = function(_, cls) return cls == whistleClass end
    return w
end
local function Param(value)
    local p = { value = value, sets = 0 }
    p.get = function() return p.value end
    p.set = function(_, v) p.value = v p.sets = p.sets + 1 end
    return p
end

local HOOK = names.NpcLibraryClass.name .. ":" .. names.GetNpcComponent.name

-- The library is not loaded at start, so the hook waits for the next map load and is registered once.
package.loaded["SNMASCommon"] = nil
dofile(MOD .. "/main.lua")
check(hooks[HOOK] == nil, "no hook while the NPC library is missing")
check(#loadMap == 1, "a map load hook waits for the library")
objects[names.NpcLibraryClass.name] = Obj({ name = "BPFL_NPC_C" })
loadMap[1]()
check(hooks[HOOK] ~= nil, "the hook is registered at the next map load")
local cb = hooks[HOOK]
local before = 0
for _ in pairs(hooks) do before = before + 1 end
loadMap[1]()
local after = 0
for _ in pairs(hooks) do after = after + 1 end
check(before == after, "a second map load does not register again")

objects[names.NpcComponentClass.name] = npcClass
objects[names.WhistleClass.name] = whistleClass

-- A server: the whistle belongs to player 2, the call asked for the host's component.
local pc1, comp1 = Controller("host")
local pc2, comp2 = Controller("guest")
local hostPawn, guestPawn = Obj({ name = "Pawn_host", Controller = pc1 }), Obj({ name = "Pawn_guest", Controller = pc2 })
local out1 = Param(comp1)
cb(Obj(), Param(pc1), Param(Whistle(guestPawn)), out1)
check(out1.value == comp2, "the guest's whistle is answered with the guest's component")
local out2 = Param(comp1)
cb(Obj(), Param(pc1), Param(Whistle(hostPawn)), out2)
check(out2.value == comp1, "the host's whistle is answered with the host's component")

-- A client: the host's pawn has no controller here, so no one is dismissed.
local remotePawn = Obj({ name = "Pawn_remote" })
local out3 = Param(comp1)
cb(Obj(), Param(pc1), Param(Whistle(remotePawn)), out3)
check(out3.value == nil and out3.sets == 1, "a whistle of a player this machine has no controller for dismisses no one")
local out4 = Param(comp1)
cb(Obj(), Param(pc1), Param(Whistle(nil)), out4)
check(out4.value == nil, "a whistle without an owner dismisses no one")

-- Other callers of the library function are left alone.
local out5 = Param(comp1)
cb(Obj(), Param(pc1), Param(Obj({ name = "BP_AI_NPC_C_0", IsA = function() return false end })), out5)
check(out5.value == comp1 and out5.sets == 0, "a call from anything but a whistle is not touched")
local out6 = Param(comp1)
cb(Obj(), Param(pc1), Param(nil), out6)
check(out6.value == comp1 and out6.sets == 0, "a call without a world context is not touched")

-- An error in the callback is logged and does not escape.
local ok = pcall(cb, Obj(), Param(pc1), Param(Whistle(Obj({ name = "Pawn_bad", Controller = setmetatable({}, { __index = function() error("boom") end }) }))), Param(comp1))
check(ok, "an error inside the hook does not escape")

out(string.format("%d checks passed", checks - failures) .. (failures > 0 and (", " .. failures .. " FAILED") or ""))
os.exit(failures == 0 and 0 or 1)
