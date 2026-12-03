-- Game names SNMASCommon depends on. After a game update, run `make verify` to find the ones that changed.
-- kind: asset, class, widget, function, property, engine, cvar, tag, text or bytecode. asset: the package the name
-- lives in. object: the export or name to look up when it differs from the last part of name. how: how the
-- mod finds it in game.
return {
    MessagePackage = {
        kind = "asset", name = "/Game/UI/UI/Player/OnScreenErrorMsg",
        how = "LoadAsset when the message class is not loaded yet",
    },
    MessageClass = {
        kind = "class", name = "/Game/UI/UI/Player/OnScreenErrorMsg.OnScreenErrorMsg_C",
        asset = "/Game/UI/UI/Player/OnScreenErrorMsg",
        how = "StaticFindObject, then WidgetBlueprintLibrary.Create for the on-screen message",
    },
    MessageFunction = {
        kind = "function", name = "SetErrorMessage", asset = "/Game/UI/UI/Player/OnScreenErrorMsg",
        how = "called on the message widget, parameters read from the function at runtime",
    },
    GhostClass = {
        kind = "class", name = "BP_PlayerCharacter_Ghost_C", asset = "/Game/Blueprints/BP_PlayerCharacter_Ghost",
        how = "compared with the class name of the player's pawn",
    },
    GhostPostProcess = {
        kind = "engine", name = "/Script/Engine.PostProcessComponent",
        how = "the ghost pawn's post process, found with GetComponentByClass",
    },
    WidgetBlueprintLibrary = {
        kind = "engine", name = "/Script/UMG.Default__WidgetBlueprintLibrary",
        how = "StaticFindObject, its Create makes the message widget",
    },
    IntCVarGetter = {
        kind = "engine", name = "GetConsoleVariableIntValue",
        how = "KismetSystemLibrary function, called by name",
    },
    FloatCVarGetter = {
        kind = "engine", name = "GetConsoleVariableFloatValue",
        how = "KismetSystemLibrary function, called by name",
    },
}
