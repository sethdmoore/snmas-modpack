# Loadout wheel

A radial wheel for loadouts, in the style of the R hotbar. Hold the wheel key, aim at a loadout and release to switch to it. Each loadout shows an icon the player picks.

## How loadouts work in the game

Read from the cooked Blueprints (build 1.10.2.1). Function parameters come from each function's serialized properties.

- `C_PlayerComponent` sits on the player controller, as the component `C_PlayerComponent`.
- It holds an array of `Struct_Loadouts`. Each entry has:
  - `LoadoutName` (Name), unique per character through `CheckForDuplicateLoadoutName`
  - `Loadout`, an array of `ST_PlayerInventoryItem`
  - `Active?` (Bool) and `Style`
- The count is dynamic: `GetLoadoutCount()`, `AddLoadout(LoadoutName)`, `DeleteCurrentLoadout()`.
- `GetCurrentLoadout(out CurrentLoadout, out Index)` reads the active one.
- `ChangeLoadout(NewLoadoutIndex)` switches to a loadout. It does the whole switch itself:
  - `UnequipLoadout`, `InitEquip`, `InitWardrobe`
  - `GetPlayerHUD().ShowLoadoutSwap(Name)` for the popup
  - `RefreshAll`, `SaveLoadouts`, `SaveInventory`
- `BP_PlayerController.CycleLoadout(Forward)` drives the LoadoutSwap (X) and LoadoutReverse (Z) actions.
- `RenameLoadout(NewName)` and `SetCurrentLoadout(LoadoutIndex)` exist too. `SetCurrentLoadout` only stores the index and saves.

## How the R hotbar works

- **Opening:** `BP_PlayerController.HoldPressHotslots` and `HandleHotslotInput`, through `BP_HUD.ToggleHotslots()`. The HUD then calls `ManageCursor_HotSlots(NewParam, InWidgetToFocus)` for the input mode and cursor.
- **The widget:** `WBP_HotSlots` (`UI/UI/Player/WBP_HotSlots`).
  - `SetNumSlots(Segments)` sets the segment count on the ring material (`M_RadialHotbar` through `SetScalarParameterValue`).
  - `InitSlots()` clears the icon canvas, creates one `WBP_HotSlot_Icon` per slot, places them with `SetRenderTranslation`, and fills them from the player component's hotbar.
  - `Tick` centers the mouse, turns its direction into a slot with `DirToSlotIndex`, and highlights it with `SetActiveIndex(Index)`, storing `CurrentHotSlotIndex`.
  - `Toggle(out Result)` opens and closes it.
  - `MainHandClick` and `OffHandClick` use the hovered hotbar item. The player controller only routes clicks to the HUD's own instance.
- **One slot icon:** `WBP_HotSlot_Icon` provides `SetIcon(Item)`, `ClearIcon()`, `SetScaleUp(ScaleUp?)` and `SetInputLabel(InputLabel)`. The item picture is the `Icon` Image.

## Icons

- 901 textures sit under `/Game/Textures/UI/Icons`, plus subfolders: ClothingIcons, Foods, SystemIcons, StatusIcons, StatIcons, Potions and Buffs.
- `Scripts/icons.lua` is generated from the pak listing by `tools/gen_icons.py`. It groups the textures by category.
- An icon is drawn with `Image.SetBrushFromTexture(Texture2D)`.

## Settings

- **Gameplay page:** gets an "Edit loadout icons" checkbox row. Unchecked, the picker key does nothing. The state is saved in `loadout-icons.txt` as a `#editicons` line. Rows are added the same way as the UI Scale row:
  - The settings UI builds its pages once.
  - `SettingRow` has the `Label` variable and the `LabelText` TextBlock.
  - Rows are inserted by reordering the children.
- **Input page:** shows a "Loadout Wheel" rebind row. It's an `InputRow_C` holding a `StyledActionMapping_C` (AutoSettings), set to the action `LoadoutWheel`.
  - The mod registers that action at startup with `InputSettings.AddActionMapping`, using the default key from config.
  - AutoSettings stores a rebind in Input.ini like any other action.

## Design

- **Opening:** the mod polls the keys mapped to `LoadoutWheel` with `PlayerController.IsInputKeyDown`. It polls every 40 ms while closed and every frame while open. It never scans objects.
- **The wheel:** plain widgets (one bordered picture per loadout on a circle) in a small host widget. The game's `WBP_HotSlots` is not used, because it refills its slots from the item hotbar and recentres the mouse itself. Hover comes from the mouse angle around the screen center, in slate units, so it follows the UI scale.
  - Input mode: cursor shown, camera look ignored, mouse centered on open. The HUD's `ManageCursor_HotSlots` is not called.
  - Each slot picture gets the loadout's icon texture.
  - A centered text shows the hovered loadout's name.
- **Selecting:** on release, the wheel reads the mouse direction, closes, and calls `ChangeLoadout(index)` unless it is already the current loadout.
- **The icon picker:**
  - While the wheel is open, the picker key opens a grid of icon buttons over the wheel for the hovered loadout.
  - It has category tabs and page buttons. Clicking an icon assigns it, and the close button or the picker key closes the grid.
  - The wheel stays open while the picker is open.
- **Storage:** icon choices go in `loadout-icons.txt` in the mod folder, keyed by `CharacterName` (from the game instance) and loadout name. Nothing is written to the game save.
- **Multiplayer:** `ChangeLoadout` is the same function the X key reaches, so equipment changes follow the game's own replication.

## Loadout slot keys

- `LoadoutSlot1` to `LoadoutSlot9` switch to the loadout at that position. They start unbound. Each shows on the Input page as "Loadout 1" to "Loadout 9", through the game's own rebind control, where the player picks a key. `SlotBindByDefault = true` in `config.lua` binds Shift+1 to Shift+9 instead.
- The mod polls the keys, so it also sees the test driver's fake keys. A key press counts once, and Shift, Ctrl and Alt must match the binding exactly.
- A slot with no loadout, or the loadout that is already active, does nothing.
- Conflicts in `DefaultInput.ini`: the number keys are the game's `Hotbar 1` to `Hotbar 9` with no modifier set, and Unreal treats an unset modifier as "any", so Shift+1 also presses Hotbar 1. `LeftShift` is also the game's `Dodge`, so pressing Shift dodges. That is why the slots start unbound. Nothing else in the file uses Shift, Ctrl or Alt with 1 to 9.
- To check in game: the rebind control keeps the Shift modifier when it is rebound.
