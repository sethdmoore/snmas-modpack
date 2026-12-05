-- Game names SNMASCommon depends on. After a game update, run `just verify` to find the ones that changed.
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
    PulseSetter = {
        kind = "engine", name = "/Script/UMG.Widget:SetRenderOpacity",
        how = "StaticFindObject, its address goes to SNMAS_PulseAdd, which calls it every frame so the Slate widget sees the opacity",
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
    InputSettings = {
        kind = "engine", name = "/Script/Engine.Default__InputSettings",
        how = "StaticFindObject, its action and axis mappings are the game's default bindings, AddActionMapping adds a mod's action",
    },
    F11Toggle = {
        kind = "engine", name = "bF11TogglesFullscreen",
        how = "read on InputSettings, F11 counts as taken by the game unless it is false",
    },
    InputPage = {
        kind = "class", name = "/Game/UI/OptionsMenu/Pages/InputSettingsPage.InputSettingsPage_C",
        asset = "/Game/UI/OptionsMenu/Pages/InputSettingsPage",
        how = "FindAllOf, then a rebind row is added for each key a mod claims",
    },
    InputRowClass = {
        kind = "class", name = "InputRow_C", asset = "/Game/UI/OptionsMenu/InputRow",
        how = "class of the rebind row, copied from the page",
    },
    ActionMappingClass = {
        kind = "class", name = "StyledActionMapping_C", asset = "/Game/UI/OptionsMenu/StyledAutoSettings/Input/StyledActionMapping",
        how = "the AutoSettings rebind control, its ActionName set to the mod's action",
    },
    RowLabelVariable = {
        kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/InputRow",
        how = "row label text variable",
    },
    RowLabelText = {
        kind = "widget", name = "LabelText", asset = "/Game/UI/OptionsMenu/InputRow",
        how = "TextBlock found by name in the copied row",
    },
}
