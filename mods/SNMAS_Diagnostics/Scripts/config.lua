return {
    -- Show test progress and the ghost effect state on screen.
    ShowMessages = true,
    MessageSeconds = 3,

    -- Set true to bind F3 to F8, with a warning for each key the game or another mod also uses. Off by default because the game uses function keys. The TestDriver's fake keys
    -- work either way, and a real key is ignored while this is off.
    Hotkeys = false,

    -- A key press is acted on once within this many seconds, so the real key and the polled one do not both fire.
    HotkeyDedupeSeconds = 0.5,

    -- Growth probe. Every GrowthProbeSeconds it logs how many objects of these classes exist, how many NPC health
    -- bars have their looping timer running, the number of tracked objects per SNMAS_Perf class that changed, and the
    -- game clock. It finds what grows while FPS drifts. A dev tool: on here and in no other mod.
    GrowthProbe = true,
    GrowthProbeSeconds = 60,
    GrowthProbeClasses = {
        ["Widget_AI_Healthbar_C"] = true, ["WidgetComponent"] = true, ["TimelineComponent"] = true,
        ["MaterialInstanceDynamic"] = true, ["BP_PlayerController_C"] = true, ["BP_PlayerCharacter_C"] = true,
        ["BP_AI_NPC_C"] = true,
    },
    -- The NewTimeManager_C variable read for the clock in the probe line.
    ProbeTimeProperty = "Time",

    -- F8 dump counts actors closer than this (Unreal units, 100 per meter) as near the player.
    NearDistance = 3000,

    -- F6 A/B tester: { cvar, test value }. Candidates already at the test value are skipped.
    ABCandidates = {
        { "mod:ghostFog", 1 },                     -- cost of the ghost full-screen fog effect
        { "mod:hideWidgets", 1 },                  -- cost of NPC health bars and nameplates on screen
        { "mod:paused", 1 },                       -- SNMAS_Perf's own per-frame cost
        -- Draw call and submission candidates. Run with the camera still, facing the busy view.
        { "r.HZBOcclusion", 0 },                   -- worse when off means occlusion culling is removing hidden objects
        { "r.AllowOcclusionQueries", 0 },
        { "r.Shadow.CSM.MaxCascades", 3 },         -- Epic Shadow Quality sets 10. 2026-12-02: no gain, the sun's own cascade count is lower
        { "r.MinScreenRadiusForCSMDepth", 0.01 },  -- ships 0.0001
        { "r.MinScreenRadiusForDepthPrepass", 0.03 }, -- ships 0.0001
        { "r.Shadow.RadiusThreshold", 0.05 },      -- ships 0.01
        { "r.Shadow.DistanceScale", 0.6 },         -- ships 1.0
        { "r.ViewDistanceScale", 0.7 },            -- ships 1.0
        { "r.StaticMeshLODDistanceScale", 2 },     -- lower detail sooner
        { "r.DistanceFieldShadowing", 0 },
        { "r.DistanceFieldAO", 0 },
        { "r.RHICmdBalanceParallelLists", 1 },
        { "r.OcclusionCullParallelPrimFetch", 1 },
        { "r.Shadow.MaxCSMResolution", 1024 },     -- ships 2048
        { "r.Shadow.OcclusionCullCascadedShadowMaps", 1 }, -- skips shadow casters hidden from the sun's view
        { "r.Shadow.FarShadowStaticMeshLODBias", 2 },      -- lower detail static meshes in distant cascades
        { "r.SSGI.Enable", 1 },                    -- cost of screen space global illumination, a look change, not a speedup
    },
    -- Tested 2026-12-01 with no gain: a.ForceParallelAnimUpdate (+0.17 ms), net.UseAdaptiveNetUpdateFrequency
    -- (+0.17 ms, solo), tick.DoAsyncEndOfFrameTasks (+0.16 ms). Widget.UseParallelAnimation is already 1.
    ABRounds = 3,

    -- Weather. ABWeather: set this weather (Clear, Rainy, Stormy, Snowy or Blizzard) for the F6 test so runs are
    -- comparable, and put the original back after. nil leaves it alone. The tsv names the weather it ran in.
    ABWeather = nil,
    -- F5 weather sweep: frame time in each of these, camera still. WeatherSettleFrames lets the effects spawn.
    WeatherSweep = { "Clear", "Rainy", "Stormy", "Snowy", "Blizzard" },
    WeatherSettleFrames = 300,
    WeatherRounds = 3,

    -- F3 time of day sweep: frame time at each hour in TimeSweepHours, weather pinned to Clear, camera still.
    -- TimeProperty is the NewTimeManager_C variable that holds the clock, nil until found. TimeUnitsPerHour is how
    -- far one hour moves it (1 if it counts hours, 60 if minutes). The hours rise, so the clock never passes
    -- midnight, and the original time is put back at the end.
    TimeProperty = nil,
    TimeUnitsPerHour = 1,
    TimeSweepHours = { 6, 9, 12, 15, 18.5, 22 },

    -- F7 A/B profiler.
    ProfileFrames = 120,
    SettleFrames = 20,
    MaxCandidates = 12,

    -- Never throttled or disabled. Matched against the class short name with string.find.
    ProtectedPatterns = {
        "PlayerController", "PlayerState", "PlayerCameraManager", "GameMode", "GameState",
        "HUD", "WorldSettings", "GameSession", "GameNetworkManager", "Brush", "LevelScriptActor",
    },
}
