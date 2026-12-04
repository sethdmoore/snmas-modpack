return {
    -- Input actions this mod registers. Both show up on the Input settings page and can be rebound there.
    -- The keys below are only the defaults. The game binds neither G nor B.
    WheelAction = "LoadoutWheel",
    WheelLabel = "Loadout Wheel",
    WheelDefaultKey = "G",
    PickerAction = "LoadoutIconPicker",
    PickerLabel = "Loadout Icon (wheel open)",
    PickerDefaultKey = "B",

    -- One action per loadout slot, "LoadoutSlot1" to "LoadoutSlot9", that switches to the loadout at that position.
    -- They show up on the Input settings page unbound, for the player to bind there. The action name stays the same
    -- whatever the loadouts are called, so a saved binding survives a rename, a delete and a reorder. Only the row
    -- label changes: SlotNamedLabel plus the loadout's name, cut to SlotLabelMax characters. A slot with no loadout,
    -- an unnamed loadout or a name that two loadouts share shows SlotLabel plus its position instead.
    -- SlotBindByDefault = true binds Shift plus the number row instead, which also drives the game's own Hotbar and
    -- Dodge, see docs/loadout-wheel.md.
    SlotAction = "LoadoutSlot",
    SlotLabel = "Loadout ",
    SlotNamedLabel = "Loadout: ",
    SlotLabelMax = 24,
    SlotKeys = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" },
    SlotBindByDefault = false,
    SlotDefaultShift = true,

    -- How often the bound keys are checked while the wheel is closed, and while it or the picker is open.
    PollMs = 40,
    OpenPollMs = 16,
    -- The bound keys are read again from the player's input mappings this often, to follow rebinding.
    KeyRefreshSeconds = 3,

    -- The Edit loadout icons row on the Gameplay page. While it is unchecked the picker key does nothing.
    EditIconsLabel = "Edit loadout icons",
    EditIconsDefault = true,

    -- Wheel layout in slate units, so it scales with the UI scale. Radius is the distance from the screen center to
    -- each slot, RingSize the diameter of the ring under them (the R hotbar's proportions), DeadZone the mouse
    -- distance from the center that still means "no loadout".
    WheelRadius = 200,
    WheelRingSize = 270,
    WheelIconSize = 56,
    WheelDeadZone = 40,
    WheelHoverScale = 1.18,
    LabelSize = 26,

    -- The loadout icon controls in the inventory's LOADOUTS box.
    PanelIconSize = 32,
    PanelFontSize = 14,
    PanelPollMs = 33,
    PanelRefreshSeconds = 0.5,

    -- Icon picker. The grid holds only the icons of items in the bag, packed from the first cell, one page at a time.
    PickerColumns = 8,
    PickerRows = 5,
    PickerIconSize = 64,
    PickerHandIconSize = 40,
    -- How often the open picker reads the bag again, to follow items moved, dropped, sold or equipped.
    PickerRefreshSeconds = 0.5,
    HandNote = { "A hand icon follows your equipment", "and updates when it changes." },

    -- Icon shown for a loadout with no icon chosen yet, cycled by loadout position.
    DefaultIcons = {
        "/Game/Textures/UI/Icons/Icon_IronSword.Icon_IronSword",
        "/Game/Textures/UI/Icons/Weapon_Staff_Elderwood.Weapon_Staff_Elderwood",
        "/Game/Textures/UI/Icons/Icon_Bow_Cobalt.Icon_Bow_Cobalt",
        "/Game/Textures/UI/Icons/Icon_Pickaxe_Copper.Icon_Pickaxe_Copper",
    },

    ShowMessages = true,
    MessageSeconds = 2,
}
