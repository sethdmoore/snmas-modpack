-- Key bindings shared by the SNMAS mods. A mod calls C.Keys.Claim for each named action. The helper binds the
-- default key only when no game binding and no other SNMAS mod uses it, and queues one warning when it cannot.
-- Each action also gets a rebind row on Esc > Options > Input, so the player can bind or change it there.
--
-- Where bindings live, for the next reader:
--   Default__InputSettings.ActionMappings and AxisMappings hold the game's defaults, and AddActionMapping adds to them.
--   AutoSettings keeps the player's own bindings only in Input.ini (InputMappingManager, saved on each change).
--   An action listed in Input.ini replaces that action's defaults. An axis works the same way.
--   A mapping with an unset modifier matches with any modifier, so a plain key conflicts with the same key plus Ctrl.
return function(C)
local Names, log, try, Valid, Name = C.Names, C.log, C.try, C.Valid, C.Name
local UEHelpers, W = C.UEHelpers, C.Widgets
local K = {}

local REGISTRY, WARNED, NEXT_WARN = "SNMAS.keys.claims", "SNMAS.keys.warned", "SNMAS.keys.nextWarn"
local FIRST_WARN_DELAY, WARN_GAP = 6, 4
local claims, pending = {}, {}
local lastIni, ticks, rowTries, readyAt = nil, 0, 0, nil

local function norm(key) return (tostring(key):lower():gsub("[_ ]", "")) end

-- Parses "Ctrl+Shift+F9". An upper case key such as PAGE_UP or HOME becomes PageUp or Home, the Unreal key name.
function K.Parse(s)
    if type(s) ~= "string" or s == "" then return nil end
    local chord = { ctrl = false, shift = false, alt = false }
    local parts = {}
    for p in s:gmatch("[^+]+") do parts[#parts + 1] = p:match("^%s*(.-)%s*$") end
    for i = 1, #parts - 1 do
        local m = parts[i]:lower()
        if m == "ctrl" or m == "control" then chord.ctrl = true
        elseif m == "shift" then chord.shift = true
        elseif m == "alt" then chord.alt = true
        else return nil end
    end
    local key = parts[#parts]
    if not key or key == "" then return nil end
    if key:find("_", 1, true) or (#key > 1 and key == key:upper() and not key:match("^F%d+$")) then
        key = key:lower():gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end):gsub("_", "")
    end
    chord.key = key
    return chord
end

function K.Format(c)
    return (c.ctrl and "Ctrl+" or "") .. (c.shift and "Shift+" or "") .. (c.alt and "Alt+" or "") .. c.key
end

local function SameChord(a, b)
    return norm(a.key) == norm(b.key) and a.ctrl == b.ctrl and a.shift == b.shift and a.alt == b.alt
end

-- A game mapping fires for a pressed chord when the key matches and every modifier it demands is down.
local function GameMappingFires(m, chord)
    return norm(m.key) == norm(chord.key) and (not m.ctrl or chord.ctrl) and (not m.shift or chord.shift) and (not m.alt or chord.alt)
end

-- Registry shared by every mod: entries "chord=owner=action" joined by "|".
local function ReadRegistry()
    local out = {}
    for chord, owner, action in C.LoadShared(REGISTRY):gmatch("([^|=]+)=([^|=]+)=([^|=]+)") do
        out[#out + 1] = { chord = chord, owner = owner, action = action }
    end
    return out
end
local function WriteRegistry(list)
    local parts = {}
    for _, e in ipairs(list) do parts[#parts + 1] = e.chord .. "=" .. e.owner .. "=" .. e.action end
    C.SaveShared(REGISTRY, table.concat(parts, "|"))
end
local function Register(owner, action, chord)
    local list = {}
    for _, e in ipairs(ReadRegistry()) do if e.owner ~= owner then list[#list + 1] = e end end
    if chord then list[#list + 1] = { chord = K.Format(chord), owner = owner, action = action } end
    WriteRegistry(list)
end

-- Game bindings ------------------------------------------------------------------------------------------------

local function Settings()
    local s = StaticFindObject(Names.InputSettings.name)
    if s and try(function() return s:IsValid() end) then return s end
    return nil
end

local function str(n) return try(function() return n:ToString() end) or tostring(n) end

-- Calls f(action or axis name, mapping struct) for each element of a TArray property of the settings object.
local function EachMapping(settings, prop, f)
    local arr = try(function() return settings[prop] end)
    if not arr or type(try(function() return arr.ForEach end)) ~= "function" then return false end
    return pcall(function()
        arr:ForEach(function(_, elem)
            local m = elem:get()
            f(m)
        end)
    end)
end

local function Plain(m, nameField)
    return {
        name = str(m[nameField]), key = str(m.Key.KeyName),
        shift = m.bShift == true, ctrl = m.bCtrl == true, alt = m.bAlt == true,
    }
end

function K.InputIniPath()
    local cfg = C.config
    if cfg and cfg.InputIni then return cfg.InputIni end
    local base = os.getenv("LOCALAPPDATA")
    if not base then return nil end
    return base .. "\\SNM2020\\Saved\\Config\\WindowsNoEditor\\Input.ini"
end

local function ReadIni()
    local path = K.InputIniPath()
    local f = path and io.open(path, "r")
    if not f then return nil end
    local text = f:read("a")
    f:close()
    return text
end

-- The player's bindings from Input.ini, as { actions = { name = {mapping...} }, axes = { name = {mapping...} } }.
local function ParseIni(text)
    local out = { actions = {}, axes = {} }
    if not text then return out end
    local function scan(label, into)
        for name, flags, key in text:gmatch(label .. '="([^"]+)"([^%)]-)Key=([%w_]+)') do
            local function on(f) return flags:find(f .. "=True", 1, true) ~= nil end
            local list = into[name] or {}
            into[name] = list
            list[#list + 1] = { name = name, key = key, shift = on("bShift"), ctrl = on("bCtrl"), alt = on("bAlt") }
        end
    end
    scan("ActionName", out.actions)
    scan("AxisName", out.axes)
    return out
end

local function Unbound(m) return m.key == "None" end

-- Every binding the game has now, except actions owned by SNMAS mods (the registry covers those).
local function GameBindings(ownActions)
    local settings = Settings()
    if not settings then return nil end
    local ini = ParseIni(ReadIni())
    local out = {}
    local function add(m, kind) if not Unbound(m) and not ownActions[m.name] then m.kind = kind out[#out + 1] = m end end
    local ok = EachMapping(settings, "ActionMappings", function(m)
        local p = Plain(m, "ActionName")
        if not ini.actions[p.name] then add(p, "action") end
    end)
    if not ok then return nil end
    for _, list in pairs(ini.actions) do for _, p in ipairs(list) do add(p, "action") end end
    EachMapping(settings, "AxisMappings", function(m)
        local p = Plain(m, "AxisName")
        if not ini.axes[p.name] then add(p, "axis") end
    end)
    for _, list in pairs(ini.axes) do for _, p in ipairs(list) do add(p, "axis") end end
    return out
end

local function OwnActions()
    local set = {}
    for _, e in ipairs(ReadRegistry()) do set[e.action] = true end
    for _, h in ipairs(claims) do set[h.action] = true end
    return set
end

-- Returns a description of what already uses the chord, or nil when it is free.
local function FindConflict(chord, self)
    if norm(chord.key) == "escape" then return "the pause menu" end
    if norm(chord.key) == "f11" and not chord.ctrl and not chord.alt then
        local s = Settings()
        local toggles = s and try(function() return s[Names.F11Toggle.name] end)
        if toggles ~= false then return "the game's fullscreen toggle" end
    end
    for _, e in ipairs(ReadRegistry()) do
        local other = K.Parse(e.chord)
        if other and e.owner ~= self and SameChord(other, chord) then return e.owner:match("^[^:]+") end
    end
    local game = GameBindings(OwnActions())
    for _, m in ipairs(game or {}) do
        if m.kind == "axis" then
            if norm(m.key) == norm(chord.key) then return "the game's " .. m.name .. " axis" end
        elseif GameMappingFires(m, chord) then
            return "the game's " .. m.name .. " action"
        end
    end
    return nil
end

-- Live chords of an action: Input.ini when it lists the action, else the InputSettings mappings. nil when neither is readable.
local function LiveChords(action)
    local ini = ParseIni(ReadIni())
    local list = ini.actions[action]
    if not list then
        local settings = Settings()
        if not settings then return nil end
        list = {}
        local ok = EachMapping(settings, "ActionMappings", function(m)
            local p = Plain(m, "ActionName")
            if p.name == action then list[#list + 1] = p end
        end)
        if not ok then return nil end
    end
    local out = {}
    for _, p in ipairs(list) do
        if not Unbound(p) then out[#out + 1] = { key = p.key, ctrl = p.ctrl, shift = p.shift, alt = p.alt } end
    end
    return out
end

-- The mappings of the actions in set ({ [action] = true }), as { [action] = { { key, shift, ctrl, alt }, ... } },
-- then the source name. InputSettings comes first because AutoSettings stores a rebind there. PlayerInput.ActionMappings
-- is not readable in this build. Returns nil when neither list can be read.
function K.ReadActionMappings(set)
    local pc, settings = UEHelpers.GetPlayerController(), Settings()
    local pi = Valid(pc) and try(function() return pc.PlayerInput end)
    for _, src in ipairs({
        { "InputSettings", settings and try(function() return settings.ActionMappings end) },
        { "PlayerInput", Valid(pi) and try(function() return pi.ActionMappings end) },
    }) do
        local arr = src[2]
        if arr and type(try(function() return arr.ForEach end)) == "function" then
            local found = {}
            pcall(function()
                arr:ForEach(function(_, elem)
                    local m = elem:get()
                    local action = try(function() return m.ActionName:ToString() end)
                    local key = try(function() return m.Key.KeyName:ToString() end)
                    if set[action] and key then
                        local list = found[action] or {}
                        found[action] = list
                        list[#list + 1] = { key = key, shift = try(function() return m.bShift end) == true,
                            ctrl = try(function() return m.bCtrl end) == true, alt = try(function() return m.bAlt end) == true }
                    end
                end)
            end)
            return found, src[1]
        end
    end
    return nil
end

-- Pressing ------------------------------------------------------------------------------------------------------

local function KeyEnum(name)
    if type(Key) ~= "table" then return nil end
    return Key[name] or Key[name:upper()] or Key[(name:gsub("(%l)(%u)", "%1_%2")):upper()]
end

local function Fire(h)
    local now = os.clock()
    if h.last and now - h.last < h.dedupe then return end
    h.last = now
    local ok, err = pcall(h.onPress)
    if not ok then log("error: %s", tostring(err)) end
end

-- Native or the poll reports the action's chords; a press fires it. External actions are read by their mod.
local function Rebind(h)
    if h.external then return end
    C.KeyWatch.Bind("keys:" .. h.owner, h.live, function(down) if down then Fire(h) end end)
end

local function Has(h, chord)
    for _, c in ipairs(h.live) do if SameChord(c, chord) then return true end end
    return false
end

-- Warnings ------------------------------------------------------------------------------------------------------

local function Warn(h, text)
    local id = h.owner
    if C.LoadShared(WARNED):find("|" .. id .. "|", 1, true) then return end
    C.SaveShared(WARNED, C.LoadShared(WARNED) .. "|" .. id .. "|")
    log("%s", text)
    pending[#pending + 1] = text
end

-- Messages share one widget, so each launch warning waits for the one before it, across mods.
local function FlushWarnings()
    if #pending == 0 then return end
    local now = os.time()
    local at = math.max(now, tonumber(C.LoadShared(NEXT_WARN)) or 0)
    local text = table.remove(pending, 1)
    C.SaveShared(NEXT_WARN, tostring(at + WARN_GAP))
    local function show() C.ShowMessage(text, C.Colors.Yellow) end
    if at <= now then show() else ExecuteInGameThreadWithDelay((at - now) * 1000, show) end
end

-- Input page rows -------------------------------------------------------------------------------------------------

local function RowOf(page, ctl)
    return W.Find(page, function(w)
        return W.ClassName(w) == Names.InputRowClass.name and W.Find(w, function(x) return C.Addr(x) == C.Addr(ctl) end) ~= nil
    end)
end

local function SetRowLabel(row, label)
    pcall(function() row[Names.RowLabelVariable.name] = FText(label) end)
    local tb = W.Find(row, function(w) return Name(w) == Names.RowLabelText.name end)
    if tb then pcall(function() tb:SetText(FText(label)) end) end
    return tb
end

-- Adds a rebind row for action to an Input page by copying the page's own row. Returns true when the row exists
-- afterwards, false when the page cannot be copied yet. opts:
--   onlyExisting     never create a row, only report whether one exists
--   relabelExisting  set the label on a row that already exists
--   verbose          log why a copy failed (the poll in this file retries, so it stays quiet)
function K.AddInputRow(page, action, label, opts)
    opts = opts or {}
    local function fail(fmt, ...) if opts.verbose then log(fmt, ...) end return false end
    local sample = W.Find(page, W.ClassIs(Names.ActionMappingClass.name))
    local sampleRow = sample and RowOf(page, sample)
    local wbl = StaticFindObject(Names.WidgetBlueprintLibrary.name)
    if not (Valid(wbl) and sample and sampleRow) then return fail("input page has no rebind row to copy yet") end
    local existing = W.Find(page, function(w) return try(function() return w.ActionName:ToString() end) == action end)
    if existing then
        local old = opts.relabelExisting and RowOf(page, existing)
        if old then SetRowLabel(old, label) end
        return true
    end
    if opts.onlyExisting then return false end
    local parent = try(function() return sampleRow:GetParent() end)
    local world, pc = UEHelpers.GetWorld(), UEHelpers.GetPlayerController()
    local row = try(function() return wbl:Create(world, sampleRow:GetClass(), pc) end)
    local ctl = try(function() return wbl:Create(world, sample:GetClass(), pc) end)
    if not (Valid(parent) and Valid(row) and Valid(ctl)) then return fail("could not create the %s row", action) end
    SetRowLabel(row, label)
    pcall(function() ctl.ActionName = FName(action) end)
    pcall(function() ctl.MappingGroup = sample.MappingGroup end)
    pcall(function() ctl.KeyGroup = sample.KeyGroup end)
    local slotOk = pcall(function() row.Content1:SetContent(ctl) end)
    if not slotOk then
        local ns = W.Find(row, W.ClassIs("NamedSlot"))
        slotOk = ns and pcall(function() ns:SetContent(ctl) end)
    end
    pcall(function() parent:AddChild(row) end)
    pcall(function() ctl:UpdateLabel() end)
    -- The row's PreConstruct copies its Label variable over the text when it is first drawn.
    ExecuteInGameThreadAfterFrames(2, function()
        if Valid(row) then SetRowLabel(row, label) end
        if Valid(ctl) then pcall(function() ctl:UpdateLabel() end) end
    end)
    log("added input row %s (%s)", label, slotOk and "ok" or "no slot")
    return true
end

local function AddRows()
    local all = true
    local found = false
    for _, page in ipairs(FindAllOf(Names.InputPage.name:match("[^.]+$")) or {}) do
        local path = try(function() return page:GetFullName() end) or ""
        if Valid(page) and path:find("/Engine/Transient", 1, true) then
            found = true
            for _, h in ipairs(claims) do
                if h.row and not K.AddInputRow(page, h.action, h.label) then all = false end
            end
        end
    end
    return found and all
end

-- Polling -----------------------------------------------------------------------------------------------------------

local function Refresh()
    for _, h in ipairs(claims) do
        local live = LiveChords(h.action)
        if live then
            local was = {}
            for _, c in ipairs(h.live) do was[#was + 1] = K.Format(c) end
            local now = {}
            for _, c in ipairs(live) do now[#now + 1] = K.Format(c) end
            h.live = live
            Rebind(h)
            if table.concat(was, ",") ~= table.concat(now, ",") then
                log("%s is now %s", h.label, #now > 0 and table.concat(now, " and ") or "unbound")
            end
        end
    end
end

local loop, loopMs, Schedule

local function Poll()
    ticks = ticks + (loopMs or 100) // 100
    local _, pc = C.PlayerObjects()
    C.KeyWatch.Poll(pc, "keys")
    if ticks % 10 == 0 then
        local text = ReadIni() or ""
        if text ~= lastIni then
            local first = lastIni == nil
            lastIni = text
            if not first then Refresh() end
        end
    end
    if pc then
        readyAt = readyAt or (os.time() + FIRST_WARN_DELAY)
        if ticks % 50 == 0 then
            if os.time() >= readyAt then FlushWarnings() end
            if rowTries < 60 then
                rowTries = rowTries + 1
                local ok, done = pcall(AddRows)
                if ok and done then rowTries = 60 end
            end
        end
    end
end

-- The poll runs every 100 ms only while it has keys to read. With native watching them all, once a second does the
-- Input.ini check, the warnings and the Input rows.
function Schedule()
    local ms = (C.KeyWatch.Native() and not C.KeyWatch.NeedsPoll("keys")) and 1000 or 100
    if ms == loopMs then return end
    if loop and type(CancelDelayedAction) == "function" then CancelDelayedAction(loop) end
    ticks = ticks - ticks % 10
    loopMs = ms
    loop = LoopInGameThreadWithDelay(ms, function()
        local ok, err = pcall(function() Poll() Schedule() end)
        if not ok then log("keys poll error: %s", tostring(err)) end
    end)
end

-- Claim --------------------------------------------------------------------------------------------------------------

local function Mapping(action, chord)
    return { ActionName = FName(action), bShift = chord.shift, bCtrl = chord.ctrl, bAlt = chord.alt, bCmd = false,
        Key = { KeyName = FName(chord.key) } }
end

-- Drops this action's earlier default, left in the settings by a hot reload.
local function ClearAction(settings, action)
    local old = {}
    EachMapping(settings, "ActionMappings", function(m)
        if str(m.ActionName) == action then old[#old + 1] = Mapping(action, { key = str(m.Key.KeyName),
            shift = m.bShift == true, ctrl = m.bCtrl == true, alt = m.bAlt == true }) end
    end)
    for _, m in ipairs(old) do pcall(function() settings:RemoveActionMapping(m, false) end) end
end

-- Adds the game action mapping action -> chord (a chord table or a string such as "Shift+Two") to InputSettings.
-- Returns true, or false and a reason. opts.claim is a Claim spec without chord fields (mod, id, label, configName).
-- With it the mapping is added only when Claim binds the chord, and a third value returns Claim's result.
function K.AddDefaultMapping(action, chord, opts)
    if type(chord) == "string" then chord = K.Parse(chord) end
    if not chord then return false, "not a key name" end
    local settings = Settings()
    if not settings then return false, "InputSettings not found" end
    local claim
    if opts and opts.claim then
        local spec = {}
        for k, v in pairs(opts.claim) do spec[k] = v end
        spec.action, spec.external, spec.default = spec.action or action, true, spec.default or K.Format(chord)
        spec.onPress = spec.onPress or function() end
        claim = K.Claim(spec)
        if claim.status ~= "bound" then return false, "in use", claim end
    end
    local ok, err = pcall(function() settings:AddActionMapping(Mapping(action, chord), true) end)
    if not ok then return false, tostring(err), claim end
    return true, nil, claim
end

-- spec:
--   mod         the mod folder name, such as "SNMAS_Perf"
--   id          the action name inside the mod, such as "Toggle". The game action is mod .. "_" .. id
--   label       what the player reads in the warning and on the Input page, such as "performance toggle"
--   default     the mod's own default chord, such as "F9". nil leaves the action unbound until the player binds it
--   configured  the player's choice from config.lua. A chord string wins over the default and over a conflict.
--               false turns the action off. nil uses the default.
--   configName  the config.lua setting, named in the warning when the Input page is not available
--   onPress     called once per press
--   dedupe      seconds within which one press counts once (default 0.5)
--   action      keeps this game action name instead of mod .. "_" .. id, so bindings saved under it keep working
--   external    true when the mod adds the action mapping, reads the key and adds the Input row itself. Claim then
--               only checks for conflicts, records the chord and warns. The mod binds the default only when
--               status is "bound". It still shows the warning.
-- Returns { chord = "F9" or nil, status = "bound" | "unbound" | "off", conflict = text or nil }.
function K.Claim(spec)
    local h = {
        owner = spec.mod .. ":" .. spec.id, action = spec.action or (spec.mod .. "_" .. spec.id), label = spec.label, onPress = spec.onPress,
        dedupe = spec.dedupe or 0.5, live = {}, row = not spec.external, external = spec.external,
    }
    local result = { chord = nil, status = "off" }
    if spec.configured == false then Register(h.owner, h.action, nil) return result end
    local chord = K.Parse(spec.configured) or K.Parse(spec.default)
    if spec.configured ~= nil and not K.Parse(spec.configured) then
        log("%s: %s is not a key name, using the default", spec.configName or h.action, tostring(spec.configured))
    end
    local forced = K.Parse(spec.configured) ~= nil
    local settings = Settings()
    local conflict = chord and FindConflict(chord, h.owner)
    local bind = chord and (not conflict or forced)
    result.conflict = conflict
    claims[#claims + 1] = h
    if chord and settings then ClearAction(settings, h.action) end
    if bind then
        Register(h.owner, h.action, chord)
        h.live = { chord }
        Rebind(h)
        result.chord, result.status = K.Format(chord), "bound"
        if settings and not h.external then
            local ok, err = pcall(function() settings:AddActionMapping(Mapping(h.action, chord), true) end)
            if not ok then log("action %s failed: %s", h.action, tostring(err)) end
        end
        local enum = KeyEnum(chord.key)
        local mods = {}
        if chord.ctrl then mods[#mods + 1] = ModifierKey and ModifierKey.CONTROL end
        if chord.shift then mods[#mods + 1] = ModifierKey and ModifierKey.SHIFT end
        if chord.alt then mods[#mods + 1] = ModifierKey and ModifierKey.ALT end
        local cb = C.OnGameThread(function() if Has(h, chord) then Fire(h) end end)
        if h.external then
            enum = nil
        end
        if enum and #mods == 0 then
            RegisterKeyBind(enum, cb)
        elseif enum and ModifierKey and (not chord.ctrl or ModifierKey.CONTROL) and (not chord.shift or ModifierKey.SHIFT)
            and (not chord.alt or ModifierKey.ALT) then
            RegisterKeyBind(enum, mods, cb)
        end
        log("%s bound to %s%s", h.label, result.chord, conflict and (" (also used by " .. conflict .. ")") or "")
    else
        Register(h.owner, h.action, nil)
        result.status = "unbound"
        if chord then log("%s not bound: %s is used by %s", h.label, K.Format(chord), conflict) end
    end
    if chord and conflict then
        local where = settings and "Esc > Options > Input"
            or string.format("%s in %s/Scripts/config.user.lua", spec.configName or "the key", spec.mod)
        if bind then
            Warn(h, string.format("Warning: %s key %s is also used by %s. Rebind it in %s", h.label, K.Format(chord), conflict, where))
        else
            Warn(h, string.format("Warning: %s is unbound. %s %s", h.label, settings and "Bind it in" or "Set", where))
        end
    end
    Schedule()
    return result
end

-- For tests: clears this Lua state's claims.
function K.Reset()
    claims, pending, lastIni, ticks, rowTries, readyAt = {}, {}, nil, 0, 0, nil
    loop, loopMs = nil, nil
    C.KeyWatch.Reset()
end

return K
end
