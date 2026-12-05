-- Game names SNMAS_QuestTracker and its pak depend on. The format is described in shared/SNMASCommon/names.lua.
-- main.lua reads every game name from here. pak/patch.py keeps its own copy of the bytecode offsets.
return {
    TrackerClassPath = {
        kind = "class", name = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker.QuestTracker_C",
        asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker", how = "NotifyOnNewObject, RegisterHook prefix",
    },
    TrackerClass = {
        kind = "class", name = "QuestTracker_C", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker",
        how = "FindAllOf",
    },
    TrackerRoot = {
        kind = "widget", name = "SizeBox_73", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker",
        how = "the tracker's root widget, reached as WidgetTree.RootWidget, gets the scroll area as its content",
    },
    TrackerEntryBox = {
        kind = "widget", name = "VerticalBox_79", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker",
        how = "found by name under the root, holds the entries",
    },
    InitTracker = {
        kind = "function", name = "InitTracker", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTracker",
        how = "RegisterHook, extra entries are filled after it runs",
    },
    EntryClassPath = {
        kind = "class", name = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry.QuestTrackerEntry_C",
        asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry", how = "StaticFindObject, creates extra entries",
    },
    EntryClass = {
        kind = "class", name = "QuestTrackerEntry_C", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry",
        how = "prefix of the entries' object names",
    },
    EntryInfo = {
        kind = "widget", name = "Info", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry",
        how = "RichTextBlock found by name, its text style is copied to the scroll hint",
    },
    InitTrackerParts = {
        kind = "function", name = "InitTrackerParts", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry",
        how = "called on extra entries with a quest and part",
    },
    EntryQuestID = {
        kind = "property", name = "QuestID", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry",
        how = "read to tell which quests the built-in entries show",
    },
    ComponentClassPath = {
        kind = "class", name = "/Game/Blueprints/PlayerComponents/C_PlayerComponent.C_PlayerComponent_C",
        asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe signatures",
    },
    ComponentClass = {
        kind = "class", name = "C_PlayerComponent_C", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "FindAllOf, the player's quest component",
    },
    QuestLog = {
        kind = "property", name = "QuestLog", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "array of quest log entries, read as comp.QuestLog",
    },
    QuestLogQuestField = {
        kind = "property", name = "Quest_", prefix = true, asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "struct field found by prefix, the full name ends in a GUID",
    },
    QuestLogPartField = {
        kind = "property", name = "Part_", prefix = true, asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "struct field found by prefix",
    },
    QuestLogTagsField = {
        kind = "property", name = "Tags_", prefix = true, asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent",
        how = "struct field found by prefix",
    },
    SetTrackedQuest = { kind = "function", name = "SetTrackedQuest", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe" },
    GetTrackedQuest = { kind = "function", name = "GetTrackedQuest", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe" },
    RemoveTrackedQuest = { kind = "function", name = "RemoveTrackedQuest", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe" },
    StartQuest = { kind = "function", name = "Start Quest", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe" },
    AdvanceQuest = { kind = "function", name = "Advance Quest", asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", how = "probe" },
    SlotClassPath = {
        kind = "class", name = "/Game/Moz/Journal/QuestLog/QuestLogSlot.QuestLogSlot_C",
        asset = "/Game/Moz/Journal/QuestLog/QuestLogSlot", how = "probe signatures",
    },
    SetTrackerCheckedState = { kind = "function", name = "SetTrackerCheckedState", asset = "/Game/Moz/Journal/QuestLog/QuestLogSlot", how = "probe" },
    TrackQuestCheckbox = {
        kind = "function",
        name = "BndEvt__QuestLogSlot_TrackQuest_K2Node_ComponentBoundEvent_4_CheckBoxStateChanged__DelegateSignature",
        asset = "/Game/Moz/Journal/QuestLog/QuestLogSlot", how = "probe",
    },
    ScrollStylePackage = {
        kind = "asset", name = "/Game/Moz/CommonUI/W_ScrollBox_Master",
        how = "LoadAsset, the game's scroll box style is copied onto the tracker's scroll area",
    },
    GameplayTags = { kind = "engine", name = "GameplayTags", how = "FGameplayTagContainer field" },
    TagName = { kind = "engine", name = "TagName", how = "FGameplayTag field" },
    DefaultTextStyleOverride = { kind = "engine", name = "DefaultTextStyleOverride", how = "RichTextBlock property" },
    ScrollBoxClass = { kind = "engine", name = "/Script/UMG.ScrollBox", how = "StaticConstructObject and FindAllOf" },
    VerticalBoxClass = { kind = "engine", name = "/Script/UMG.VerticalBox", how = "StaticConstructObject" },
    SizeBoxClass = { kind = "engine", name = "/Script/UMG.SizeBox", how = "StaticConstructObject" },
    TextBlockClass = { kind = "engine", name = "/Script/UMG.TextBlock", how = "StaticConstructObject" },
    WidgetBlueprintLibrary = {
        kind = "engine", name = "/Script/UMG.Default__WidgetBlueprintLibrary",
        how = "StaticFindObject, its Create makes the extra entries",
    },
    ScrollWidgetStyle = { kind = "engine", name = "WidgetStyle", how = "ScrollBox property copied from the game's scroll box" },
    ScrollBarStyle = { kind = "engine", name = "WidgetBarStyle", how = "ScrollBox property copied from the game's scroll box" },
    ScrollbarPadding = { kind = "engine", name = "ScrollbarPadding", how = "ScrollBox property copied from the game's scroll box" },
    RichTextBlockClass = { kind = "engine", name = "/Script/UMG.RichTextBlock", how = "StaticConstructObject, the hint line copies the entries' Info block" },
    TextStyleSet = { kind = "engine", name = "TextStyleSet", how = "RichTextBlock property copied from the entry's Info block" },
    DecoratorClasses = { kind = "engine", name = "DecoratorClasses", how = "RichTextBlock property copied from the entry's Info block" },
    OverrideDefaultStyle = { kind = "engine", name = "OverrideDefaultStyle", how = "RichTextBlock property copied from the entry's Info block" },
    InputSettings = { kind = "engine", name = "/Script/Engine.Default__InputSettings", how = "StaticFindObject, AddActionMapping registers the scroll actions and ActionMappings is read back" },
    InputPageClass = {
        kind = "class", name = "InputSettingsPage_C", asset = "/Game/UI/OptionsMenu/Pages/InputSettingsPage",
        how = "FindAllOf, then the scroll key rebind rows are inserted",
    },
    InputRowClass = { kind = "class", name = "InputRow_C", asset = "/Game/UI/OptionsMenu/InputRow", how = "class of the rebind row, copied from the page" },
    ActionMappingClass = {
        kind = "class", name = "StyledActionMapping_C", asset = "/Game/UI/OptionsMenu/StyledAutoSettings/Input/StyledActionMapping",
        how = "the AutoSettings rebind control, its ActionName set to a scroll action",
    },
    RowLabelVariable = { kind = "property", name = "Label", asset = "/Game/UI/OptionsMenu/InputRow", how = "row label text variable" },
    RowLabelText = { kind = "widget", name = "LabelText", asset = "/Game/UI/OptionsMenu/InputRow", how = "TextBlock found by name in the rebind row" },
    ZoneMapClassPath = {
        kind = "class", name = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap.WBP_ZoneMap_C",
        asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap", how = "RegisterHook prefix for InitQuestMarker",
    },
    InitQuestMarker = {
        kind = "function", name = "InitQuestMarker", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "RegisterHook, extra markers are added after it runs, then it is called again",
    },
    ZoneQuestMarkers = {
        kind = "property", name = "QuestMarkers", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "array of the zone map's 3 MapMarker widgets, grown by the mod",
    },
    ZoneQuestCircles = {
        kind = "property", name = "QuestCircles", asset = "/Game/Moz/Map/MapOverhaul/WBP_ZoneMap",
        how = "array of the zone map's 3 quest location circle images, grown by the mod",
    },
    ChaliceIcon = {
        kind = "widget", name = "ChaliceIcon", asset = "/Game/Moz/Journal/QuestLog/Tracker/QuestTrackerEntry",
        how = "the trophy Image of an entry, tinted per quest with SetBrushTintColor",
    },
    SetBrushTintColor = { kind = "engine", name = "SetBrushTintColor", how = "Image function, called on the trophy with a SlateColor" },
    MarkerIcon = {
        kind = "widget", name = "Icon", asset = "/Game/Moz/Map/MapMarker",
        how = "the Image of a zone map quest marker, tinted per quest with SetColorAndOpacity",
    },
    SetColorAndOpacity = { kind = "engine", name = "SetColorAndOpacity", how = "Image function, called on the marker icon with a LinearColor" },
    ImageClass = { kind = "engine", name = "/Script/UMG.Image", how = "StaticConstructObject, makes the extra quest circles" },
    -- The pak patches the quest limit in Blueprint bytecode. Each is an EX_IntConst (0x1D) with operand 3.
    PatchSlotCheckbox = {
        kind = "bytecode", name = "QuestLogSlot track checkbox: Less_IntInt(GetTrackedCount, 3)",
        asset = "/Game/Moz/Journal/QuestLog/QuestLogSlot", offset = 6026, bytes = "1d03000000",
        how = "pak/patch.py",
    },
    PatchSetTrackedQuest = {
        kind = "bytecode", name = "C_PlayerComponent.SetTrackedQuest: Length(TrackedQuests) < 3",
        asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", offset = 332710, bytes = "1d03000000",
        how = "pak/patch.py",
    },
    PatchStartQuest = {
        kind = "bytecode", name = "C_PlayerComponent.Start Quest: Length(TrackedQuests) >= 3",
        asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", offset = 174772, bytes = "1d03000000",
        how = "pak/patch.py",
    },
    PatchAdvanceQuest = {
        kind = "bytecode", name = "C_PlayerComponent.Advance Quest: Length(TrackedQuests) >= 3",
        asset = "/Game/Blueprints/PlayerComponents/C_PlayerComponent", offset = 182908, bytes = "1d03000000",
        how = "pak/patch.py",
    },
    CompassClassPath = {
        kind = "class", name = "/Game/Moz/Map/Widget_Compass.Widget_Compass_C",
        asset = "/Game/Moz/Map/Widget_Compass", how = "RegisterHook prefix for UpdateQuestMarkers",
    },
    CompassClass = { kind = "class", name = "Widget_Compass_C", asset = "/Game/Moz/Map/Widget_Compass", how = "FindAllOf" },
    UpdateQuestMarkers = { kind = "function", name = "UpdateQuestMarkers", asset = "/Game/Moz/Map/Widget_Compass", how = "RegisterHook, markers are fixed up after it runs" },
    UpdateQuestIconLocations = { kind = "function", name = "UpdateQuestIconLocations", asset = "/Game/Moz/Map/Widget_Compass", how = "called after the marker array grows" },
    CompassMarkers = { kind = "property", name = "QuestMarkers", asset = "/Game/Moz/Map/Widget_Compass", how = "array of the compass's 3 marker widgets, grown by the mod" },
    CompassLocations = { kind = "property", name = "CurrentMarkerLocation", asset = "/Game/Moz/Map/Widget_Compass", how = "world position per marker, zero hides the marker" },
    CompassActors = { kind = "property", name = "LocationActors", asset = "/Game/Moz/Map/Widget_Compass", how = "NPC actor per marker, cleared when the mod sets a position" },
    CompassChalice = { kind = "widget", name = "ChaliceIcon", asset = "/Game/Moz/Map/Widget_CompassQuestMarker", how = "the marker's chalice Image, tinted per quest" },
    MarkerQuest = { kind = "property", name = "Quest", asset = "/Game/Moz/Map/MapMarker", how = "quest of a zone map marker, set for a turn-in marker" },
    MarkerPartLocation = { kind = "property", name = "QuestPartLocation", asset = "/Game/Moz/Map/MapMarker", how = "position of a zone map quest marker" },
    MarkerNpcPosition = { kind = "property", name = "NPC Position", asset = "/Game/Moz/Map/MapMarker", how = "position a marker uses once the quest is ready to turn in" },
    QuestLibPath = {
        kind = "class", name = "/Game/Blueprints/PlayerComponents/BPFL_PlayerComponent.Default__BPFL_PlayerComponent_C",
        asset = "/Game/Blueprints/PlayerComponents/BPFL_PlayerComponent",
        how = "StaticFindObject, GetQuestDataFromQuestName reads the quest data",
    },
    GetQuestData = { kind = "function", name = "GetQuestDataFromQuestName", asset = "/Game/Blueprints/PlayerComponents/BPFL_PlayerComponent", how = "called with an out table" },
    QuestTurnIn = { kind = "property", name = "Turn-InNPCID_100_7975883C474EBD37153577A6074CDEDA", asset = "/Game/Systems/Quests/ST_QuestData", how = "turn-in NPC of the whole quest" },
    QuestParts = { kind = "property", name = "Parts_41_4865C8484917349363723687FBDA9BB8", asset = "/Game/Systems/Quests/ST_QuestData", how = "map of part name to part row" },
    PartTurnIn = { kind = "property", name = "Turn-InNPCID_49_3397BCAD4A3C031F5662FF95688C3C20", asset = "/Game/Systems/Quests/ST_QuestParts", how = "NPC of a quest part" },
    PartLocation = { kind = "property", name = "Location_34_97A62F134CEC5646ADCA1D84193263A8", asset = "/Game/Systems/Quests/ST_QuestParts", how = "world position of a quest part" },
    _config = {
        TrackedTag = "tag",
    },
}
