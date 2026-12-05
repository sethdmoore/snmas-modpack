-- SNMAS_PetFix: unequipping a Whistle dismisses only the pet of the player who unequipped it. The game's
-- Weapon_Whistle_Master.ReceiveEndPlay asks for the pet component of player controller 0 on whatever machine the
-- whistle ends on. On a server that is the host, on a client that is the local player. So the end of any whistle
-- dismissed the pet of whoever happened to be controller 0. The hook below answers that one question with the
-- component of the whistle's owner, or with none when this machine does not know the owner.
local C = require("SNMASCommon")
local _, _, N = C.Init("SNMAS_PetFix")
local log = C.log

local function OwnerComponent(whistle)
    local pawn = whistle[N.Instigator.name]
    if not C.Valid(pawn) then return nil end
    local pc = pawn[N.Controller.name]
    if not C.Valid(pc) then return nil end
    return C.FindComponent(pc, N.NpcComponentClass.name)
end

local function OnGetComponent(_, _, world, out)
    local whistle = world:get()
    if not C.Valid(whistle) then return end
    local cls = StaticFindObject(N.WhistleClass.name)
    if not (cls and cls:IsValid() and whistle:IsA(cls)) then return end
    local comp = OwnerComponent(whistle)
    out:set(comp)
    log("whistle ended: dismiss goes to %s", comp and C.Name(comp:GetOuter(), "?") or "no one")
end

ExecuteInGameThread(function()
    if not C.HookBlueprint(N.NpcLibraryClass.name, N.GetNpcComponent.name, C.Guard(OnGetComponent, "whistle")) then
        log("waiting for the NPC library to load")
    end
end)
