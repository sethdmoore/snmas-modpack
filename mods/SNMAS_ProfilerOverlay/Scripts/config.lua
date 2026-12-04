return {
    -- Key that shows and hides the overlay, for example "F10" or "Ctrl+F10". Unbound by default because the game and
    -- the other SNMAS mods use many keys. The player can also bind it in Esc > Options > Input.
    ToggleKey = nil,
    -- Show the overlay as soon as the mod loads. For development, the key is the normal way.
    ShowOnStart = false,

    -- TopLeft, TopRight, BottomLeft or BottomRight.
    Corner = "TopLeft",
    Margin = { X = 12, Y = 12 },
    -- Above the game's HUD, below the on-screen messages (1000) and the Mods page (100).
    ZOrder = 90,
    BackgroundColor = { R = 0.02, G = 0.02, B = 0.02, A = 0.6 },
    TextColor = { R = 0.95, G = 0.95, B = 0.9, A = 1.0 },
    WarnColor = { R = 1.0, G = 0.75, B = 0.3, A = 1.0 },
    FontSize = 14,
    Padding = 8,

    -- How often the overlay reads the native stats and redraws.
    UpdateMs = 1000,
    -- Rows of the cost table, at most 8 because SNMAS_Native writes the top 8.
    Rows = 8,
    -- Longest name shown. A longer name keeps its end.
    NameChars = 38,
    -- The overlay shows a notice when the stats have not changed for this many updates.
    StaleUpdates = 3,
    -- Rows of the Lua callback table, at most 8 because SNMAS_Native sends the top 8.
    LoopRows = 5,

    -- Count the NPCs that tick and that were drawn recently. FindAllOf makes a Lua table per object, so a cap keeps the
    -- cost bounded. The overlay's own cost is shown.
    NpcCounts = true,
    NpcClasses = { ["BP_AI_Character_C"] = true },
    MaxNpcScan = 400,
    -- An NPC counts as visible when it rendered within this many seconds.
    VisibleWithin = 0.5,
}
