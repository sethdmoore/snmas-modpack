-- Mock UE4SS and game objects to run SNMAS_Perf and SNMAS_Diagnostics outside the game.
-- Usage: lua5.4 tests/mock.lua <mods dir> [reload]
local MODS = arg[1]
package.path = MODS .. "/shared/?/?.lua;" .. package.path
-- MOCK_GPU=<preset> runs SNMAS_Perf with that GpuPreset and an 80 percent resolution scale.
local realDofile = dofile
local perfEnv = os.getenv("MOCK_GPU") or os.getenv("MOCK_HB") or os.getenv("MOCK_HBHOOK") or os.getenv("MOCK_HBSNAP") or os.getenv("MOCK_SHADOW") or os.getenv("MOCK_WX") or os.getenv("MOCK_LOAD") or os.getenv("MOCK_MENUCAP") or os.getenv("MOCK_MPCOSMETIC") or os.getenv("MOCK_MPLATE") or os.getenv("MOCK_NETRATE") or os.getenv("MOCK_EXEMPT") or os.getenv("MOCK_NPCSIM") or os.getenv("MOCK_COOPSAFE")
if true then
  function dofile(path)
    local cfg = realDofile(path)
    -- The mock steps run in microseconds, so the once-a-second checks would never fire. Check every frame instead.
    if path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) and not os.getenv("MOCK_SLOWCHECK") then
      cfg.MenuCheckSeconds, cfg.PawnCheckSeconds = 0, 0
    end
    if perfEnv and path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) then
      cfg.GpuPreset, cfg.ScreenPercentage = os.getenv("MOCK_GPU"), 80
      if os.getenv("MOCK_MENUCAP") then cfg.MenuFrameCap = 60 end
      if MP_P2 or os.getenv("MOCK_MP") or os.getenv("MOCK_CLIENT") or os.getenv("MOCK_MPCOSMETIC") or os.getenv("MOCK_MPLATE") or os.getenv("MOCK_EXEMPT") or os.getenv("MOCK_HB") or os.getenv("MOCK_COOPSAFE") then cfg.CoopMaxRescanPerFrame = 100 end
      if os.getenv("MOCK_HB") then cfg.HealthBarTimer = true end
      if os.getenv("MOCK_NPCSIM") then cfg.NpcSim = true cfg.NpcNavWalk = true end
      if os.getenv("MOCK_HBHOOK") then cfg.HealthBarIdleSeconds = 0 cfg.HealthBarSnap = false end
      if os.getenv("MOCK_EXEMPT") then cfg.CoopRemoteExempt = { RPGCharacterMovementComponent = true } end
      if os.getenv("MOCK_NETRATE") then
        cfg.NetUpdateByDistance, cfg.NetUpdateClasses, cfg.CoopMaxRescanPerFrame = true, { ["BP_AI_NPC_C"] = true }, 100
      end
    end
    -- The default leaves replicated actors alone. These scenarios test the opt-in throttle.
    if (os.getenv("MOCK_MP") or os.getenv("MOCK_MPLATE") or os.getenv("MOCK_NETRATE") or os.getenv("MOCK_EXEMPT"))
        and path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) then
      cfg.CoopThrottleReplicated = true
    end
    if os.getenv("MOCK_SHADOW") and path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) then
      cfg.ShadowPreset = os.getenv("MOCK_SHADOW")
      if os.getenv("MOCK_SHADOW_GPU") then cfg.GpuPreset = os.getenv("MOCK_SHADOW_GPU") end
    end
    if path:find("SNMAS_Diagnostics", 1, true) and path:find("config.lua", 1, true) then
      cfg.Hotkeys = not os.getenv("MOCK_NOHOTKEYS")
    end
    if os.getenv("MOCK_WX") and path:find("SNMAS_Diagnostics", 1, true) and path:find("config.lua", 1, true) then
      cfg.TimeProperty = "Time"
      cfg.ABWeather = "Snowy"
    end
    return cfg
  end
end
-- MOCK_TIMED=1 wraps every callback the way SNMAS_Native does, so a run proves the mods behave the same when timed.
local CALLBACK_GLOBALS = { "LoopInGameThreadWithDelay", "LoopInGameThreadAfterFrames", "LoopAsync", "ExecuteWithDelay",
  "ExecuteAsync", "ExecuteInGameThread", "ExecuteInGameThreadWithDelay", "ExecuteInGameThreadAfterFrames", "RegisterHook",
  "RegisterKeyBind", "RegisterKeyBindAsync", "NotifyOnNewObject", "RegisterLoadMapPostHook", "RegisterConsoleCommandHandler",
  "RegisterConsoleCommandGlobalHandler" }
local pristine
TIMED = { reports = {}, flushes = 0 }
local function InstallTiming(mod)
  if not pristine then
    pristine = {}
    for _, n in ipairs(CALLBACK_GLOBALS) do pristine[n] = rawget(_G, n) end
  end
  for _, n in ipairs(CALLBACK_GLOBALS) do _G[n] = pristine[n] end
  _G.SNMAS_CallbacksWrapped = nil
  SNMAS_Now = function() return os.clock() * 1e6 end
  SNMAS_IsProfiling = function() return true end
  SNMAS_ReportLoop = function(key, us, calls)
    local r = TIMED.reports[key] or { us = 0, calls = 0 }
    r.us, r.calls, TIMED.reports[key] = r.us + us, r.calls + calls, r
    TIMED.flushes = TIMED.flushes + 1
  end
  local f = assert(io.open(assert(os.getenv("CALLBACKS_LUA"), "set CALLBACKS_LUA"), "rb"))
  local code = f:read("a")
  f:close()
  assert(load('local SNMAS_MOD = "' .. mod .. '"\n' .. code, "=callbacks"))()
end
local function LoadMods()
  for _, m in ipairs({ "SNMAS_Perf", "SNMAS_Diagnostics" }) do
    if os.getenv("MOCK_TIMED") then InstallTiming(m) end
    -- Each UE4SS mod runs in its own Lua state, so each gets a fresh copy of the shared library.
    package.loaded["SNMASCommon"] = nil
    assert(loadfile(MODS .. "/" .. m .. "/Scripts/main.lua"))()
  end
end
local binds, stepFn, delayFns, timers = {}, nil, {}, {}
Key = setmetatable({}, {__index=function(_,k) return k end})
-- Each simulated key press moves the clock on, so the hotkey de-bounce does not swallow the next press.
CLK_OFF, RAWBINDS = 0, {}
local realClock = os.clock
os.clock = function() return realClock() + CLK_OFF end
function RegisterKeyBind(k, f)
  RAWBINDS[k] = f
  binds[k] = function(...) CLK_OFF = CLK_OFF + 1 return f(...) end
end
function ExecuteInGameThread(f) f() end
Q = {}
function ExecuteInGameThreadAfterFrames(n, f) if AB_LIVE then f() elseif AB_QUEUE then Q[#Q + 1] = f end end
-- MOCK_NATIVE=1 runs the throttle pass through the fake SNMAS_Native bridge, notready makes it decline, missing leaves it out.
local nativeMode = os.getenv("MOCK_NATIVE")
OBJ = {}
local FAKE
if nativeMode == "1" or nativeMode == "notready" then
  FAKE = assert(loadfile(MODS .. "/../tests/perfnative_fake.lua"))()
  FAKE.Install(OBJ, nativeMode == "1" and "ready" or "notready")
end
function LoopInGameThreadAfterFrames(n, f)
  stepFn = FAKE and function() FAKE.Frame() f() end or f
  return 1
end
function LoopInGameThreadWithDelay(ms, f) delayFns[#delayFns+1] = f return 2 end
function ExecuteInGameThreadWithDelay(ms, f) timers[#timers+1] = f end
HOOKS = {}
-- UE4SS v4.0.0 runs the pre callback of a script hook on a Blueprint event and never the post callback (live test).
-- A mod that passes one function gets it as the pre callback.
function RegisterHook(path, pre, post) HOOKS[path] = { pre = pre, post = post } end
function FireHook(path, ctx, ...) local h = HOOKS[path] if h and h.pre then h.pre(ctx, ...) end end
function RegisterLoadMapPostHook(f) MAPHOOK = f end
function RegisterLoadMapPreHook(f) PREHOOK = f end
local nextAddr = 1
local function Obj(cls, props)
  local o = props or {}
  o.addr = nextAddr; nextAddr = nextAddr + 1; o.cls = cls; o.valid = true; OBJ[o.addr] = o
  return setmetatable(o, {__index = function(s, k)
    local m = {
    IsValid=function(s) return s.valid end, GetAddress=function(s) return s.addr end,
    GetClass=function(s) return {GetFName=function() return {ToString=function() return s.cls end} end} end,
    GetOwner=function(s) return s.owner end,
    GetComponentTickInterval=function(s) return s.iv or 0 end, SetComponentTickInterval=function(s,v) s.iv=v end,
    GetActorTickInterval=function(s) return s.aiv or 0 end, SetActorTickInterval=function(s,v) s.aiv=v end, SetActorTickEnabled=function(s,v) s.aen=v end,
    GetUserWidgetObject=function(s) return s.widget end,
    GetDistanceTo=function(s,p) return s.dist end,
    K2_GetActorLocation=function(s) LOCCALLS=(LOCCALLS or 0)+1 return {X=s.dist or 0, Y=0, Z=0} end,
    WasRecentlyRendered=function(s) return s.owner and s.owner.dist % 20 == 0 end,
    SetComponentTickEnabled=function(s,v) s.en=v end, IsVisible=function(s) return s.vis ~= false end, SetVisibility=function(s,v) s.vis=v end, IsComponentTickEnabled=function(s) return s.en ~= false end,
    Create=function(_, w, c, pc) WIDGETS=(WIDGETS or 0)+1 return Obj("Msg") end,
    AddToViewport=function() end, RemoveFromParent=function(s) s.valid=false end,
    SetErrorMessage=function(s, t, d, c) assert(select('#', t, d, c)==3 and type(t)=="string" and type(d)=="table" and type(c)=="number", "bad args") LASTMSG=t end,
    }
    if m[k] then return m[k] end
    if k=="bEnableUpdateRateOptimizations" then return rawget(s,"_uro") or false end
    if k=="VisibilityBasedAnimTickOption" then return rawget(s,"_vis") or 0 end
  end, __newindex=function(s,k,v) if k=="bEnableUpdateRateOptimizations" then rawset(s,"_uro",v) elseif k=="VisibilityBasedAnimTickOption" then rawset(s,"_vis",v) else rawset(s,k,v) end end})
end
local pawn = Obj("BP_Player_C", {dist=0})
local pc = Obj("PC")
local comps = {}
npcs = {}
for i=1,3000 do
  local a = Obj("BP_AI_NPC_C", {dist = i*10, NetUpdateFrequency = 60, MinNetUpdateFrequency = 2})
  npcs[#npcs+1] = a
  comps[#comps+1] = Obj("SkeletalMeshComponent", {owner=a})
  comps[#comps+1] = Obj("RPGCharacterMovementComponent", {owner=a})
  comps[#comps+1] = Obj("ParticleSystemComponent", {owner=a})
  comps[#comps+1] = Obj("WidgetComponent", {owner=a, widget=Obj("Widget_AI_Healthbar_C", {timer=0.0166, TargetActor=a})})
end
-- AI controllers stay at their spawn point. Their behavior tree must follow the distance of the pawn they drive.
BT_NEAR = Obj("BehaviorTreeComponent", {owner = Obj("BP_AI_Controller_C", {dist = 30000, K2_GetPawn = function() return npcs[1] end})})
BT_FAR = Obj("BehaviorTreeComponent", {owner = Obj("BP_AI_Controller_C", {dist = 0, K2_GetPawn = function() return npcs[3000] end})})
comps[#comps + 1] = BT_NEAR
comps[#comps + 1] = BT_FAR
PPV = nil
-- MOCK_NATIVEODD: the first movement component already has an interval that Lua cannot read (it reads 0).
if os.getenv("MOCK_NATIVEODD") then comps[2].iv = 0.07 comps[2].GetComponentTickInterval = function() return 0 end end
if os.getenv("MOCK_MP") or os.getenv("MOCK_CLIENT") or os.getenv("MOCK_MPCOSMETIC") or os.getenv("MOCK_MPLATE") or os.getenv("MOCK_NETRATE") or os.getenv("MOCK_EXEMPT") or os.getenv("MOCK_COOPSAFE") then MP_ON = not (os.getenv("MOCK_MPLATE") or os.getenv("MOCK_COOPSAFE") == "switch") MP_P2 = Obj("BP_PlayerCharacter_C", {dist=35000}) end
if MP_P2 then
  local ctl = Obj("BP_PlayerController_C", {dist=30000})
  for _, owner in ipairs({ MP_P2, ctl }) do
    for _, cls in ipairs({ "RPGCharacterMovementComponent", "SkeletalMeshComponent", "BehaviorTreeComponent" }) do
      comps[#comps + 1] = Obj(cls, {owner = owner, isPlayerPart = true})
    end
  end
end
if os.getenv("MOCK_CLIENT") or os.getenv("MOCK_COOPSAFE") == "client" then IS_SERVER = false end
function FindAllOf(n) if n=="Widget_AI_Healthbar_C" then local r={} for _,c in ipairs(comps) do if c.widget then r[#r+1]=c.widget end end return r end if n=="BP_AI_NPC_C" then return npcs end if n=="BP_PlayerCharacter_C" then return MP_ON and {pawn, MP_P2} or {} end if n=="PostProcessVolume" then if not PPV then PPV = Obj("PostProcessVolume", {bUnbound=true}); PPV.AddOrUpdateBlendable=function(s, m, w) s.w=w end end return {PPV} end local r={} for _,c in ipairs(comps) do if c.cls==n then r[#r+1]=c end end return r end
function StaticFindObject(p)
  if p:find(":SetErrorMessage") then
    local f = Obj("Function")
    f.ForEachProperty = function(self, cb)
      for _, d in ipairs({{"Message","StrProperty"},{"ErrorColorOverride","StructProperty"},{"Duration","FloatProperty"},{"K2Node_MakeStruct_SlateColor","StructProperty"},{"CallFunc_Conv_StringToText_ReturnValue","TextProperty"},{"CallFunc_X","BoolProperty"}}) do
        cb({HasAnyPropertyFlags=function() return true end, GetFName=function() return {ToString=function() return d[1] end} end,
            GetClass=function() return {GetFName=function() return {ToString=function() return d[2] end} end} end})
      end
    end
    return f
  end
  return Obj("cls", {path=p})
end
WXSEQ = {}
WX = Obj("BP_WeatherManager_C", {CurrentWeather = 1, OnRep_CurrentWeather = function(s) WXSEQ[#WXSEQ + 1] = s.CurrentWeather end})
TMSEQ = {}
TM = Obj("NewTimeManager_C", {Time = 14.25, OnRep_Time = function(s) TMSEQ[#TMSEQ + 1] = s.Time end})
function FindFirstOf(n) if n == "Widget_AI_Healthbar_C" then return comps[4].widget elseif n == "BP_WeatherManager_C" then return WX elseif n == "NewTimeManager_C" then return TM end end
function LoadAsset() end
local cv = {}
package.preload.UEHelpers = function() return {
  GetGameStateBase=function()
    if not MP_ON then return { PlayerArray = { {IsValid=function() return true end, GetPawn=function() return pawn end} } } end
    return { PlayerArray = { {IsValid=function() return true end, GetPawn=function() return pawn end},
                             {IsValid=function() return true end, GetPawn=function() return MP_P2 end} } }
  end,
  GetPlayer=function() return pawn end, GetPlayerController=function() return pc end,
  GetWorld=function() return {GetFullName=function() return MAPNAME or "World /Game/Maps/Tirawyn.Tirawyn" end} end,
  GetKismetSystemLibrary=function() return {
    GetConsoleVariableIntValue=function(_, n) return cv[n] or 0 end, IsStandalone=function() return false end, IsServer=function() return IS_SERVER ~= false end,
    GetConsoleVariableFloatValue=function(_, n) return cv[n] or 0.5 end,
    K2_IsTimerActive=function(_, w, f) assert(f == "HealthChange") return w.timer ~= nil end,
    K2_SetTimer=function(_, w, f, t, l, a, b) assert(f == "HealthChange" and l == true and select('#', _, w, f, t, l, a, b) == 7) w.timer = t return {} end,
    K2_ClearTimer=function(_, w, f) assert(f == "HealthChange") w.timer = nil end,
    ExecuteConsoleCommand=function(_, w, c) local n, v = c:match("^(%S+) (%S+)$"); cv[n]=tonumber(v) end} end,
  GetGameplayStatics=function() return {GetWorldDeltaSeconds=function() return 0.011 end, GetRealTimeSeconds=function() T=(T or 0)+((cv["Slate.EnableGlobalInvalidation"]==1) and 1.0 or 1.2) return T end} end } end
SHARED = {}
ModRef = { SetSharedVariable=function(_, k, v) SHARED[k]=v end, GetSharedVariable=function(_, k) return SHARED[k] end }
LoadMods()
if os.getenv("MOCK_NOHOTKEYS") then
  local bound = {}
  for _, k in ipairs({ "F3", "F4", "F5", "F6", "F7", "F8" }) do if RAWBINDS[k] then bound[#bound + 1] = k end end
  print("default hotkeys bound:", #bound)
  os.exit(0)
end
if arg[2] == "reload" then
  for _, f in ipairs(delayFns) do f() end
  for i=1,300 do stepFn() end
  -- force the periodic save, then simulate a hot reload: new Lua state, same engine objects
  binds.F9(); binds.F9()
  for i=1,300 do stepFn() end
  local throttled=0 for _,c in ipairs(comps) do if (c.iv or 0)~=0 then throttled=throttled+1 end end
  print("behavior tree by pawn, near matches its pawn:", BT_NEAR.iv == comps[2].iv, "far:", BT_FAR.iv or 0)
  print("before reload throttled:", throttled, "shared off bytes:", #(SHARED["PerfProbe.off"] or ""), "cvars:", SHARED["PerfProbe.cvars"])
  binds, stepFn, delayFns = {}, nil, {}
  LoadMods()
end
for _, f in ipairs(delayFns) do f() end
for i=1,300 do stepFn() end
local function iv(d, cls) for _,c in ipairs(comps) do if c.owner.dist==d and c.cls==cls then return c.iv, c._uro, c._vis end end end
print("auto-on msg:", LASTMSG, "cvars:", cv["FX.BatchAsync"], cv["tick.AllowAsyncTickDispatch"], cv["a.ForceParallelAnimUpdate"])
local function pen(d) for _,c in ipairs(comps) do if c.owner.dist==d and c.cls=="ParticleSystemComponent" then return c.en, c.iv end end end
binds.F4() print("alive fog weight after F4:", PPV and PPV.w, LASTMSG) binds.F4() print("after second F4:", PPV and PPV.w, LASTMSG)
-- GHOSTSWAP: swap the player to a ghost pawn while the old body stays valid
local ghost = Obj("BP_PlayerCharacter_Ghost_C", {dist=0})
-- No PointLight or PostProcess fields: the real ghost class has no such variables, only components.
ghost._light = Obj("PointLightComponent", {CastShadows=true, Intensity=5000, AttenuationRadius=1000})
ghost._light.SetCastShadows = function(s, v) s.CastShadows = v end
ghost._pp = Obj("PostProcessComponent", {BlendWeight=1, bUnbound=true})
ghost.GetComponentByClass = function(s, cls)
  if cls.path:find("PointLightComponent", 1, true) then return s._light end
  if cls.path:find("PostProcessComponent", 1, true) then return s._pp end
end
pawn = ghost
for i=1,40 do stepFn() end
print("ghost light shadows:", ghost._light.CastShadows)
ghost._pp.bEnabled = true
binds.F4() print("ghost pp enabled after F4:", ghost._pp.bEnabled, LASTMSG)
binds.F4() print("ghost pp enabled after 2nd F4:", ghost._pp.bEnabled, LASTMSG)
print("location calls:", LOCCALLS) print("particle 40m en/iv:", pen(4000)) print("100m drawn:", pen(10000)) print("100.1m hidden:", pen(10010))
if os.getenv("MOCK_MPLATE") then
  print("late join before:", iv(27000, "RPGCharacterMovementComponent"))
  MP_ON = true
  CLK_OFF = CLK_OFF + 10
  for i = 1, 1500 do stepFn() end
  print("late join after near player 2:", iv(27000, "RPGCharacterMovementComponent"), "far:", iv(20000, "RPGCharacterMovementComponent"), "particle at 100.1 m en:", pen(10010))
end
if MP_P2 then
  -- Class searches run in a random order and passes are spread over frames, so give them time.
  for i = 1, 2500 do stepFn() end
  local touched, uro = 0, 0
  for _, c in ipairs(comps) do
    if c.isPlayerPart and ((c.iv or 0) ~= 0 or c.en == false or c._uro) then touched = touched + 1 end
    if c.cls == "SkeletalMeshComponent" and c._uro then uro = uro + 1 end
  end
  print("player parts touched:", touched, "uro on:", uro, "async tick:", cv["tick.AllowAsyncTickDispatch"], "fx batch:", cv["FX.BatchAsync"])
end
if os.getenv("MOCK_NETRATE") then
  MP_P2.dist = 80000
  for i = 1, 2500 do stepFn() end
  local function f(d) for _, n in ipairs(npcs) do if n.dist == d then return n.NetUpdateFrequency, n.MinNetUpdateFrequency end end end
  print("net rates 50 m, 150 m, 300 m:", (f(5000)), (f(15000)), (f(30000)), "min at 300 m:", select(2, f(30000)))
  MP_ON = false
  CLK_OFF = CLK_OFF + 10
  for i = 1, 2500 do stepFn() end
  print("net rates after leaving co-op:", (f(5000)), (f(15000)), (f(30000)))
end
if os.getenv("MOCK_EXEMPT") then
  for i = 1, 6000 do stepFn() end
  print("exempt class near player 2:", iv(27000, "RPGCharacterMovementComponent"), "other class:", iv(27000, "SkeletalMeshComponent"))
end
if MP_P2 then
  print("coop rpg at player 2:", iv(27000, "RPGCharacterMovementComponent"), "rpg far from both:", iv(20000, "RPGCharacterMovementComponent"), "skel 300m:", iv(20000, "SkeletalMeshComponent"))
  print("near the host:", iv(5000, "RPGCharacterMovementComponent"))
end
if os.getenv("MOCK_MP") then
  local function aiv(d) for _, n in ipairs(npcs) do if n.dist == d then return n.aiv end end end
  MP_P2.aiv = nil
  print("actor rules npc at 30 m, 80 m of player 2, 200 m from both:", aiv(3000), aiv(27000), aiv(20000), "player pawn actor:", MP_P2.aiv or 0)
  local n
  for _, x in ipairs(npcs) do if x.dist == 26500 then n = x end end
  local function settleA() for i = 1, 1300 do stepFn() end end
  settleA()
  local z1 = n.aiv
  n.dist = 24500 settleA()
  local z2 = n.aiv
  n.dist = 23500 settleA()
  print("remote zone hysteresis 85 m, 105 m after in, 115 m of player 2:", z1, z2, n.aiv)
  n.dist = 26500
  local a
  for _, c in ipairs(comps) do if c.cls == "RPGCharacterMovementComponent" and c.owner.dist == 9500 then a = c break end end
  local function settle() for i = 1, 1300 do stepFn() end end
  settle()
  local r1 = a.iv or 0
  a.owner.dist = 10500 settle()
  local r2 = a.iv or 0
  a.owner.dist = 11500 settle()
  local r3 = a.iv or 0
  a.owner.dist = 10500 settle()
  print("hysteresis 95 m, 105 m after near, 115 m, back at 105 m:", r1, r2, r3, a.iv or 0)
end
local function wt(d) for _, c in ipairs(comps) do if c.owner.dist == d and c.cls == "WidgetComponent" then return c.widget.timer, c.iv end end end
print("widget 10 m, 300 m:", select(2, wt(1000)), select(2, wt(30000)), "timers:", (wt(1000)), (wt(30000)))
if os.getenv("MOCK_COOPSAFE") then
  local mode = os.getenv("MOCK_COOPSAFE")
  local path = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar.Widget_AI_Healthbar_C:OnHealthChange"
  function FText(t) return "text:" .. t end
  local function bar(p) return { Percent = p, SetPercent = function(b, v) b.Percent = v end } end
  local function txt() return { SetText = function(b, v) b.Text = v end } end
  local function settle() CLK_OFF = CLK_OFF + 10 for i = 1, 2500 do stepFn() end end
  local function cmp(d, cls) for _, c in ipairs(comps) do if c.owner.dist == d and c.cls == cls then return c end end end
  local function touchedReplicated()
    local n = 0
    for _, c in ipairs(comps) do
      if (c.cls == "RPGCharacterMovementComponent" or c.cls == "SkeletalMeshComponent" or c.cls == "BehaviorTreeComponent"
          or c.cls == "WidgetComponent") and (c.iv or 0) ~= 0 then n = n + 1 end
    end
    for _, n2 in ipairs(npcs) do if (n2.aiv or 0) ~= 0 then n = n + 1 end end
    return n
  end
  local function snap(w)
    w.HealthBar, w.HealthBar_OverTime, w.HealthText, w.HealthPercent = bar(1), bar(1), txt(), 0.25
    local n0 = #timers
    FireHook(path, { get = function() return w end }, { get = function() return 25 end }, { get = function() return 100 end })
    return #timers - n0
  end
  local far = cmp(30000, "WidgetComponent")
  if mode == "switch" then
    settle()
    print("coopsafe solo widget 300 m interval, snap queued:", far.iv, snap(far.widget))
    MP_ON = true
    settle()
    print("coopsafe joined: widget interval, replicated throttled, snap queued:", far.iv or 0, touchedReplicated(), snap(far.widget))
    MP_ON = false
    settle()
    print("coopsafe left: widget interval, snap queued:", far.iv, snap(far.widget))
  else
    settle()
    local queued = snap(far.widget)
    far.widget.timer = 0.0166
    print("coopsafe " .. mode .. ": replicated throttled, widget interval, snap queued, timer:", touchedReplicated(), far.iv or 0, queued, far.widget.timer)
    print("coopsafe " .. mode .. ": particle at 300 m disabled:", cmp(30000, "ParticleSystemComponent").en == false)
  end
  os.exit(0)
end
if os.getenv("MOCK_HBSNAP") then
  local path = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar.Widget_AI_Healthbar_C:OnHealthChange"
  function FText(t) return "text:" .. t end
  local function bar(p) return { Percent = p, SetPercent = function(b, v) b.Percent = v end } end
  local function txt() return { SetText = function(b, v) b.Text = v end } end
  local w = comps[4].widget
  w.HealthBar, w.HealthBar_OverTime, w.HealthText, w.HealthPercent = bar(1), bar(1), txt(), 0.25
  local n0 = #timers
  FireHook(path, { get = function() return w end }, { get = function() return 25 end }, { get = function() return 100 end })
  print("snap queues one write, timer untouched:", #timers - n0, w.timer)
  timers[#timers]()
  print("snap bar, trail, text, timer:", w.HealthBar.Percent, w.HealthBar_OverTime.Percent, w.HealthText.Text, tostring(w.timer))
  CLK_OFF = CLK_OFF + 100
  for _, f in ipairs(delayFns) do f() end
  w.timer = 0.0166
  binds.F9()
  n0 = #timers
  FireHook(path, { get = function() return w end }, { get = function() return 10 end }, { get = function() return 100 end })
  print("snap while off queues nothing:", #timers - n0, w.timer)
  binds.F9()
  os.exit(0)
end
if os.getenv("MOCK_HBHOOK") then
  for _, f in ipairs(delayFns) do f() end
  local path = "/Game/AI_Joe/Refactor/AI_Shared/Components/Widget_AI_Healthbar.Widget_AI_Healthbar_C:OnHealthChange"
  assert(HOOKS[path].post == nil, "the post callback never runs live, so the mod must not rely on it")
  local function w(d) for _, c in ipairs(comps) do if c.owner.dist == d and c.cls == "WidgetComponent" then return c.widget end end end
  local near, far = w(1000), w(30000)
  FireHook(path, { get = function() return near end }) FireHook(path, { get = function() return far end })
  print("hook leaves the timer until the loop runs:", near.timer, far.timer)
  for _, f in ipairs(delayFns) do f() end
  print("hook near, far timers:", near.timer, far.timer)
  for _, f in ipairs(delayFns) do f() end
  print("after idle near, far timers:", tostring(near.timer), tostring(far.timer))
  near.timer = 0.0166
  binds.F9()
  FireHook(path, { get = function() return near end })
  for _, f in ipairs(delayFns) do f() end
  print("hook while off leaves the game's timer:", near.timer)
  os.exit(0)
end
if os.getenv("MOCK_SLOWCHECK") then
  for i = 1, 5 do stepFn() end
  MAPNAME = "World /Game/Maps/Menus/PersistantMenu.PersistantMenu"
  for i = 1, 40 do stepFn() end
  local before = cv["t.MaxFPS"]
  CLK_OFF = CLK_OFF + 1.1
  stepFn()
  print("menu noticed within a second:", before, cv["t.MaxFPS"])
  local seen, realPrint = 0, print
  print = function(t, ...) if type(t) == "string" and t:find("player pawn is now", 1, true) then seen = seen + 1 end end
  pawn = Obj("BP_PlayerCharacter_Ghost_C", {dist=0})
  for i = 1, 40 do stepFn() end
  local early = seen
  CLK_OFF = CLK_OFF + 1.1
  stepFn()
  print = realPrint
  print("pawn swap noticed after a second, not before:", early, seen)
  os.exit(0)
end
if os.getenv("MOCK_NATIVEODD") then
  local c = comps[2]
  for i = 1, 100 do stepFn() end
  local during = c.iv
  binds.F9()
  for i = 1, 400 do stepFn() end
  print("odd interval kept while on, put back on off:", during, c.iv)
  os.exit(0)
end
if os.getenv("MOCK_PRUNE") then
  local function count(k) local n = 0 for _ in (SHARED[k] or ""):gmatch(";") do n = n + 1 end return n end
  local function settle() CLK_OFF = CLK_OFF + 10 for i = 1, 400 do stepFn() end end
  settle()
  local uro0, off0 = count("PerfProbe.uro"), count("PerfProbe.off")
  for i = 2001, 2100 do
    npcs[i].valid = false
    for _, c in ipairs(comps) do if c.owner == npcs[i] then c.valid = false end end
  end
  settle()
  local uro1, off1 = count("PerfProbe.uro"), count("PerfProbe.off")
  print("prune uro:", uro0 - uro1, "off:", off0 - off1, "left:", uro1 > 0, off1 > 0)
  os.exit(0)
end
print("skel 10m:", iv(1000,"SkeletalMeshComponent"), "40m:", iv(4000,"SkeletalMeshComponent"), "300m:", iv(30000,"SkeletalMeshComponent"))
MAPNAME = "World /Game/Maps/Menus/PersistantMenu.PersistantMenu"
for i=1,40 do stepFn() end
print("menu cap:", cv["t.MaxFPS"])
MAPNAME = nil
for i=1,40 do stepFn() end
print("menu left cap:", cv["t.MaxFPS"])
if os.getenv("MOCK_LOAD") then
  MAPNAME = "World /Game/Maps/Menus/LoadIn.LoadIn"
  for i=1,40 do stepFn() end
  print("loadin cap:", cv["t.MaxFPS"])
  MAPNAME = nil
  binds.F9() cv["s.AsyncLoadingTimeLimit"] = 3 cv["s.PriorityAsyncLoadingExtraTime"] = 15 binds.F9()
  print("steady budgets:", cv["s.AsyncLoadingTimeLimit"], cv["s.PriorityAsyncLoadingExtraTime"], cv["s.LevelStreamingActorsUpdateTimeLimit"])
end
if os.getenv("MOCK_SHADOW") then
  print("shadow on:", cv["r.Shadow.MaxCSMResolution"], cv["r.Shadow.DistanceScale"], cv["r.Shadow.RadiusThreshold"], cv["r.DistanceFieldAO"])
end
if os.getenv("MOCK_GPU") then
  print("gpu on:", cv["r.MinScreenRadiusForCSMDepth"], cv["r.DistanceFieldAO"], cv["r.EmitterSpawnRateScale"], cv["r.ScreenPercentage"])
end
binds.F9()
if os.getenv("MOCK_GPU") then
  print("gpu off:", cv["r.MinScreenRadiusForCSMDepth"], cv["r.DistanceFieldAO"], cv["r.EmitterSpawnRateScale"], cv["r.ScreenPercentage"])
end
if os.getenv("MOCK_SHADOW") then
  print("shadow off:", cv["r.Shadow.MaxCSMResolution"], cv["r.Shadow.DistanceScale"], cv["r.Shadow.RadiusThreshold"], cv["r.DistanceFieldAO"])
end
local function pollAll() for _, f in ipairs(delayFns) do f() end end
if not os.getenv("MOCK_WX") then
  SHARED["SNMAS.perf.classcounts"] = "WidgetComponent=5;" pollAll()
  SHARED["SNMAS.perf.classcounts"] = "WidgetComponent=9;" pollAll()
end
CLK_OFF = CLK_OFF + 1
SHARED["SNMAS.test.keys"] = "F9"
pollAll()
print("fake F9 first press:", LASTMSG)
pollAll()
SHARED["SNMAS.test.keys"] = ""
pollAll()
CLK_OFF = CLK_OFF + 1
SHARED["SNMAS.test.keys"] = "F9"
pollAll()
print("fake F9 second press:", LASTMSG)
SHARED["SNMAS.test.keys"] = ""
pollAll()
print("off msg:", LASTMSG, "cvars:", cv["FX.BatchAsync"], cv["tick.AllowAsyncTickDispatch"])
stepFn()
print("widget timers after off:", (wt(1000)), (wt(30000)), "iv:", select(2, wt(30000)))
stepFn()
local partial=0 for _,c in ipairs(comps) do if (c.iv or 0)~=0 then partial=partial+1 end end
print("after 1 frame of restore still throttled:", partial)
binds.F9() -- on again mid-restore
for i=1,300 do stepFn() end
binds.F9()
for i=1,100 do stepFn() end
local bad, uro=0,0 for _,c in ipairs(comps) do if (c.iv or 0)~=0 or c.en==false then bad=bad+1 end if c._uro then uro=uro+1 end end
print("after full restore throttled:", bad, "uro left on:", uro, "widgets created:", WIDGETS)
for _, f in ipairs(timers) do f() end
AB_LIVE = true
binds.F6()
local hid=0 for _,c in ipairs(comps) do if c.cls=="WidgetComponent" and c.vis==false then hid=hid+1 end end
print("widgets still hidden:", hid) print("ab msg:", LASTMSG, "slate after:", cv["Slate.EnableGlobalInvalidation"], "anim after:", cv["a.ForceParallelAnimUpdate"])
if os.getenv("MOCK_WX") then
  print("wx ab:", table.concat(WXSEQ, ","))
  binds.F5()
  print("wx sweep:", table.concat(WXSEQ, ","), "final:", WX.CurrentWeather)
  AB_LIVE, AB_QUEUE = false, true
  binds.F6()
  print("abort pre:", WX.CurrentWeather)
  local n = 0
  while cv["r.HZBOcclusion"] ~= 0 and n < 5000 and #Q > 0 do table.remove(Q, 1)() n = n + 1 end
  print("abort mid:", cv["r.HZBOcclusion"])
  PREHOOK()
  print("abort after:", cv["r.HZBOcclusion"], WX.CurrentWeather)
  local len = #WXSEQ
  while #Q > 0 do table.remove(Q, 1)() end
  print("abort quiet:", #WXSEQ == len, cv["r.HZBOcclusion"])
  binds.F5()
  for i = 1, 3 do if #Q > 0 then table.remove(Q, 1)() end end
  PREHOOK()
  while #Q > 0 do table.remove(Q, 1)() end
  print("sweep abort final:", WX.CurrentWeather)
  AB_LIVE, AB_QUEUE = true, false
  local poll = delayFns[#delayFns]
  local function seqLen() return #WXSEQ end
  local n0 = seqLen()
  CLK_OFF = CLK_OFF + 1
  SHARED["SNMAS.test.keys"] = "F5"
  poll()
  local n1 = seqLen()
  poll()
  print("fake key F5:", n1 > n0, "held again no repeat:", seqLen() == n1)
  RAWBINDS.F5()
  print("real key right after the fake one adds none:", seqLen() == n1)
  SHARED["SNMAS.test.keys"] = ""
  CLK_OFF = CLK_OFF + 1
  SHARED["SNMAS.test.keys"] = "F3"
  poll()
  print("time sweep:", table.concat(TMSEQ, ","), "final:", TM.Time, "weather:", WX.CurrentWeather)
  SHARED["SNMAS.test.keys"] = ""
  poll()
end
MAPHOOK()
if os.getenv("MOCK_TIMED") then
  local keys, perf, diag, calls = 0, false, false, 0
  for k, r in pairs(TIMED.reports) do
    keys, calls = keys + 1, calls + r.calls
    perf = perf or k:find("^SNMAS_Perf main%.lua:%d+$") ~= nil
    diag = diag or k:find("^SNMAS_Diagnostics main%.lua:%d+$") ~= nil
  end
  print("timed callbacks:", keys > 0, "perf key:", perf, "diagnostics key:", diag, "calls counted:", calls > 0)
end
