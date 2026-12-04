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
  - While the wheel is open, the picker key opens it for the hovered loadout. The inventory's Change icon button opens it for the active loadout.
  - The grid shows only icons of items in the player's bag now, plus the items in the hands. It is packed from the first cell, one page at a time, and an icon whose texture does not load is left out before the grid is filled. Nothing from the full icon folder is offered, so no unseen item shows.
  - A side panel shows the left and right hand item, with icon and name, or "Empty". Its text says a hand icon follows the equipment and updates when it changes.
  - The bottom row has OK, Use left hand icon, Use right hand icon and Cancel, all the game's `UI_Button_C`. A click on an icon or a hand button only selects. OK saves the selection, Cancel drops it.
  - A choice is a texture path, `hand:left` or `hand:right`. A loadout with no choice follows its left hand. An empty hand shows the default icon.
  - The active loadout's hands come from the bag items that carry a hand slot tag. Other loadouts use the items stored in the loadout.
  - The picker keeps icon paths, a loadout name and widgets, never an inventory item. While open it reads the bag again every `PickerRefreshSeconds`, and rebuilds the list and the panel when the items or the hands changed. It closes with a message if its loadout was deleted or renamed, and OK saves nothing then.
  - The wheel stays open while the picker is open.
- **Storage:** icon choices go in `loadout-icons.txt` in the mod folder, keyed by `CharacterName` (from the game instance) and loadout name. Nothing is written to the game save.
- **Multiplayer:** `ChangeLoadout` is the same function the X key reaches, so equipment changes follow the game's own replication.

## Loadout slot keys

- `LoadoutSlot1` to `LoadoutSlot9` switch to the loadout at that position. They start unbound. Each shows on the Input page through the game's own rebind control, where the player picks a key. The row label is the loadout's name, for example "Loadout: Rogue". `SlotBindByDefault = true` in `config.lua` binds Shift+1 to Shift+9 instead.
- Row labels: the label is a separate text on the Input row (`InputRow_C.Label` and its `LabelText`), and the rebind control gets the action name apart from it. So the action stays `LoadoutSlot<n>` and only the label follows the loadout at position n. Input.ini keys bindings by action name, so a binding survives a rename, a delete, a reorder and a restart with no migration. The bindings belong to positions, not to loadout names. After a reorder the key at position 2 opens whatever is second, and its row says so.
  - The mod reads the names every `KeyRefreshSeconds` while the wheel is closed, and rewrites the labels of the rows on a live Input page when they change.
  - An unnamed loadout, a name that another loadout shares (compared without case), and a position with no loadout show "Loadout <n>". A name longer than `SlotLabelMax` characters is cut and ends in "...". Control characters become spaces.
  - A name never enters an action name or Input.ini, so characters that Unreal action names reject do no harm.
- The mod polls the keys, so it also sees the test driver's fake keys. A key press counts once, and Shift, Ctrl and Alt must match the binding exactly.
- A slot with no loadout, or the loadout that is already active, does nothing.
- Conflicts in `DefaultInput.ini`: the number keys are the game's `Hotbar 1` to `Hotbar 9` with no modifier set, and Unreal treats an unset modifier as "any", so Shift+1 also presses Hotbar 1. `LeftShift` is also the game's `Dodge`, so pressing Shift dodges. That is why the slots start unbound. Nothing else in the file uses Shift, Ctrl or Alt with 1 to 9.
- To check in game: the rebind control keeps the Shift modifier when it is rebound.
- Deleted loadouts: the game deletes a loadout in the inventory and the loadouts after it move up, so a slot key past the new count has nothing to switch to. The mod saves the loadout count last seen in `loadout-icons.txt` as a `#loadouts` line per character. When the count drops, each key that lost its loadout does nothing, and its first press shows one warning in the top notification bar that names the key and says its loadout was deleted. A key that never had a loadout stays silent. A key below the new count may now point at another loadout. The mod saves the name each slot key last pointed to as `#slotname` lines. After a deletion, the first press of such a key shows "Hotkey Shift+3 now opens <new name>. <old name> was deleted. Press again to switch." and does not switch. The next press switches. When the old name still exists on another key, the message says it moved to another key. A rename keeps the count, so the key switches silently and the new name is saved.
- Key conflicts: the mod keeps its action names (`LoadoutWheel`, `LoadoutIconPicker`, `LoadoutSlot1` to `9`), so saved bindings keep working. At start it calls `C.Keys.Claim` with `external = true` for each default key (G, B, and Shift+1 to 9 when `SlotBindByDefault` is true). A default is bound only if the game and the other SNMAS mods leave it free. Otherwise the key stays unbound and the player sees "Warning: <label> is unbound. Bind it in Esc > Options > Input". The Input rows are added either way.
