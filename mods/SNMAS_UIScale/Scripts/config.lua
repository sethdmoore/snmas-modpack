return {
    -- Multiplier on the game's DPI scale (UserInterfaceSettings ApplicationScale). 1.0 is the game's size.
    -- A scale chosen in game with the keys below is saved and wins over this value.
    Scale = 0.8,
    Step = 0.05,
    -- Menus such as the bank overflow above about 110%.
    MinScale = 0.4,
    MaxScale = 1.15,

    -- A "UI Scale" slider on the game's Video settings page, with the same range and step.
    SettingsSlider = true,
    -- How often to look again for the settings page class until the game has loaded it, with no limit.
    SettingsPageRetryMs = 3000,
    SettingLabel = "UI Scale",
    SettingsPageClass = "/Game/UI/OptionsMenu/Pages/VideoSettingsPage.VideoSettingsPage_C",
    SliderClass = "/Game/UI/OptionsMenu/StyledAutoSettings/SettingControls/StyledSliderSetting.StyledSliderSetting_C",
    SliderPollMs = 150,
    -- Logs our settings row next to a native slider row, to compare their layout.
    DebugDumpSettings = true,

    -- Hotkeys, for example "PAGE_UP". Unbound by default because the game uses many keys. A key that clashes with the game or another SNMAS mod is still bound, with a warning. They also appear in Esc > Options > Input.
    KeyBigger = nil,
    KeySmaller = nil,
    KeyReset = nil,

    ShowMessages = true,
    MessageSeconds = 2,

    -- If the UI does not resize on its own, re-apply the current resolution to force a layout pass.
    RefreshIfUnchanged = true,

    -- Keep HUD parts at their screen edges at any scale. The game anchors them to the top-left corner.
    FixHudAnchors = true,

    -- HUD parts stretched to the screen with margins that should keep their size at the game's own scale.
    FixedSizeWidgets = { WBP_HotSlots = true },
    -- Logs the player HUD's canvas layout before the anchor fix, and the parts matching DumpFilter after each step.
    DebugDumpHud = true,
    DumpFilter = "PlayerBar",
}
