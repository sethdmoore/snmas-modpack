return {
    -- Camera speed in centimeters per second. 4000 is 40 m/s, fast enough to stress streaming.
    SpeedCmPerSec = 4000,
    -- Passes per route. A request can override it.
    Runs = 1,
    -- Frames in the high pass and these first seconds of the low pass are written to the file but left out of the statistics.
    WarmupSeconds = 0,
    HitchMs = 50,
    -- Sets t.MaxFPS 0 during the run and restores it after, so the frame cap does not hide gains.
    LiftFrameCap = true,
    -- RecordKey appends a waypoint to routes.txt for route authors, for example "End" or "Ctrl+F11". nil leaves it
    -- unbound. A key set here is bound even when it clashes, with a warning. false turns it off. The player can
    -- rebind it in Esc > Options > Input.
    RecordKey = nil,
    -- Route that the record key appends to.
    RecordRoute = "recorded",
    -- Terrain following. Each route flies once high, descends, then flies low on traced ground.
    Terrain = {
        stepCm = 400,
        clearanceCm = 250,
        lookSamples = 3,
        smoothing = 0.35,
        wallLookCm = 1600,
        wallLiftCm = 600,
        wallPasses = 4,
        highClearanceCm = 4000,
        highPitchDeg = -30,
        descendFraction = 0.2,
        closedCm = 300,
        -- Height of the sea surface in world centimeters, from the ocean fishing spots. nil leaves the traced ground alone.
        seaLevelCm = -3381,
        traceTopCm = 20000,
        traceDepthCm = 20000,
    },
    -- Hide the world behind the game's loading screen while the flyover runs. The scene still renders underneath.
    -- The setting row changes this and the choice is kept in state.txt.
    Shield = true,
    ShieldZOrder = 900,
    -- Seconds the confirm stays open after the spoiler warning.
    ConfirmSeconds = 30,
    ProgressSeconds = 2,
    SettingsPageClass = "/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C",
    ButtonClass = "/Game/UI/OptionsMenu/StyledAutoSettings/StyledRadioButton.StyledRadioButton_C",
    SettingsRows = true,
    -- Routes a run flies from the Video settings row, in order. nil runs every route in routes.txt.
    Routes = nil,
    -- The camera height above the player's capsule center for the starter routes, about 3 m above the ground.
    StarterHeightCm = 300,
    StarterRingRadiusCm = 6000,
    StarterLowPassLengthCm = 30000,
    StarterPitchDeg = -8,
    PollMs = 50,
    -- The settings page is checked for visibility once per this many polls, so opening it is noticed within PollMs times this.
    ProbePolls = 10,
    ShowMessages = true,
    MessageSeconds = 6,
}
