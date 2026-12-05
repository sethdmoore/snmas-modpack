return {
    -- The Mods page lists these, in this order. Only mods the zip ships belong here.
    Mods = {
        { name = "SNMAS_Perf", text = "Lowers how often distant objects update. More FPS in busy places." },
        { name = "SNMAS_Diagnostics", text = "Off by default. Measures which objects slow the game down." },
        { name = "SNMAS_UIScale", text = "Interface scale for large monitors." },
        { name = "SNMAS_QuestTracker", text = "Track more quests at once." },
        { name = "SNMAS_LoadoutScroll", text = "Scroll the mouse wheel to switch loadouts." },
        { name = "SNMAS_LoadoutWheel", text = "Hold G for a wheel of loadouts, and pick an icon for each." },
        { name = "SNMAS_PetFix", text = "Co-op: unequipping a Whistle dismisses only your own pet." },
        { name = "SNMAS_PlayerMarkers", text = "Map: a color for each player, and your own marker larger." },
        { name = "SNMAS_SkipStartup", text = "Skips the news popup and its photosensitivity warning at startup." },
        { name = "SNMAS_Benchmark", text = "Repeatable camera flyover that measures frame rate." },
        -- A row with a file is listed only when mods.txt names the mod or the file exists, because a zip can ship without it.
        -- The file is relative to the Mods folder.
        { name = "SNMAS_Native", text = "Checks for mod pack updates. Switch it off to rule out native code.", file = "SNMAS_Native/dlls/main.dll" },
    },
    -- The quest limit pak is not a mod. Its row appears when the pak or its .off copy is in Content/Paks/~mods.
    QuestPak = {
        label = "Quest limit patch (more than 3 tracked quests)",
        text = "Off after install. See INSTALL.txt.",
    },
    -- Mods that are never listed, even if they appear in the table above.
    Hidden = { "SNMAS_TestDriver", "SNMAS_ModManager" },

    MenuButtonLabel = "MODS",
    BackLabel = "BACK",
    AllOffLabel = "ALL MODS OFF",
    -- The Mods page and this mod stay on, so the player can switch things back.
    PageTitle = "MODS",
    RestartNote = "Restart the game to apply",

    -- Once per launch, SNMAS_Native asks GitHub for the newest mod pack release (see native.cfg). Needs SNMAS_Native on in mods.txt.
    -- Set UpdateCheck to false to stop reading the result.
    UpdateCheck = true,
    UpdateCheckUrl = "https://api.github.com/repos/sethdmoore/snmas-modpack/releases?per_page=1",
    -- Keep Version in step with the VERSION file at the repo root. The build does not copy that file.
    Version = "0.1.4",
    UpdateCheckSeconds = 20,
    UpdateButtonLabel = "MODS (update recommended)",
    UpdateMessage = "Mod pack update %s is out. You have %s.",

    -- Buttons are polled this often, in milliseconds, and the main menu is looked for this often, in seconds.
    PollMs = 33,
    MenuScanSeconds = 1,

    -- Settings row layout in slate units.
    RowMinWidth = 420,
    PageWidth = 760,
    -- The update notice goes through the shared on-screen message helper, which stays silent when this is false.
    ShowMessages = true,
}
