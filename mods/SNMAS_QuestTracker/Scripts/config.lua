return {
    -- Quests shown in the on-screen tracker, 0 for all. The game has 3 entry widgets, and the mod adds the rest.
    -- Tracking more than 3 also needs SNMAS_QuestLimit_P.pak (pak/build.sh), which installs switched off. See INSTALL.txt.
    MaxTrackedQuests = 0,
    -- The gameplay tag a quest log entry carries while it is tracked.
    TrackedTag = "Quest.Tracked",

    -- Render scale for the on-screen quest tracker. 1.0 is the game's size.
    TrackerScale = 1.0,
    -- Point the tracker shrinks toward, 0 to 1 on each axis. { X = 1, Y = 0 } keeps the top right corner in place.
    TrackerPivot = { X = 1.0, Y = 0.0 },

    -- Entries shown before the tracker scrolls. The height comes from the entries' measured size.
    VisibleEntries = 6,
    ScrollbarThickness = 4,
    -- Line under the tracker. It shows the tracked count once more than 3 quests are tracked. The %d is the count.
    -- It copies the entries' text style, so it matches the objective lines.
    ShowTrackedCount = true,
    HintCountText = "%d tracked",
    -- Only used if the entries' text style cannot be found and the hint falls back to a plain text block.
    HintColor = { R = 1.0, G = 0.86, B = 0.45, A = 1.0 },
    -- Second measurement after a refresh, once wrapped text has its final height.
    MeasureDelayMs = 150,
    -- Keys that scroll the tracker during play, as Unreal key names. They appear as rebindable rows on the
    -- Options > Input page, and the page's choice wins once it is changed. The game binds neither bracket.
    ScrollUpAction = "QuestTrackerScrollUp",
    ScrollUpLabel = "Scroll quests up",
    ScrollUpKey = "LeftBracket",
    ScrollDownAction = "QuestTrackerScrollDown",
    ScrollDownLabel = "Scroll quests down",
    ScrollDownKey = "RightBracket",
    KeyPollMs = 50,
    -- How often the Input page's current binding is read.
    KeyRefreshSeconds = 3,
    -- How often the rows are retried until the Input page exists.
    InputRowRetryMs = 5000,
    ScrollStep = 64,

    -- How often the tracked quests are compared with what the tracker shows. Catches a quest log that fills late.
    WatchMs = 1000,

    -- Tint every tracked quest's trophy and zone map marker with its own color. The color follows the quest, so it
    -- does not change when other quests are accepted, finished or untracked. Quests 1 to 3 use the game's red,
    -- orange and blue, 4 to 6 add green, purple and cyan, and 7 and up use darker colors.
    QuestColors = true,
    -- Brightness, 0 to 1, of the colors for quest 7 and up.
    DarkColorValue = 0.6,

    -- Add a quest marker to the world map for every tracked quest, not just the first 3.
    ZoneMapMarkers = true,

    -- Give every tracked quest a compass chalice, as the game does for its first 3.
    CompassMarkers = true,
    -- A marker that has no position from the game gets one from the quest data and a saved list of NPC positions.
    -- This covers quests waiting for their turn-in and the NPCs a co-op client does not have.
    MarkerFallback = true,

    -- Delay before scaling a newly created tracker, so its own Construct runs first.
    ApplyDelayMs = 500,

    -- Write quest-probe-<time>.txt once the player's quest component exists. ProbeKeyCtrlF1 writes one on demand.
    ProbeOnStart = true,
    -- Set true to bind Ctrl+F1 to the probe. Off by default so no game key is taken.
    ProbeKeyCtrlF1 = nil,
}
