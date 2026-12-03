-- Game names SNMAS_ModManager depends on. The format is described in shared/SNMASCommon/names.lua.
local STYLED = "/Game/UI/OptionsMenu/StyledAutoSettings/StyledRadioButton"
return {
    MenuClass = {
        kind = "class", name = "CharacterSelect_Main_C", asset = "/Game/UI/Menu/CharacterSelect/CharacterSelect_Main",
        how = "the title screen's main menu, which holds the Options and Quit game buttons. FindAllOf and NotifyOnNewObject",
    },
    MenuClassPath = {
        kind = "class", name = "/Game/UI/Menu/CharacterSelect/CharacterSelect_Main.CharacterSelect_Main_C",
        asset = "/Game/UI/Menu/CharacterSelect/CharacterSelect_Main",
        how = "the same class by path, for NotifyOnNewObject and LoadAsset",
    },
    AnchorButton = {
        kind = "widget", name = "BtnSettings", asset = "/Game/UI/Menu/CharacterSelect/CharacterSelect_Main",
        how = "the Options button. The Mods button is inserted before it, in its parent, and copies its style",
    },
    MenuButtonClass = {
        kind = "class", name = "UI_Button_C", asset = "/Game/Blueprints/Debug/UI_Button",
        how = "the class of the menu's buttons, created again for the Mods and Back buttons",
    },
    MenuButtonText = { kind = "property", name = "ButtonText", asset = "/Game/Blueprints/Debug/UI_Button", how = "FText variable of a menu button, its label" },
    MenuButtonTextBlock = { kind = "widget", name = "BTNText", asset = "/Game/Blueprints/Debug/UI_Button", how = "TextBlock inside a menu button, set as a fallback" },
    MenuButtonInner = { kind = "property", name = "Button", asset = "/Game/Blueprints/Debug/UI_Button", how = "the Button inside a menu button, polled for clicks" },
    MenuButtonStyle = { kind = "property", name = "ButtonStyle", asset = "/Game/Blueprints/Debug/UI_Button", how = "button style, copied from the Options button" },
    MenuButtonFont = { kind = "property", name = "ButtonTextFont", asset = "/Game/Blueprints/Debug/UI_Button", how = "label font, copied from the Options button" },
    HostClass = {
        kind = "class", name = "/Game/UI/UI/Player/WBP_HotSlot_Icon.WBP_HotSlot_Icon_C", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon",
        how = "a small game widget whose contents are replaced with a canvas, to host the Mods page",
    },
    SettingRowClass = {
        kind = "class", name = "/Game/UI/OptionsMenu/SettingRow.SettingRow_C", asset = "/Game/UI/OptionsMenu/SettingRow",
        how = "the settings row, created once for each mod",
    },
    SettingRowLabelText = { kind = "widget", name = "LabelText", asset = "/Game/UI/OptionsMenu/SettingRow", how = "TextBlock found by name in a settings row" },
    SettingRowContentSize = { kind = "widget", name = "ContentSize", asset = "/Game/UI/OptionsMenu/SettingRow", how = "SizeBox found by name in a settings row" },
    SettingRowLabel = { kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/SettingRow", how = "FText variable on a settings row" },
    SettingRowMinWidth = { kind = "property", name = "MinDesiredWidth", asset = "/Game/UI/OptionsMenu/SettingRow", how = "row variable that sets the control column's width" },
    SettingRowContent = { kind = "property", name = "SettingContent", asset = "/Game/UI/OptionsMenu/SettingRow", how = "NamedSlot variable that holds the row's control" },
    RadioButtonClass = {
        kind = "class", name = STYLED .. ".StyledRadioButton_C", asset = STYLED,
        how = "the OFF and ON options of each row",
    },
    RadioButton = { kind = "property", name = "MainButton", asset = STYLED, how = "the Button inside a styled radio button, polled for clicks" },
    RadioSetLabel = { kind = "engine", name = "SetLabel", how = "AutoSettings radio button function, sets an option's text" },
    RadioSetSelected = { kind = "engine", name = "SetSelected", how = "AutoSettings radio button function, draws an option as the selected one" },
    RadioLabelText = { kind = "widget", name = "LabelText", asset = STYLED, how = "TextBlock inside a styled radio button" },
    RadioLabel = { kind = "engine", name = "Label", how = "FText variable on a styled radio button, a fallback for SetLabel. Its parent class is in the AutoSettings plugin" },
    ButtonIsPressed = { kind = "engine", name = "IsPressed", how = "Button function, polled to read a click" },
    WidgetIsHovered = { kind = "engine", name = "IsHovered", how = "Widget function, polled with the mouse button" },
    HorizontalBoxClass = { kind = "engine", name = "/Script/UMG.HorizontalBox", how = "StaticConstructObject, holds the OFF and ON options of a row" },
    WidgetBlueprintLibrary = { kind = "engine", name = "/Script/UMG.Default__WidgetBlueprintLibrary", how = "creates widgets" },
}
