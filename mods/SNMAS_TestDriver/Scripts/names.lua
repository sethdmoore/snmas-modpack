-- Game names SNMAS_TestDriver depends on. The format is described in shared/SNMASCommon/names.lua.
return {
    ExecuteConsoleCommand = { kind = "engine", name = "ExecuteConsoleCommand", how = "KismetSystemLibrary function, called by name" },
    SetMouseLocation = { kind = "engine", name = "SetMouseLocation", how = "PlayerController function, viewport pixels" },
    GetViewportSize = { kind = "engine", name = "GetViewportSize", how = "PlayerController function, for mousecenter" },
    MenuButtonClass = { kind = "class", name = "UI_Button_C", asset = "/Game/Blueprints/Debug/UI_Button", how = "FindAllOf for buttons and pressbtn, every menu button on the title flow is one" },
    MenuButtonText = { kind = "property", name = "BTNText", asset = "/Game/Blueprints/Debug/UI_Button", how = "read as the button label in the buttons command" },
    MenuButtonClick = { kind = "property", name = "OnClicked", asset = "/Game/Blueprints/Debug/UI_Button", how = "event dispatcher, Broadcast runs what a click runs" },
    NewsPopupClass = { kind = "class", name = "NewsPopup_C", asset = "/Game/UI/Menu/PlayMenu/NewsPopup", how = "title screen update notice, its Continue button leads to character select (pressbtn continue)" },
    CharacterSelectClass = { kind = "class", name = "CharacterSelect_Main_C", asset = "/Game/UI/Menu/CharacterSelect/CharacterSelect_Main", how = "character pick screen, listed by buttons" },
    CharacterSlotClass = { kind = "class", name = "CSelect_CharacterSlot_C", asset = "/Game/UI/Menu/CharacterSelect/CSelect_CharacterSlot", how = "one character, its NavButton is a UMG Button whose OnClicked selects it" },
    PlayMenuClass = { kind = "class", name = "PlayMenu_C", asset = "/Game/UI/Menu/PlayMenu/PlayMenu", how = "after the pick, BTN_SP starts the single player world (pressbtn BTN_SP)" },
}
