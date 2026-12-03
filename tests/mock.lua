-- Mock UE4SS and game objects to run SNMAS_Perf and SNMAS_Diagnostics outside the game.
-- Usage: lua5.4 tests/mock.lua <mods dir> [reload]
local MODS = arg[1]
package.path = MODS .. "/shared/?/?.lua;" .. package.path
-- MOCK_GPU=<preset> runs SNMAS_Perf with that GpuPreset and an 80 percent resolution scale.
local realDofile = dofile
if os.getenv("MOCK_GPU") or os.getenv("MOCK_SHADOW") or os.getenv("MOCK_WX") or os.getenv("MOCK_LOAD") or os.getenv("MOCK_MENUCAP") then
  function dofile(path)
    local cfg = realDofile(path)
    if path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) then
      cfg.GpuPreset, cfg.ScreenPercentage = os.getenv("MOCK_GPU"), 80
      if os.getenv("MOCK_MENUCAP") then cfg.MenuFrameCap = 60 end
    end
    if os.getenv("MOCK_SHADOW") and path:find("SNMAS_Perf", 1, true) and path:find("config.lua", 1, true) then
      cfg.ShadowPreset = os.getenv("MOCK_SHADOW")
      if os.getenv("MOCK_SHADOW_GPU") then cfg.GpuPreset = os.getenv("MOCK_SHADOW_GPU") end
    end
    if os.getenv("MOCK_WX") and path:find("SNMAS_Diagnostics", 1, true) and path:find("config.lua", 1, true) then
      cfg.TimeProperty = "Time"
      cfg.ABWeather = "Snowy"
    end
    return cfg
  end
end
local function LoadMods()
  for _, m in ipairs({ "SNMAS_Perf", "SNMAS_Diagnostics" }) do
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
function LoopInGameThreadAfterFrames(n, f) stepFn = f return 1 end
function LoopInGameThreadWithDelay(ms, f) delayFns[#delayFns+1] = f return 2 end
function ExecuteInGameThreadWithDelay(ms, f) timers[#timers+1] = f end
function RegisterLoadMapPostHook(f) MAPHOOK = f end
function RegisterLoadMapPreHook(f) PREHOOK = f end
local nextAddr = 1
local function Obj(cls, props)
  local o = props or {}
  o.addr = nextAddr; nextAddr = nextAddr + 1; o.cls = cls; o.valid = true
  return setmetatable(o, {__index = function(s, k)
    local m = {
    IsValid=function(s) return s.valid end, GetAddress=function(s) return s.addr end,
    GetClass=function(s) return {GetFName=function() return {ToString=function() return s.cls end} end} end,
    GetOwner=function(s) return s.owner end,
    GetComponentTickInterval=function(s) return s.iv or 0 end, SetComponentTickInterval=function(s,v) s.iv=v end,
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
for i=1,3000 do
  local a = Obj("BP_AI_NPC_C", {dist = i*10})
  comps[#comps+1] = Obj("SkeletalMeshComponent", {owner=a})
  comps[#comps+1] = Obj("RPGCharacterMovementComponent", {owner=a})
  comps[#comps+1] = Obj("ParticleSystemComponent", {owner=a})
  comps[#comps+1] = Obj("WidgetComponent", {owner=a})
end
PPV = nil
if os.getenv("MOCK_MP") or os.getenv("MOCK_CLIENT") then MP_P2 = Obj("BP_PlayerCharacter_C", {dist=20000}) end
if os.getenv("MOCK_CLIENT") then IS_SERVER = false end
function FindAllOf(n) if n=="BP_PlayerCharacter_C" then return MP_P2 and {pawn, MP_P2} or {} end if n=="PostProcessVolume" then if not PPV then PPV = Obj("PostProcessVolume", {bUnbound=true}); PPV.AddOrUpdateBlendable=function(s, m, w) s.w=w end end return {PPV} end local r={} for _,c in ipairs(comps) do if c.cls==n then r[#r+1]=c end end return r end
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
function FindFirstOf(n) if n == "BP_WeatherManager_C" then return WX elseif n == "NewTimeManager_C" then return TM end end
function LoadAsset() end
local cv = {}
package.preload.UEHelpers = function() return {
  GetPlayer=function() return pawn end, GetPlayerController=function() return pc end,
  GetWorld=function() return {GetFullName=function() return MAPNAME or "World /Game/Maps/Tirawyn.Tirawyn" end} end,
  GetKismetSystemLibrary=function() return {
    GetConsoleVariableIntValue=function(_, n) return cv[n] or 0 end, IsStandalone=function() return false end, IsServer=function() return IS_SERVER ~= false end,
    GetConsoleVariableFloatValue=function(_, n) return cv[n] or 0.5 end,
    ExecuteConsoleCommand=function(_, w, c) local n, v = c:match("^(%S+) (%S+)$"); cv[n]=tonumber(v) end} end,
  GetGameplayStatics=function() return {GetWorldDeltaSeconds=function() return 0.011 end, GetRealTimeSeconds=function() T=(T or 0)+((cv["Slate.EnableGlobalInvalidation"]==1) and 1.0 or 1.2) return T end} end } end
SHARED = {}
ModRef = { SetSharedVariable=function(_, k, v) SHARED[k]=v end, GetSharedVariable=function(_, k) return SHARED[k] end }
LoadMods()
if arg[2] == "reload" then
  for _, f in ipairs(delayFns) do f() end
  for i=1,300 do stepFn() end
  -- force the periodic save, then simulate a hot reload: new Lua state, same engine objects
  binds.F9(); binds.F9()
  for i=1,300 do stepFn() end
  local throttled=0 for _,c in ipairs(comps) do if (c.iv or 0)~=0 then throttled=throttled+1 end end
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
if MP_P2 then
  print("coop rpg at player 2:", iv(20000, "RPGCharacterMovementComponent"), "rpg far from both:", iv(30000, "RPGCharacterMovementComponent"), "skel 300m:", iv(30000, "SkeletalMeshComponent"))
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
