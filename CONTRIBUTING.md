# Contributing

## Setup

### Linux

- `just`, the task runner. Run `just` with no arguments to list the recipes.
- Bash, for the scripts in `tests/`, `tools/`, `build/` and `native/`.
- Lua 5.4 (`lua5.4`) runs the tests and `just verify`.
- `luac5.4`, the Lua 5.4 compiler, checks syntax in `just lint`. UE4SS runs Lua 5.4, so a newer luac would accept code the game rejects.
- zig 0.17.1 builds the native module. `native/build.sh` refuses any other version. The CI workflow uses the same version.
- Python 3 (`python3`) runs the build, install and native scripts.
- [repak](https://github.com/trumank/repak) runs `just verify` and `just pak`.
- A copy of the game, for `just verify`, `just pak`, `just install-dev`, `just uninstall-dev` and `just dist`.
- Set the environment variables listed under "Environment variables" if a tool is not on PATH.

### Windows

- Windows PowerShell runs the installer and uninstaller.
- zig on PATH, for `build.cmd native`.
- `build.cmd` is the fallback for people without `just`. It has three commands:
  - `build.cmd install` installs this checkout's mods into your game folder. Extra arguments go to `installer.ps1`.
  - `build.cmd uninstall` undoes the install.
  - `build.cmd native` builds `native\SNMAS_Native\dlls\main.dll`. It does not check the zig version, and its DLL is not byte-identical to the one from `just native`.
- Tests, lint, verify and the zip need `just` and bash.
- Do not edit `build.cmd` by hand. Change the `windows-cmd` recipe in the justfile, then run `just windows-cmd`. `just lint` fails while `build.cmd` is stale.

## Layout

The folder map is in [AGENTS.md](AGENTS.md#where-things-are).

## Workflow

- `just test` runs the mock tests.
- `just lint` checks the Lua syntax, the PowerShell scripts, the Linux scripts (`bash -n`) and whether `build.cmd` and `docs/INSTALL.txt` are current. `just all` runs lint, then test.
- `just verify` checks every name in each `names.lua` against the installed game. After a game update, it prints close matches for each name that is missing. It needs `SNMAS_GAME_DIR` and repak.
- `just after-update` runs verify, the native checks, lint and test after a game or UE4SS update, and writes one report. [docs/porting.md](docs/porting.md) says what to do with it. `just record-baseline` stores the new install's hashes.
- `just install-dev` links the repo's mods and the quest pak into the game, for hot reload. It needs UE4SS already installed in the game, and the game closed. It never replaces a real file or folder.
- `just uninstall-dev` removes those links and their lines in `mods.txt`. It removes only links that point into this repo. The game must be closed.
- With `EnableAutoReloadingLuaMods = 1` in `UE4SS-settings.ini`, a mod reloads in game when its `Scripts` folder changes.
- `just dist` builds `dist/snmas-mods-<version>.zip`. It runs lint, test and verify first. It builds the quest pak first with `just pak`. It needs `native/SNMAS_Native/dlls/main.dll`, so run `just native` before it.
  - `UE4SS_ZIP` bundles the UE4SS zip.
  - It bundles the quest delta, which the installers offer as an opt-in. `QUEST_PAK=0` leaves it out.
  - `MODS=SNMAS_Perf,SNMAS_LoadoutScroll` ships only the mods listed.
  - The zip is reproducible: file times come from the last commit (or `SOURCE_DATE_EPOCH`), entries are sorted. It also writes `dist/SHA256SUMS` with the zip hash and the `main.dll` hash, for the release `SHA256SUMS`.
- `just pak` builds the quest limit pak from your own game files. It runs verify first. It stays on your machine.
- `just native` builds `native/SNMAS_Native/dlls/main.dll` with the pinned zig, and writes `SHA256SUMS` next to it.
- `just native-test` runs the zig tests for the memory reader, the byte scan and the config parser. Set `SNMAS_EXE` and `SNMAS_THUNK_RVA` to scan the game exe too.
- On a safety panic the Zig port logs `PANIC: <message>` to the UE4SS log and ends the process with a crash report, because a Zig panic handler cannot return. A panic on the update check thread ends only that thread.
- `just native-verify` builds the native module at two paths and fails unless both sha256 hashes match.
- `just windows-cmd` rewrites `build.cmd`.
- `just install-txt` rewrites `docs/INSTALL.txt` from `build/INSTALL.template.txt` and the `#@` step comments in `linux/install.sh` and `linux/uninstall.sh`. Do not edit `docs/INSTALL.txt` by hand. `just lint` fails while it is stale.

### Environment variables

- `SNMAS_GAME_DIR` is the game folder that holds `SNM2020/`. Verify, pak, install-dev, uninstall-dev and dist need it.
- `LUA` is the Lua binary for the tests. The default is `lua5.4`.
- `LUAC` is the Lua compiler for lint. The default is `luac5.4`.
- `PYTHON` is the interpreter for `just verify`. The default is `python3`.
- `REPAK` is the repak binary. The default is `repak`.
- `UE4SS_ZIP` is the UE4SS zip that `just dist` bundles. Its sha256 must match the official release, see the README License section.
- `QUEST_PAK` set to `0` makes `just dist` leave the quest delta out.
- `MODS` is a comma list of the mods that `just dist` ships.
- `ZIG_ALLOW_ANY` set to `1` skips the zig version check. The hashes then differ from the CI build.

## Rules

- Every player-facing change adds a line under Unreleased in `CHANGELOG.md`.
- Every game fix gets a backport note in `docs/developer-notes.md`, for the game's developer.
- Native builds must be reproducible.
  - `just native-verify` must print the same sha256 from both paths.
  - `.github/workflows/native.yml` runs `native/build.sh` and `native/verify.sh` on each push and pull request that touches `native/`.
- Third-party code ships with its license text and a source link. UE4SS is one example, see the README License section.
- No game assets and no Unreal Engine source go in the repo.
  - `just pak` builds the quest pak from your own game files, and it never ships.
  - `just dist` ships a delta instead, which holds no game bytes.
- Tests must pass before a pull request. Run `just test`.

## Pull requests

- Keep each pull request to one change. A bug fix and a feature are two pull requests.
- Say how you tested it in game. List the steps you ran and what you saw.
- Check the Rules above before you open one.
