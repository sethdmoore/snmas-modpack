return {
    ShowMessages = false,

    -- Tint each player's map marker and name with a color of their own. The color comes from the player's rank among
    -- the players on the map by their game player id, so every machine picks the same color for the same player.
    PlayerColors = true,
    -- Pastel colors, so they cannot be taken for the saturated red, gold, blue, green, purple and cyan of quest markers.
    -- The marker shape differs too: players are arrows, quests are chalices.
    ColorHueStart = 15,
    ColorSaturation = 0.45,
    ColorValue = 1.0,

    -- Highlight your own marker: it is drawn larger, over a larger white copy of its shadow.
    HighlightOwn = true,
    OwnScale = 1.4,
    OwnShadowScale = 1.25,
    OwnShadowColor = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 },

    -- The halo behind your own marker fades between PulseMin and full opacity once per PulsePeriodSeconds. Only SNMAS_Native does it, in its frame
    -- step. Without it the halo stays steady.
    PulseGlow = true,
    PulsePeriodSeconds = 1.5,
    PulseMin = 0.4,

    -- Delay before styling, so the game's own marker update runs first.
    ApplyDelayMs = 50,
}
