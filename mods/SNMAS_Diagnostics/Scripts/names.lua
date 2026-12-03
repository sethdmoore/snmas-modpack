-- Game names SNMAS_Diagnostics depends on. The format is described in shared/SNMASCommon/names.lua.
-- _config lists the config.lua fields that hold game names, so `just verify` checks those too.
return {
    FogPackage = {
        kind = "asset", name = "/Game/FX/VFX/FogGradients/Materials/MI_Fog_Ghost",
        how = "LoadAsset when the ghost fog material is not loaded yet",
    },
    FogMaterial = {
        kind = "export", name = "/Game/FX/VFX/FogGradients/Materials/MI_Fog_Ghost.MI_Fog_Ghost",
        asset = "/Game/FX/VFX/FogGradients/Materials/MI_Fog_Ghost",
        how = "StaticFindObject, blended into post process volumes by F4",
    },
    ActorClass = { kind = "engine", name = "Actor", how = "FindAllOf for the F8 dump and F7 profile" },
    ComponentClass = { kind = "engine", name = "ActorComponent", how = "FindAllOf for the F8 dump and F7 profile" },
    SkeletalMeshClass = {
        kind = "engine", name = "/Script/Engine.SkeletalMeshComponent",
        how = "StaticFindObject, counts animation update rate optimization in the F8 dump",
    },
    PostProcessVolumeClass = { kind = "engine", name = "PostProcessVolume", how = "FindAllOf, F4 ghost fog targets" },
    CameraComponentClass = { kind = "engine", name = "CameraComponent", how = "FindAllOf, F4 fallback targets" },
    WidgetComponentClass = { kind = "engine", name = "WidgetComponent", how = "FindAllOf, F6 hides them" },
    BlueprintTickEvent = {
        kind = "engine", name = "ReceiveTick",
        how = "function name searched in Blueprint classes for the bp_tick column of the F8 dump",
    },
    WeatherManager = {
        kind = "class", name = "BP_WeatherManager_C", asset = "/Game/Blueprints/WorldActors/BP_WeatherManager",
        how = "FindFirstOf, the actor that holds the current weather",
    },
    CurrentWeather = {
        kind = "property", name = "CurrentWeather", asset = "/Game/Blueprints/WorldActors/BP_WeatherManager",
        how = "Enum_Weather byte (0 Clear, 1 Rainy, 2 Stormy, 3 Snowy, 4 Blizzard), set by the F5 sweep and ABWeather",
    },
    OnRepCurrentWeather = {
        kind = "function", name = "OnRep_CurrentWeather", asset = "/Game/Blueprints/WorldActors/BP_WeatherManager",
        how = "called by hand after setting CurrentWeather, because solo play never gets the replication call",
    },
    TimeManager = {
        kind = "class", name = "NewTimeManager_C", asset = "/Game/Systems/TimeOfDay/NewTimeManager",
        how = "FindFirstOf, the actor that holds the game clock",
    },
    OnRepTime = {
        kind = "function", name = "OnRep_Time", asset = "/Game/Systems/TimeOfDay/NewTimeManager",
        how = "called by hand after setting the clock variable, because solo play never gets the replication call",
    },
    HealthbarClass = {
        kind = "class", name = "Widget_AI_Healthbar_C", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "FindAllOf in the growth probe, to count health bars with a running timer",
    },
    HealthTimerFunction = {
        kind = "function", name = "HealthChange", asset = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar",
        how = "the function the health bar's looping timer calls, passed to K2_IsTimerActive",
    },
    _config = {
        ABCandidates = "cvars",
        GrowthProbeClasses = "classkeys",
    },
}
