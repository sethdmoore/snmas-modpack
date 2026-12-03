-- Game names SNMAS_LoadoutWheel depends on. The format is described in shared/SNMASCommon/names.lua.
return {
    PlayerComponentProperty = {
        kind = "property", name = "C_PlayerComponent", asset = "/Game/Blueprints/BP_PlayerController",
        how = "the loadout component on the local player controller, read as pc.C_PlayerComponent",
    },
    PlayerComponentClass = {
        kind = "class", name = "C_PlayerComponent_C", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "class of that component, used by GetComponentByClass when the property read fails",
    },
    LoadoutsProperty = {
        kind = "property", name = "NewLoadouts", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "array of Struct_Loadouts read for the loadout names, found by listing the component's properties in game",
    },
    InventoryProperty = {
        kind = "property", name = "PlayerInventory", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "array of ST_PlayerInventoryItem on the player component, the bag. The icon picker offers the icons of its items and reads the equipped hands from it",
    },
    LoadoutNameField = {
        kind = "property", name = "LoadoutName_14_11EF15D24E0D3AA74D2AB5A2560CDFF5", asset = "/Game/Blueprints/Misc/Struct/Struct_Loadouts",
        how = "field of each Struct_Loadouts entry, the loadout's name. Found by GUID or display name if the counter changes",
    },
    LoadoutItemsField = {
        kind = "property", name = "Loadout_7_5D43275640DA75D03C295FA456F23D26", asset = "/Game/Blueprints/Misc/Struct/Struct_Loadouts",
        how = "field of each Struct_Loadouts entry, the array of ST_PlayerInventoryItem in that loadout",
    },
    ItemIdField = {
        kind = "property", name = "ItemID_8_79444A364A2C411A49CD16A4A5525129", asset = "/Game/Blueprints/Misc/Struct/ST_PlayerInventoryItemvvv",
        how = "field of each loadout item, the item id that names its data asset",
    },
    ItemSlotField = {
        kind = "property", name = "EquippedSlot_23_DAB9F157474E7D26DB9445897A9BDEDA", asset = "/Game/Blueprints/Misc/Struct/ST_PlayerInventoryItemvvv",
        how = "field of each loadout item, a tag container that names the slot it sits in",
    },
    LeftHandTag = {
        kind = "tag", name = "Item.Equipment.Slot.Hand.Left",
        how = "the slot tag of the left-hand item, whose icon is a loadout's default icon",
    },
    RightHandTag = {
        kind = "tag", name = "Item.Equipment.Slot.Hand.Right",
        how = "the slot tag of the right-hand item, whose icon a loadout can follow",
    },
    ItemDataSample = {
        kind = "asset", name = "/Game/Data/Items/DataAssets/Weapon_Dagger_Wooden",
        how = "one item data asset, Scripts/itemicons.lua maps every item id in that folder to its icon, regenerate it with tools/gen_itemicons.py",
    },
    InventoryPanelClass = {
        kind = "class", name = "/Game/Moz/Inventory/U_Equipment.U_Equipment_C", asset = "/Game/Moz/Inventory/U_Equipment",
        how = "the inventory's equipment page, which holds the LOADOUTS box. NotifyOnNewObject and FindAllOf",
    },
    InventoryLoadoutBox = {
        kind = "widget", name = "LoadoutBox", asset = "/Game/Moz/Inventory/U_Equipment",
        how = "vertical box of the LOADOUTS panel, the Change icon row is added to its end",
    },
    InventoryLoadoutCombo = {
        kind = "widget", name = "LoadoutsComboBox", asset = "/Game/Moz/Inventory/U_Equipment",
        how = "the loadout dropdown. The loadout icon button goes in its row, and its Font is copied for the new buttons",
    },
    CurrentLoadoutProperty = {
        kind = "property", name = "CurrentLoadout", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "index of the active loadout, read before GetCurrentLoadout",
    },
    GetLoadoutCount = {
        kind = "function", name = "GetLoadoutCount", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "called on the player component, returns the number of loadouts",
    },
    GetCurrentLoadout = {
        kind = "function", name = "GetCurrentLoadout", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "called on the player component, out params CurrentLoadout and Index",
    },
    ChangeLoadout = {
        kind = "function", name = "ChangeLoadout", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "called with the selected index, switches loadouts the way the X key does",
    },
    HostClass = {
        kind = "class", name = "/Game/UI/UI/Player/WBP_HotSlot_Icon.WBP_HotSlot_Icon_C", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon",
        how = "the hotbar slot widget. One is the wheel host with its contents replaced by an empty canvas, the others are the loadout slots",
    },
    GameButtonClass = {
        kind = "class", name = "/Game/Blueprints/Debug/UI_Button.UI_Button_C", asset = "/Game/Blueprints/Debug/UI_Button",
        how = "the game's text button, created for the icon picker's OK, hand, page and Cancel buttons",
    },
    GameButtonText = { kind = "property", name = "ButtonText", asset = "/Game/Blueprints/Debug/UI_Button", how = "FText variable of a button, its label" },
    GameButtonTextBlock = { kind = "widget", name = "BTNText", asset = "/Game/Blueprints/Debug/UI_Button", how = "TextBlock inside a button, set as a fallback" },
    GameButtonInner = { kind = "property", name = "Button", asset = "/Game/Blueprints/Debug/UI_Button", how = "the Button inside a UI_Button, polled for clicks" },
    GameButtonStyle = { kind = "property", name = "ButtonStyle", asset = "/Game/Blueprints/Debug/UI_Button", how = "button style, copied from a live button of the game's" },
    GameButtonFont = { kind = "property", name = "ButtonTextFont", asset = "/Game/Blueprints/Debug/UI_Button", how = "label font, copied from a live button of the game's" },
    SlotIconImage = {
        kind = "widget", name = "Icon", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon",
        how = "the picture in a slot, read as slot.Icon, gets SetBrushFromTexture",
    },
    SlotIconClear = { kind = "function", name = "ClearIcon", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon", how = "removes the default item picture" },
    SlotIconAmount = {
        kind = "widget", name = "AmountText", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon",
        how = "its Font is the game's label font, copied for the wheel's center text",
    },
    RingMaterial = {
        kind = "asset", name = "/Game/UI/RadialSegments_/M_RadialHotbar", asset = "/Game/UI/RadialSegments_/M_RadialHotbar",
        how = "the R hotbar's segmented ring, on an Image under the loadout slots",
    },
    RingSegments = { kind = "property", name = "Segments", asset = "/Game/UI/RadialSegments_/M_RadialHotbar", how = "material parameter, segment count = loadout count" },
    RingIndex = { kind = "property", name = "CurrentIndex", asset = "/Game/UI/RadialSegments_/M_RadialHotbar", how = "material parameter, the lit segment, the hovered loadout" },
    WidgetLayoutLibrary = { kind = "engine", name = "/Script/UMG.Default__WidgetLayoutLibrary", how = "viewport size, scale and mouse position" },
    ViewportScaleFunction = { kind = "engine", name = "GetViewportScale", how = "called on WidgetLayoutLibrary, the DPI scale that the UI scale mod sets" },
    MouseOnViewportFunction = { kind = "engine", name = "GetMousePositionOnViewport", how = "called on WidgetLayoutLibrary, mouse in slate units" },
    SetMouseLocationFunction = { kind = "engine", name = "SetMouseLocation", how = "called on the player controller to center the mouse when the wheel opens" },
    IgnoreLookFunction = { kind = "engine", name = "SetIgnoreLookInput", how = "called on the player controller, stops the camera turning while the wheel is open" },
    InputModeGameAndUI = { kind = "engine", name = "SetInputMode_GameAndUIEx", how = "called on WidgetBlueprintLibrary while the wheel is open" },
    InputModeGameOnly = { kind = "engine", name = "SetInputMode_GameOnly", how = "called on WidgetBlueprintLibrary when the wheel closes" },
    CharacterName = {
        kind = "property", name = "CharacterName", asset = "/Game/Blueprints/GameModes/BP_GameInstance",
        how = "keys the saved icon choices per character",
    },
    SettingsPageGameplay = {
        kind = "class", name = "/Game/UI/OptionsMenu/Pages/GameplaySettingsPage.GameplaySettingsPage_C",
        asset = "/Game/UI/OptionsMenu/Pages/GameplaySettingsPage",
        how = "FindAllOf, then the Edit loadout icons row is inserted",
    },
    SettingsPageInput = {
        kind = "class", name = "/Game/UI/OptionsMenu/Pages/InputSettingsPage.InputSettingsPage_C",
        asset = "/Game/UI/OptionsMenu/Pages/InputSettingsPage",
        how = "FindAllOf, then the Loadout Wheel rebind row is inserted",
    },
    InputRowClass = { kind = "class", name = "InputRow_C", asset = "/Game/UI/OptionsMenu/InputRow", how = "class of the rebind row, copied from the page" },
    ActionMappingClass = {
        kind = "class", name = "StyledActionMapping_C", asset = "/Game/UI/OptionsMenu/StyledAutoSettings/Input/StyledActionMapping",
        how = "the AutoSettings rebind control, its ActionName set to the wheel action",
    },
    SettingRowClass = { kind = "class", name = "SettingRow_C", asset = "/Game/UI/OptionsMenu/SettingRow", how = "rows on the Gameplay page, the Edit loadout icons row is a copy" },
    SettingRowLabelText = { kind = "widget", name = "LabelText", asset = "/Game/UI/OptionsMenu/SettingRow", how = "TextBlock found by name in a settings row" },
    SettingRowContent = { kind = "property", name = "SettingContent", asset = "/Game/UI/OptionsMenu/SettingRow", how = "NamedSlot variable that holds the row's control" },
    SettingRowLabelVar = { kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/SettingRow", how = "FText variable on a settings row" },
    CheckBoxClass = { kind = "engine", name = "CheckBox", how = "class name of the Gameplay page's checkbox, whose style the new row copies" },
    RowLabelVariable = { kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/InputRow", how = "row label text variable" },
    IconRoot = {
        kind = "asset", name = "/Game/Textures/UI/Icons/Icon_IronSword",
        how = "one texture from the folder that Scripts/icons.lua lists, regenerate it with tools/gen_icons.py",
    },
}
