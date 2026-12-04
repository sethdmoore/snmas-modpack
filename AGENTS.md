# Agent guide

Mods for Swords 'n Magic and Stuff (Unreal Engine 4.26): UE4SS Lua mods in `mods/`, a native C DLL in `native/`. Layout and commands are in [CONTRIBUTING.md](CONTRIBUTING.md).

## After a game update

- Run `just after-update`. It writes `~/.cache/snmas-mods/results/after-update-<date>.md` and never edits the repo.
- Then follow [docs/porting.md](docs/porting.md).

## Hard rules

- Send no real input to the game. No xdotool, ydotool or wtype. Use `tools/drive.sh`, which goes through SNMAS_TestDriver.
- Never edit, copy over or delete a save file.
- Start the game only with `tools/game.sh launch`, and run `tools/game.sh watch` in the background. Stop at the first crash and read the summary.
- One agent drives the game at a time. While one does, every other agent is read only on the game folder.
- Stay out of the shared checkout when another agent drives the game. Work in a git worktree.
- No sudo, no installs. Write only in the repo and `~/.cache/snmas-mods`.
- Engine claims need the 4.26 source in `~/.cache/snmas-mods/ue-4.26`. UE4SS claims need `~/.cache/snmas-mods/re-ue4ss-src`. There is no UE5 source locally, so mark any UE5 statement "not verified against UE5 source".
