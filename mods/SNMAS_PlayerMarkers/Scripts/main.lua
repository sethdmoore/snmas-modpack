-- SNMAS_PlayerMarkers: on the zone map, gives each player's marker a color of their own and draws your own marker
-- larger over a white halo. The game tints and scales none of them. Both hooks run when the map opens or is rebased,
-- so nothing runs per frame, and the game's own tick keeps placing and turning the markers.
local here = (debug.getinfo(1, "S").source:gsub("^@", "")):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
package.path = here .. "/../shared/?/?.lua;" .. package.path
local C = require("SNMASCommon")
local _, Config, Names = C.Init("SNMAS_PlayerMarkers")
local function N(key) return Names[key].name end
local try, valid, log = C.try, C.Valid, C.log

-- Players are ranked by player id among those drawn, so the same player gets the same color on every machine and
-- keeps it while others join. Someone with a lower id leaving moves the ranks of those after them.
local function KeyOf(marker)
    local ps = try(function() return marker[N("MarkerActor")] end)
    if not valid(ps) then return nil end
    local id = try(function() return ps[N("PlayerId")] end)
    if type(id) == "number" then return id end
    return try(function() return ps[N("PlayerName")](ps):ToString() end)
end

local function Collect(zone)
    local list = {}
    local own = try(function() return zone[N("OwnMarker")] end)
    if valid(own) then list[#list + 1] = { marker = own, own = true, key = KeyOf(own) } end
    local others = try(function() return zone[N("OtherMarkers")] end)
    for i = 1, others and try(function() return others:GetArrayNum() end) or 0 do
        local m = try(function() return others[i] end)
        if valid(m) then list[#list + 1] = { marker = m, key = KeyOf(m) } end
    end
    return list
end

local function Rank(list)
    local keyed = {}
    for _, p in ipairs(list) do if p.key ~= nil then keyed[#keyed + 1] = p end end
    table.sort(keyed, function(a, b)
        if type(a.key) == type(b.key) then return a.key < b.key end
        return type(a.key) == "number"
    end)
    for i, p in ipairs(keyed) do p.rank = i end
end

local function Style(p)
    local m = p.marker
    if Config.PlayerColors and p.rank then
        local color = C.Palette.Series(p.rank, Config.ColorHueStart, Config.ColorSaturation, Config.ColorValue)
        local icon = try(function() return m[N("MarkerIcon")] end)
        if valid(icon) then pcall(function() icon[N("SetColorAndOpacity")](icon, color) end) end
        local label = try(function() return m[N("MarkerName")] end)
        if valid(label) then pcall(function() label[N("SetColorAndOpacity")](label, C.Palette.Slate(color)) end) end
    end
    if Config.HighlightOwn and p.own then
        local s = Config.OwnScale
        pcall(function() m[N("SetRenderScale")](m, { X = s, Y = s }) end)
        local shadow = try(function() return m[N("MarkerShadow")] end)
        if valid(shadow) then
            local h = Config.OwnShadowScale
            pcall(function() shadow[N("SetColorAndOpacity")](shadow, Config.OwnShadowColor) end)
            pcall(function() shadow[N("SetRenderScale")](shadow, { X = h, Y = h }) end)
            if Config.PulseGlow then p.pulse = shadow end
        end
    end
end

local function Apply(zone)
    if not valid(zone) then return end
    local list = Collect(zone)
    Rank(list)
    local glow
    for _, p in ipairs(list) do
        Style(p)
        if p.pulse then glow = p.pulse end
    end
    if glow then
        C.Pulse.Start("SNMAS_PlayerMarkers", glow, { period = Config.PulsePeriodSeconds, lo = Config.PulseMin, hi = 1.0 })
    else
        C.Pulse.Stop("SNMAS_PlayerMarkers")
    end
end

local pending = {}
local function Schedule(zone)
    if not valid(zone) then return end
    local full = try(function() return zone:GetFullName() end) or ""
    if not full:find("/Engine/Transient", 1, true) then return end
    local key = zone:GetAddress()
    if pending[key] then return end
    pending[key] = true
    ExecuteInGameThreadWithDelay(Config.ApplyDelayMs, function()
        pending[key] = nil
        C.Guard(Apply, "player markers")(zone)
    end)
end

-- The map manager's Toggle and Close run when the map opens or closes. After either, a closed map stops the pulse.
local function OnMapToggle(ctx)
    local mgr = try(function() return ctx:get() end)
    ExecuteInGameThreadWithDelay(100, function()
        if not valid(mgr) then C.Pulse.Stop("SNMAS_PlayerMarkers") return end
        local vis = try(function() return mgr:GetVisibility() end)
        if vis == 1 or vis == 2 then C.Pulse.Stop("SNMAS_PlayerMarkers") end
    end)
end

local function OnMarkers(ctx) Schedule(try(function() return ctx:get() end)) end

ExecuteInGameThread(function()
    local class = N("ZoneMapClass")
    local a = C.HookBlueprint(class, N("AddOtherPlayerMarkers"), OnMarkers)
    local b = C.HookBlueprint(class, N("RebaseOwnPlayerMarker"), OnMarkers)
    local m1 = C.HookBlueprint(N("MapManagerClassPath"), N("MapToggle"), OnMapToggle)
    local m2 = C.HookBlueprint(N("MapManagerClassPath"), N("MapClose"), OnMapToggle)
    if not (a and b and m1 and m2) then log("waiting for the map to load") end
end)

pcall(RegisterLoadMapPostHook, function() C.Pulse.Stop("SNMAS_PlayerMarkers") end)

log("loaded")
-- Exposed for the offline test.
return { Collect = Collect, Rank = Rank, Style = Style, Apply = Apply }
