# Developer notes: backporting the fixes

For the game's lead developer. Each section is a problem the mods fix or work around, with the fix to make in the project itself. Game build 1.10.2.1, Unreal Engine 4.26.

## How the mods are built

- The mods are UE4SS (v4.0.0) Lua scripts. They run inside the shipped game and change nothing on disk except one optional quest pak.
- Tick intervals are set at runtime through reflection. The mod finds actors and components with `FindAllOf`, then writes `PrimaryActorTick.TickInterval` or `SetComponentTickInterval`, and turns ticking off with `SetActorTickEnabled`. Console variables are set with the engine's console.
- Every fix here can be lifted without the mods. A mod does nothing the editor cannot do: a Blueprint default, a C++ property, or an ini line. The mod exists only because the project cannot be edited from outside.
- Each mod lists the game names it uses in `mods/*/Scripts/names.lua`, and its measured costs are in `mods/*/Scripts/config.lua`.
- Measurements: RTX 4080 SUPER, 4K, Linux with Proton. The game thread sits at 93 to 98% of one core while the GPU is near 40%. Costs are ms per frame from the Diagnostics F7 profile (ticking turned off per class, 15 ms baseline) and are noisy at about 0.3 ms.
- "In UE5" parts name the 4.26 option first, because the game ships on 4.26. Each engine claim has a link to Epic's documentation or names the 4.26 source file. A line marked "design suggestion" is not an engine claim and was not tried in this project.
- "Async or parallel option" parts say what can leave the game thread, or say "none" when the fix is doing less.

## Cheap tricks that look the same

A lot of realtime optimization is smoke and mirrors. The player only has to believe the world. These are the general techniques, each with the section that uses it.

- **Relevance by distance and view:** skip work that no player is near or looking at. Sections 1, 2, 3, 9, 15.
- **Update rate by significance:** the far thing updates at 2 to 15 Hz, the near thing at full rate, and the rate changes with a margin (hysteresis) so objects at an edge do not flip. Sections 1, 3, 9, 14.
- **Time slicing:** a long job runs a fixed budget per frame. The engine's own `s.*TimeLimit` streaming cvars do this (section 5). The mod's NPC scan judges 8 NPCs per frame (section 15).
- **Amortized work queues:** put the work in a queue and drain N items per frame instead of all at once. Sections 14 (one queued write per health bar) and 15 (route replay).
- **Impostors and LOD for logic, not just meshes:** a far NPC does not run movement, animation graph or path following at full cost. A cheap stand-in does the visible part. Sections 3 and 15.
- **Prediction instead of simulation:** compute the answer from a formula when nobody can tell. Section 14 (the health bar trail is a lerp on the GPU) and section 15 (an NPC's walk is replayed along the path it already chose).
- **Do nothing:** turn off a tick that has no event behind it. Section 1.

Threading rules, said once:
- Treat a `UObject` as game-thread only unless the API says otherwise. Copy the numbers you need into a plain struct, work on the struct, and apply the result on the game thread.
- A significance function runs in parallel, so Epic requires it to be thread-safe ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/significance-manager-in-unreal-engine)). A concurrent post callback has the same rule, a sequential one does not.
- Do not hold a raw `UObject` pointer in a task that outlives the frame. Use `TWeakObjectPtr`. This is a project rule of thumb, not an engine claim.
- The AnimBP event graph runs on the game thread ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-optimization-in-unreal-engine)).
- Parallel code only pays when each item is heavy or the count is large. Epic's `ParallelFor` page warns against long or blocking tasks in the task graph ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Core/ParallelFor)). The game thread here is the limit and the task graph is under 15% busy on this game, so first do less, then slice, then parallelize.
- Epic's task system page: UE::Tasks and TaskGraph share one scheduler and worker threads ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/tasks-systems-in-unreal-engine)). `ParallelFor` has flags `Unbalanced` and `BackgroundPriority` ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Core/EParallelForFlags)).
- Async physics exists in UE5 as a project setting and a per step callback. An Epic staff reply says the callback still runs on the game thread ([Physics Settings doc](https://dev.epicgames.com/documentation/unreal-engine/physics-settings-in-the-unreal-engine-project-settings), [Epic staff forum reply](https://forums.unrealengine.com/t/is-async-physics-tick-really-async/2353151/2)). It is no help for AI movement.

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
  - Keep `RPGCharacterMovementComponent` at 0.066 s at most. Why, from the 4.26 source (`Engine/Private/Components/CharacterMovementComponent.cpp`):
    - A tick with an interval gets the real time since its last tick (`FTickFunction::CalculateDeltaTime`, `Engine/Private/TickTaskManager.cpp`), so NPCs walk at the right speed at any rate.
    - `GetSimulationTimeStep` cuts that time into steps of at most `MaxSimulationTimeStep` (0.05 s by default), so a walking NPC does about 20 floor sweeps per second at any interval above 0.05 s. An interval saves steps only against a high frame rate (144 steps per second at 144 FPS). Past 0.066 s the saving stops growing.
    - After `MaxSimulationIterations` (8) steps the rest of the time goes in one large step. At intervals near 0.4 s and above that step can pass through a floor.
    - Movement smoothing (`SmoothClientPosition`) runs only for network proxies on clients, and on a listen server for remote players. A host or solo NPC at 15 Hz moves its mesh in visible steps up close.
  - C++ option for near NPCs: tick movement at a fixed 20 Hz for every NPC and move only the mesh every frame, blending from the last movement position to the current one. This is fixed timestep with render interpolation ([Gaffer on Games, Fix Your Timestep](https://gafferongames.com/post/fix_your_timestep/)). The engine already does the same mesh offset for network proxies in `SmoothClientPosition`, so its code is the model.
  - C++ option: a small manager that sets `TickInterval` per actor by distance to the nearest player, with hysteresis so objects at the edge do not flip.
- **In UE5:**
  - 4.26 first. The Significance Manager plugin exists in 4.26 ([4.26 API](https://docs.unrealengine.com/4.26/API/Plugins/SignificanceManager/USignificanceManager/index.html)). Enable the plugin, add the `SignificanceManager` module to `Build.cs`, register each object with a significance function and an optional post callback, and call `Update` once per frame with every player's view. The project decides what each significance level does ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/significance-manager-in-unreal-engine)).
  - `AActor::SetActorTickInterval` and `UActorComponent::SetComponentTickInterval` exist in 4.26 (`Engine/Classes/GameFramework/Actor.h`, `Engine/Classes/Components/ActorComponent.h`). This is the whole mechanism of the SNMAS_Perf mod.
  - UE5 keeps the same plugin. For thousands of agents the UE5 option is Mass Entity (section 15).
- **Async or parallel option:**
  - None for Blueprint ticks. A Blueprint actor tick runs on the game thread (`Engine/Private/Actor.cpp`, `AActor::TickActor`), so the win is doing less.
  - Tick order: `FTickFunction::AddPrerequisite` (`Engine/Classes/Engine/EngineBaseTypes.h`) makes one tick wait for another. `bRunOnAnyThread` defaults to false and is honored only when concurrent ticks are allowed (`Engine/Private/TickTaskManager.cpp`). Set it only on a native component whose tick touches no other object.
  - Time slicing a queue over frames is the cheap form of parallelism here. The manager that sets intervals can judge a fixed number of actors per frame (the mod does 8 per frame for the NPC route simulation, section 15).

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
- **In UE5:**
  - 4.26 first. Niagara exists in 4.26 and has an Effect Type for scalability (the 4.26 Python API lists `NiagaraSystemScalabilitySettings`, [4.26 Python API](https://docs.unrealengine.com/4.26/en-US/PythonAPI/class/NiagaraSystemScalabilitySettings.html)). The game ships Cascade (`ParticleSystemComponent` in the profile), so using Niagara means remaking the effects.
  - An Effect Type sets a max distance, a cull reaction for effects that fail the checks, and a cap on instances that keeps the most significant ones ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Plugins/Niagara/UNiagaraEffectType)). This is what `StopTickBeyond` does by hand.
  - The Niagara parallel tick cvars `fx.ParallelSystemSimTick` and `fx.ParallelSystemInstanceTick` are named in the 4.26 exe strings. Untested here and unmeasured.
- **Async or parallel option:**
  - Already used: `FX.BatchAsync` and `FX.EarlyScheduleAsync` (see Fix above). Only particle worker work moves, the component tick stays on the game thread.
  - The rest is doing less: cull by distance and by draw time.

## 3. Skeletal mesh animation updates

- **Symptom:** 3.3 ms per frame of skeletal mesh ticking, including NPCs that are off screen.
- **Cause:** `SkeletalMeshComponent` ticks and poses every frame. Animation Rate Optimization and visibility-based tick are not enabled for NPCs.
- **Mod:** `SkeletalMeshURO` in SNMAS_Perf turns on `bEnableUpdateRateOptimizations` for meshes the player does not own, and sets `VisibilityBasedAnimTickOption` to 2 (`OnlyTickMontagesWhenNotRendered`). Components are throttled to 0.5 s at most.
- **Fix in the project:**
  - Blueprint: on each NPC mesh, enable "Enable Update Rate Optimizations" and set "Visibility Based Anim Tick Option" to "Only Tick Montages When Not Rendered".
  - Keep the player's own mesh untouched.
  - `a.ForceParallelAnimUpdate` measured +0.17 ms in solo play, and the mod leaves it off because it can crash an Animation Blueprint that touches game state. Instead enable "Allow Multi Threaded Animation Update" per Animation Blueprint, after checking it only reads thread-safe data.
- **In UE5:**
  - 4.26 first. URO (`bEnableUpdateRateOptimizations`, `FAnimUpdateRateParameters`) and `EVisibilityBasedAnimTickOption` exist in 4.26 (`Engine/Classes/Components/SkinnedMeshComponent.h`, `SkeletalMeshComponent.h`). `OnlyTickMontagesWhenNotRendered` skips the AnimBP graph while the mesh is not drawn.
  - The Animation Budget Allocator plugin exists in 4.26 ([4.26 API](https://docs.unrealengine.com/4.26/API/Plugins/AnimationBudgetAllocator/USkeletalMeshComponentBudgeted/index.html)). It limits animation to a fixed millisecond budget, favors the closest and most significant meshes, and can interpolate between updates ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-budget-allocator-in-unreal-engine)). The game exe has no `a.Budget.*` cvar, so the project has to enable the plugin and use `SkeletalMeshComponentBudgeted`.
  - Epic's guidance: aim for 15 Hz or lower at range with URO, and use the Budget Allocator to control AnimBP tick rates ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-optimization-in-unreal-engine)).
- **Async or parallel option:**
  - Parallel animation update. The conditions are in `UAnimInstance::NeedsImmediateUpdate`, and root motion blocks it ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-optimization-in-unreal-engine)). The AnimBP event graph always runs on the game thread. The current docs add a Thread Safe Update Animation override whose logic runs on workers ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-optimization-in-unreal-engine)). 4.26 does not have it: `Engine/Classes/Animation/AnimInstance.h` declares no thread safe update function.
  - Fast Path copies member variables without the Blueprint VM, and any calculation in the graph breaks it ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/animation-optimization-in-unreal-engine)).

## 4. Slate widget updates

- **Symptom:** UI cost on the game thread.
- **Cause:** a 0.68 ms saving was measured with `Slate.EnableGlobalInvalidation 1`, but it froze widgets that the mods add at runtime, so the mods leave it off. Widgets with per-frame bindings and the 88 loot widgets (`WA_LootActorWidget_C`, 2.0 ms) are the likely cost.
- **Mod:** `WA_LootActorWidget_C` is throttled to 0.5 s in SNMAS_Perf.
- **Fix in the project:**
  - Replace property bindings in UMG with event-driven updates.
  - Give loot widgets a draw distance, and tick them at a low rate.
  - Test `Slate.EnableGlobalInvalidation 1` in the project, where all widgets are known to invalidate correctly.
- **In UE5:**
  - 4.26 first. `UInvalidationBox`, `URetainerBox` and `UListView` exist in the 4.26 UMG source (`Engine/Source/Runtime/UMG/Public/Components/`). An Invalidation Box caches its children's geometry and repaints only on change. A Retainer renders to a texture, costs more memory, and Epic suggests trying the Invalidation Box first ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/invalidation-in-slate-and-umg-for-unreal-engine)).
  - `Slate.EnableGlobalInvalidation` applies invalidation to the whole window and turns Invalidation Boxes inside it off ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/invalidation-in-slate-and-umg-for-unreal-engine)). The page does not say it is the default, so test it in the project.
- **Async or parallel option:** none. The saving is fewer widget updates.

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
- **In UE5:**
  - 4.26 first. The project already has `s.AsyncLoadingThreadEnabled` and `s.UseBackgroundLevelStreaming` on. The four `s.*TimeLimit` cvars are per frame time slices, and raising them did not shorten this load.
  - World Partition splits the world into cells streamed by distance from a streaming source, and replaces sublevels ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)). It is documented for UE5 only. I found no 4.26 page for it.
  - PSO precaching collects PSOs and compiles them asynchronously with no play session ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/pso-precaching-for-unreal-engine)). The page does not give the release. In 4.26 the option is the recorded cache above.
- **Async or parallel option:**
  - Already used: the async loading thread and background streaming. The remaining load cost is game-thread work in `BP_PlayerCharacter_C` construction, which cannot move off the thread. Find it first (Unreal Insights, Loading channel).
  - The streaming time limits trade frame time against load speed. That is time slicing, tune it by measuring.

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
- **In UE5:**
  - 4.26 first. The cascaded shadow map cvars above are the 4.26 options.
  - Virtual Shadow Maps split the shadow map into 128 by 128 pages and render only the pages that visible pixels need. They are designed for Nanite, and non-Nanite geometry is much more expensive to render into them ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/virtual-shadow-maps-in-unreal-engine)). The game has no Nanite, so a move to UE5 should re-measure and may keep cascaded maps.
  - Projects created before UE5.0 opt in, new projects get VSM by default ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/virtual-shadow-maps-in-unreal-engine)).
- **Async or parallel option:** none for the game thread. This cost is on the GPU. The parallel render cvars (`r.Parallel*`, `r.RHICmd*`) move render and RHI thread work and do not lower the game thread time.

## 7. Main menu and loading screens run the GPU flat out

- **Symptom:** the GPU is at full load in the title screen and on loading screens.
- **Cause:** the menu renders a 3D scene (landscape, tessellated water, foliage, sky) and the game ships no frame cap.
- **Mod:** `MenuFrameCap` and `MenuScreenPercentage` in SNMAS_Perf, off by default. Only `/Game/Maps/Menus/PersistantMenu` and `TitleScreen` are capped. `LoadIn` and `TransitionMap` stay uncapped, because the streaming budgets are per frame.
- **Fix in the project:** set `t.MaxFPS` (for example 60) when a menu map is active and clear it when the game map loads. Offer a frame cap in the Video options.
- **In UE5:** nothing new to add. `t.MaxFPS` is the same console variable in 4.26 (`Engine/Private/UnrealEngine.cpp`). Apply it per map from the game instance.
- **Async or parallel option:** none.

## 8. Ghost mode costs frames

- **Symptom:** after death, frame rate drops.
- **Cause:** ghost mode adds a shadow-casting point light that follows the ghost, and a full-screen fog post-process.
- **Mod:** SNMAS_Perf turns off the light's shadows (`GhostLightShadows = false`). The fog strength is optional (`GhostPostProcessWeight`).
- **Fix in the project:** turn off "Cast Shadows" on the ghost light, and lower the fog post-process weight or make it cheaper.
- **In UE5:** nothing new to add. The fix is a light property.
- **Async or parallel option:** none.

## 9. Co-op host frame rate falls as players move apart

- **Symptom:** a host's FPS drops when the guest is far away.
- **Cause:**
  - The listen-server host simulates the world around every player, on one game thread.
  - Measured at 4K, RTX 4080 SUPER, game thread at 95%: 104 to 121 FPS alone, 78 FPS with the guest 140 m away, 55 to 68 FPS at 200 m.
  - Live values: net driver `SteamNetDriver`, `MaxNetTickRate` 120, NPC `NetUpdateFrequency` 60, `net.UseAdaptiveNetUpdateFrequency` 0.
  - Replicated actors near the guest tick at the full rate on the host, because the host must simulate them.
- **Mod:** SNMAS_Perf measures the distance to the nearest player. Everything within 100 m of any player keeps the full tick rate. The usual distance bands apply beyond that. Throttling by distance to the host only made the guest see stutter.
  - Optional and off by default: `NetUpdateByDistance` lowers `NetUpdateFrequency` for `BP_AI_Character_C` by distance (53 near, 10 beyond 100 m, 2 beyond 250 m).
  - `CoopRemoteTickRate` (30) ticks objects near a remote player at 30 Hz. It applies only with `CoopThrottleReplicated = true`, which is off by default.
- **Finding, 0.1.5-beta.1 live test:**
  - A guest saw NPC health bars update 0.5 to 2 s late on some hits when either machine had F9 on, and normally with both off. A later test with `CoopRemoteTickRate` 15 plus `NetUpdateByDistance` also moved NPCs late and made arrows hard to aim.
  - Likely causes, not yet confirmed one by one: the host slowing replicated actors (0.15 to 0.5 s) and the guest slowing health bar widget components. A world-space widget redraws only in its component's tick (`UWidgetComponent::TickComponent`, `UMG/Private/Components/WidgetComponent.cpp:1113`), so a 0.5 s interval is 0.5 s of stale bar.
  - So in co-op the host throttles only local classes (particles, loot widgets), and neither side touches health bar widgets or their timers. Solo play keeps the full set.
- **Fix in the project:**
  - Lower `NetUpdateFrequency` on NPCs, and set `MinNetUpdateFrequency` (for example 2 to 10). Turn on `net.UseAdaptiveNetUpdateFrequency 1`. It was 0 and showed +0.17 ms in solo, so test it in co-op.
  - Set `NetCullDistanceSquared` on NPCs, plants and props to the distance a player can see.
  - Use dormancy (`SetNetDormancy` with `DORM_DormantAll`) for actors that rarely change, such as plants, switches and props. Wake them with `FlushNetDormancy` on change.
  - Lower `MaxNetTickRate` from 120 and set `NetServerMaxTickRate` to the rate the game needs (30 to 60).
  - Write a `ReplicationGraph` node in UE4 with spatial cells (`UReplicationGraphNode_GridSpatialization2D`), so each connection only gathers actors near its pawn.
  - Tick throttling on the host needs a tick interval per actor by distance to the nearest player, with a full-rate zone around every player (see section 1).
- **In UE5:**
  - 4.26 first. `NetUpdateFrequency` and `MinNetUpdateFrequency`, `NetCullDistanceSquared` (`Engine/Private/NetDriver.cpp`), `SetNetDormancy` and `FlushNetDormancy` (`Engine/Classes/GameFramework/Actor.h`) all exist in 4.26. Epic's networking overview says to use dormancy and lists relevancy control ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/networking-overview-for-unreal-engine)).
  - The Replication Graph plugin exists in 4.26 ([4.26 API](https://docs.unrealengine.com/4.26/API/Plugins/ReplicationGraph/UReplicationGraphNode/index.html), grid node [4.27 API](https://docs.unrealengine.com/4.27/API/Plugins/ReplicationGraph/UReplicationGraphNode_GridSpatia-/index.html)). Nodes persist, hold precomputed lists, are shared across connections, and group actors in grid cells so a client gets the list for its area ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/replication-graph-in-unreal-engine)).
  - Push model replication has a per property flag in 4.26 (`FDoRepLifetimeParams::bIsPushBased`, [4.26 API](https://docs.unrealengine.com/4.26/API/Runtime/Engine/Net/FDoRepLifetimeParams/index.html)). Mark the property dirty on every change ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Engine/UNetPushModelHelpers)). Test it with Blueprint writes in a packaged build before relying on it.
  - Iris is an opt-in replication system beside the existing one, aimed at larger worlds, more players and lower server cost. Epic labels it experimental and says to use caution when shipping with it ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/iris-replication-system-in-unreal-engine)).
  - World Partition has a "Client Only Visible" option, so cells of a partition are streamed on clients and not on a dedicated server ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine)).
  - The Significance Manager can drive tick interval and `NetUpdateFrequency` from one distance to the nearest player (design suggestion, not tried here).
- **Async or parallel option:**
  - None for the replication gather. The fix is gathering less: Replication Graph cells, dormancy, cull distance.
  - `net.IpNetDriverUseReceiveThread` moves socket reads to a thread. It does not lower game-thread tick time, and the game uses `SteamNetDriver`.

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
- **In UE5:**
  - 4.26 first. `UListView` exists in the 4.26 UMG source (`Engine/Source/Runtime/UMG/Public/Components/ListView.h`). It builds one entry widget per item of an array, which fits an arbitrary number of tracked quests.
  - The byte patch targets this build's cooked Blueprint bytecode, so it does not carry to another build. The dynamic approach does.
- **Async or parallel option:** none.

## 11. UI scale on large monitors

- **Symptom:** the UI is too large at 4K or too small to adjust. Menus such as the bank overflow above about 110%. The HUD is anchored to the top-left corner and drifts from the screen edges when the scale changes.
- **Cause:** the game has no UI scale option. DPI scale comes from `UserInterfaceSettings`, and some HUD parts, such as `WBP_HotSlots`, use stretched anchors with fixed margins.
- **Mod:** SNMAS_UIScale multiplies `UserInterfaceSettings.ApplicationScale` (0.4 to 1.15) from a slider on the Video page, and re-anchors the HUD parts to their screen edges.
- **Fix in the project:**
  - Add a UI scale slider that sets `ApplicationScale` or a DPI curve scale, and save it with the other settings.
  - Anchor HUD widgets to their screen edges in the designer, so they hold at every scale.
  - Cap the scale where the largest menu still fits (about 1.1 for the bank).
- **In UE5:** nothing new to add. `UUserInterfaceSettings::ApplicationScale` exists in 4.26 (`Engine/Classes/Engine/UserInterfaceSettings.h`).
- **Async or parallel option:** none.

## 12. Mouse wheel switches loadouts while a menu is open

- **Symptom:** scrolling a menu with the wheel also switches loadouts.
- **Cause:** the wheel is bound to the `LoadoutSwap` and `LoadoutReverse` actions (`BP_PlayerController.CycleLoadout`) and the actions stay active while the cursor is shown.
- **Mod:** SNMAS_LoadoutScroll moves each wheel binding to a Ctrl+Shift+Alt chord while the mouse cursor is shown, and moves it back when it hides.
- **Fix in the project:**
  - Ignore the action while a menu is open: `Consume Input` on the menu widget, or check `ShowMouseCursor` in `CycleLoadout`.
  - Better, set the player controller input mode to UI Only (or Game and UI) when a menu opens, and use an Input Mapping Context or an input priority.
- **In UE5:**
  - 4.26 first. `UInputComponent` has `Priority` and `bBlockInput` (`Engine/Classes/Components/InputComponent.h`). A menu input component with a higher priority and `bBlockInput` set can take the wheel.
  - Enhanced Input (UE5) puts actions in mapping contexts with a priority. With several contexts mapping one action, the highest priority wins and the others are ignored ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/enhanced-input-in-unreal-engine)).
- **Async or parallel option:** none.

## 13. Loadouts have no quick switch

- **Symptom:** a player with several loadouts cycles with X and Z only. This is a feature request, not a bug.
- **What the game has:** `C_PlayerComponent.ChangeLoadout(NewLoadoutIndex)` does the whole switch, `GetLoadoutCount()` is dynamic, and `WBP_HotSlots` is the R hotbar wheel. Details are in `docs/loadout-wheel.md`.
- **Mod:** SNMAS_LoadoutWheel adds a radial wheel (hold G), loadout icons in the inventory, and one rebindable action per loadout slot.
- **Fix in the project:** a second `WBP_HotSlots`-style wheel fed from the loadout array, calling `ChangeLoadout`. `WBP_HotSlots` refills its slots from the item hotbar and centers the mouse itself, so it needs a loadout mode.
- **In UE5:** Enhanced Input Input Actions are data assets and replace Action and Axis mapping names ([doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/enhanced-input-in-unreal-engine)). Use one for the hold action.
- **Async or parallel option:** none.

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
- **In UE5:**
  - 4.26 first. `FTimerManager::SetTimer` in 4.26 has only loop and first delay (`Engine/Public/TimerManager.h`). There is no flag for a looping timer that expires several times in one frame.
  - UE5 has that flag: `FTimerManagerTimerParameters::bMaxOncePerFrame` ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Engine/FTimerManagerTimerParameters)) and the Blueprint `K2_SetTimer` input ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Engine/UKismetSystemLibrary/K2_SetTimer)). A looping timer then runs once when it would otherwise fire several times in the frame. The pages do not state the release.
  - The material fix above works in 4.26. It needs no timer, so it needs no flag.
  - A world widget that is never drawn should not run a timer at all. Start it when the widget becomes visible (design suggestion).
- **Async or parallel option:** none. The fix deletes the work.

## 15. NPC movement is the largest single tick cost

- **Symptom:** frame rate depends on how many NPCs are loaded, even indoors with none in view.
- **Measurement (freeze test, 2026-12-03):**
  - Setup: slot 1 character, indoors in Windless Woods West, same camera in every run. 374 `RPGCharacterMovementComponent` instances in the loaded levels (the player excluded). `SetComponentTickEnabled` false then true on all of them. `stat unit` read 6 to 8 s after each switch.
  - Movement ticking: 123.5 FPS, game thread 7.38 ms, GPU 7.50 ms. Frozen: 147.8 FPS, game 6.30 ms, GPU 6.75 ms.
  - Second pair: 118.6 FPS, game 7.69 ms. Frozen: 155.0 FPS, game 5.95 ms, GPU 6.52 ms. This pair overstates the cost. Turning ticks back on for all 374 also started about 170 the game keeps off (NPCs with no data asset), so use the first pair.
  - Reading: all NPC movement is worth about +20 percent FPS and about 1.1 ms per frame. That is an upper bound, since frozen NPCs do not move.
  - Only about 45 of the 374 components tick in normal play. The cost is in those.
  - The component tick alone is about 0.5 ms per frame at 110 FPS, so freezing also skips work charged elsewhere. GPU time fell too, and the cause was not checked.
  - Profiler run (SNMAS_Native): `CompTick RPGCharacterMovementComponent` 74 ms per second, 2182 calls per second, 34 us each.
- **Mod: NpcSim in SNMAS_Perf. Tested, no measurable gain, off by default.**
  - Idea: an NPC that is far from every player (`NpcSimDistance`, 5000 units), not drawn in the last 2 s, and not in combat or dialogue keeps its behavior tree. Its movement tick is off. The mod places it along the navmesh path the game already chose, every 0.5 s. Near a player or when drawn, the real component takes over again.
  - It also freezes far, unseen NPCs that stand still.
  - Result (2026-12-03, 3 off and on pairs per spot): indoors 152.6 off vs 149.7 on, outdoors facing town 146.9 off vs 142.6 on. Run noise was 130 to 160 FPS. The Lua side costs about 0.15 ms per frame.
  - It covered 3 to 9 walking and 16 to 25 standing NPCs of the about 45 that tick.
  - Why freezing a standing NPC saves almost nothing: with zero velocity, `UCharacterMovementComponent::PhysWalking` skips the move, and `FindFloor` reuses the cached floor when the base is static and blocks the capsule (`Engine/Private/Components/CharacterMovementComponent.cpp`, 4.26). A standing NPC does no sweep.
  - So the cost is in walking NPCs, and most walkers are near the player or in view, where no trick can freeze them. A fix has to make their walk cheaper: fewer NPCs walking at once, or a tick interval for walkers out of view (section 1).
  - Not checked in game: following a replayed walker into view, a task starting while frozen, dialogue with a frozen NPC.
- **Mod: NpcNavWalk in SNMAS_Perf. Tested, no FPS gain, off by default.**
  - Idea: set `DefaultLandMovementMode` and `GroundMovementMode` of every NPC to `MOVE_NavWalking`. `PhysNavWalking` projects onto the navmesh with `FindNavFloor` and does no `FindFloor` sweep (`Engine/Private/Components/CharacterMovementComponent.cpp`, 4.26).
  - Result (2026-12-03, busy spot facing the harbor town, 3 off and on pairs of 3 windows of 20 s): 135.1 FPS off vs 137.3 on. Run to run spread was 123 to 150. Indoors the pairs also showed no effect.
  - Only 10 to 15 of the 349 NPC movement components are in `Walking` at a time. The rest are in `None`. Few NPCs can gain from a cheaper walk.
  - With the mod on, 334 to 336 components held `NavWalking` as ground mode, but only 4 to 8 were in it. The game or the engine's off-navmesh fallback to `Walking` (`CharacterMovementComponent.cpp:5166`) puts some back. The cause was not isolated.
  - `bSweepWhileNavWalking` defaults to true, so the move itself still sweeps. `SetNavWalkingPhysics(true)` makes the capsule ignore `WorldStatic` and `WorldDynamic`, so an NPC could clip geometry the navmesh does not cover.
  - Not checked in game: stairs and ramps, obstacle avoidance, dialogue, combat.
- **Smoke and mirrors approach:**
  - Three tiers by significance. Full: the real movement component. Reduced: the same component at a 0.066 s interval (longer intervals let NPCs fall through floors, section 1). Asleep: no movement tick, a cheap replay of the walk.
  - The replay is a point on a stored path at the right time of day. Nobody sees it, so it only has to be in the right place when someone looks.
  - Hand back near the player with a floor trace so the NPC does not float.
- **What 4.26 allows:**
  - The Significance Manager plugin ([4.26 API](https://docs.unrealengine.com/4.26/API/Plugins/SignificanceManager/USignificanceManager/index.html)) drives the tier. Component tick control is `SetComponentTickInterval` and `SetComponentTickEnabled`.
  - `NetworkSmoothingMode` on the movement component is documented in its header as the smoothing mode for simulated proxies (`Engine/Classes/GameFramework/CharacterMovementComponent.h`). It matters on a client, so set it to `Disabled` for NPCs that client cannot see.
  - `MOVE_NavWalking` exists in 4.26. The component keeps the last location projected on the navmesh for it (same header). NpcNavWalk measured it, see above: no gain.
  - Tick interval by distance, as in section 1.
- **In UE5:**
  - Mass Entity stores data in fragments, groups entities with the same fragments in archetypes, and runs stateless processors over them ([Mass Entity doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/overview-of-mass-entity-in-unreal-engine)). It is documented as available in UE5, and I found no 4.26 page for it.
  - Mass Simulation LOD load balances the entity calculations and groups entities by LOD. Representation LOD uses distance and visibility, and a subsystem switches between an Actor and an entity and pools the spawned Actors ([Mass Gameplay doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/overview-of-mass-gameplay-in-unreal-engine)). These are the three tiers above, built in.
  - MassAI walks entities along ZoneGraph lanes. MassCrowd tracks entities wandering on the zone graph, and lanes can be closed with a density ([MassCrowd API](https://dev.epicgames.com/documentation/unreal-engine/API/Plugins/MassCrowd)). A path follow processor moves them along a ZoneGraph path ([MassZoneGraphNavigation API](https://dev.epicgames.com/documentation/unreal-engine/API/Plugins/MassZoneGraphNavigation)). This replaces the replay along the navmesh path.
  - Mass replication is experimental for UE5.1 per Epic ([Mass Gameplay doc](https://dev.epicgames.com/documentation/en-us/unreal-engine/overview-of-mass-gameplay-in-unreal-engine)), which matters for co-op.
  - Cost: Mass is a different architecture from a Blueprint NPC with a behavior tree. For this project the 4.26 route above is the smaller change.
- **Async or parallel option:**
  - The replay is plain math on stored points. A `ParallelFor` over plain arrays ([API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Core/ParallelFor)) is possible, but a few hundred NPCs at 2 Hz do not need it. Time slice instead (a cursor, 8 per frame), then apply the locations on the game thread.
  - Do not move the character movement component to another thread. It is a game-thread component that touches the world.
  - A Mass processor can state that it needs the game thread (`bRequiresGameThreadExecution`, [FMassSubsystemRequirements API](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/MassEntity/FMassSubsystemRequirements)). Keep processors that touch Actors on it.
- **C++ sketch for the NPC class (4.26, the calls match `Plugins/Runtime/SignificanceManager/Source/SignificanceManager/Public/SignificanceManager.h`, not compiled):**

```cpp
// MyGame.Build.cs: PrivateDependencyModuleNames.Add("SignificanceManager")
// Enable the SignificanceManager plugin in the .uproject.
// Call USignificanceManager::Update once per frame (for example from the game viewport client)
// with the transform of EVERY player pawn, not only the local one, or the host throttles NPCs near a guest.

enum class ENpcTier : uint8 { Full, Reduced, Asleep };

void ANpcBase::BeginPlay()
{
	Super::BeginPlay();
	if (USignificanceManager* SM = FSignificanceManagerModule::Get(GetWorld()))
	{
		SM->RegisterObject(this, TEXT("Npc"),
			[](USignificanceManager::FManagedObjectInfo* Info, const FTransform& View)
			{
				const AActor* A = CastChecked<AActor>(Info->GetObject());
				return 1.f - FMath::Clamp(FVector::Dist(A->GetActorLocation(), View.GetLocation()) / 20000.f, 0.f, 1.f);
			},
			USignificanceManager::EPostSignificanceType::Sequential,
			[](USignificanceManager::FManagedObjectInfo* Info, float Old, float New, bool bUnregistered)
			{
				if (!bUnregistered) CastChecked<ANpcBase>(Info->GetObject())->ApplyTier(New);
			});
	}
}

void ANpcBase::ApplyTier(float Sig)
{
	// Different enter and exit values so an NPC at the edge does not flip every frame.
	ENpcTier Want = Sig > (Tier == ENpcTier::Full ? 0.70f : 0.75f) ? ENpcTier::Full
	              : Sig > (Tier == ENpcTier::Reduced ? 0.45f : 0.50f) ? ENpcTier::Reduced : ENpcTier::Asleep;
	if (WasRecentlyRendered(2.f)) Want = ENpcTier::Full;
	if (Want == Tier) return;
	const ENpcTier Old = Tier;
	Tier = Want;

	UCharacterMovementComponent* Move = GetCharacterMovement();
	switch (Tier)
	{
	case ENpcTier::Full:
		Move->SetComponentTickInterval(0.f);
		Move->SetComponentTickEnabled(true);
		Move->NetworkSmoothingMode = ENetworkSmoothingMode::Exponential;
		GetMesh()->bEnableUpdateRateOptimizations = false;
		if (Old == ENpcTier::Asleep) GetWorld()->GetSubsystem<UNpcRouteSim>()->HandBack(this); // snap to floor
		break;
	case ENpcTier::Reduced:
		Move->SetComponentTickInterval(0.066f);
		Move->SetComponentTickEnabled(true);
		GetMesh()->bEnableUpdateRateOptimizations = true;
		break;
	case ENpcTier::Asleep:
		Move->SetComponentTickEnabled(false);
		Move->NetworkSmoothingMode = ENetworkSmoothingMode::Disabled;
		GetWorld()->GetSubsystem<UNpcRouteSim>()->Add(this, GetCurrentNavPath());
		break;
	}
}

// The queue. Plain data per route, a cursor, a fixed number of routes per frame.
UCLASS()
class UNpcRouteSim : public UWorldSubsystem, public FTickableGameObject
{
	GENERATED_BODY()
	struct FRoute { TWeakObjectPtr<ANpcBase> Npc; TArray<FVector> Points; float Along = 0.f; double LastStep = 0.0; };
	TArray<FRoute> Routes;
	int32 Cursor = 0;
public:
	virtual void Tick(float) override
	{
		const int32 N = FMath::Min(8, Routes.Num());
		for (int32 k = 0; k < N; ++k)
		{
			Cursor = (Cursor + 1) % Routes.Num();
			Step(Routes[Cursor]); // move Along by WalkSpeed * time since LastStep, SetActorLocation on the point
		}
	}
	virtual TStatId GetStatId() const override { RETURN_QUICK_DECLARE_CYCLE_STAT(UNpcRouteSim, STATGROUP_Tickables); }
	void Add(ANpcBase*, const TArray<FVector>&);
	void HandBack(ANpcBase*);
	void Step(FRoute&);
};
```

## 16. Quest markers on a co-op client

- The game finds a turn-in NPC with `GetAllActorsOfClass(BP_AI_NPC)`. Measured in co-op: the host has 371 NPC actors, the client 58, and none of the named level NPCs. So on a client the compass and map get no position for a quest that waits for its turn-in.
- Finished quest parts (`Complete`) also carry no NPC and no location, so the game shows no marker for them even on the host.
- SNMAS_QuestTracker reads each quest's static data and falls back to `Scripts/npcpos.lua`, a list of NPC positions. The list is a snapshot, so a roaming NPC may stand elsewhere.
- Regenerate it on a host in a world: run the TestDriver command `npcdump` (`tools/drive.sh "npcdump"`), then `python3 tools/gen_npcpos.py mods/SNMAS_TestDriver/npcs.txt`.

## Tools in the repository

- `SNMAS_Diagnostics` (off by default) is the profiler that produced the costs above. F7 measures the top ticking classes, F6 A/B-tests console variables, F8 dumps tick state per class.
- `SNMAS_Benchmark` flies a repeatable camera route. Baseline on `docks-ring` with the frame cap lifted: average 125.0 FPS, 1% low 67.1, 0.1% low 56.5. Run it before and after a change.
- `SNMAS_ProfilerOverlay` shows FPS, frame time, game, render and GPU ms, NPCs ticking, and the top 8 costs, once a second. It reads the engine's own thread time globals. Measured cost: the native profiler 8 to 9 ms per second (0.9 percent), the overlay's Lua 10 to 11 ms per second.
- To profile in the project, use Unreal Insights and `stat game`, `stat scenerendering`, `stat unit` and `stat net`.
