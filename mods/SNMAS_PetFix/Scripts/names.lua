-- Game names SNMAS_PetFix depends on. The format is described in shared/SNMASCommon/names.lua.
-- The bug: Weapon_Whistle_Master.ReceiveEndPlay finds the pet component with GetPlayerController(Self, 0) and
-- BPFL_NPC.GetTargetPlayer_NPC_Component, which is the local player on every machine and not the whistle's owner.
-- It then calls Server_DismissCompanion on a server and Client_DismissCompanion on a client for that component.
return {
    NpcLibraryClass = {
        kind = "class", name = "/Game/AI_Joe/Refactor/Systems/NPC/BPFL_NPC.BPFL_NPC_C", asset = "/Game/AI_Joe/Refactor/Systems/NPC/BPFL_NPC",
        how = "loaded, then its GetTargetPlayer_NPC_Component is hooked",
    },
    GetNpcComponent = {
        kind = "function", name = "GetTargetPlayer_NPC_Component", asset = "/Game/AI_Joe/Refactor/Systems/NPC/BPFL_NPC",
        how = "RegisterHook. The parameters are Controller, the world context object and the output component",
    },
    NpcComponentClass = {
        kind = "class", name = "/Game/AI_Joe/Refactor/Systems/NPC/C_Player_NPC_Component.C_Player_NPC_Component_C",
        asset = "/Game/AI_Joe/Refactor/Systems/NPC/C_Player_NPC_Component",
        how = "GetComponentByClass on the whistle owner's controller. The component holds the pet and the dismiss events",
    },
    WhistleClass = {
        kind = "class", name = "/Game/Blueprints/Actors/Weapons/Weapon_Whistle_Master.Weapon_Whistle_Master_C",
        asset = "/Game/Blueprints/Actors/Weapons/Weapon_Whistle_Master",
        how = "IsA check on the world context object of the call, which is the whistle when its ReceiveEndPlay asks",
    },
    Instigator = {
        kind = "engine", name = "Instigator",
        how = "read on the whistle. The equipment base class sets it to the pawn that carries the whistle",
    },
    Controller = {
        kind = "engine", name = "Controller",
        how = "read on that pawn. A server knows every controller, a client only its own",
    },
}
