-- Game names SNMAS_UIScale depends on. The format is described in shared/SNMASCommon/names.lua.
return {
    MessagePackage = { kind = "asset", name = "/Game/UI/UI/Player/OnScreenErrorMsg", how = "LoadAsset for the message widget" },
    MessageClass = {
        kind = "class", name = "/Game/UI/UI/Player/OnScreenErrorMsg.OnScreenErrorMsg_C",
        asset = "/Game/UI/UI/Player/OnScreenErrorMsg", how = "StaticFindObject for the on-screen message",
    },
    HudClass = {
        kind = "class", name = "UI_Player_C", asset = "/Game/UI/UI/Player/UI_Player",
        how = "FindFirstOf, the player HUD whose canvas parts get re-anchored",
    },
    PlayerBarWidget = {
        kind = "widget", name = "PlayerBar", asset = "/Game/UI/UI/Player/UI_Player",
        how = "default DumpFilter in config.lua, only for the debug dump",
    },
    SettingRowClass = {
        kind = "class", name = "SettingRow_C", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "class name searched in the settings page's widget tree",
    },
    SettingRowLabelText = {
        kind = "widget", name = "LabelText", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "TextBlock found by name in a settings row",
    },
    SettingRowContentSize = {
        kind = "widget", name = "ContentSize", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "SizeBox found by name in a settings row",
    },
    SettingRowLabel = {
        kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "FText variable on a settings row",
    },
    SettingRowMinWidth = {
        kind = "property", name = "MinDesiredWidth", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "row variable that PreConstruct applies to ContentSize, copied from a native slider row",
    },
    SettingRowPlaceholder = {
        kind = "text", name = "SETTING LABEL", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "LabelText designer text, marks a row this mod added before its label was set",
    },
    MessageFunction = {
        kind = "function", name = "SetErrorMessage", asset = "/Game/UI/UI/Player/OnScreenErrorMsg",
        how = "called on the message widget with (Message, ErrorColorOverride, Duration)",
    },
    SettingRowContent = {
        kind = "property", name = "SettingContent", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "NamedSlot variable that holds the row's control, read as row.SettingContent",
    },
    SliderClass = {
        kind = "class", name = "StyledSliderSetting_C",
        asset = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting",
        how = "class name searched in settings rows to find a slider row to copy",
    },
    SliderInner = {
        kind = "property", name = "Slider",
        asset = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting",
        how = "the UMG Slider inside the styled slider, read as slider.Slider",
    },
    SliderTextLabel = {
        kind = "property", name = "TextLabel",
        asset = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting",
        how = "read as slider.TextLabel",
    },
    SliderChangedEvent = {
        kind = "function", name = "BndEvt__StyledSliderSetting_Slider_K2Node_ComponentBoundEvent_0_OnFloatValueChangedEvent__DelegateSignature",
        asset = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting",
        how = "post hook on the styled slider, runs after the Blueprint writes the raw value into TextLabel",
    },
    UserInterfaceSettings = {
        kind = "engine", name = "/Script/Engine.Default__UserInterfaceSettings",
        how = "StaticFindObject, its ApplicationScale is the UI scale",
    },
    ApplicationScale = { kind = "engine", name = "ApplicationScale", how = "property on UserInterfaceSettings" },
    GameUserSettings = {
        kind = "engine", name = "/Script/Engine.Default__GameUserSettings",
        how = "StaticFindObject, re-applies the resolution to refresh the layout",
    },
    WidgetLayoutLibrary = { kind = "engine", name = "/Script/UMG.Default__WidgetLayoutLibrary", how = "viewport size and scale" },
    WidgetBlueprintLibrary = { kind = "engine", name = "/Script/UMG.Default__WidgetBlueprintLibrary", how = "creates widgets" },
    SlateBlueprintLibrary = { kind = "engine", name = "/Script/UMG.Default__SlateBlueprintLibrary", how = "geometry in the debug dump" },
    CanvasPanelClass = { kind = "engine", name = "CanvasPanel", how = "class name compared on the HUD root" },
    CanvasPanelSlotClass = { kind = "engine", name = "CanvasPanelSlot", how = "class name compared on HUD slots" },
    NamedSlotClass = { kind = "engine", name = "NamedSlot", how = "class name searched in a settings row" },
    _config = {
        SettingsPageClass = "classpath",
        SliderClass = "classpath",
        FixedSizeWidgets = "widgetkeys:/Game/UI/UI/Player/UI_Player",
    },
}
