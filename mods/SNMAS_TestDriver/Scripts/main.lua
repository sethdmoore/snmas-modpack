-- SNMAS_TestDriver: dev-only. Runs scripted input and checks from Mods/SNMAS_TestDriver/cmd.txt so an agent can test
-- mods without a person at the keyboard. Never shipped. See tools/drive.sh.
local UEHelpers = require("UEHelpers")
local ROOT = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
local Config = dofile(ROOT .. "/Scripts/config.lua")
local P = dofile(ROOT .. "/Scripts/parse.lua")
-- Standalone on purpose, so the driver loads even when shared/SNMASCommon is not installed.
local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end return nil end
local function log(fmt, ...) print(string.format("[TestDriver] " .. fmt .. "\n", ...)) end
local KEYS_VAR = "SNMAS.test.keys"
local function LoadShared(name)
    local ok, v = pcall(function() return ModRef:GetSharedVariable(name) end)
    if ok and type(v) == "string" then return v end
    return ""
end
local function SaveShared(name, v) pcall(function() ModRef:SetSharedVariable(name, v) end) end
local CMD_FILE, RESULT_FILE = ROOT .. "/cmd.txt", ROOT .. "/result.txt"
local LAST_ID = "SNMAS.test.lastId"

local fakeKeys = {}
-- SNMAS_Native reads keys itself, so it needs the fake keys too.
local function PublishKeys()
    SaveShared(KEYS_VAR, P.EncodeKeys(fakeKeys))
    if SNMAS_KeyForce then pcall(SNMAS_KeyForce, P.EncodeKeys(fakeKeys)) end
end

local function PC()
    local pc = UEHelpers.GetPlayerController()
    return (pc and pc:IsValid()) and pc or nil
end

local function ViewportSize(pc)
    local x, y = {}, {}
    pc:GetViewportSize(x, y)
    local function v(t) return type(t) == "table" and (t.Value or (t.get and t:get())) or t end
    return tonumber(v(x)), tonumber(v(y))
end

local WalkPath
local function Resolve(spec)
    -- Class#N.Prop.Prop follows object properties from an instance, such as BP_PlayerController_C#2.Pawn.
    local base, path = spec:match("^([%w_]+#%d+)%.([%w_%.]+)$")
    if base then
        local o = Resolve(base)
        local v = o and WalkPath(o, path)
        if type(v) == "userdata" and try(function() return v:IsValid() end) then return v end
        return nil
    end
    -- Class^Prop=Value picks the live instance whose name or text property reads Value, such as StyledActionMapping_C^ActionName=LoadoutSlot2.
    local c3, prop, val = spec:match("^([%w_]+)%^([%w_]+)=(.+)$")
    if c3 then
        for _, o in ipairs(try(FindAllOf, c3) or {}) do
            local v = try(function() return o[prop]:ToString() end)
            if v == val and try(function() return o:GetFullName():find("/Engine/Transient", 1, true) end) then return o end
        end
        return nil
    end
    -- Class~text picks the live (transient) instance whose full name contains text.
    local c2, text = spec:match("^([%w_]+)~(.+)$")
    if c2 then
        for _, o in ipairs(try(FindAllOf, c2) or {}) do
            local n = o:GetFullName()
            if n:find("/Engine/Transient", 1, true) and n:find(text, 1, true) then return o end
        end
        return nil
    end
    local cls, n = spec:match("^([%w_]+)#(%d+)$")
    if cls then
        local all = try(FindAllOf, cls)
        local o = all and all[tonumber(n)]
        if o and o:IsValid() then return o end
        return nil
    end
    local o = try(StaticFindObject, spec)
    if o and o:IsValid() then return o end
    o = try(FindFirstOf, spec)
    if o and o:IsValid() then return o end
    return nil
end

local CLICK_VAR = "SNMAS.test.click"
local function Click()
    SaveShared(CLICK_VAR, "1")
    return "click flag set"
end

local function Dump(cls)
    local o = Resolve(cls)
    if not o then return "no instance of " .. cls end
    local out = { o:GetFullName() }
    for _, prop in ipairs({ "Visibility", "bIsEnabled", "RenderOpacity", "bIsVariable" }) do
        local v = try(function() return o[prop] end)
        if v ~= nil then out[#out + 1] = prop .. "=" .. tostring(v) end
    end
    local vis = try(function() return o:IsVisible() end)
    if vis ~= nil then out[#out + 1] = "IsVisible=" .. tostring(vis) end
    return table.concat(out, " ")
end

-- Vectors and rotators come back as structs, so their fields are printed by name.
local function ShowReturn(r)
    if type(r) == "table" then return P.FormatOut(r) end
    if type(r) == "userdata" then
        local parts = {}
        for _, k in ipairs({ "X", "Y", "Z", "Pitch", "Yaw", "Roll" }) do
            local v = try(function() return r[k] end)
            if type(v) == "number" then parts[#parts + 1] = k .. "=" .. P.FormatOut({ Value = v }) end
        end
        if #parts > 0 then return "{" .. table.concat(parts, ",") .. "}" end
    end
    return tostring(r)
end

local function Call(words)
    local obj = Resolve(words[1] or "")
    if not obj then return "no object " .. tostring(words[1]) end
    local fn = words[2]
    if not fn then return "missing function" end
    -- Some Blueprint functions have a space in their name, written with + in the command, such as Store+Loadout.
    fn = fn:gsub("%+", " ")
    local args, tables = {}, {}
    for i = 3, #words do
        local w = words[i]
        if w == "true" then args[#args + 1] = true
        elseif w == "false" then args[#args + 1] = false
        elseif w:sub(1, 1) == "@" then args[#args + 1] = Resolve(w:sub(2))
        elseif w:sub(1, 1) == "{" then
            local t, why = P.ParseTable(w, FName)
            if not t then return "bad argument " .. w .. ": " .. why end
            args[#args + 1] = t
            tables[#tables + 1] = { n = #args, t = t }
        elseif w:sub(1, 6) == "chord:" then
            -- chord:[Shift+|Ctrl+|Alt+]Key makes an FInputChord.
            local rest, c = w:sub(7), { bShift = false, bCtrl = false, bAlt = false, bCmd = false }
            for _ = 1, 3 do
                local m, r = rest:match("^(%a+)%+(.+)$")
                if m == "Shift" then c.bShift = true elseif m == "Ctrl" then c.bCtrl = true elseif m == "Alt" then c.bAlt = true else break end
                rest = r
            end
            c.Key = { KeyName = FName(rest) }
            args[#args + 1] = c
        elseif w:sub(1, 2) == "n:" then args[#args + 1] = FName(w:sub(3))
        else args[#args + 1] = tonumber(w) or w end
    end
    log("call %s %s", words[1], fn)
    local r = obj[fn](obj, table.unpack(args, 1, #args))
    local out = "ok " .. ShowReturn(r)
    for _, e in ipairs(tables) do out = out .. string.format(" arg%d=%s", e.n, P.FormatOut(e.t)) end
    return out
end

-- Each handler returns a result string, or a number of poll ticks to wait.
local handlers = {}
function handlers.console(rest)
    local pc = PC()
    if not pc then return "no player controller" end
    local KSL = UEHelpers.GetKismetSystemLibrary()
    KSL:ExecuteConsoleCommand(UEHelpers.GetWorld(), rest, pc)
    return "ok"
end
function handlers.mouse(_, w)
    local pc = PC()
    if not pc then return "no player controller" end
    pc:SetMouseLocation(math.floor(tonumber(w[1]) or 0), math.floor(tonumber(w[2]) or 0))
    return "ok"
end
function handlers.mousecenter()
    local pc = PC()
    if not pc then return "no player controller" end
    local x, y = ViewportSize(pc)
    if not (x and y) then return "viewport size unreadable" end
    pc:SetMouseLocation(math.floor(x / 2), math.floor(y / 2))
    return string.format("ok %d,%d", x / 2, y / 2)
end
function handlers.key(_, w, state)
    local k, mode = w[1], w[2]
    if not (k and (mode == "down" or mode == "up" or mode == "tap")) then return "usage: key <KeyName> down|up|tap" end
    local wasDown = fakeKeys[k]
    if mode == "up" then fakeKeys[k] = nil else fakeKeys[k] = true end
    PublishKeys()
    -- The fake keys only reach mods that poll C.KeyDown. The game's own Escape handler is a Blueprint function, so a press calls it.
    if k == "Escape" and mode ~= "up" and not wasDown then
        local pc = PC()
        if pc then pcall(function() pc["Escape Or Pause"](pc) end) end
    end
    if mode == "tap" then state.release = k return { wait = math.ceil(Config.TapMs / Config.PollMs) } end
    return "ok"
end
-- Lists every instance of a class with its full name, for picking a Class#N target. Optional widget name text.
function handlers.findall(_, w)
    local all = try(FindAllOf, w[1] or "")
    if not all then return "none" end
    local out = {}
    for i, o in ipairs(all) do
        local label = ""
        local t = try(function() return o.CharacterName:GetText():ToString() end)
        if t then label = " text=" .. t end
        out[#out + 1] = string.format("#%d %s%s", i, o:GetFullName(), label)
    end
    return table.concat(out, " | ")
end
function handlers.cvar(_, w)
    local v = try(function() return UEHelpers.GetKismetSystemLibrary():GetConsoleVariableFloatValue(w[1]) end)
    return tostring(v)
end
function handlers.click() return Click() end
function handlers.call(_, w) return Call(w) end
function handlers.dump(_, w) return Dump(w[1] or "") end
-- get <Class|Class#N|Class~text> <Path>: prints a value, read only. The path is dot separated fields, with [n] (1 based)
-- for an array element and # for an array's length, for example PlayerInventory#, PlayerInventory[3].ItemID_ or Time.
-- A final ? lists the struct's field names. A field name ending in _ matches the first struct field that starts with it, since the game's names end in a GUID.
-- UObject:GetClass() reads ClassPrivate at offset 0x10 of the object, so a null object crashes the game (access violation at 0x10).
-- pcall does not catch that, so IsValid runs first. A value without IsValid is a struct, a Lua table or a plain value.
local function ObjectState(v)
    if type(v) == "table" and rawget(v, "IsValid") == nil and rawget(v, "ForEachProperty") == nil then return "table" end
    if type(v) ~= "userdata" and type(v) ~= "table" then return "plain" end
    local ok, valid = pcall(function() return v:IsValid() end)
    if not ok then return "struct" end
    return valid == true and "object" or "invalid"
end

-- Calls f(property) for each field of v. A struct element of an array has IsValid and GetClass too, but GetClass gives the
-- wrong struct, so the value's own ForEachProperty comes first and GetClass is only the fallback for a plain object.
local function EachField(v, f)
    if pcall(function() v:ForEachProperty(f) end) then return true end
    local cls = try(function() return v:GetClass() end)
    if cls and ObjectState(cls) == "object" then return pcall(function() cls:ForEachProperty(f) end) end
    return false
end

local function ListFields(v)
    local state = ObjectState(v)
    if state == "invalid" then return "invalid object" end
    local names = {}
    if state == "table" then
        for k in pairs(v) do names[#names + 1] = tostring(k) end
        table.sort(names)
    elseif state == "plain" then
        return "not an object"
    else
        EachField(v, function(p) names[#names + 1] = p:GetFName():ToString() end)
    end
    return table.concat(names, " ")
end

local function Field(v, name)
    local ok, r = pcall(function() return v[name] end)
    if ok and r ~= nil then return r end
    local state = ObjectState(v)
    if name:sub(-1) ~= "_" or state == "invalid" or state == "plain" or state == "table" then return nil end
    local found
    EachField(v, function(p)
        local n = p:GetFName():ToString()
        if not found and n:sub(1, #name) == name then found = n end
    end)
    if found then ok, r = pcall(function() return v[found] end) if ok then return r end end
    return nil
end

function WalkPath(v, path)
    for part in path:gmatch("[^%.]+") do
        local name, idx = part:match("^(.-)%[(%d+)%]$")
        if part == "?" then return ListFields(v) end
        if part:sub(-1) == "#" then
            local n = part:sub(1, -2)
            if n ~= "" then v = Field(v, n) end
            return try(function() return #v end)
        end
        v = Field(v, name or part)
        if v == nil then return nil end
        if idx then v = try(function() return v[tonumber(idx)] end) if v == nil then return nil end end
    end
    return v
end

function handlers.get(_, w)
    local obj, path = Resolve(w[1] or ""), w[2]
    if not (obj and path) then return "usage: get <object> <path>" end
    local v = WalkPath(obj, path)
    if v == nil then return "nil" end
    if ObjectState(v) == "invalid" then return "invalid object" end
    if type(v) == "userdata" then
        local full = try(function() return v:GetFullName() end)
        if type(full) == "string" then return full end
    end
    if type(v) ~= "number" and type(v) ~= "string" and try(function() return v:ToString() end) then return v:ToString() end
    return P.FormatOut(v)
end

-- set <object> <property> <number|true|false>: writes one plain property, such as bShowMouseCursor true.
function handlers.set(_, w)
    local obj, name, raw = Resolve(w[1] or ""), w[2], w[3]
    if not (obj and name and raw) then return "usage: set <object> <property> <number|true|false>" end
    local v
    if raw == "true" then v = true elseif raw == "false" then v = false else v = tonumber(raw) end
    if v == nil then return "value must be a number, true or false" end
    local ok, err = pcall(function() obj[name] = v end)
    return ok and "ok" or ("error " .. tostring(err))
end

-- sig <Class|Class#N|Class~text> <Function>: lists the parameters of a UFunction without calling it.
-- Run it before the first call of any game function. A parameter marked out needs {} in the call.
function handlers.sig(_, w)
    local obj, name = Resolve(w[1] or ""), w[2]
    if not (obj and name) then return "usage: sig <object> <function>" end
    name = name:gsub("%+", " ")
    local cls = try(function() return obj:GetClass():GetFullName() end)
    local path = cls and cls:match("^%S+%s+(.+)$")
    local fn = path and try(StaticFindObject, path .. ":" .. name)
    if not (fn and fn:IsValid()) then return "no function " .. name .. " on " .. tostring(path) end
    local parts = {}
    fn:ForEachProperty(function(p)
        local flags = try(function() return p:GetPropertyFlags() end)
        local fname = p:GetFName():ToString()
        -- Blueprint locals and temporaries are not parameters, they carry no parm flag.
        if flags == nil or flags & 0x80 ~= 0 then
            parts[#parts + 1] = P.FormatParam(fname, p:GetClass():GetFName():ToString(), flags)
        end
    end)
    return name .. "(" .. table.concat(parts, ", ") .. ")"
end
-- prof on|off|dump: Lua callback profiling through the SNMAS_Native bridge, no key bind. dump ranks the callbacks per mod, file and line.
function handlers.prof(_, w)
    local sub = w[1]
    if not (sub == "on" or sub == "off" or sub == "dump" or sub == "status") then return "usage: prof on|off|dump|status" end
    if type(SNMAS_SetProfiling) ~= "function" or type(SNMAS_ProfilerStats) ~= "function" then return "SNMAS_Native is not loaded" end
    if sub == "on" or sub == "off" then
        local ok, r = pcall(SNMAS_SetProfiling, sub == "on")
        return ok and ("profiling " .. tostring(r)) or ("error " .. tostring(r))
    end
    local active = type(SNMAS_IsProfiling) == "function" and try(SNMAS_IsProfiling)
    if sub == "status" then return "profiling " .. tostring(active) end
    local ok, text = pcall(SNMAS_ProfilerStats)
    if not ok or type(text) ~= "string" or text == "" then return "no stats yet, profiling is " .. tostring(active) end
    return P.FormatProfLoops(text)
end
-- funcs <Class|Class#N|Class~text> [text]: lists the UFunction names of the object's class and its parents, optionally only those containing text.
function handlers.funcs(_, w)
    local obj = Resolve(w[1] or "")
    if not obj then return "no such object" end
    local q, out = (w[2] or ""):lower(), {}
    local c = obj:GetClass()
    while c and c:IsValid() do
        try(function() c:ForEachFunction(function(f)
            local n = f:GetFName():ToString()
            if q == "" or n:lower():find(q, 1, true) then out[#out + 1] = n end
        end) end)
        c = try(function() return c:GetSuperStruct() end)
    end
    return #out > 0 and table.concat(out, " ") or "none"
end
-- press <object> [Delegate]: broadcasts a button's click delegate (default OnClicked), the same path a mouse click runs.
function handlers.press(_, w)
    local obj = Resolve(w[1] or "")
    if not obj then return "no such object" end
    local ok, err = pcall(function() obj[w[2] or "OnClicked"]:Broadcast() end)
    return ok and "ok" or ("error " .. tostring(err))
end
-- Menu buttons are UI_Button_C wrappers (they own an OnClicked dispatcher) or plain UMG Buttons (CharacterSlot NavButton).
-- A match is a visible, live widget whose name or BTNText contains the query, case blind.
local BUTTON_CLASSES = { "UI_Button_C", "Button" }
local function ButtonLabel(o)
    local t = try(function() return o.BTNText:GetText():ToString() end)
    if t == nil then t = try(function() return o.BTNText:ToString() end) end
    return t or ""
end
local function FindButtons(query)
    local found, q = {}, (query or ""):lower()
    for _, cls in ipairs(BUTTON_CLASSES) do
        for _, o in ipairs(try(FindAllOf, cls) or {}) do
            local name = try(function() return o:GetFullName() end) or ""
            local label = ButtonLabel(o)
            local shown = try(function() return o:IsVisible() end)
            if o:IsValid() and shown ~= false and not name:find("Default__", 1, true)
                and (q == "" or name:lower():find(q, 1, true) or label:lower():find(q, 1, true)) then
                found[#found + 1] = { obj = o, name = name:match("([^%.:]+)$") or name, owner = name:match("([%w_]+)%.WidgetTree[%w_]*%.") or "", label = label, cls = cls }
            end
        end
    end
    return found
end
-- buttons [text]: lists visible menu buttons, as the pressbtn index, class, owning widget, widget name and BTNText.
function handlers.buttons(_, w)
    local out = {}
    for i, b in ipairs(FindButtons(w[1])) do
        out[#out + 1] = string.format("#%d %s owner=%s name=%s text=%s", i, b.cls, b.owner, b.name, b.label)
    end
    return #out > 0 and table.concat(out, " | ") or "none"
end
-- pressbtn <text> [n]: runs the nth (default 1) visible button's click, the same dispatcher a mouse click ends in.
function handlers.pressbtn(_, w)
    local list = FindButtons(w[1])
    local b = list[tonumber(w[2]) or 1]
    if not b then return "no visible button matching " .. tostring(w[1]) end
    -- UE4SS cannot read the wrapper's own OnClicked dispatcher, but its inner Button OnPressed runs it.
    local ok, err = pcall(function() b.obj.OnClicked:Broadcast() end)
    if not ok and b.cls == "UI_Button_C" then ok, err = pcall(function() b.obj.Button.OnPressed:Broadcast() end) end
    return ok and ("ok " .. b.cls .. " " .. b.name) or ("error " .. tostring(err))
end
-- frames: the number of rendered game-thread frames since the driver loaded. Two reads and the wall clock between them
-- give the FPS with no other mod switched on. Counts one per game-thread frame of the engine.
local frameCount = 0
pcall(function() LoopInGameThreadAfterFrames(1, function() frameCount = frameCount + 1 end) end)
function handlers.frames() return tostring(frameCount) end
-- spot <name>: teleports the player pawn to the saved spot and sets the control rotation. spots.txt in the mod folder
-- holds one line per spot: name x y z pitch yaw roll. spot save <name> appends the current place.
local SPOTS_FILE = ROOT .. "/spots.txt"
function handlers.spot(_, w)
    local pc = PC()
    local pawn = pc and try(function() return pc:K2_GetPawn() end)
    if not (pawn and pawn:IsValid()) then return "no pawn" end
    if w[1] == "save" and w[2] then
        local l, r = pawn:K2_GetActorLocation(), pc:GetControlRotation()
        local f = io.open(SPOTS_FILE, "a")
        if not f then return "cannot write spots.txt" end
        f:write(string.format("%s %.2f %.2f %.2f %.2f %.2f %.2f\n", w[2], l.X, l.Y, l.Z, r.Pitch, r.Yaw, r.Roll))
        f:close()
        return "saved " .. w[2]
    end
    local f = io.open(SPOTS_FILE, "r")
    if not f then return "no spots.txt" end
    local v
    for line in f:lines() do
        local n, rest = line:match("^(%S+)%s+(.+)$")
        if n == w[1] then v = {} for x in rest:gmatch("%S+") do v[#v + 1] = tonumber(x) end end
    end
    f:close()
    if not (v and #v == 6) then return "no spot " .. tostring(w[1]) end
    pawn:K2_SetActorLocation({ X = v[1], Y = v[2], Z = v[3] }, false, {}, true)
    pc:SetControlRotation({ Pitch = v[4], Yaw = v[5], Roll = v[6] })
    return "ok"
end
-- npccull on|off|stats: freezes every NPC the camera cannot see, see npccull.lua.
local cull
function handlers.npccull(_, w)
    if w[1] == "reload" then if cull then cull.Set(false) end cull = nil w[1] = "stats" end
    cull = cull or dofile(ROOT .. "/Scripts/npccull.lua").New(log, try)
    if w[1] == "on" then cull.Set(true) elseif w[1] == "off" then cull.Set(false) elseif w[1] ~= "stats" then return "usage: npccull on|off|stats" end
    return cull.Stats()
end
-- npcdump: writes npcs.txt next to cmd.txt, one line per NPC actor: ID, X, Y, Z. tools/gen_npcpos.py turns it into
-- SNMAS_QuestTracker's npcpos.lua. Run it on a host, a client has most NPC actors missing.
function handlers.npcdump()
    local f = io.open(ROOT .. "/npcs.txt", "w")
    if not f then return "cannot write npcs.txt" end
    local n = 0
    for _, a in ipairs(try(FindAllOf, "BP_AI_NPC_C") or {}) do
        local id = try(function() return a.ID:ToString() end)
        local l = try(function() return a:K2_GetActorLocation() end)
        if id and l then n = n + 1 f:write(string.format("%s\t%.0f\t%.0f\t%.0f\n", id, l.X, l.Y, l.Z)) end
    end
    f:close()
    return n .. " NPCs written"
end
function handlers.wait(_, w) return { wait = math.ceil((tonumber(w[1]) or 0) / Config.PollMs) } end

local run -- the batch being executed

local function Finish()
    local f = io.open(RESULT_FILE, "a")
    if f then f:write(P.FormatResult(run.id, run.lines)) f:close() end
    run = nil
end

local function Step()
    while run.i <= #run.cmds do
        local line = run.cmds[run.i]
        local verb, rest, words = P.ParseCommand(line)
        local h = handlers[verb]
        local res
        if not h then res = "unknown command"
        else
            local ok, r = pcall(h, rest, words, run)
            res = ok and r or ("error " .. tostring(r))
        end
        run.i = run.i + 1
        if type(res) == "table" then
            run.waiting = res.wait
            if run.release then
                local k = run.release
                run.release = nil
                run.releaseAfter = { key = k, ticks = res.wait }
            end
            run.lines[#run.lines + 1] = line .. " -> ok"
            return
        end
        run.lines[#run.lines + 1] = line .. " -> " .. tostring(res)
    end
    Finish()
end

local function Poll()
    if run then
        if run.releaseAfter then
            run.releaseAfter.ticks = run.releaseAfter.ticks - 1
            if run.releaseAfter.ticks <= 0 then
                fakeKeys[run.releaseAfter.key] = nil
                run.releaseAfter = nil
                PublishKeys()
            end
        end
        if run.waiting and run.waiting > 0 then run.waiting = run.waiting - 1 return end
        return Step()
    end
    local f = io.open(CMD_FILE, "r")
    if not f then return end
    local text = f:read("a")
    f:close()
    local id, cmds = P.ParseBatch(text)
    if not id or id == LoadShared(LAST_ID) then return end
    SaveShared(LAST_ID, id)
    run = { id = id, cmds = cmds, i = 1, lines = {} }
    Step()
end

PublishKeys()
-- A game restart clears shared variables, so without this the batch left in cmd.txt runs again at startup.
-- That replayed a batch that crashed the game and left a fake G held down.
if LoadShared(LAST_ID) == "" then
    local f = io.open(CMD_FILE, "r")
    if f then
        local id = P.ParseBatch(f:read("a"))
        f:close()
        if id then SaveShared(LAST_ID, id) end
    end
end
if Config.LoadTimer then
    local ok, err = pcall(function() dofile(ROOT .. "/Scripts/loadtimer.lua").Start(Config, log) end)
    if not ok then log("loadtimer failed: %s", tostring(err)) end
end
LoopInGameThreadWithDelay(Config.PollMs, function()
    local ok, err = pcall(Poll)
    if not ok then log("error: %s", tostring(err)) run = nil end
end)
log("ready, watching %s", CMD_FILE)
