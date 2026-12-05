# snmas-modpack

Mods for [Swords 'n Magic and Stuff](https://store.steampowered.com/app/810040/Swords_n_Magic_and_Stuff/) (Unreal Engine 4.26). They are UE4SS Lua scripts plus one native Windows DLL, `SNMAS_Native`, written in C. All of it is readable source in this repo.

## Mods

### Performance

About 2.5 times the frame rate. A busy area went from 60 FPS to 140 to 165 FPS (RTX 4080 SUPER, 4K). The game is limited by one CPU thread, not the graphics card, so the mod makes distant objects update less often and moves engine work onto other threads.

### Mouse wheel binding conflict fix

- While a menu is open (the game shows the mouse cursor, as in the journal, inventory, bank and settings), the mouse wheel scrolls it.
- Your own mouse wheel bindings pause meanwhile, wheel up and wheel down both. They come back when the menu closes.

### Loadout wheel

A radial loadout wheel (hold `G`), and loadout icons in the inventory.

The icon choices are spoiler free. They show only icons of items in your inventory.

![Loadout wheel](docs/clips/loadoutwheel.webp)

### UI scale

Interface scale for large monitors, from a slider in Options, Video.

- The slider runs from 40% to 115% (`MinScale` and `MaxScale` in its `config.lua`).
- The cap is 115% because menus such as the bank overflow the screen at about 110% and above, and the game's interface is already too large at 4K.
- Editing `config.lua` passes these limits. Menus may then not fit on screen.

![UI scale slider](docs/clips/uiscale.webp)

### Quest tracker

Track more than 3 quests at once. Past 6, the tracker scrolls with `[` and `]` by default. Rebind them in Options, Input.

- Tracking more than 3 needs the quest limit patch, an optional file that installs switched off. Switch it on in the Mods page. `INSTALL.txt` says what it changes.
- Without the patch, the tracker shows the game's 3 quests, with the quest colors and the scrolling ready for more.

![Six tracked quests](docs/clips/questtracker-6.webp)

![Scrolling tracker](docs/clips/questtracker-scroll.webp)

### Benchmark

A repeatable camera flyover that measures frame rate. It may show places you have not reached, so it asks first. Start it from the Video settings page. Escape cancels a run.

### Mod manager

A Mods button in the title screen's main menu. It switches every part of the pack on and off, and the change applies after a restart. Not in a release yet, because it has not been tested in game.

- The installers install everything, with the quest limit patch switched off. This page is the only place to switch parts on or off.
- One row for each mod, one for `SNMAS_Native` (the update check), and one for the quest limit patch when its file is installed.
- The quest limit patch row renames `SNMAS_QuestLimit_P.pak` to `SNMAS_QuestLimit_P.pak.off` and back.
- "All mods off" switches every row off, the patch included, and keeps the Mods page itself on so you can switch rows back.
- If the game misbehaves, press "All mods off", restart, and see whether it still does.

### Diagnostics

Ships in the zip, off by default. Measures which objects slow the game down. A developer tool. To use it, set `SNMAS_Diagnostics : 1` in `mods.txt`.

### Shared helpers

Helpers the mods share.

## Is this safe?

- The mods are plain-text Lua scripts. Every line is readable in `mods/`. The one native part, `SNMAS_Native`, is a DLL built from the C sources in `native/`.
- The zip holds two programs. One is UE4SS v4.0.0, the mod loader, unmodified from its [official release](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0). The installer refuses a copy whose sha256 differs. The other is `SNMAS_Native/dlls/main.dll`, built from the C sources in `native/`. You can rebuild it and compare, see "Reproducible builds".
- The installers are readable scripts, `windows/installer.ps1` and `linux/install.sh`. They download nothing. They change only the game folder, plus (on Windows) the game's settings file if you say yes to the optional step.
- "Windows protected your PC" (SmartScreen) appears for any program that Microsoft has not seen often. These scripts are not signed with a paid certificate, so Windows warns. It does not mean the files were scanned and found harmful.
- To check the files yourself, compare the zip's sha256 with `SHA256SUMS` (below). Paste the sha256 into the search box on [VirusTotal](https://www.virustotal.com/gui/home/search) to read its report. `tools/virustotal.sh <file>` prints the hash and the report link.
- Each release has `SHA256SUMS` and its signature `SHA256SUMS.asc`, made with the same key that signs the commits here, which GitHub marks Verified. The public key is at https://github.com/sethdmoore.gpg.
- To check a download on Windows, run `Get-FileHash .\snmas-mods-<version>-with-ue4ss.zip` in PowerShell. On Linux, run `sha256sum snmas-mods-<version>-with-ue4ss.zip`. Compare the hash with `SHA256SUMS`.

## Reproducible builds

- `SNMAS_Native/dlls/main.dll` is reproducible. The same source and Zig 0.17.1 give the same bytes at any checkout path. `just native-verify` builds at two paths and fails unless the sha256 hashes match.
- The zip packaging is deterministic. File times come from the release commit, entries are sorted, and no extra file attributes are stored, so `build/package.sh` gives the same bytes from the same inputs.
- Not covered: the zip bundles the official UE4SS zip as is, and the quest limit patch delta needs the game's own pak. A rebuild without the game cannot recreate that delta, so compare the DLL, not the whole zip.
- To check a release:
  1. Install [Zig](https://ziglang.org/download/) 0.17.1, plus Python 3. The build refuses any other Zig version.
  2. Check out the release tag, for example `git checkout <tag>`.
  3. Run `native/build.sh`. It writes `native/SNMAS_Native/dlls/main.dll` and prints its sha256.
  4. Extract the release zip and run `sha256sum snmas-mods/Win64/ue4ss/Mods/SNMAS_Native/dlls/main.dll`.
  5. Both hashes must match. The release `SHA256SUMS` lists the same `main.dll` hash.

## Install on Windows

1. Download `snmas-mods-<version>-with-ue4ss.zip` from [Releases](https://github.com/sethdmoore/snmas-modpack/releases).
2. Extract the whole zip anywhere, for example Downloads. The installer finds the game itself.
3. Close the game. The installer stops without changing anything while the game runs.
4. Double-click `install.cmd`. If Windows shows "Windows protected your PC", read "Is this safe?" above and check the files first.
5. It finds the game through Steam, or asks you to pick the game folder. Then start the game.

## Install on Linux

- The game is a Windows program that Linux players run with Proton. UE4SS and `main.dll` load inside that Windows process, so one DLL serves both systems and there is no Linux build.
- Use the same zip as on Windows. Extract it, close the game, and run `bash linux/install.sh` in the extracted folder.
- It finds the game through Steam's library folders, copies the mods, keeps the lines you set in `mods.txt`, and builds the quest limit pak from your own game files, switched off.
- It never edits Steam's files. It prints the launch option for you to set in the game's Properties: `WINEDLLOVERRIDES="dwmapi=n,b" %command%`
- If `linux/install.sh` does not work, follow `INSTALL.txt` (it ships in the zip) by hand.

## Turn a mod off

- In the game: Mods in the title screen's main menu, then the checkbox of the mod or "All mods off". Restart the game.
- By hand: open `SNM2020/Binaries/Win64/ue4ss/Mods/mods.txt`.
- Change `SNMAS_Perf : 1` to `SNMAS_Perf : 0`, then restart the game.

## Uninstall

- Windows: close the game, then double-click `uninstall.cmd`. It undoes only what the install changed.
- Linux: close the game, then run `bash linux/uninstall.sh`. If it does not work, see "Uninstall by hand" in `INSTALL.txt`.

## Co-op

- The mods change only your own game, so each player can install different mods.
- Known problems in 0.1.4. Fixes are in progress.
  - The guest sees stutter while the host has the Performance mod on. The host can press F9 to turn it off while playing together.
  - The host's frame rate drops when the players are far apart. The host's PC runs the world around every player, on one CPU thread. Measured on the host (RTX 4080 SUPER, 4K): 104 to 121 FPS alone, 78 FPS with the guest 140 m away, 55 to 68 FPS at 200 m. Staying within about 100 m of each other helps.

## Develop

- `just` runs every development task: tests, lint, checks against the game, hot reload installs, and builds. Run `just` on its own to list them.
- `just test` runs the tests. They need no game.
- Setup, layout, workflow, rules and pull requests are in [CONTRIBUTING.md](CONTRIBUTING.md).

## License

- `SPDX-License-Identifier: 0BSD`, see `LICENSE`.
- The `with-ue4ss` zip bundles [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS), which is MIT licensed, as `UE4SS_v4.0.0.zip` with the official release's sha256 `251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45`. `UE4SS-LICENSE` ships next to it, as MIT requires. Check the zip with `Get-FileHash -Algorithm SHA256` on Windows or `sha256sum` on Linux. `build/package.sh`, `installer.ps1` and `install.sh` all refuse a different hash.
- The zip bundles the native module `SNMAS_Native/dlls/main.dll`, built with [Zig](https://ziglang.org/) as a cross compiler. It links code from [mingw-w64](https://www.mingw-w64.org/) (ZPL 2.1) and the Zig compiler_rt (MIT). Their license texts ship next to the DLL, from `native/licenses/`.
