# Porting runbook

Start with `just after-update` (needs `SNMAS_GAME_DIR`, see [CONTRIBUTING.md](../CONTRIBUTING.md)). The report lists each failure, the file to fix and verify's close match.

- `just record-baseline` stores the build id, exe hash and UE4SS hash in `tools/game-baseline.json`. Run it once the mods work again.
- `just native-verify` checks that the DLL build is reproducible. It does not check byte patterns. The pattern check is the AOB step of `after-update` (`tools/scan_test.c`).

## 4.26 patch

Triage, by the heading the report puts the failure under.

| Failure kind | File | Fix |
|---|---|---|
| Renamed or missing Blueprint name | `mods/*/Scripts/names.lua` | Take the "suggested close match" and edit the entry. If the report says "same file elsewhere", change `asset`. Rerun `just verify`. |
| Missing property | `names.lua` | Same. A `Name_<n>_<GUID>` field that the report lists under "Not breaking" is found at run time, update the entry anyway. |
| Missing engine name, cvar or gameplay tag | `names.lua` | Check the exe strings for the new spelling. If the thing is gone, make the mod skip it (`config.lua`) and say so in `CHANGELOG.md`. |
| Missing name in config.lua | `config.lua` | Same as above, for class keys, cvars and tags that the config holds. |
| Bytecode patch offset moved | `names.lua`, `mods/SNMAS_QuestTracker/pak/` | The report prints the nearest offsets where the bytes occur. Update `offset`, then `just pak`. |
| AOB pattern miss | `native/SNMAS_Native/src/scan.h`, `native/SNMAS_Native/zig/scan.zig` | See below. |
| UE4SS export missing | `native/SNMAS_Native/src/*.c` | See "UE4SS update". |
| Test fail | the file named in the report | `tests/run.sh` holds the expected patterns. Fix the mod unless a name legitimately changed, then fix the mock. |
| Native build broken | `native/build.sh` | Check the zig pin first. |

### AOB pattern refresh

- The scans find four engine globals (`GGameThreadTime`, `GRenderThreadTime`, `GRHIThreadTime`, `GGPUFrameTime`) from code shapes. The header comment in `scan.h` names the 4.26 source function each shape comes from.
- Run `gcc -O2 -o ~/.cache/snmas-mods/aut/scan_test tools/scan_test.c` and `~/.cache/snmas-mods/aut/scan_test <exe>`. It prints which address it found before failing.
- Read the matching 4.26 function in `~/.cache/snmas-mods/ue-4.26`: `Engine/Private/UnrealClient.cpp` (`FViewport::Draw`) and `Engine/Private/ChartCreation.cpp`.
- Disassemble the area around the last address that was found (`objdump -d -M intel --start-address=... --stop-address=...` on the exe). Change the shape check in `scan.h` and mirror it in `zig/scan.zig`.
- Pass with `just after-update`, then `just native-test`.
- The scan only feeds the profiler overlay. A miss logs "no thread times" and nothing else breaks.

### Live smoke test

- Read the rules in [AGENTS.md](../AGENTS.md) first.
- `tools/game.sh launch`, then `tools/game.sh watch` in the background.
- Load into the world with `tools/drive.sh` (`tools/continue.sh` goes from the title screen into the world with a character slot).
- Check each mod once with `tools/drive.sh` and a screenshot. Do not soak.

| Mod | Check |
|---|---|
| SNMAS_Perf | F9 shows "Performance mod ON" |
| SNMAS_LoadoutWheel | holding G opens the wheel |
| SNMAS_LoadoutScroll | the wheel does not switch loadouts while a menu is open |
| SNMAS_UIScale | the slider shows in Options, Video |
| SNMAS_QuestTracker | track a fourth quest |
| SNMAS_ModManager | its screen opens |
| SNMAS_SkipStartup | the news popup closes by itself on the title screen |
| SNMAS_PetFix | with two players, one unequips a Whistle and only that player's pet goes (log line "whistle ended") |
| SNMAS_PlayerMarkers | open the map with two players: each marker has its own color, yours is larger with a white halo |
| SNMAS_Benchmark | its settings page opens |
| SNMAS_Native | `UE4SS.log` has `[SNMAS_Native] loaded` and no `not loading` or `off:` line |

- Read `UE4SS.log` for `[Lua]` errors and `class not found` lines from the mods.

## UE4SS update

- Run `just after-update`. The Install section shows the old and new UE4SS version and hash, and the export step checks every symbol the native DLL looks up.
- Upgrade steps are in the README License section (the zip hash must match the official release). `just install-dev` relinks the mods.
- After the upgrade, check that `UE4SS-settings.ini` still has your edits, and that `mods.txt` lists SNMAS_Native.
- Read `UE4SS.log` for `[PS] Failed to find`. UE4SS finds engine addresses with patternsleuth (`~/.cache/snmas-mods/re-ue4ss-src/src/deps/first/patternsleuth_bind`). The log line `ConsoleManagerSingleton ... found 2 unique values` is present on the current install, so it is not new.
- Check `native/SNMAS_Native/src/main.c`: the `CppUserModBase` object is built from UE4SS exports, and its vtable slots are destructor, `on_update`, `on_unreal_init`. Compare the order with `UE4SS/include/Mod/CppUserModBase.hpp` in the UE4SS source.
- Lua API changes: grep `docs/lua-api` in the UE4SS source for each function the mods call.

## UE5 port

Nothing here is verified against UE5 source. The UE5 source tag is not fetched. "4.26 verified" means the current behavior is confirmed against the 4.26 source or the game.

To verify, fetch the UE5 source for the engine version of the target game (sparse checkout of `Engine/Source/Runtime/Engine`, `CoreUObject`, `Core`, same as `ue-4.26`), and the UE4SS release that supports it.

### All mods

- [ ] UE4SS release supports the target UE5 version. `UnrealVersion` helpers exist (verified in the UE4SS source). Support for a given version is not verified.
- [ ] Run `just verify` first. Blueprint names, properties and cvars carry over only if the game's own assets do.
- [ ] Property types: UE5 uses `FObjectPtrProperty` for many object references. UE4SS already logs "Failed to expose size of FObjectPtrProperty" on 4.26. Not verified against UE5 source.
- [ ] Float properties that UE5 turned into double (large world coordinates, for example `FVector`) break Lua code that reads vector fields. Not verified against UE5 source.
- [ ] Tick interval: `PrimaryActorTick.TickInterval` writes (SNMAS_Perf). 4.26 verified, see `docs/developer-notes.md`. UE5 not verified.
- [ ] cvars in `names.lua` (kind `cvar`): check each against the UE5 build with `just verify`. Not verified against UE5 source.

### Per mod

- [ ] SNMAS_Perf: `RegisterHook` paths for Blueprint functions, widget class names, `WidgetComponent` and `SkeletalMeshComponent` property names, the NPC route simulation (`npcsim.lua`) and its use of the character movement component. Not verified against UE5 source.
- [ ] SNMAS_LoadoutWheel, SNMAS_LoadoutScroll, SNMAS_UIScale, SNMAS_QuestTracker, SNMAS_Benchmark, SNMAS_SkipStartup, SNMAS_PetFix, SNMAS_PlayerMarkers, SNMAS_ModManager: only game names and UMG/Slate calls. Run `just verify` and the live smoke test. UMG function names not verified against UE5 source.
- [ ] SNMAS_QuestTracker pak delta: patches `.uexp` bytes at fixed offsets (`kind = "bytecode"`). The cooked asset format and Kismet bytecode differ between engine versions, so the offsets and `quest_delta.py` need a rewrite. `tools/uasset.py` reads file version 522 only (UE 4.26), not verified for UE5 formats.
- [ ] `config/Engine.ini.override`: each key must exist in UE5. Not verified against UE5 source.

### Native DLL

- [ ] vtable trick in `main.c`: the mod object is built from UE4SS exports, and the vtable is copied and patched. Depends on the UE4SS C++ API, not on the engine. Mangled export names and `MOD_OBJECT_BYTES` must match the UE5 capable UE4SS build (checked by `after-update`). Not verified for UE5 builds.
- [ ] Tick hooks (`HookActorTick`, `HookCompTick`): `SLOT_EXECUTE_TICK = 1` in the `FTickFunction` vtable and `OFF_TICK_TARGET = 0x28`. 4.26 verified against the game, not against UE5 source.
- [ ] ProcessEvent hooks: slot index found at run time from the `Default__Object` vtable. UE5 not verified.
- [ ] ProcessInternal hook: uses UE4SS's `ProcessInternalInternal` export and `FFrame` (`OFF_FRAME_NODE = 0x10`). UE5 not verified.
- [ ] Property layouts: `OFF_CLASS 0x10`, `OFF_OUTER 0x20`, `OFF_PROPERTIES_SIZE 0x58`, `UFUNCTION_MIN_SIZE 0xC8`, `OFF_UFUNCTION_FIRST 0xB0`, FUObjectArray (`+0x10` chunks, `+0x20` max, `+0x24` num). 4.26 verified against the game. UE5 changed `FUObjectArray` and `UObjectBase` in ways not verified here.
- [ ] AOB scans in `scan.h` (the four time globals): code shapes come from 4.26 `FViewport::Draw`. UE5 not verified, expect a rewrite. The profiler only.
- [ ] `FName` and `std::wstring` layout (`WStr`): MSVC layout, same for UE5 on Windows. Not verified against UE5 source.
