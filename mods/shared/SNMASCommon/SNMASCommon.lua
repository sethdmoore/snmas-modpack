-- Shared helpers for the SNMAS mods. Each UE4SS mod runs in its own Lua state, so every mod gets its own
-- copy of this module's state. Cross-mod state goes through UE4SS shared variables.
local UEHelpers = require("UEHelpers")

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or "."
local Names = dofile(here .. "/names.lua")

local C = { UEHelpers = UEHelpers, Names = Names }

C.Colors = {
    Green = { R = 0.3, G = 1.0, B = 0.3, A = 1.0 },
    Red = { R = 1.0, G = 0.35, B = 0.3, A = 1.0 },
    Yellow = { R = 1.0, G = 0.85, B = 0.3, A = 1.0 },
    Blue = { R = 0.6, G = 0.8, B = 1.0, A = 1.0 },
}

C.GhostClass = Names.GhostClass.name

local prefix = "[SNMAS]"
local messages = { enabled = true, seconds = 3 }

-- Call once from main.lua. Returns the mod folder, its Scripts/config.lua table and its Scripts/names.lua table.
function C.Init(name)
    prefix = "[" .. name .. "]"
    local src = debug.getinfo(2, "S").source:gsub("^@", "")
    local root = src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
    local config = dofile(root .. "/Scripts/config.lua")
    -- Optional Scripts/config.user.lua returns a table of settings that replace config.lua's, and survives updates.
    local uok, user = pcall(dofile, root .. "/Scripts/config.user.lua")
    if uok and type(user) == "table" then for k, v in pairs(user) do config[k] = v end end
    C.config = config
    local ok, names = pcall(dofile, root .. "/Scripts/names.lua")
    if config.ShowMessages ~= nil then messages.enabled = config.ShowMessages end
    if config.MessageSeconds then messages.seconds = config.MessageSeconds end
    return root, config, ok and names or {}
end

function C.log(fmt, ...) print(string.format(prefix .. " " .. fmt .. "\n", ...)) end
local log = C.log

-- A reflected field missing in this build must not kill a scan, so callers wrap engine reads in this.
function C.try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local try = C.try

function C.Valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end
function C.Name(o, fallback) return try(function() return o:GetFName():ToString() end) or fallback or "?" end
function C.Addr(o) return try(function() return o:GetAddress() end) end

-- Pass the stack level of the file whose mod folder you want, 1 for the caller.
function C.ModRoot(level)
    local src = debug.getinfo((level or 1) + 1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
end

-- Binary mode by default, so the Windows game does not rewrite line endings.
function C.ReadFile(path, mode)
    local f = io.open(path, mode or "rb")
    if not f then return nil end
    local t = f:read("a")
    f:close()
    return t
end

-- Finds an object, loading its package when it is not in memory. quiet skips the LoadAsset and the log line.
-- noLog skips only the log line, for callers that retry.
function C.LoadObject(path, package, quiet, noLog)
    local o = StaticFindObject(path)
    if not C.Valid(o) and not quiet then
        pcall(LoadAsset, package or path:match("^(.-)%."))
        o = StaticFindObject(path)
    end
    if C.Valid(o) then return o end
    if not (quiet or noLog) then log("object not found: %s", path) end
    return nil
end

-- Wraps f so an error is logged with label and not thrown.
function C.Guard(f, label)
    return function(...)
        local ok, err = pcall(f, ...)
        if not ok then log("error: %s%s", label and (label .. ": ") or "", tostring(err)) end
    end
end

function C.ShortClass(obj) return obj:GetClass():GetFName():ToString() end

function C.PlayerObjects()
    local pawn = UEHelpers.GetPlayer()
    local pc = UEHelpers.GetPlayerController()
    return (pawn and pawn:IsValid()) and pawn or nil, (pc and pc:IsValid()) and pc or nil
end

function C.OwnedByPlayer(actor, pawn, pc)
    return actor ~= nil and actor:IsValid() and ((pawn and actor == pawn) or (pc and actor == pc))
end

-- Finds a component by class path. The ghost's light and post process have no Blueprint variable, so
-- pawn.PointLight and pawn.PostProcess do not exist.
function C.FindComponent(actor, classPath)
    local cls = StaticFindObject(classPath)
    if not (cls and cls:IsValid() and actor and actor:IsValid()) then return nil end
    local comp = try(function() return actor:GetComponentByClass(cls) end)
    return comp and comp:IsValid() and comp or nil
end

-- Hooks a Blueprint function. UE4SS runs a Lua hook on a Blueprint function after the function has run, so the callback
-- can change output parameters and the return value but cannot cancel the call. The class may not be loaded at game
-- start, so a hook that cannot register yet is tried again after each map load. Returns true when it registered now.
local blueprintHooks = {}
function C.HookBlueprint(classPath, func, callback)
    local entry = { classPath = classPath, func = func, callback = callback }
    local function try_register()
        if entry.done then return true end
        local cls = C.LoadObject(classPath, nil, false, true)
        if not cls then return false end
        local ok, err = pcall(RegisterHook, classPath .. ":" .. func, callback)
        if not ok then log("hook %s failed: %s", func, tostring(err)) return false end
        entry.done = true
        return true
    end
    if try_register() then return true end
    blueprintHooks[#blueprintHooks + 1] = try_register
    if #blueprintHooks == 1 then
        RegisterLoadMapPostHook(function()
            ExecuteInGameThread(function()
                for i = #blueprintHooks, 1, -1 do
                    if blueprintHooks[i]() then table.remove(blueprintHooks, i) end
                end
            end)
        end)
    end
    return false
end

function C.IsGhost(pawn) return pawn ~= nil and C.ShortClass(pawn) == C.GhostClass end

-- Calling into a UObject that was garbage collected crashes the game past pcall. Check before every call.
function C.SetTickEnabled(kind, o, on)
    if not o:IsValid() then return end
    if kind == "actor" then o:SetActorTickEnabled(on) else o:SetComponentTickEnabled(on) end
end

-- Keybind callbacks run off the game thread, so hop onto it before touching UObjects.
function C.OnGameThread(f)
    return function()
        ExecuteInGameThread(function()
            local ok, err = pcall(f)
            if not ok then log("error: %s", tostring(err)) end
        end)
    end
end

-- Shared variables are visible to every mod and survive a hot reload.
function C.LoadShared(name)
    local ok, v = pcall(function() return ModRef:GetSharedVariable(name) end)
    if ok and type(v) == "string" then return v end
    return ""
end
function C.SaveShared(name, v) pcall(function() ModRef:SetSharedVariable(name, v) end) end
function C.GetFlag(name) return C.LoadShared(name) == "1" end
function C.SetFlag(name, on)
    C.SaveShared(name, on and "1" or "")
    -- The native throttle pass pauses at once, without waiting for the performance mod to read the flag.
    if name == "SNMAS.perfPaused" and type(SNMAS_PerfPause) == "function" then pcall(SNMAS_PerfPause, on and 1 or 0) end
end

-- Flags the mods use to coordinate.
C.Flags = {
    ProfileRunning = "SNMAS.profileRunning", -- the F7 class profile is switching ticks off and on
    PerfPaused = "SNMAS.perfPaused",         -- the performance mod's per-frame loop is paused
    TestKeys = "SNMAS.test.keys",            -- keys the dev-only test driver holds down, like "G,B"
    TestClick = "SNMAS.test.click",          -- the test driver clicks the hovered button once
}

-- A mod keeps its widget in a shared variable so a hot reload can remove it. This returns the old widget when it is
-- still valid and clears the variable.
function C.TakeWidget(varName)
    local ok, w = pcall(function() return ModRef:GetSharedVariable(varName) end)
    pcall(function() ModRef:SetSharedVariable(varName, nil) end)
    if ok and C.Valid(w) then return w end
    return nil
end

function C.TakeTestClick()
    if not C.GetFlag(C.Flags.TestClick) then return false end
    C.SetFlag(C.Flags.TestClick, false)
    return true
end

-- True when the real key is down, or the test driver holds it down. Poll keys with this so agents can script them.
function C.KeyDown(pc, keyName)
    if pc and pc:IsValid() and try(function() return pc:IsInputKeyDown({ KeyName = FName(keyName) }) end) then
        return true
    end
    for k in C.LoadShared(C.Flags.TestKeys):gmatch("[^,]+") do
        if k == keyName then return true end
    end
    return false
end

-- True when the chord ({ key, shift, ctrl, alt }) is held. Shift, Ctrl and Alt must match exactly, so a rebind to a
-- plain key does not also fire with a modifier held.
function C.ChordDown(pc, chord)
    if not C.KeyDown(pc, chord.key) then return false end
    local function mod(a, b) return C.KeyDown(pc, a) or C.KeyDown(pc, b) end
    return mod("LeftShift", "RightShift") == (chord.shift == true) and mod("LeftControl", "RightControl") == (chord.ctrl == true)
        and mod("LeftAlt", "RightAlt") == (chord.alt == true)
end

-- True when any entry of list is held. An entry is a key name (modifiers ignored) or a chord table.
function C.AnyDown(pc, list)
    for _, k in ipairs(list) do
        if type(k) == "table" then
            if C.ChordDown(pc, k) then return true end
        elseif C.KeyDown(pc, k) then
            return true
        end
    end
    return false
end

-- Console variables. The value found before the first change is kept in a shared variable named by
-- saveKey, so turning off restores it even after a hot reload. An entry is a name (set to 1) or
-- { name, value } for a float.
local cvarSaved = {}
local function SavedTable(saveKey)
    if not cvarSaved[saveKey] then
        local t = {}
        for k, v in C.LoadShared(saveKey):gmatch("([%w%._]+)=([%-%d%.]+);") do t[k] = tonumber(v) end
        cvarSaved[saveKey] = t
    end
    return cvarSaved[saveKey]
end

function C.SetCVars(set, on, saveKey)
    local saved = SavedTable(saveKey)
    local KSL = UEHelpers.GetKismetSystemLibrary()
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    for _, entry in ipairs(set) do
        local name, value, getter = entry, 1, Names.IntCVarGetter.name
        if type(entry) == "table" then name, value, getter = entry[1], entry[2], Names.FloatCVarGetter.name end
        local before = try(function() return KSL[getter](KSL, name) end)
        local target
        if on then
            if saved[name] == nil then saved[name] = before or (getter == Names.IntCVarGetter.name and 0 or nil) end
            target = value
        else
            target = saved[name]
            saved[name] = nil
        end
        if target ~= nil then
            try(function() KSL:ExecuteConsoleCommand(world, string.format("%s %g", name, target), pc) end)
            log("%s: %s -> %s", name, tostring(before), tostring(try(function() return KSL[getter](KSL, name) end)))
        end
    end
    local parts = {}
    for k, v in pairs(saved) do parts[#parts + 1] = string.format("%s=%g;", k, v) end
    C.SaveShared(saveKey, table.concat(parts))
end

-- On-screen messages use the game's own widget, because Kismet PrintString is compiled out of shipping builds.
local msg = { widget = nil, gen = 0 }
local MSG_PACKAGE = Names.MessagePackage.name
local MSG_CLASS = Names.MessageClass.name
local MSG_FUNCTION = Names.MessageFunction.name

-- SetErrorMessage takes Message, ErrorColorOverride and Duration. The cooked asset does not say every
-- parameter's type, so read them once and fill each by type.
local function MessageArgs(text, color)
    if not msg.params then
        msg.params = {}
        local fn = StaticFindObject(MSG_CLASS .. ":" .. MSG_FUNCTION)
        if fn and fn:IsValid() then
            -- A UFunction lists its parameters first, then the locals the Blueprint compiler generated.
            local inLocals = false
            fn:ForEachProperty(function(prop)
                local name = prop:GetFName():ToString()
                if name:find("^K2Node_") or name:find("^CallFunc_") or name:find("^Temp_") then inLocals = true end
                if not inLocals then
                    msg.params[#msg.params + 1] = { name = name, type = prop:GetClass():GetFName():ToString() }
                end
            end)
        end
        local sig = {}
        for _, p in ipairs(msg.params) do sig[#sig + 1] = p.name .. ":" .. p.type end
        log("%s(%s)", MSG_FUNCTION, table.concat(sig, ", "))
        msg.nargs = #msg.params
    end
    if #msg.params == 0 then
        msg.nargs = 3
        return { text, messages.seconds, color }
    end
    local args = {}
    for i, p in ipairs(msg.params) do
        if p.type == "StrProperty" then args[i] = text
        elseif p.type == "TextProperty" then args[i] = FText(text)
        elseif p.type == "FloatProperty" then args[i] = messages.seconds
        elseif p.type == "BoolProperty" then args[i] = true
        elseif p.type == "StructProperty" then args[i] = color
        else args[i] = nil end
    end
    return args
end

-- The widget class is not loaded yet in the first seconds after startup, so the message tries again a few times.
local Show
Show = function(text, color, attempt)
    local ok, err = pcall(function()
        local cls = StaticFindObject(MSG_CLASS)
        if not (cls and cls:IsValid()) then
            LoadAsset(MSG_PACKAGE)
            cls = StaticFindObject(MSG_CLASS)
        end
        if not (cls and cls:IsValid()) then
            if attempt < 5 then
                ExecuteInGameThreadWithDelay(2000, function() Show(text, color, attempt + 1) end)
                return
            end
            error("message widget class not found")
        end
        if not (msg.widget and msg.widget:IsValid()) then
            local WBL = StaticFindObject(Names.WidgetBlueprintLibrary.name)
            msg.widget = WBL:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController())
            msg.widget:AddToViewport(1000)
        end
        local args = MessageArgs(text, color)
        msg.widget[MSG_FUNCTION](msg.widget, table.unpack(args, 1, msg.nargs))
        msg.gen = msg.gen + 1
        local gen = msg.gen
        ExecuteInGameThreadWithDelay(messages.seconds * 1000, function()
            if gen == msg.gen and msg.widget and msg.widget:IsValid() then
                pcall(function() msg.widget:RemoveFromParent() end)
                msg.widget = nil
            end
        end)
    end)
    if not ok then log("message failed: %s", tostring(err)) end
end

function C.ShowMessage(text, color)
    log("%s", text)
    if not messages.enabled then return end
    Show(text, color, 1)
end

-- Wraps a poll that is only useful while something is on screen. probe() is the cheap-ish check (a few UObject
-- calls) and runs once per `every` calls, poll() runs only after probe last said true. The call after probe turns
-- false still polls, so a press that ended as the page closed is seen as before. Opening is noticed up to `every`
-- calls late. A native hook on the page's construct and destruct would replace the probe.
function C.IdleGate(every, probe, poll)
    local count, live = every, false
    return function(...)
        count = count + 1
        if count >= every then
            count = 0
            local was = live
            live = probe() and true or false
            if not live and not was then return end
        elseif not live then
            return
        end
        return poll(...)
    end
end

C.Widgets = dofile(here .. "/Widgets.lua")(C)
C.Palette = dofile(here .. "/Palette.lua")(C)
C.Pulse = dofile(here .. "/Pulse.lua")(C)
C.KeyWatch = dofile(here .. "/KeyWatch.lua")(C)
C.Keys = dofile(here .. "/Keys.lua")(C)

return C
