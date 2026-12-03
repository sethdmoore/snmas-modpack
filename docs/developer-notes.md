# Developer notes: backporting the fixes

For the game's lead developer. Each section is a problem the mods fix or work around, with the fix to make in the project itself. Game build 1.10.2.1, Unreal Engine 4.26.

## How the mods are built

- The mods are UE4SS (v4.0.0) Lua scripts. They run inside the shipped game and change nothing on disk except one optional quest pak.
- Tick intervals are set at runtime through reflection. The mod finds actors and components with `FindAllOf`, then writes `PrimaryActorTick.TickInterval` or `SetComponentTickInterval`, and turns ticking off with `SetActorTickEnabled`. Console variables are set with the engine's console.
- Every fix here can be lifted without the mods. A mod does nothing the editor cannot do: a Blueprint default, a C++ property, or an ini line. The mod exists only because the project cannot be edited from outside.
- Each mod lists the game names it uses in `mods/*/Scripts/names.lua`, and its measured costs are in `mods/*/Scripts/config.lua`.
- Measurements: RTX 4080 SUPER, 4K, Linux with Proton. The game thread sits at 93 to 98% of one core while the GPU is near 40%. Costs are ms per frame from the Diagnostics F7 profile (ticking turned off per class, 15 ms baseline) and are noisy at about 0.3 ms.
- UE5 notes marked "suggestion" are not confirmed in this project.

## 1. Too many things tick every frame

- **Symptom:** a busy area ran at 60 FPS on a fast PC. Lowering graphics settings did nothing.
- **Cause:**
  - The game thread is the limit, not the GPU. Measured 93 to 98% of one core at minimum graphics.
  - Tick-enabled instances in a full-world dump (2026-12-02): 149 `BP_Plant_C`, 57 of 304 `BP_AI_NPC_C`, 15 `BP_StyleShop_Mirror_Wardrobe_C`, 88 `CineCameraComponent` on merchants, 72 `C_Factions_OLD_C` components.
  - Cost with ticking off (ms per frame): `ParticleSystemComponent` 5.3, `SkeletalMeshComponent` 3.3, `WA_LootActorWidget_C` 2.0, `RPGCharacterMovementComponent` 1.9, `PathFollowingComponent` 0.9, `BehaviorTreeComponent` 0.8, `TimelineComponent` 0.55, `RotatingMovementComponent` 0.27. `BP_Plant_C` ran 0.6 to 36 ms.
  - Interactable props (`BP_HitSwitch_C`, `BP_Valve_Switch_C`, the `INT_*Bellows_C` and `INT_*Out_C` classes) tick with no Blueprint tick event of their own, so the tick is wasted.
- **Mod:** SNMAS_Perf F9 sets a tick interval by distance (30 m 30 Hz, 60 m 15 Hz, 120 m about 7 Hz, 250 m 2 Hz) per class listed in `ActorRules` and `ComponentRules`. Result: 60 to 140 or 165 FPS.
- **Fix in the project:**
  - Blueprint: untick "Start with Tick Enabled" on every actor and component that has no Tick event and does not need one. Start with the prop classes above.
  - Blueprint: give `BP_Plant_C`, `BP_AI_Character` and its children a `PrimaryActorTick.TickInterval` (0.15 to 0.25 s was safe in the mods). Replace tick logic with timers or events where possible.
  - Keep `RPGCharacterMovementComponent` at 0.066 s at most. Longer intervals let NPCs fall through floors.
  - C++ option: a small manager that sets `TickInterval` per actor by distance to the nearest player, with hysteresis so objects at the edge do not flip.
- **UE5 note:**
  - The Significance Manager (`USignificanceManager`) is the engine's version of this. Register actors with a significance function based on distance, and set tick interval and anim rate in the post-callback. (Suggestion, not tried here.)
  - Mass Entity or Animation Budget Allocator are options for large NPC counts. (Suggestion.)

## 2. Particles tick when nobody sees them

- **Symptom:** frame time spent on ore node sparkles and effects far away or off screen.
- **Cause:**
  - `ParticleSystemComponent` is the largest single tick cost, 5.3 ms.
  - Throttling to 2 Hz still cost 5.4 ms while all of them ticked, drawn or not.
- **Mod:** `StopTickBeyond` in SNMAS_Perf. Beyond 60 m, particles tick at 10 Hz only if drawn in the last 0.5 s. Beyond 200 m they stop. They resume when drawn or when the player comes closer.
- **Fix in the project:**
  - Cascade emitters: set a fixed bounds and a `Max Draw Distance`, and enable "Warmup Time" only where needed. Use `bAutoDeactivate` and `Significance` on emitter LODs.
  - Blueprint: attach ore node sparkles with `bAutoActivate` off and activate them on overlap or by distance.
  - `FX.BatchAsync 1` and `FX.EarlyScheduleAsync 1` (engine default 0) move particle worker work off the game thread. Add them to `DefaultEngine.ini` under `[SystemSettings]`. SNMAS_Perf sets both.
- **UE5 note:**
  - Niagara replaces Cascade. Use the Niagara Effect Type to set scalability: cull by distance and by visibility, with per-effect "Max Distance" and a cull reaction. This does what `StopTickBeyond` does. (Suggestion on setup, the feature exists in UE5.)
  - Niagara has its own tick group and "Allow Fixed Tick" settings. Check the cost per system with the Niagara Debugger.

## 3. Skeletal mesh animation updates

- **Symptom:** 3.3 ms per frame of skeletal mesh ticking, including NPCs that are off screen.
- **Cause:** `SkeletalMeshComponent` ticks and poses every frame. Animation Rate Optimization and visibility-based tick are not enabled for NPCs.
- **Mod:** `SkeletalMeshURO` in SNMAS_Perf turns on `bEnableUpdateRateOptimizations` for meshes the player does not own, and sets `VisibilityBasedAnimTickOption` to 2 (`OnlyTickMontagesWhenNotRendered`). Components are throttled to 0.5 s at most.
- **Fix in the project:**
  - Blueprint: on each NPC mesh, enable "Enable Update Rate Optimizations" and set "Visibility Based Anim Tick Option" to "Only Tick Montages When Not Rendered".
  - Keep the player's own mesh untouched.
  - `a.ForceParallelAnimUpdate` measured +0.17 ms in solo play, and the mod leaves it off because it can crash an Animation Blueprint that touches game state. Instead enable "Allow Multi Threaded Animation Update" per Animation Blueprint, after checking it only reads thread-safe data.
- **UE5 note:**
  - Animation Budget Allocator (a plugin) budgets animation cost per frame across many characters. (Suggestion.)
  - UE5 Animation Blueprints get Fast Path and thread-safe update functions by default, so a clean update function avoids the crash risk.

## 4. Slate widget updates

- **Symptom:** UI cost on the game thread.
- **Cause:** a 0.68 ms saving was measured with `Slate.EnableGlobalInvalidation 1`, but it froze widgets that the mods add at runtime, so the mods leave it off. Widgets with per-frame bindings and the 88 loot widgets (`WA_LootActorWidget_C`, 2.0 ms) are the likely cost.
- **Mod:** `WA_LootActorWidget_C` is throttled to 0.5 s in SNMAS_Perf.
- **Fix in the project:**
  - Replace property bindings in UMG with event-driven updates.
  - Give loot widgets a draw distance, and tick them at a low rate.
  - Test `Slate.EnableGlobalInvalidation 1` in the project, where all widgets are known to invalidate correctly.
- **UE5 note:** Global Invalidation is the default path in UE5 and the Invalidation Box and Retainer Box are available. (Suggestion: the mods saw it fail only with widgets added from outside the project.)

## 5. Streaming budgets and load time

- **Symptom:** about 25 s from click to the player pawn (14.5 s `LoadMap`, 1.1 s to the empty pawn, 9.3 s to `BP_PlayerCharacter_C`). The first 10 s after possession have 44 to 73% of frames over 10 ms, worst 400 ms.
- **Cause:**
  - The game ships `s.AsyncLoadingTimeLimit` and `s.LevelStreamingActorsUpdateTimeLimit` at 0.05 to 0.2 ms.
  - The load itself is single-thread bound. The game thread sits at 93 to 98%, I/O is about 100 MB, and no streaming budget up to 30 ms changed the time.
  - `LevelStreamingComponentsRegistrationGranularity=100`, the pipeline cache and all mods off also changed nothing.
  - The build ships a shader archive (531 shader maps, 12,929 Vulkan shaders) but no `.upipelinecache`.
- **Mod:** SNMAS_Perf raises the four streaming limits to at least 1.5, 1.5, 5.0 and 2.5 ms. It does not shorten the load. Newly streamed areas load faster while moving.
- **Fix in the project:**
  - `DefaultEngine.ini` `[SystemSettings]`: raise `s.AsyncLoadingTimeLimit`, `s.LevelStreamingActorsUpdateTimeLimit`, `s.PriorityAsyncLoadingExtraTime` and `s.PriorityLevelStreamingActorsUpdateExtraTime`. Higher values load faster but cost frames while moving, so measure.
  - Find what runs on the game thread in `BP_PlayerCharacter_C` construction. Unreal Insights with the Loading trace channel shows it.
  - Ship a recorded pipeline cache: record with `r.ShaderPipelineCache.Enabled=1` and `LogPSO=1`, save with `r.ShaderPipelineCache.Save`, and cook it into the build. Effect on load time is unproven, a 406 KB cache from one minute of play changed nothing.
- **UE5 note:**
  - World Partition streams by cell and by distance, and replaces the persistent level and sublevel setup. (Suggestion on benefit here.)
  - UE5 has the PSO precache system, which compiles PSOs when a component registers. This reduces the need for a recorded cache.
  - Asset loading moves to the new async loading thread and IoStore. Re-measure the load after the migration.

## 6. Shadows are the largest GPU cost

- **Symptom:** every frame over 10 ms with all mods off, with the GPU full at 4K after the CPU fixes.
- **Cause:** A/B in Clear weather facing the island, change in ms per frame: `r.Shadow.MaxCSMResolution` 2048 to 1024 -1.10, `r.Shadow.DistanceScale` 1 to 0.6 -0.94, `r.Shadow.RadiusThreshold` 0.01 to 0.05 -0.63, `r.DistanceFieldAO 0` -0.23, `r.MinScreenRadiusForCSMDepth` 0.01 -0.20. `r.AllowOcclusionQueries 0` was +6.76, so camera occlusion works. The cascaded shadow pass redraws the hidden island from the sun's view, where occlusion does not apply. Weather costs nothing: Clear 89.5, Rainy 89.3, Stormy 89.2, Snowy 90.5, Blizzard 87.8 FPS.
- **The project ships:** `r.MinScreenRadiusForCSMDepth`, `r.MinScreenRadiusForDepthPrepass` and `r.MinScreenRadiusForLights` at 0.0001, `r.Shadow.RadiusThreshold` 0.01, `r.Shadow.CSM.MaxCascades` 10 (the sun's own cascade count is lower, so no gain from setting 3), `r.Shadow.MaxCSMResolution` 2048, `r.ParticleLightQuality` 2, `r.SSR.Quality` 3, `r.VolumetricFog.GridPixelSize` 8, `r.TranslucencyLightingVolumeDim` 64.
- **Mod:** off by default. `GpuPreset` and `ShadowPreset` in SNMAS_Perf set the "balanced" and "fast" values, and F9 off restores the game's values.
- **Fix in the project:**
  - `DefaultEngine.ini`: raise the three `MinScreenRadius` values to 0.01 to 0.03, and `r.Shadow.RadiusThreshold` to 0.03. These are the engine defaults and the change is little visible.
  - Lower the sun light's "Dynamic Shadow Distance" and cascade count in the level, and lower `r.Shadow.MaxCSMResolution` in the Shadow Quality levels.
  - Untested: `r.Shadow.OcclusionCullCascadedShadowMaps 1` and `r.Shadow.FarShadowStaticMeshLODBias 2`.
  - Because the game uses FXAA, `r.SSGI.Enable` is noisy (45 to 55 FPS). Do not enable it without temporal AA.
- **UE5 note:**
  - Virtual Shadow Maps (with Nanite, Lumen) replace cascaded shadow maps. Cost and settings are different, so re-measure. (Suggestion.)
  - TSR or TAA replaces FXAA, which removes the SSGI grain problem. Lumen replaces SSGI. (Suggestion.)

## 7. Main menu and loading screens run the GPU flat out

- **Symptom:** the GPU is at full load in the title screen and on loading screens.
- **Cause:** the menu renders a 3D scene (landscape, tessellated water, foliage, sky) and the game ships no frame cap.
- **Mod:** `MenuFrameCap` and `MenuScreenPercentage` in SNMAS_Perf, off by default. Only `/Game/Maps/Menus/PersistantMenu` and `TitleScreen` are capped. `LoadIn` and `TransitionMap` stay uncapped, because the streaming budgets are per frame.
- **Fix in the project:** set `t.MaxFPS` (for example 60) when a menu map is active and clear it when the game map loads. Offer a frame cap in the Video options.
- **UE5 note:** unchanged. Use the Common UI or a game instance subsystem to apply the cap per map. (Suggestion.)

## 8. Ghost mode costs frames

- **Symptom:** after death, frame rate drops.
- **Cause:** ghost mode adds a shadow-casting point light that follows the ghost, and a full-screen fog post-process.
- **Mod:** SNMAS_Perf turns off the light's shadows (`GhostLightShadows = false`). The fog strength is optional (`GhostPostProcessWeight`).
- **Fix in the project:** turn off "Cast Shadows" on the ghost light, and lower the fog post-process weight or make it cheaper.
- **UE5 note:** unchanged. A light with shadows off is cheap in Lumen and VSM too. (Suggestion.)

## 9. Co-op host frame rate falls as players move apart

- **Symptom:** a host's FPS drops when the guest is far away.
- **Cause:**
  - The listen-server host simulates the world around every player, on one game thread.
  - Measured at 4K, RTX 4080 SUPER, game thread at 95%: 104 to 121 FPS alone, 78 FPS with the guest 140 m away, 55 to 68 FPS at 200 m.
  - Live values: net driver `SteamNetDriver`, `MaxNetTickRate` 120, NPC `NetUpdateFrequency` 60, `net.UseAdaptiveNetUpdateFrequency` 0.
  - Replicated actors near the guest tick at the full rate on the host, because the host must simulate them.
- **Mod:** SNMAS_Perf measures the distance to the nearest player. Everything within 100 m of any player keeps the full tick rate. The usual distance bands apply beyond that. Throttling by distance to the host only made the guest see stutter.
  - Optional and off by default: `NetUpdateByDistance` lowers `NetUpdateFrequency` for `BP_AI_Character_C` by distance (53 near, 10 beyond 100 m, 2 beyond 250 m).
  - `CoopRemoteTickRate` (30) ticks objects near a remote player at 30 Hz. The game's own dedicated server default is a 30 Hz network tick.
- **Fix in the project:**
  - Lower `NetUpdateFrequency` on NPCs, and set `MinNetUpdateFrequency` (for example 2 to 10). Turn on `net.UseAdaptiveNetUpdateFrequency 1`. It was 0 and showed +0.17 ms in solo, so test it in co-op.
  - Set `NetCullDistanceSquared` on NPCs, plants and props to the distance a player can see.
  - Use dormancy (`SetNetDormancy` with `DORM_DormantAll`) for actors that rarely change, such as plants, switches and props. Wake them with `FlushNetDormancy` on change.
  - Lower `MaxNetTickRate` from 120 and set `NetServerMaxTickRate` to the rate the game needs (30 to 60).
  - Write a `ReplicationGraph` node in UE4 with spatial cells (`UReplicationGraphNode_GridSpatialization2D`), so each connection only gathers actors near its pawn.
  - Tick throttling on the host needs a tick interval per actor by distance to the nearest player, with a full-rate zone around every player (see section 1).
- **UE5 note:**
  - Iris replication replaces the replication graph path, with filtering and prioritization per connection. Enable it with `net.Iris.UseIrisReplication` and move the actor filtering to Iris filters. (Suggestion, not confirmed for this project.)
  - The Significance Manager can drive both tick rate and net update frequency from one distance-to-nearest-player value. (Suggestion.)
  - World Partition with a server streaming setup loads only the cells near each player on the server. (Suggestion.)
  - Chaos replaces PhysX. Re-check character movement correction, because `RPGCharacterMovementComponent` runs at 0.066 s in the mods and long intervals broke floor contact.

## 10. Tracked quests are limited to 3

- **Symptom:** tracking a fourth quest is refused. Quests that were tracked past 3 get no marker on the world map.
- **Cause:** the limit of 3 is a literal in four Blueprint functions, and the UI is built for exactly 3 entries.
  - `QuestLogSlot`: the track checkbox, `Less_IntInt(GetTrackedCount, 3)`.
  - `C_PlayerComponent.SetTrackedQuest`: `Length(TrackedQuests) < 3`.
  - `C_PlayerComponent.Start Quest`: `Length(TrackedQuests) >= 3`, which skips auto-tracking.
  - `C_PlayerComponent.Advance Quest`: the same check.
  - Each is an `EX_IntConst` with operand 3 (bytecode offsets in `mods/SNMAS_QuestTracker/pak/patch.py`).
  - The tracker widget has 3 designer `QuestTrackerEntry` widgets, filled by `InitTracker`.
  - `WBP_ZoneMap` builds exactly 3 designer `MapMarker` widgets (`QuestMarker`, `QuestMarker_1`, `QuestMarker_2`) and 3 `Image_QuestLocationCircle` images. `InitQuestMarker` loops over that fixed array, so tracked quests past 3 get no marker.
  - `Widget_Compass` has the same unrolled indices 0 to 2.
- **Mod:**
  - `SNMAS_QuestLimit_P.pak` changes the four literals (`build/quest_delta.py` ships it as a delta with no game bytes).
  - SNMAS_QuestTracker adds tracker entries inside a scroll box, and clones the last marker and circle pair into `QuestMarkers` and `QuestCircles` until there is one per tracked quest, then runs `InitQuestMarker` again.
  - The compass is not changed.
- **Fix in the project:**
  - Add a `MaxTrackedQuests` integer variable (or a constant) on `C_PlayerComponent` and use it in the four places.
  - Create the tracker entries dynamically from `TrackedQuests`: a vertical box in a scroll box, one `QuestTrackerEntry` per tracked quest, rebuilt when the array changes.
  - Create the map markers dynamically from `TrackedQuests` in `WBP_ZoneMap.InitQuestMarker`: `ForEachLoop` over the array, `Create Widget` for a `MapMarker` and add it to the overlay, and store it in `QuestMarkers`. Do the same for the circles.
  - Do the same in `Widget_Compass`: one marker per tracked quest, not indices 0 to 2.
- **UE5 note:**
  - Blueprint bytecode and asset layouts change in UE5, so the mod's byte patch does not carry over. The dynamic approach does.
  - A ListView or TileView with an entry widget class suits an arbitrary number of tracked quests. (Suggestion.)

## 11. UI scale on large monitors

- **Symptom:** the UI is too large at 4K or too small to adjust. Menus such as the bank overflow above about 110%. The HUD is anchored to the top-left corner and drifts from the screen edges when the scale changes.
- **Cause:** the game has no UI scale option. DPI scale comes from `UserInterfaceSettings`, and some HUD parts, such as `WBP_HotSlots`, use stretched anchors with fixed margins.
- **Mod:** SNMAS_UIScale multiplies `UserInterfaceSettings.ApplicationScale` (0.4 to 1.15) from a slider on the Video page, and re-anchors the HUD parts to their screen edges.
- **Fix in the project:**
  - Add a UI scale slider that sets `ApplicationScale` or a DPI curve scale, and save it with the other settings.
  - Anchor HUD widgets to their screen edges in the designer, so they hold at every scale.
  - Cap the scale where the largest menu still fits (about 1.1 for the bank).
- **UE5 note:** unchanged. Use the DPI Scale Rule and a custom DPI curve. (Suggestion: UI Scale in Common UI.)

## 12. Mouse wheel switches loadouts while a menu is open

- **Symptom:** scrolling a menu with the wheel also switches loadouts.
- **Cause:** the wheel is bound to the `LoadoutSwap` and `LoadoutReverse` actions (`BP_PlayerController.CycleLoadout`) and the actions stay active while the cursor is shown.
- **Mod:** SNMAS_LoadoutScroll moves each wheel binding to a Ctrl+Shift+Alt chord while the mouse cursor is shown, and moves it back when it hides.
- **Fix in the project:**
  - Ignore the action while a menu is open: `Consume Input` on the menu widget, or check `ShowMouseCursor` in `CycleLoadout`.
  - Better, set the player controller input mode to UI Only (or Game and UI) when a menu opens, and use an Input Mapping Context or an input priority.
- **UE5 note:** Enhanced Input mapping contexts have priority, so a menu context can consume the wheel. Use it instead of the legacy action mappings. (Suggestion.)

## 13. Loadouts have no quick switch

- **Symptom:** a player with several loadouts cycles with X and Z only. This is a feature request, not a bug.
- **What the game has:** `C_PlayerComponent.ChangeLoadout(NewLoadoutIndex)` does the whole switch, `GetLoadoutCount()` is dynamic, and `WBP_HotSlots` is the R hotbar wheel. Details are in `docs/loadout-wheel.md`.
- **Mod:** SNMAS_LoadoutWheel adds a radial wheel (hold G), loadout icons in the inventory, and one rebindable action per loadout slot.
- **Fix in the project:** a second `WBP_HotSlots`-style wheel fed from the loadout array, calling `ChangeLoadout`. `WBP_HotSlots` refills its slots from the item hotbar and centers the mouse itself, so it needs a loadout mode.
- **UE5 note:** unchanged. Use Enhanced Input for the hold action.

## 14. NPC health bar timers never stop

- **Symptom:** frame rate drifts down over a play session, and the game thread carries work for health bars nobody sees.
- **Cause:**
  - `Widget_AI_Healthbar` has 588 instances on 304 NPCs. Its event `OnHealthChange(Health, MaxHealth)` calls `K2_SetTimerDelegate(HealthChange, 0.0166, looping)`.
  - Each call of `HealthChange` reads the NPC's health through an interface, builds text, sets the text and two progress bars, eases the damage trail with `FInterpTo(..., 0.0166, 5)`, then calls `RetriggerableDelay(3.0)`.
  - The only `K2_ClearAndInvalidateTimerHandle(HealthChangeTimer)` runs when that delay completes. The callback resets the delay on every call, so it never completes. Once a bar has seen one health change, its timer runs until the widget is destroyed.
  - The timer manager runs a looping timer `floor((now - expire) / rate) + 1` times in one frame, so the cost per second is fixed at 60 calls whatever the frame rate. The timer does not care whether the widget is drawn. UE only draws a world widget that was seen in the last 0.5 s, but the Blueprint callback still runs.
  - Source: `TimerManager.cpp` Tick, `UKismetSystemLibrary::RetriggerableDelay`. Found by reading the cooked bytecode, so confirm it in the Blueprint graph.
- **Mod:** SNMAS_Perf, with F9 on, hooks `OnHealthChange` and re-sets the timer at 0.05 s (`HealthBarRate`), at 0.2 s on NPCs farther than `CoopNearDistance` from every player (`HealthBarFarRate`), and clears it 3 s after the last change (`HealthBarIdleSeconds`). The damage trail eases about 3x slower. SNMAS_Diagnostics logs `healthTimerActive` every 60 s.
- **Snap mode (`HealthBarSnap`, default on, F9 on):** no timer and no damage trail. The pre hook queues one write 30 ms later (`HealthBarSnapDelayMs`), after the event has armed its timer. That write clears the `HealthChange` timer and calls `SetPercent` on `HealthBar` and `HealthBar_OverTime` with `HealthPercent`, and `SetText` on `HealthText` with the integer health. The values are the event's own: `OnHealthChange` stores `HealthPercent = Health / MaxHealth`, and `HealthChange` reads the same numbers again from `TargetActor` through `BPI_GetHealth` (fallback `BPI_Generic.GetHP`). The log line `health bar timers:` ends with `snapped=<count>`.
- **What `HealthChange` writes (bytecode):** `HealthText.SetText(IntToText(Health))`, `HealthBar.SetPercent(HealthPercent)`, `HealthBar_OverTime.SetPercent(FInterpTo(OverTime.Percent, HealthPercent, 0.0166, 5))`, then `RetriggerableDelay(3.0)`. When the delay completes it only calls `K2_ClearAndInvalidateTimerHandle(HealthChangeTimer)`. It hides and fades nothing. The bar's hide animation and `RemovalTimer` (20 s) are separate paths, so snap mode leaves them alone.
- **UE4SS v4.0.0 hook behavior (live test):**
  - `RegisterHook` on `Widget_AI_Healthbar_C:OnHealthChange` registers and its pre callback runs, for both a driver call and real damage. The post callback never runs. The same holds for the timer function `HealthChange`: its pre callback ran about 30000 times in 5 minutes, its post callback never.
  - So the mod hooks the pre callback only. It records the widget, and the one second loop re-sets the timer after the event has finished, then clears it after the idle time. The timer runs at the game's 0.0166 s for up to one second after a change.
  - Do not put the re-arm in a post callback. It looks right in a mock and does nothing in the game.
  - Live check: after `OnHealthChange` on 3 widgets, `rearmed=3 cleared=3 waiting=0`. After damage on 2 goblins, `rearmed=16 cleared=16 waiting=0` and `healthTimerActive` stayed at 6.
- **Fix in the project:**
  - Clear the timer when `abs(HealthBar_OverTime.Percent - HealthPercent)` is below 0.001, instead of through a delay the callback resets.
  - Give the callback a `DeltaSeconds` and pass the real value to `FInterpTo`, so the easing looks the same at any timer rate.
  - Call `SetText` only when the integer health changed.
  - Or drop the timer: ease in a widget animation or a Tick that turns itself off once the bar has converged.
- **Engine-side fix for the lead dev (keeps the trail, no timer, no per-frame CPU work):**
  - Draw both bars from one material with the scalar parameters `OldPercent`, `NewPercent` and `ChangeTime`.
  - On a health change, set the three parameters once: `OldPercent` to the value currently shown, `NewPercent` to the new value, `ChangeTime` to the current game time.
  - In the material, compute the shown value on the GPU with the Time node: `lerp(OldPercent, NewPercent, saturate((Time - ChangeTime) / Duration))`, then mask the bar with it. The red trail is the same lerp with a longer `Duration` or a delay.
  - Delete `HealthChange`, `HealthChangeTimer` and the `RetriggerableDelay`. The 3 s clear is then not needed.
- **UE5 note:**
  - `SetTimer` has a max-once-per-frame option in later versions. (Suggestion, name and version not confirmed here.) Use it for any looping timer shorter than a frame.
  - World-space widgets that are never drawn should not run timers at all. Start the timer when the widget becomes visible. (Suggestion.)

## Tools in the repository

- `SNMAS_Diagnostics` (off by default) is the profiler that produced the costs above. F7 measures the top ticking classes, F6 A/B-tests console variables, F8 dumps tick state per class.
- `SNMAS_Benchmark` flies a repeatable camera route. Baseline on `docks-ring` with the frame cap lifted: average 125.0 FPS, 1% low 67.1, 0.1% low 56.5. Run it before and after a change.
- To profile in the project, use Unreal Insights and `stat game`, `stat scenerendering`, `stat unit` and `stat net`.
