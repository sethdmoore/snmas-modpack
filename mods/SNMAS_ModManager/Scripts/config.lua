return {
    -- The Mods page lists these, in this order. Only mods the zip ships belong here.
    Mods = {
        { name = "SNMAS_Perf", text = "Lowers how often distant objects update. More FPS in busy places." },
        { name = "SNMAS_Diagnostics", text = "Off by default. Measures which objects slow the game down." },
        { name = "SNMAS_UIScale", text = "Interface scale for large monitors." },
        { name = "SNMAS_QuestTracker", text = "Track more quests at once." },
        { name = "SNMAS_LoadoutScroll", text = "Scroll the mouse wheel to switch loadouts." },
        { name = "SNMAS_LoadoutWheel", text = "Hold G for a wheel of loadouts, and pick an icon for each." },
        { name = "SNMAS_Benchmark", text = "Repeatable camera flyover that measures frame rate." },
    },
    -- Mods that are never listed, even if they appear in the table above.
    Hidden = { "SNMAS_TestDriver", "SNMAS_ModManager" },

    MenuButtonLabel = "MODS",
    BackLabel = "BACK",
    PageTitle = "MODS",
    RestartNote = "Restart the game to apply",

    -- Buttons are polled this often, in milliseconds, and the main menu is looked for this often, in seconds.
    PollMs = 33,
    MenuScanSeconds = 1,

    -- Settings row layout in slate units.
    RowMinWidth = 420,
    PageWidth = 760,
    ShowMessages = false,
}
