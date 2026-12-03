-- Game names SNMAS_Perf depends on. The format is described in shared/SNMASCommon/names.lua.
-- _config lists the config.lua fields that hold game names, so `just verify` checks those too.
return {
    GhostPointLight = {
        kind = "engine", name = "/Script/Engine.PointLightComponent",
        how = "the light that follows the ghost, found with GetComponentByClass",
    },
    SkeletalMeshClass = {
        kind = "engine", name = "SkeletalMeshComponent",
        how = "class name of the managed class that also gets animation update rate optimization",
    },
    ScreenPercentageCVar = { kind = "cvar", name = "r.ScreenPercentage", how = "console command, set from ScreenPercentage in config.lua" },
    MenuMap = {
        kind = "asset", name = "/Game/Maps/Menus/PersistantMenu",
        how = "the main menu map. The world's full name is searched for each MenuMaps entry from config.lua",
    },
    PlayerPawnClass = {
        kind = "class", name = "BP_PlayerCharacter_C", asset = "/Game/Blueprints/BP_PlayerCharacter",
        how = "FindAllOf, every player's pawn in co-op. Their components are never throttled",
    },
    IsServerFunction = {
        kind = "engine", name = "IsServer",
        how = "KismetSystemLibrary function, false on a client, which then throttles only local-only classes",
    },
    WidgetComponentClass = {
        kind = "engine", name = "WidgetComponent",
        how = "class name of the NPC health bar components, throttled by FarWidgetTick",
    },
    HealthbarClass = {
        kind = "class", name = "Widget_AI_Healthbar_C", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "class of the widget inside an NPC's WidgetComponent, whose timer HealthBarTimer re-arms",
    },
    HealthTimerFunction = {
        kind = "function", name = "HealthChange", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "the function its looping 0.0166 s timer calls, found in the bytecode of the widget's event graph",
    },
    HealthbarClassPath = {
        kind = "class", name = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar.Widget_AI_Healthbar_C",
        asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar", how = "RegisterHook prefix for OnHealthChange",
    },
    HealthEventFunction = {
        kind = "function", name = "OnHealthChange", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "custom event with Health and MaxHealth that arms the looping HealthChange timer, hooked after it runs",
    },
    HealthbarTargetProperty = {
        kind = "property", name = "TargetActor", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "the NPC the widget shows, read to find the distance to the nearest player",
    },
    HealthPercentProperty = {
        kind = "property", name = "HealthPercent", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "float the OnHealthChange event sets from Health / MaxHealth, read by snap mode",
    },
    HealthBarWidget = {
        kind = "property", name = "HealthBar", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "ProgressBar with the real health, set by snap mode",
    },
    HealthTrailWidget = {
        kind = "property", name = "HealthBar_OverTime", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "ProgressBar for the red damage trail, snapped to the real health by snap mode",
    },
    HealthTextWidget = {
        kind = "property", name = "HealthText", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "text block with the integer health, set by snap mode",
    },
    FrameCapCVar = { kind = "cvar", name = "t.MaxFPS", how = "console command, set from FrameCap in config.lua" },
    _config = {
        ActorRules = "classkeys",
        ComponentRules = "classkeys",
        StopTickBeyond = "classkeys",
        LocalOnlyClasses = "classkeys",
        NetUpdateClasses = "classkeys",
        ThreadingCVars = "cvars",
        SoloOnlyCVars = "cvars",
        StreamingCVars = "cvars",
        RiskyCVars = "cvars",
        GpuPresets = "cvarpresets",
        ShadowPresets = "cvarpresets",
        ReportCVars = "cvars",
    },
}
