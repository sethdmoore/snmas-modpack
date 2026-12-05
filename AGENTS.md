# Agent guide

Mods for Swords 'n Magic and Stuff (Unreal Engine 4.26): UE4SS Lua mods in `mods/`, a native C DLL in `native/`. Setup and commands are in [CONTRIBUTING.md](CONTRIBUTING.md). The folder map is below.

## Where things are

Top-level folders:

- `mods/` holds the UE4SS Lua mods, one folder each, and `shared/SNMASCommon`.
- `native/` holds the native DLL. Its layout is listed below.
- `tests/` holds the offline mock tests and the size check. They need no game.
- `tools/` holds scripts that drive, profile and check the game.
- `build/` packages the zip and writes `docs/INSTALL.txt`.
- `linux/` holds the Linux installer and uninstaller (the zip puts them in its own `linux/` folder). `windows/` holds the PowerShell ones.
- `docs/` holds developer notes, porting notes, `INSTALL.txt` and the README images.
- `config/` holds `Engine.ini.override`, the engine loading budgets.
- `.github/workflows/` holds `native.yml`, which builds and verifies the native DLL.
- Root: `justfile` (recipes), `build.cmd` (generated Windows fallback), `CHANGELOG.md`, `CONTRIBUTING.md`, `VERSION`.
- `dist/` and `native/SNMAS_Native/dlls/` are build output. Git ignores them.

Mods. Each mod's `Scripts/` holds `main.lua` (code), `config.lua` (settings with defaults) and `names.lua` (game names). The lines below name only the extra files.

- `mods/SNMAS_Benchmark/`: camera flyover benchmark. `main.lua` holds the shared state `S` and the poll. Extra: `shield` (spoiler shield and cancel), `run` (start, frames, restore), `requests` (routes, request.txt), `path` (spline), `terrain` (flight plan), `routes`, `stats`, `settingsui`, `state`.
- `mods/SNMAS_Diagnostics/`: F4 to F8 tools for finding what loads the game thread. Extra: `timeofday`, `weather`.
- `mods/SNMAS_LoadoutScroll/`: keeps wheel loadout bindings from scrolling menus. `main.lua` only.
- `mods/SNMAS_LoadoutWheel/`: radial loadout wheel. Extra: `icons` and `itemicons`, both generated. `tools/` has their generators.
- `mods/SNMAS_ModManager/`: Mods page on the title menu. Extra: `modstxt` (edits mods.txt), `update` (reads the update check).
- `mods/SNMAS_Perf/`: F9 performance switches. `main.lua` holds the shared table `P`, the load order, startup and the F9 key. Extra: `track` (tracking, restore, saved URO and off state), `players` (menu check, other players, mode), `netupdate`, `throttle` (pause flag, hitch count, throttle pass: the Lua fallback), `nativestep` (picks native or Lua once, hands items to `perfstep.c` and applies what it queues), `step` (per frame orchestration and the 10 s report), `ghost`, `gpu` (GPU presets, class list, `SetAll`), `healthbar`, `npcsim` (NPC route simulation), `navwalk`.
- `mods/SNMAS_ProfilerOverlay/`: on-screen frame and cost overlay. `main.lua` only.
- `mods/SNMAS_QuestTracker/`: tracker scaling and more quests. `pak/` builds the 3-quest limit pak. `main.lua` holds the shared table `S` and the wiring. Extra: `tracker` (scale, quest log read), `layout` (scroll area, hint), `colors`, `fill` (extra entries, log watch), `questdata` (marker position from the quest data), `npcpos` (generated NPC positions), `zonemap`, `compass`, `probe`, `scrollkeys` (keys, Input rows).
- `mods/SNMAS_QuestTracker/`: tracker scaling and more quests. `pak/` builds the 3-quest limit pak. `main.lua` holds the shared table `S` and the wiring. Extra: `tracker` (scale, quest log read), `layout` (scroll area, hint), `colors`, `fill` (extra entries, log watch), `zonemap`, `probe`, `scrollkeys` (keys, Input rows).
- `mods/SNMAS_PlayerMarkers/`: map player markers get a color per player, your own marker is larger. `main.lua` only.
- `mods/SNMAS_PetFix/`: co-op fix, unequipping a Whistle dismisses only the owner's pet. `main.lua` only.
- `mods/SNMAS_SkipStartup/`: presses Continue on the news popup at startup. `main.lua` only.
- `mods/SNMAS_TestDriver/`: dev only, runs `cmd.txt` input, never ships. Extra: `parse`, `levelwatch`, `loadtimer`.
- `mods/SNMAS_UIScale/`: PageUp and PageDown scale the game UI. `main.lua` holds the shared state `S`, apply, keys and startup. Extra: `hud` (HUD anchor fix), `settingsrow` (the Options slider row).
- `mods/shared/SNMASCommon/`: shared helpers. `SNMASCommon.lua`, `Keys.lua` (key binds), `KeyWatch.lua` (key state from native edges or a poll), `RadioRow.lua` (settings rows), `Palette.lua` (HSV, color series), `Pulse.lua` (opacity pulse, native first, a Lua timer as fallback), `Widgets.lua` (widget tree helpers, `OnLive` and `PressButton` for startup screens), `names.lua`.

Tests:

- `tests/run.sh`: runs every mock below, then `size.sh`. Also fails when a default such as `HealthBarTimer` changes.
- `tests/mock.lua`: Perf and Diagnostics checks, switched by `MOCK_*` variables. The mock checks the menu and pawn every frame, `MOCK_SLOWCHECK` runs the once a second timing.
- `tests/mock_benchmark.lua`: SNMAS_Benchmark.
- `tests/mock_keybinds.lua`: the shared key bind helper.
- `tests/mock_keywatch.lua`: the shared key watch (native edges, confirm, fallback poll).
- `tests/mock_levelwatch.lua`: SNMAS_TestDriver level watch.
- `tests/mock_loadoutscroll.lua`: SNMAS_LoadoutScroll.
- `tests/mock_loadoutwheel.lua`: SNMAS_LoadoutWheel.
- `tests/mock_modmanager.lua`: SNMAS_ModManager.
- `tests/perfnative_fake.lua`: a Lua stand-in for the native `SNMAS_Perf*` functions. `MOCK_NATIVE=1` in `tests/mock.lua` runs the Perf scenarios through it (`notready` makes it decline).
- `tests/mock_npcsim.lua`: SNMAS_Perf NPC route simulation.
- `tests/mock_profileroverlay.lua`: SNMAS_ProfilerOverlay.
- `tests/mock_questtracker.lua`: SNMAS_QuestTracker.
- `tests/mock_questmarkers.lua`: SNMAS_QuestTracker compass, quest data and saved color slots.
- `tests/mock_petfix.lua`: SNMAS_PetFix.
- `tests/mock_playermarkers.lua`: SNMAS_PlayerMarkers.
- `tests/mock_skipstartup.lua`: SNMAS_SkipStartup.
- `tests/mock_testdriver.lua`: SNMAS_TestDriver.
- `tests/mock_uiscale.lua`: SNMAS_UIScale.
- `tests/mock_widgets.lua`: the shared widget helpers and basics.
- `tests/game_arg.sh`: a wrong `--game` stops the Linux scripts. Runs them only with a scratch HOME, `--steam` and `--game`.
- `tests/size.sh`: fails when a hand-written source file is over 600 lines.
- `tests/size-allow.txt`: files allowed over 600 lines, each with its maximum count.

Tools:

- `tools/game.sh`: status, launch, quit and watch for the game. Watch reports the first crash.
- `tools/drive.sh`: sends commands to SNMAS_TestDriver, then screenshots the game.
- `tools/continue.sh`: goes from the title screen into the world. Its news popup click is harmless when SNMAS_SkipStartup already closed the popup.
- `tools/coop.sh`: fakes a second local player for co-op tests.
- `tools/clip.sh`: records a README demo clip.
- `tools/dev-install.sh`: links the mods into the game for hot reload.
- `tools/after_update.py`: runs every breakage check after a game update.
- `tools/verify_names.py`: checks each `names.lua` against the installed game.
- `tools/gen_npcpos.py`: writes the QuestTracker NPC position list from the TestDriver `npcdump` output.
- `tools/uasset.py`: reads cooked `.uasset` headers for `verify_names.py`.
- `tools/manifest_json.lua`: prints a `names.lua` as JSON for `verify_names.py`.
- `tools/game-baseline.json`: hashes of the recorded install, from `just record-baseline`.
- `tools/check-globals.sh`: fails on a global that Lua and UE4SS do not define. Part of `just lint`.
- `tools/check-ps1.sh`: static checks on the PowerShell scripts.
- `tools/prof-collect.sh`: collects profiler windows into a results file.
- `tools/prof-window.sh`: prints profiler windows logged since a byte offset.
- `tools/prof-analyze.py`: averages each label in a profiler results file.
- `tools/scan_test.c`: runs `scan.h` against the game exe on Linux.
- `tools/perfstep_test.c`: runs `perfstep.c` on Linux against fake engine memory. `tests/run.sh` builds and runs it.
- `tools/virustotal.sh`: prints a file's sha256 and its VirusTotal link. Sends nothing.
- `tools/netcoop.sh`: two network co-op copies of the game (A hosts, B joins) with their own install copies and Proton prefixes. Setup takes a save snapshot and a Goldberg DLL, and refuses any path under the real game or compatdata folder.

Native:

- `native/SNMAS_Native/src/`: C sources of the shipped DLL. `perfstep.c` is the throttle pass (with `perfio.h` for its text formats and `perfreflect.h` for the engine lookups), `keys.c` the key poll.
- `native/SNMAS_Native/src/`: C sources of the shipped DLL. `pulse.c` fades registered widgets through ProcessEvent, once per frame. The Zig port has no pulse yet.
- `native/SNMAS_Native/zig/`: Zig port. `mem.zig` is the only reader of game memory.
- `native/SNMAS_Native/native.cfg`: profiler hook switches, read once at game start.
- `native/build.sh`: reproducible DLL build with zig. Calls `normalize_pe.py`.
- `native/test.sh`: zig tests on Linux (`just native-test`).
- `native/verify.sh`: builds at two paths and fails unless the hashes match.
- `native/licenses/`: third-party license texts and source lists.

## After a game update

- Run `just after-update`. It writes `~/.cache/snmas-mods/results/after-update-<date>.md` and never edits the repo.
- Then follow [docs/porting.md](docs/porting.md).

## Hard rules

- Seth plays the character Treeman. Game agents never load the Treeman slot in the real install. Use the netcoop copies or another slot.
- Anything that fires multiple times per second or per frame goes on the optimized native path, not Lua.
- Send no real input to the game. No xdotool, ydotool or wtype. Use `tools/drive.sh`, which goes through SNMAS_TestDriver.
- Never edit, copy over or delete a save file.
- Start the game only with `tools/game.sh launch`, and run `tools/game.sh watch` in the background. Stop at the first crash and read the summary.
- One agent drives the game at a time. While one does, every other agent is read only on the game folder.
- Stay out of the shared checkout when another agent drives the game. Work in a git worktree.
- No sudo, no installs. Write only in the repo and `~/.cache/snmas-mods`.
- Engine claims need the 4.26 source in `~/.cache/snmas-mods/ue-4.26`. UE4SS claims need `~/.cache/snmas-mods/re-ue4ss-src`. There is no UE5 source locally, so mark any UE5 statement "not verified against UE5 source".
- Lua that more than one mod could use lives in `mods/shared/SNMASCommon`. Check there before writing a helper, and put a new shared helper there.
- Hand-written files stay under 600 lines. `tests/size.sh` enforces it. Generated files, whose first line says "Generated", are exempt.
- Work in a git worktree on a branch named `wt/<task>`. Never move `main`: no `git update-ref`, `git branch -f` or `git push . <x>:main`. The main session reviews and merges.
- The game loads mods straight from the main checkout through symlinks in its `ue4ss/Mods` folder. What sits in the main checkout is what Seth plays.
- Every player-facing change adds a CHANGELOG line. Every verified performance win gets a section in `docs/developer-notes.md`.
- Third-party code ships with its license text and a source link.
- Before you stop, update the "Last result" and "Next step" lines of the task note your brief names.
