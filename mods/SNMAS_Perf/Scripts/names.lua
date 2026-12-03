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
    FrameCapCVar = { kind = "cvar", name = "t.MaxFPS", how = "console command, set from FrameCap in config.lua" },
    _config = {
        ActorRules = "classkeys",
        ComponentRules = "classkeys",
        StopTickBeyond = "classkeys",
        LocalOnlyClasses = "classkeys",
        ThreadingCVars = "cvars",
        StreamingCVars = "cvars",
        RiskyCVars = "cvars",
        GpuPresets = "cvarpresets",
        ShadowPresets = "cvarpresets",
        ReportCVars = "cvars",
    },
}
