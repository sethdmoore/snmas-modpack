return {
    -- Quests shown in the on-screen tracker, 0 for all. The game has 3 entry widgets, and the mod adds the rest.
    -- Tracking more than 3 also needs SNMAS_QuestLimit_P.pak (pak/build.sh).
    MaxTrackedQuests = 0,
    -- The gameplay tag a quest log entry carries while it is tracked.
    TrackedTag = "Quest.Tracked",

    -- Render scale for the on-screen quest tracker. 1.0 is the game's size.
    TrackerScale = 0.85,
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

    -- Delay before scaling a newly created tracker, so its own Construct runs first.
    ApplyDelayMs = 500,

    -- Write quest-probe-<time>.txt once the player's quest component exists. Ctrl+F1 writes one on demand.
    ProbeOnStart = true,
}
