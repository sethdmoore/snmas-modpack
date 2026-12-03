return {
    PollMs = 100,
    -- A key tap holds the fake key down this long.
    TapMs = 200,
    ShowMessages = false,
    LoadTimer = true,
    SampleSeconds = 20,
    -- Per-second frame stats (count, frames over 10 ms, worst) for this long after possession.
    FrameSeconds = 90,
    -- Off by default. The real fix lives in SNMAS_Perf, this only tests the idea.
    -- Logs streaming level state changes with distances for FrameSeconds after possession. Read-only.
    LevelWatch = false,
    LevelSampleActors = 20,
    LoadWindow = false,
    -- Experiment: precompile cached PSOs fast on the title screen, in the background once in the world.
    PsoBatch = false,
    LoadWindowCVars = {
        { "s.AsyncLoadingUseFullTimeLimit", 1 },
        { "s.AsyncLoadingTimeLimit", 30 },
        { "s.PriorityAsyncLoadingExtraTime", 30 },
        { "s.LevelStreamingActorsUpdateTimeLimit", 20 },
        { "s.PriorityLevelStreamingActorsUpdateExtraTime", 20 },
        { "t.MaxFPS", 0 },
    },
}
