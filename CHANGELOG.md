# Changelog

## Unreleased

## 0.1.5-beta.3

- Installers: a game folder given with `--game` (Linux) or `-GameFolder` (Windows) that is not the game now stops the install or uninstall with nothing changed. Before, the scripts quietly searched Steam and used the game they found there.
- The zip puts the Linux scripts in a `linux/` folder, so the top level shows only `install.cmd` and `uninstall.cmd`. Linux: run `bash linux/install.sh`.
- The zip is reproducible (fixed file times, sorted entries). The README says how to rebuild `main.dll` and compare its hash with the release.
- SNMAS_QuestTracker: every tracked quest now gets a compass chalice and a zone map marker, not just the first 3, including quests ready for turn-in. A co-op client, which has few NPC actors, gets marker positions from the quest data and a saved list of NPC positions. Colors stay with the quest and are saved across restarts. The tracker now defaults to the game's own size (`TrackerScale = 1.0`).
- New mod SNMAS_PlayerMarkers, on by default: on the zone map every player's marker and name get a color of their own (pastel, so they differ from the quest colors), and your own marker is drawn larger over a white halo. Switch it off on the Mods page.
- New mod SNMAS_PetFix, on by default: in co-op, unequipping a Whistle now dismisses only the pet of the player who unequipped it. The game's own whistle code picked the first player on each machine, so one player's unequip (loadout change, drag and drop, equipping another item) dismissed every player's pet. Switch it off on the Mods page.
- Benchmark: while the Video settings page is closed, the mod no longer checks the Benchmark buttons or looks up the player 20 times a second (about 27 ms of game thread per second). Opening the page is noticed within half a second. Nothing else changes.
- Keys: with the native module loaded, the key polls of the mods (shared key binds, quest tracker scroll keys, loadout wheel and slot keys) are replaced by one native check per frame that calls a mod only when its key goes down or up. That saves about 40 ms per second of game thread time. Without the native module the mods poll as before. Gamepad keys are still polled.
- New mod SNMAS_SkipStartup, on by default: it presses Continue on the news popup (which holds the photosensitivity warning) when the game starts, by pressing the popup's own Continue button. Switch it off on the Mods page, or set `NewsPopup = false` in its `config.user.lua`.
- UI scale: now uses the shared SNMASCommon library like the other mods, so it needs the `shared` folder next to it (the zip includes it). It also reads `config.user.lua`.
- The zip carries the quest limit patch again. The installers install every part, with the patch switched off (`SNMAS_QuestLimit_P.pak.off`), and ask no question about it. `docs/INSTALL.txt` says what it changes and what to watch for. This replaces the 0.1.5-beta.2 note that the zip leaves it out.
- The Mods page switches every part of the pack, not only the Lua mods. It has rows for `SNMAS_Native` and for the quest limit patch (it renames `SNMAS_QuestLimit_P.pak` to `.pak.off` and back), and an "All mods off" button that switches every row off and keeps the Mods page on. A restart applies each change.
- Switch the patch, the native module and each mod on or off only on the Mods page in the title menu. The uninstallers remove the patch under either name.
- Quest tracker without the patch shows the game's 3 quests, with no extra entries and no extra map markers. A test covers it.
- Profiler overlay: lists the Lua callbacks that cost the most time per second (mod, file and line), read straight from the native module with no stats file. An older native module still works through the files. Nothing changes while the overlay is off.
- Performance mod: with the native module loaded, the per-frame throttle pass (which tick interval each tracked object gets) runs in native code instead of Lua. It picks the same intervals for the same objects and honours the same settings. The plan is to cut its cost from 0.35 to 0.49 ms per frame to about 0.02 to 0.06 ms, not yet measured in game. Without a new enough native module, or when its startup checks fail, the Lua pass runs as before. `NativeThrottle = false` in `config.user.lua` forces the Lua pass. F9 off restores everything either way.

## 0.1.5-beta.2

- The zip no longer includes the quest limit patch, so the game's own limit of 3 tracked quests applies. In co-op the patch may have caused quest markers to point at the wrong place. Uninstall the old version first, which removes the patch.
- Co-op: NPCs and health bars now keep the game's own rates on both the host and the guest, after a guest saw health bars update up to 2 seconds late. Solo play is unchanged.

## 0.1.5-beta.1

- Co-op (beta, please report how it plays): with F9 on, everything within 100 m of any player keeps full speed, and objects near another player update 30 times a second. This replaces 0.1.4's slowdown by distance to the host, which made the guest stutter. Not yet tested with a real guest.
- Performance: NPC health bars no longer keep a 60 times a second timer running forever after the first hit. With F9 on, each hit now updates the bar and its number once and stops the timer, so the red damage trail is gone (HealthBarSnap = false keeps the old trail at a slower 20 times a second, 5 on far NPCs, stopping about 3 seconds after the last hit).
- The mods no longer take keys the game uses.
  - UI scale: PageUp, PageDown and the reset key are unbound. PageUp and PageDown move the game's camera height again. The Options slider still works.
  - Benchmark: the start key is gone. Start it from the Video settings page. Escape or the shield's Cancel button stops a run. The waypoint record key for route authors stays unbound until you set `RecordKey` in its `config.lua`.
  - Performance: F9 stays the default. Set `ToggleKey` in its `config.lua` to another key, or to `false` for none. The key can also be changed in Esc > Options > Input.
- Performance: townspeople no longer walk in slow motion with F9 on. Their path following now runs every frame, and their AI is slowed by the distance to the NPC, not to the spot where it spawned.
- Performance (experimental, `NpcSim` in `SNMAS_Perf/Scripts/config.lua`, off by default): townspeople far from every player and out of sight walk their routes with the engine's movement update off. No measurable FPS gain in the test, so it stays off.
- The README lists the known co-op problems in 0.1.4.
- `docs/developer-notes.md` explains each problem the mods fix, with the fix to make in the game's own project.
- Linux: `install.sh` and `uninstall.sh` at the top of the zip find the game through Steam, install the mods and the quest pak, keep your `mods.txt` lines, and print the launch option. `INSTALL.txt` is generated from the scripts.
- The zip ships the native module, which runs the update check, with its license notices.
- The Mods page switches each mod with the game's own on/off checkbox.
- The Mods button reads "MODS (update recommended)" and a notice shows once per launch when GitHub lists a newer mod pack release. The native module fetches the release list with Windows' own HTTP client, so no console window opens. Set `update_check = 0` in `SNMAS_Native/native.cfg` to turn the check off.
- Quest tracker: each tracked quest keeps its own trophy and map marker color. Quests 1 to 3 use the game's red, orange and blue, 4 to 6 add green, purple and cyan, and 7 and up get darker colors, so extra quests no longer share one gold trophy and colors no longer change when other quests are accepted, finished or untracked. Map markers past the third now draw the trophy instead of a plain square.
- Loadout wheel: the loadout key rows in Esc > Options > Input show the loadout's name ("Loadout: Rogue") instead of "Loadout 1". A loadout with no name, a name that another loadout has, or a position with no loadout shows "Loadout 3". Your keys stay on their positions through a rename, a delete, a reorder and a restart.
- Loadout icon picker redesigned: shows only icons of items you carry, packed with no empty cells, with a side panel for the left and right hand items and OK, Use left hand icon, Use right hand icon and Cancel buttons. A hand icon follows your equipment. The loadout wheel binds G, B and the optional Shift+1 to 9 only when the game and other mods leave them free, and warns once otherwise. A hotkey whose loadout was deleted warns once and does nothing, and a hotkey that now points at another loadout after a deletion says so on its first press and switches on the next.

## 0.1.4

- The zip holds only `install.cmd`, `uninstall.cmd` and the `snmas-mods` folder, so Windows no longer shows two files named "install".

## 0.1.3

- The README says what the download contains and how to check it against `SHA256SUMS`.

## 0.1.2

- The installer and uninstaller say what they will change and wait for Enter before changing anything.

## 0.1.1

- `install.cmd` and `uninstall.cmd` run the installer with a double-click. Windows had blocked the PowerShell script from running directly.

## 0.1.0

- First release: Performance, Loadout scroll fix, Loadout wheel, UI scale, Quest tracker, Benchmark.
- Loadout slot keys have no default. Shift plus a number dodged and pressed the hotbar at the same time. Bind them in Options, Input.
- The UI scale row shows up in Options without a mod reload.
- The quest limit pak ships as a delta that the installer applies to the player's own game files.
