-- Game names SNMAS_ProfilerOverlay depends on. The format is described in shared/SNMASCommon/names.lua.
-- _config lists the config.lua fields that hold game names, so `just verify` checks those too.
return {
    HostClass = {
        kind = "class", name = "/Game/UI/UI/Player/WBP_HotSlot_Icon.WBP_HotSlot_Icon_C", asset = "/Game/UI/UI/Player/WBP_HotSlot_Icon",
        how = "a small game widget whose contents are replaced with a canvas, to host the overlay",
    },
    FontClass = {
        kind = "class", name = "/Game/Blueprints/Debug/UI_Button.UI_Button_C", asset = "/Game/Blueprints/Debug/UI_Button",
        how = "StaticFindObject, its default object holds the game's menu font",
    },
    FontProperty = {
        kind = "property", name = "ButtonTextFont", asset = "/Game/Blueprints/Debug/UI_Button",
        how = "read from the class default object and copied to every text line, so the overlay uses the game's font",
    },
    WidgetBlueprintLibrary = {
        kind = "engine", name = "/Script/UMG.Default__WidgetBlueprintLibrary",
        how = "StaticFindObject, its Create makes the host widget",
    },
    CanvasPanelClass = { kind = "engine", name = "/Script/UMG.CanvasPanel", how = "StaticConstructObject, the host's root, pins the overlay to a corner" },
    BorderClass = { kind = "engine", name = "/Script/UMG.Border", how = "StaticConstructObject, the translucent background" },
    VerticalBoxClass = { kind = "engine", name = "/Script/UMG.VerticalBox", how = "StaticConstructObject, stacks the header and the table" },
    HorizontalBoxClass = { kind = "engine", name = "/Script/UMG.HorizontalBox", how = "StaticConstructObject, holds the three table columns" },
    TextBlockClass = { kind = "engine", name = "/Script/UMG.TextBlock", how = "StaticConstructObject, one for the header and one for each table column" },
    ActorTickEnabled = { kind = "engine", name = "IsActorTickEnabled", how = "Actor function, called on each NPC to count the ones that tick" },
    WasRecentlyRendered = { kind = "engine", name = "WasRecentlyRendered", how = "Actor function, called on each NPC to count the visible ones" },
    _config = {
        NpcClasses = "classkeys",
    },
}
