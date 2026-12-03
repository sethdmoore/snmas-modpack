return {
    -- Turn everything on at startup, as soon as the main menu exists. F9 still toggles.
    StartEnabled = true,
    -- Key that turns every optimization on or off, as an Unreal key name. nil leaves it unbound.
    ToggleKey = "F9",
    -- Show "Performance mod ON/OFF" on screen when toggling.
    ShowMessages = true,
    MessageSeconds = 3,
    -- Logged at startup, to confirm the Engine.ini overrides took effect.
    ReportCVars = {
        "s.AsyncLoadingTimeLimit", "s.LevelStreamingActorsUpdateTimeLimit", "r.Streaming.PoolSize",
    },

    -- Distances are in Unreal units, 100 per meter.
    -- Objects closer than NearDistance keep their original tick rate.
    NearDistance = 3000,

    -- F9 tick interval by distance: { from distance, interval in seconds }, ascending.
    DistanceBands = {
        { 3000, 0.033 },  -- 30 m: 30 updates a second
        { 6000, 0.066 },  -- 60 m: 15
        { 12000, 0.15 },  -- 120 m: about 7
        { 25000, 0.5 },   -- 250 m: 2
    },

    -- Classes F9 manages, mapped to the longest interval they may get.
    -- From the F7 profile on 2026-12-01: ms saved per frame with ticking off, at a 15 ms baseline.
    ActorRules = {
    },
    ComponentRules = {
        ["ParticleSystemComponent"] = 0.5,        -- 5.3 ms, mostly ore node sparkles
        ["SkeletalMeshComponent"] = 0.5,          -- 3.3 ms
        ["WA_LootActorWidget_C"] = 0.5,           -- 2.0 ms
        ["RPGCharacterMovementComponent"] = 0.066, -- 1.9 ms, NPCs could fall through floors at long intervals
        ["PathFollowingComponent"] = 0.066,       -- 0.9 ms
        -- Added from the second F7 profile, with F9 on.
        ["BehaviorTreeComponent"] = 0.15,         -- 0.8 ms, AI decisions. Distant NPCs react a little later.
        ["TimelineComponent"] = 0.066,            -- 0.55 ms
        ["RotatingMovementComponent"] = 0.066,    -- 0.27 ms
    },

    -- Beyond distance (Unreal units), objects drawn within the last renderedWithin seconds tick every
    -- visibleInterval seconds, and the rest stop ticking until they are drawn again or come closer.
    -- Particles still cost 5.4 ms at 2 updates a second when all of them ticked, visible or not.
    StopTickBeyond = {
        -- 60 m, 10 updates a second while drawn, and always stopped beyond 200 m.
        ["ParticleSystemComponent"] = { distance = 6000, visibleInterval = 0.1, renderedWithin = 0.5, maxVisibleDistance = 20000 },
    },

    -- Co-op. Distance is measured to the nearest player, so a host does not slow down what a guest is next to.
    -- On a client (not the host), only these classes are throttled, because they change what this machine
    -- draws. Movement, behavior trees, timelines and skeletal meshes (animation notifies can hit) stay untouched there.
    -- They also use the distance to the local player, since only the local camera sees them.
    LocalOnlyClasses = {
        ["ParticleSystemComponent"] = true,
        ["WA_LootActorWidget_C"] = true,
    },
    -- With more than one player, the other players' pawns are searched for again every this many seconds.
    PlayerScanSeconds = 5,

    -- Work F9 may do per frame. A full pass over all objects spans many frames.
    FrameBudgetMs = 0.5,
    MaxActorsPerFrame = 25,
    MaxRescanPerFrame = 100,
    MaxRestorePerFrame = 200,
    -- Positions of actors that did not move are read again only every this many passes.
    StaticRecheckPasses = 8,
    -- Stopped objects are told to stay stopped again every this many passes.
    ReassertOffPasses = 4,
    -- Each managed class is searched again for newly streamed objects once per this many seconds.
    -- A scan costs 1 to 5 ms in one frame, so it runs rarely. Map changes rescan everything at once.
    RescanSeconds = 120,
    -- Frames longer than this are counted in the throttle log line.
    HitchMs = 10,

    -- F9 also turns on animation update rate optimization for skeletal meshes the player does not own,
    -- and stops posing them while they are off screen (montages and notifies still run).
    SkeletalMeshURO = true,
    VisibilityBasedAnimTickOption = 2, -- 0 Always+RefreshBones, 1 AlwaysTickPose, 2 OnlyTickMontagesWhenNotRendered, 3 OnlyTickPoseWhenRendered

    -- F9 also sets these engine switches that move work off the game thread. Engine defaults are 0 for all three.
    ThreadingCVars = {
        -- Slate.EnableGlobalInvalidation is left out. It saved 0.68 ms but froze widgets the mods add, so UI scale and the extra quest rows never redrew.
        "FX.BatchAsync",               -- batch particle worker tasks instead of one task each
        "FX.EarlyScheduleAsync",       -- start particle worker tasks earlier in the frame
        "tick.AllowAsyncTickDispatch", -- dispatch tick tasks from a worker thread
    },
    -- F9 also raises these streaming budgets, in ms per frame, to at least these values. A value already
    -- higher (from Engine.ini, say) is left alone. Higher loads new areas faster but costs frames while moving.
    -- The game ships 0.05 to 0.2.
    StreamingCVars = {
        { "s.AsyncLoadingTimeLimit", 1.5 },
        { "s.LevelStreamingActorsUpdateTimeLimit", 1.5 },
        { "s.PriorityAsyncLoadingExtraTime", 5.0 },
        { "s.PriorityLevelStreamingActorsUpdateExtraTime", 2.5 },
    },
    -- Frame cap F9 sets, nil for none. With VRR, set it a few FPS under the monitor's refresh rate
    -- (140 for 144 Hz), so frames stay inside the VRR range and the GPU has headroom. F9 off restores
    -- the game's own setting.
    FrameCap = nil,

    -- Optional GPU savings, off by default because they change how the game looks. nil, "balanced" or "performance".
    -- F9 sets the preset's engine settings and puts the game's own values back when it turns off.
    -- Meant for when the GPU is the limit (a full 4K GPU after the throttling above).
    GpuPreset = nil,
    -- Resolution scale in percent, nil for the game's own. With the game's FXAA this is a plain spatial upscale,
    -- so 80 looks softer than native. It is the biggest single GPU saving, roughly the pixel count (64% at 80).
    ScreenPercentage = nil,
    GpuPresets = {
        -- The project ships 0.0001 for the first three, so every tiny object is drawn into the depth pass and the
        -- sun shadow. These are the engine's own defaults. Little visible change.
        balanced = {
            { "r.MinScreenRadiusForCSMDepth", 0.01 },
            { "r.MinScreenRadiusForDepthPrepass", 0.03 },
            { "r.Shadow.RadiusThreshold", 0.03 },   -- the game ships 0.01, its Medium level 0.05
            { "r.ParticleLightQuality", 1 },        -- the game ships 2: lights from particles only without shadows
            { "r.SSR.Quality", 2 },                 -- the game ships 3
            { "r.TranslucencyLightingVolumeDim", 32 }, -- the game ships 64
            { "r.VolumetricFog.GridPixelSize", 16 },   -- the game ships 8, four times fewer fog cells
        },
        -- Everything in balanced, plus effects that are visible if you look for them.
        performance = {
            { "r.DistanceFieldAO", 0 },             -- softer contact shadows from the sky light
            { "r.Shadow.CSM.MaxCascades", 3 },      -- the game ships 10 (the level's own light setting still limits it)
            { "r.EmitterSpawnRateScale", 0.6 },     -- 40% fewer particles
            { "r.ViewDistanceScale", 0.8 },         -- the game ships 1.0, its High level 0.8
            { "r.MinScreenRadiusForLights", 0.03 }, -- the game ships 0.0001, small lights vanish at a distance
        },
    },

    -- The main menu and loading screens render a 3D scene (landscape, tessellated water, foliage, sky) and the
    -- game ships no frame cap, so the menu runs the GPU flat out. While one of these maps is up, MenuFrameCap
    -- caps the frame rate and MenuScreenPercentage lowers the resolution scale. Both are put back when the game
    -- map loads. nil means no cap, which is the default. Try 60 to cool the GPU in the menu.
    MenuFrameCap = nil,
    MenuScreenPercentage = nil,
    -- Only these maps get the cap. LoadIn and TransitionMap are loading screens and stay uncapped, because
    -- the streaming budgets below are per frame and a cap lowers how much loads per second.
    MenuMaps = { "/Game/Maps/Menus/PersistantMenu", "/Game/Maps/Menus/TitleScreen" },
    MenuCheckFrames = 30,

    -- Sun shadow cost, off by default. "game" changes nothing, "balanced" or "fast" lower it. Measured on 2026-12-02
    -- facing the island from the docks, in ms per frame at about 11 ms: shadow map size 1024 -1.1, shadow distance
    -- scale 0.6 -0.9, shadow radius threshold 0.05 -0.6, distance field AO off -0.2. Applied after GpuPreset, so
    -- these win when both set the same value. The engine ranks console values above the game's quality
    -- presets, so changing Shadow Quality in the options does not undo them. After F9 off the old values return,
    -- but the options menu can only change them again after a restart.
    ShadowPreset = "game",
    ShadowPresets = {
        balanced = {
            { "r.Shadow.RadiusThreshold", 0.03 },      -- the game ships 0.01
            { "r.MinScreenRadiusForCSMDepth", 0.01 },  -- the game ships 0.0001
            { "r.Shadow.DistanceScale", 0.8 },         -- the game ships 1.0
        },
        fast = {
            { "r.Shadow.MaxCSMResolution", 1024 },     -- the game ships 2048
            { "r.Shadow.DistanceScale", 0.6 },
            { "r.Shadow.RadiusThreshold", 0.05 },
            { "r.MinScreenRadiusForCSMDepth", 0.01 },
            { "r.DistanceFieldAO", 0 },
        },
    },

    -- A key press is acted on once within this many seconds, so the real key and the polled one do not both fire.
    HotkeyDedupeSeconds = 0.5,

    -- Which pawn the player controls is checked every this many frames (death swaps it for a ghost).
    PawnCheckFrames = 30,
    -- Ghost mode: false turns off the shadows of the light that follows the ghost.
    GhostLightShadows = false,
    -- Ghost mode full-screen fog strength, 0 to 1. nil leaves the game's value.
    GhostPostProcessWeight = nil,

    -- Runs Animation Blueprint updates on worker threads even when the Blueprint did not opt in.
    -- Can crash the game if an Animation Blueprint touches game state, so F9 sets it only when this is true.
    IncludeParallelAnim = false,
    RiskyCVars = {
        "a.ForceParallelAnimUpdate",
    },
}
