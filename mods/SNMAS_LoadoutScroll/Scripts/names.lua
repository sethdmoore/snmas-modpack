-- Game names SNMAS_LoadoutScroll depends on. The format is described in shared/SNMASCommon/names.lua.
return {
    PlayerControllerClass = {
        kind = "class", name = "BP_PlayerController_C", asset = "/Game/Blueprints/BP_PlayerController",
        how = "the player's controller, whose input events call CycleLoadout",
    },
    LoadoutSwapAction = {
        kind = "property", name = "LoadoutSwap", asset = "/Game/Blueprints/BP_PlayerController",
        how = "input action name matched in the InputSettings defaults and in Input.ini",
    },
    LoadoutReverseAction = {
        kind = "property", name = "LoadoutReverse", asset = "/Game/Blueprints/BP_PlayerController",
        how = "input action name matched in the InputSettings defaults and in Input.ini",
    },
    CycleLoadout = {
        kind = "property", name = "CycleLoadout", asset = "/Game/Blueprints/BP_PlayerController",
        how = "not called, documents what the actions do: a custom event with a Forward bool",
    },
    ShowMouseCursor = {
        kind = "engine", name = "bShowMouseCursor",
        how = "read on the player controller, true while a menu is open",
    },
    PlayerInput = {
        kind = "engine", name = "ActionMappings",
        how = "Default__InputSettings.ActionMappings, the default bindings. PlayerInput has no such list in this build",
    },
    InputMappingManager = {
        kind = "engine", name = "/Script/AutoSettings.Default__InputMappingManager",
        how = "StaticFindObject, its AddPlayerActionOverrideStatic changes and saves the player's binding",
    },
    AddOverride = {
        kind = "engine", name = "AddPlayerActionOverrideStatic",
        how = "called on the InputMappingManager class default, parameters read at runtime",
    },
    WheelUp = { kind = "engine", name = "MouseScrollUp", how = "key name of a wheel binding" },
    WheelDown = { kind = "engine", name = "MouseScrollDown", how = "key name of a wheel binding" },
}
