# snmas-modpack

UE4SS Lua mods for [Swords 'n Magic and Stuff](https://store.steampowered.com/app/810040/Swords_n_Magic_and_Stuff/) (Unreal Engine 4.26).

## Mods

### Performance

About 2.5 times the frame rate. A busy area went from 60 FPS to 140 to 165 FPS (RTX 4080 SUPER, 4K). The game is limited by one CPU thread, not the graphics card, so the mod makes distant objects update less often and moves engine work onto other threads.

### Loadout scroll fix

Stops the mouse wheel from switching loadouts while a menu is open, so the wheel only scrolls the menu.

### Loadout wheel

A radial loadout wheel (hold `G`), and loadout icons in the inventory.

![Loadout wheel](docs/clips/loadoutwheel.webp)

### UI scale

Interface scale for large monitors, from a slider in Options, Video.

![UI scale slider](docs/clips/uiscale.webp)

### Quest tracker

Track more than 3 quests at once. Past 6, the tracker scrolls with `[` and `]`, which can be rebound in Options, Input.

![Six tracked quests](docs/clips/questtracker-6.webp)

![Scrolling tracker](docs/clips/questtracker-scroll.webp)

### Benchmark

A repeatable camera flyover that measures frame rate. It may show places you have not reached, so it asks first. Start it from the Video settings page. To also start it with a key, set `StartKey` in its `config.lua`.

### Mod manager

A Mods button in the title screen's main menu. It switches mods on and off, and the change applies after a restart. Not in a release yet, because it has not been tested in game.

### Diagnostics

Off by default. Measures which objects slow the game down. A developer tool, not in the release zip.

### Shared helpers

Helpers the mods share.

## Is this safe?

- The mods are plain-text Lua scripts. Every line is readable in `mods/`.
- The only program in the zip is UE4SS v4.0.0, the mod loader, unmodified from its [official release](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0). The installer refuses a copy whose sha256 differs.
- The installer is a readable PowerShell script, `windows/installer.ps1`. It downloads nothing. It changes only the game folder, plus the game's settings file if you say yes to the optional step.
- Each release has `SHA256SUMS` and its signature `SHA256SUMS.asc`, made with the same key that signs the commits here, which GitHub marks Verified. The public key is at https://github.com/sethdmoore.gpg.
- To check a download on Windows, run `Get-FileHash .\snmas-mods-<version>-with-ue4ss.zip` in PowerShell, and compare the hash with `SHA256SUMS`.

## Install on Windows

1. Download `snmas-mods-<version>-with-ue4ss.zip` from [Releases](https://github.com/sethdmoore/snmas-modpack/releases).
2. Extract the whole zip anywhere, for example Downloads. The installer finds the game itself.
3. Close the game. The installer stops without changing anything while the game runs.
4. Double-click `install.cmd`. If Windows shows "Windows protected your PC", click "More info", then "Run anyway".
5. It finds the game through Steam, or asks you to pick the game folder. Then start the game.

## Install on Linux

- Use the same zip as on Windows. `install.cmd` does not run on Linux, so follow `docs/INSTALL.txt` (it ships in the zip) to copy `snmas-mods/Win64` into the game's `SNM2020/Binaries/Win64`.
- In Steam, open the game's Properties and set the launch option to `WINEDLLOVERRIDES="dwmapi=n,b" %command%`.

## Turn a mod off

- Open `SNM2020/Binaries/Win64/ue4ss/Mods/mods.txt`.
- Change `SNMAS_Perf : 1` to `SNMAS_Perf : 0`, then restart the game.

## Uninstall

- Windows: close the game, then double-click `uninstall.cmd`. It undoes only what the install changed.
- Linux: see "Uninstall by hand" in `docs/INSTALL.txt`.

## Co-op

- The mods change only your own game, so each player can install different mods.
- Known problems in 0.1.4. Fixes are in progress.
  - The guest sees stutter while the host has the Performance mod on. The host can press F9 to turn it off while playing together.
  - The host's frame rate drops when the players are far apart. The host's PC runs the world around every player, on one CPU thread. Measured on the host (RTX 4080 SUPER, 4K): 104 to 121 FPS alone, 78 FPS with the guest 140 m away, 55 to 68 FPS at 200 m. Staying within about 100 m of each other helps.

## Develop

- `docs/developer-notes.md` explains each problem the mods fix, with the fix to make in the game's own project.
- `just lint test` checks syntax and runs the mods against mock game objects.
- `just verify` checks every game name the mods use against the installed game, and suggests close matches after a game update. Set `SNMAS_GAME_DIR` to the game folder that holds `SNM2020/`, and `REPAK` to a [repak](https://github.com/trumank/repak) binary if it is not on PATH.
- Each mod lists its game names in `Scripts/names.lua`. Code reads names from there, so one place holds every dependency.
- `just pak` builds the quest limit pak from your own game files. It never ships in the zip. `QUEST_PAK=1` ships a delta of it instead, which holds no game bytes. `installer.ps1` or `QuestPak/apply-quest-pak.py` rebuilds the pak from the player's own game pak and checks sha256 on both ends.
- `just dist` builds `dist/snmas-mods-<version>.zip`, with `install.cmd` and `uninstall.cmd` at the top, and the PowerShell scripts they run inside `snmas-mods/`. Add `UE4SS_ZIP=<UE4SS_v4.0.0.zip>` to bundle the UE4SS zip, `QUEST_PAK=1` to bundle the quest delta, and `MODS=SNMAS_Perf,SNMAS_LoadoutScroll` to ship only those mods.
- `just` lists every recipe. Windows without just: `build.cmd install` installs this checkout's mods, and `build.cmd native` builds the DLL with zig. `just windows-cmd` regenerates it, and `just lint` fails if it is stale.
- `mods/SNMAS_TestDriver` is dev-only and never ships. It runs scripted input and checks from `cmd.txt` for agents. Copy it into the game's `Mods/` by hand, then drive it with `tools/drive.sh`.
- `just install-dev` links the repo's mods and pak into the game, and `just uninstall-dev` removes the links. With `EnableAutoReloadingLuaMods = 1` in `UE4SS-settings.ini`, edits reload in game.

## License

- `SPDX-License-Identifier: 0BSD`, see `LICENSE`.
- The `with-ue4ss` zip bundles [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS), which is MIT licensed, as `UE4SS_v4.0.0.zip` with the official release's sha256 `251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45`. `UE4SS-LICENSE` ships next to it, as MIT requires. Check the zip with `Get-FileHash -Algorithm SHA256` on Windows or `sha256sum` on Linux. `build/package.sh` and `installer.ps1` both refuse a different hash.
- With `EnableAutoReloadingLuaMods = 1` in `UE4SS-settings.ini`, a mod reloads in game when its `Scripts` folder changes.
