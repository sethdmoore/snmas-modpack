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
    NpcClass = {
        kind = "class", name = "BP_AI_NPC_C", asset = "/Game/AI_Joe/Refactor/Characters/Humanoid/NPC/BP_AI_NPC",
        how = "FindAllOf, the townspeople NpcSim may replay a walk for",
    },
    TaskControllerClass = {
        kind = "class", name = "BP_NPCTaskController_C", asset = "/Game/AI_Joe/Refactor/Systems/NPC/Tasks/BP_NPCTaskController",
        how = "FindAllOf, the NPC each one scripts is left alone by NpcSim",
    },
    TaskControllerNpc = {
        kind = "property", name = "NPC", asset = "/Game/AI_Joe/Refactor/Systems/NPC/Tasks/BP_NPCTaskController",
        how = "the controller's one scripted NPC, read to exclude it from NpcSim",
    },
    NpcTreeName = {
        kind = "asset", name = "/Game/AI_Joe/Refactor/BT_NPC", object = "BT_NPC",
        how = "NpcSim only replays NPCs whose data asset's BehaviorTree has this name",
    },
    NpcBehaviorTree = {
        kind = "property", name = "BehaviorTree", asset = "/Game/Data/AI/PrimaryData_AI_Stats",
        how = "read from the NPC's DataAsset to tell a townsperson from other AI",
    },
    NpcDataAsset = {
        kind = "property", name = "DataAsset", asset = "/Game/AI_Joe/Refactor/Characters/BP_AI_Character",
        how = "read on the NPC, null while the game has it unloaded",
    },
    TargetProperty = {
        kind = "property", name = "TargetActor", asset = "/Game/AI_Joe/Refactor/Characters/BP_AI_Character",
        how = "read on the NPC, set means combat, so NpcSim gives movement back",
    },
    DialogueProperty = {
        kind = "property", name = "DialogueActor", asset = "/Game/AI_Joe/Refactor/Characters/Humanoid/NPC/BP_AI_NPC",
        how = "read on the NPC, set means talking, so NpcSim gives movement back",
    },
    LifeStateProperty = {
        kind = "property", name = "LifeState", asset = "/Game/AI_Joe/Refactor/Characters/BP_AI_Character",
        how = "read on the NPC, compared with NpcSimBadLifeStates",
    },
    TaskNodeKey = {
        kind = "property", name = "TaskNode", asset = "/Game/AI_Joe/Refactor/AI_Shared/BB_Character_NPC",
        how = "blackboard key read by GetValueAsObject, only when the current path cannot be read",
    },
    MovementProperty = {
        kind = "engine", name = "CharacterMovement",
        how = "Character property, its tick is turned off while NpcSim places the NPC",
    },
    MovementModeProperty = {
        kind = "engine", name = "MovementMode",
        how = "CharacterMovement property, only None, Walking and NavWalking NPCs are frozen standing",
    },
    VelocityProperty = {
        kind = "engine", name = "Velocity",
        how = "CharacterMovement property, a sliding NPC is not frozen",
    },
    CapsuleProperty = {
        kind = "engine", name = "CapsuleComponent",
        how = "Character property, GetScaledCapsuleHalfHeight keeps the NPC above the path point",
    },
    AIHelperLibrary = {
        kind = "engine", name = "/Script/AIModule.Default__AIBlueprintHelperLibrary",
        how = "StaticFindObject, its GetCurrentPath(controller) gives the path following is on, as a NavigationPath with PathPoints",
    },
    NavigationSystem = {
        kind = "engine", name = "/Script/NavigationSystem.Default__NavigationSystemV1",
        how = "StaticFindObject, its FindPathToLocationSynchronously is the fallback when GetCurrentPath fails",
    },
    MoveStatusFunction = {
        kind = "engine", name = "GetMoveStatus",
        how = "AIController function, 3 means path following is moving",
    },
    ImmediateDestinationFunction = {
        kind = "engine", name = "GetImmediateMoveDestination",
        how = "AIController function, the waypoint path following aims at, checked against the replayed path",
    },
    SetLocationFunction = {
        kind = "engine", name = "K2_SetActorLocation",
        how = "Actor function, places the NPC along the path",
    },
    RenderedFunction = {
        kind = "engine", name = "WasRecentlyRendered",
        how = "Actor function, an NPC that was drawn lately is never replayed",
    },
    PathPointsProperty = {
        kind = "engine", name = "PathPoints",
        how = "NavigationPath property, an array of vectors read in the order the NPC walks them",
    },
    DefaultLandModeProperty = {
        kind = "engine", name = "DefaultLandMovementMode",
        how = "CharacterMovement property, NpcNavWalk sets it to NavWalking on NPCs",
    },
    GroundModeProperty = {
        kind = "engine", name = "GroundMovementMode",
        how = "CharacterMovement property, NpcNavWalk sets it to NavWalking on NPCs",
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
