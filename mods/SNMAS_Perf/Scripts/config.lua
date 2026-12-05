return {
    -- Turn everything on at startup, as soon as the main menu exists. F9 still toggles.
    StartEnabled = true,
    -- Key that turns every optimization on or off, as an Unreal key name, for example "F9" or "Ctrl+F9".
    -- nil uses F9 when the game and the other SNMAS mods leave it free, and warns once per launch when they do not.
    -- A key set here is bound even when it clashes, with a warning. false turns the key off. The player can also
    -- rebind it in Esc > Options > Input.
    ToggleKey = nil,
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
    -- Actors tick the whole actor, so one rule covers all of its Blueprint Tick work. Names are the leaf classes,
    -- because FindAllOf may not return subclasses. AI controllers are left out: their location may not follow the pawn.
    -- Counts are tick-enabled instances in a full-world dump of 2026-12-02. Ticking profile costs are noisy at 0.3 ms.
    ActorRules = {
        ["BP_Plant_C"] = 0.25,                         -- 149 ticking, 0.6 to 36 ms in the F7 profiles
        ["BP_AI_NPC_C"] = 0.15,                        -- 57 of 304, BP_AI_Character Blueprint tick, 0.2 to 0.8 ms
        ["BP_AI_Boar_Elite_C"] = 0.15,
        ["BP_AI_Boar_King_C"] = 0.15,
        ["BP_AI_Crab_C"] = 0.15,
        ["BP_AI_Crab_Small_C"] = 0.15,
        ["BP_AI_Crab_Big_C"] = 0.15,
        ["BP_Goblin_C"] = 0.15,
        ["BP_Slime__C"] = 0.15,
        -- Interactable props that tick with no Blueprint tick event of their own.
        ["BP_StyleShop_Mirror_Wardrobe_C"] = 0.15,     -- 15, up to 1.4 ms
        ["BP_StyleShop_Barber_C"] = 0.15,
        ["BP_HitSwitch_C"] = 0.15,
        ["BP_HitSwitch_Crystal_C"] = 0.15,
        ["BP_Valve_Switch_C"] = 0.15,
        ["BP_FishingLeaderboard_C"] = 0.15,
        ["INT_Smelter_Bellows_C"] = 0.15,
        ["INT_SawmillBellows_C"] = 0.15,
        ["INT_CauldronBellows_C"] = 0.15,
        ["INT_SeedMaker_Crank_C"] = 0.15,
        ["INT_SawmillOut_C"] = 0.15,
        ["INT_CauldronOut_C"] = 0.15,
        ["INT_DefisheratorOut_C"] = 0.15,
        ["INT_SeedMakerOut_C"] = 0.15,
    },
    ComponentRules = {
        ["ParticleSystemComponent"] = 0.5,        -- 5.3 ms, mostly ore node sparkles
        ["SkeletalMeshComponent"] = 0.5,          -- 3.3 ms
        ["WA_LootActorWidget_C"] = 0.5,           -- 2.0 ms
        ["RPGCharacterMovementComponent"] = 0.066, -- 1.9 ms, NPCs could fall through floors at long intervals
        -- PathFollowingComponent is left out on purpose. The movement component drops the path request on each of
        -- its ticks, so path following must tick at least as often, or the NPC brakes between requests.
        -- Added from the second F7 profile, with F9 on.
        ["BehaviorTreeComponent"] = 0.15,         -- 0.8 ms, AI decisions. Distant NPCs react a little later.
        ["TimelineComponent"] = 0.066,            -- 0.55 ms
        ["RotatingMovementComponent"] = 0.066,    -- 0.27 ms
        ["CineCameraComponent"] = 0.15,           -- 88 on merchants, 0.6 to 0.9 ms. Only matters while one is the view target.
        ["C_Factions_OLD_C"] = 0.066,             -- 72 ticking Blueprint components, 0.4 to 1.0 ms
    },

    -- Beyond distance (Unreal units), objects drawn within the last renderedWithin seconds tick every
    -- visibleInterval seconds, and the rest stop ticking until they are drawn again or come closer.
    -- Particles still cost 5.4 ms at 2 updates a second when all of them ticked, visible or not.
    StopTickBeyond = {
        -- 60 m, 10 updates a second while drawn, and always stopped beyond 200 m.
        ["ParticleSystemComponent"] = { distance = 6000, visibleInterval = 0.1, renderedWithin = 0.5, maxVisibleDistance = 20000 },
    },

    -- NPC health bars. Each NPC has a WidgetComponent with a Widget_AI_Healthbar. In solo play FarWidgetTick slows the
    -- components like the other local-only classes. With another player in the game, on the host and on a guest, the
    -- components and the health bar changes below are left alone. A world-space widget redraws in its component's tick
    -- (UWidgetComponent::TickComponent, UMG/Private/Components/WidgetComponent.cpp:1113), so a slowed component showed
    -- a guest's health bar up to 2 s late. The profiles saved little from them, because UE only draws a widget that was seen
    -- in the last 0.5 s.
    FarWidgetTick = true,
    FarWidgetInterval = 0.5,
    -- The health bar widget runs a looping timer every 0.0166 s while its damage trail moves, whether it is drawn or not.
    -- Beyond HealthBarFarDistance the mod re-arms that timer at HealthBarTimerInterval and puts it back inside. The
    -- trail then moves more slowly on far NPCs only. Off by default until the live test shows the timer is safe to slow.
    HealthBarTimer = false,
    HealthBarFarDistance = 4000,
    HealthBarHysteresis = 500,
    HealthBarTimerInterval = 0.1,
    HealthBarGameInterval = 0.0166,

    -- The widget re-arms its 0.0166 s timer on every health change, and its own 3 s clear never fires, so the timer
    -- runs until the widget is destroyed. With this on, each health change re-sets the timer at HealthBarRate, and
    -- HealthBarIdleSeconds after the last change the timer is cleared. The damage trail eases about 3x slower at 0.05 s.
    -- A widget on an NPC farther than CoopNearDistance from every player gets HealthBarFarRate instead, and 0 means no
    -- timer, which leaves that bar showing its last value until the NPC's health changes again.
    HealthBarIdleClear = true,
    HealthBarRate = 0.05,
    HealthBarIdleSeconds = 3,
    HealthBarFarRate = 0.2,

    -- Snap mode, active only while F9 is on. Each health change clears the timer and sets the bar, the damage trail
    -- bar and the text once to their final values. There is no damage trail animation and no timer at all.
    -- HealthBarSnapDelayMs is how long after the event the values are written. false keeps the re-arm behavior above.
    HealthBarSnap = true,
    HealthBarSnapDelayMs = 30,

    -- Co-op. Distance is measured to the nearest player, so a host does not slow down what a guest is next to.
    -- On a client (not the host), only these classes are throttled, because they change what this machine
    -- draws. Movement, behavior trees, timelines and skeletal meshes (animation notifies can hit) stay untouched there.
    -- They also use the distance to the local player, since only the local camera sees them.
    LocalOnlyClasses = {
        ["ParticleSystemComponent"] = true,
        ["WA_LootActorWidget_C"] = true,
    },
    -- Co-op host, once another player is in the game. Everything within CoopNearDistance of ANY player ticks at the
    -- game's full rate, so replicated movement stays smooth for each player. Beyond that the usual distance bands
    -- apply, measured to the nearest player. An object that is near stays near until it is CoopHysteresis farther,
    -- so objects on the edge do not flip every pass. CoopMaxInterval, when set, also caps how long replicated
    -- classes wait beyond that radius. Skeletal meshes keep the game's animation settings in co-op.
    -- CoopThrottleReplicated = false throttles only LocalOnlyClasses (particles, loot widgets) and puts the rest back.
    -- It is false because slowing replicated actors on the host made a guest see health bars 0.5 to 2 s late. The
    -- distance and remote zone settings below apply only when this is true.
    CoopThrottleReplicated = false,
    CoopNearDistance = 10000,
    CoopHysteresis = 1000,
    CoopMaxInterval = nil,
    -- Remote zone, used only when CoopThrottleReplicated is true. Objects within CoopRemoteDistance of a remote player,
    -- and beyond the host's own CoopNearDistance,
    -- tick at this many per second instead of the NearTickRate cap. The game's own dedicated server default is a
    -- 30 Hz network tick, so guests already interpolate at that rate. nil turns the zone off, and then anything near
    -- any player keeps NearTickRate. Objects near the host's camera always keep NearTickRate.
    CoopRemoteTickRate = 30,
    CoopRemoteDistance = nil, -- nil means CoopNearDistance
    -- Classes that skip the zone and keep NearTickRate near a remote player.
    CoopRemoteExempt = {},
    -- Co-op host only, off by default. Lowers NetUpdateFrequency (network updates per second) of the NPC classes below by
    -- distance to the nearest player: { from distance in Unreal units, updates per second }. Near keeps the game's value
    -- if it is lower. Player pawns are never touched, and the game's values return when F9 turns off or co-op ends.
    NetUpdateByDistance = false,
    NetUpdateBands = { { 0, 53 }, { 10000, 10 }, { 25000, 2 } },
    NetUpdateClasses = { ["BP_AI_Character_C"] = true },
    NetScanSeconds = 30,
    NetActorsPerFrame = 20,
    -- The pause flag and the frame time are read every this many frames, since each read is an engine call.
    HousekeepingFrames = 4,
    -- Most ticks per second an object near a player may run, nil for no cap. UE4 ticks once per drawn frame, so this
    -- is done with a tick interval (1 / rate), and drawing stays uncapped. Farther bands never run faster than
    -- this. Applies in solo and co-op to the classes F9 manages. A player's own pawn, controller and parts are never touched.
    NearTickRate = 53,
    -- Objects looked at per frame while searching for new ones in co-op, so a search never costs a frame.
    CoopMaxRescanPerFrame = 25,
    -- The other players' pawns are looked up again every this many seconds, from the game's player list.
    PlayerScanSeconds = 2,
    -- If the player list has players whose pawn it cannot give, search all objects for them this often.
    ScanFallbackSeconds = 15,

    -- Work F9 may do per frame. A full pass over all objects spans many frames.
    FrameBudgetMs = 0.5,
    MaxActorsPerFrame = 25,
    -- The throttle pass runs in SNMAS_Native when that module is new enough and its checks pass at startup.
    -- false keeps the Lua pass.
    NativeThrottle = true,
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
    },
    -- Only while playing alone. It changes when ticks run, which co-op movement smoothing may not like, so it is
    -- put back to the game's value once a second player joins, and for a client.
    SoloOnlyCVars = {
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
    -- Whether a menu map is up is checked this often, in seconds.
    MenuCheckSeconds = 1,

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

    -- Which pawn the player controls is checked this often, in seconds (death swaps it for a ghost).
    PawnCheckSeconds = 1,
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

    -- NPC route simulation, off by default and active only while F9 is on. A townsperson that every player is
    -- farther from than NpcSimDistance and that was not drawn recently keeps its movement tick off while it walks
    -- to a task node. The mod places it along the game's own navmesh path at its walk speed. When the NPC stops
    -- qualifying (a player closer than NpcSimDistance - NpcSimHysteresis, drawn, combat, dialogue) movement
    -- returns at once, with no teleport. Tested in the game with no measurable FPS gain, so it stays off.
    NpcSim = false,
    NpcSimDistance = 5000,
    NpcSimHysteresis = 1000,
    -- Seconds between placements along the path.
    NpcSimStepSeconds = 0.5,
    -- Longest elapsed time one placement may cover, so a hitch does not make an NPC jump far.
    NpcSimMaxDelta = 2,
    -- Seconds an NPC counts as recently drawn.
    NpcSimRenderedSeconds = 2,
    -- NPCs are listed again every NpcSimScanSeconds and each is judged at most every NpcSimEvalSeconds, NpcSimPerFrame per frame.
    NpcSimScanSeconds = 10,
    NpcSimEvalSeconds = 1,
    NpcSimPerFrame = 8,
    -- Shorter walks than this (Unreal units left on the path) are left to the game.
    NpcSimMinRemaining = 400,
    NpcSimMinSpeed = 40,
    NpcSimSpeedScale = 1.0,
    -- Units added above the capsule's half height, so the NPC is never placed inside the floor.
    NpcSimLift = 3,
    -- How far the waypoint path following aims at may be from the replayed path before the MoveTo counts as replaced.
    NpcSimPathTolerance = 80,
    -- Seconds after an arrival before the NPC may be simulated again, so path following can finish the MoveTo.
    NpcSimHoldSeconds = 2,
    -- Turned off for the session when this many path reads in a row fail and none ever worked.
    NpcSimMaxFailures = 10,
    -- Values of the NPC's LifeState that mean not alive or not awake.
    NpcSimBadLifeStates = { [2] = true, [3] = true },
    -- A far, unseen NPC that stands still (idle path following, or not yet set up by the game) also loses its movement
    -- tick. Standing NPCs are judged every NpcSimStandStepSeconds. NpcSimStandMaxSpeed is the sideways speed in
    -- units per second below which an NPC counts as standing.
    NpcSimStanding = true,
    NpcSimStandStepSeconds = 1,
    NpcSimStandMaxSpeed = 5,
    -- While a file with this name exists in the mod folder the simulation is paused and every NPC is given back,
    -- for A/B measurements without a restart. false does not look for a file.
    NpcSimPauseFile = false,

    -- Experimental, off by default and active only while F9 is on. Townspeople (never the player's pawn) get
    -- MOVE_NavWalking as their land and ground mode, so they skip the per-step floor sweep. The mod does nothing on a
    -- machine that does not decide the AI. NPCs are checked every NpcNavWalkScanSeconds, so new spawns are covered.
    -- A file with the NpcNavWalkPauseFile name in the mod folder restores the original modes, for A/B runs.
    -- NpcNavWalkProbe logs how many NPCs stand on the navmesh.
    NpcNavWalk = false,
    NpcNavWalkScanSeconds = 5,
    NpcNavWalkPauseFile = false,
    NpcNavWalkProbe = false,
}
