-- SNMAS_ProfilerOverlay: a small overlay in a screen corner with the frame rate, the engine's game, render and GPU
-- times, the most expensive game functions and the NPC counts that explain slow towns. SNMAS_Native does the timing.
-- Channel: SNMAS_Native registers SNMAS_SetProfiling and SNMAS_ProfilerStats in every Lua state, so the overlay turns
-- the native hooks on and reads the numbers with direct calls. The hooks time nothing until profiling is on.
-- Fallback for an older SNMAS_Native without those functions: the overlay creates profile.on while it is shown and
-- SNMAS_Native writes stats.txt once a second. See native.cfg, overlay = 1.
local C = require("SNMASCommon")
local ROOT, Config, N = C.Init("SNMAS_ProfilerOverlay")
local UEHelpers, log, try = C.UEHelpers, C.log, C.try

local STATS_FILE, FLAG_FILE = ROOT .. "/stats.txt", ROOT .. "/profile.on"
local SHARED_WIDGET = "ProfilerOverlayWidget"
local SELF_HIT_TEST_INVISIBLE = 4

local function Valid(o) return o ~= nil and try(function() return o:IsValid() end) == true end

-- stats.txt ------------------------------------------------------------------------------------------------------

-- The same text comes from SNMAS_ProfilerStats and from stats.txt.
-- Returns { numbers by key, rows = { { kind, name, ms, calls } }, loops = { { name, ms, calls } } }, or nil when the
-- text is missing or half written.
local function ParseStats(text)
    if not text or not text:find("^v=1\n") then return nil end
    local s = { rows = {}, loops = {} }
    for line in text:gmatch("[^\n]+") do
        local kind, name, ms, calls = line:match("^row\t([^\t]*)\t([^\t]*)\t([%d.]+)\t([%d.]+)$")
        local lname, lms, lcalls = line:match("^loop\t([^\t]*)\t([%d.]+)\t([%d.]+)$")
        if kind then
            s.rows[#s.rows + 1] = { kind = kind, name = name, ms = tonumber(ms), calls = tonumber(calls) }
        elseif lname then
            s.loops[#s.loops + 1] = { name = lname, ms = tonumber(lms), calls = tonumber(lcalls) }
        else
            local k, v = line:match("^([%w_]+)=(.*)$")
            if k then s[k] = k == "hooks" and v or tonumber(v) or v end
        end
    end
    return s.seq and s or nil
end

local function ReadFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local t = f:read("a")
    f:close()
    return t
end

local function HasBridge()
    return type(SNMAS_SetProfiling) == "function" and type(SNMAS_ProfilerStats) == "function"
end

local function ReadStats()
    if HasBridge() then
        local ok, text = pcall(SNMAS_ProfilerStats)
        return ok and text ~= "" and text or nil
    end
    return ReadFile(STATS_FILE)
end

local function SetFlag(on)
    if HasBridge() and pcall(SNMAS_SetProfiling, on) then
        if not on then os.remove(FLAG_FILE) end
    elseif on then
        local f = io.open(FLAG_FILE, "w")
        if f then f:write("1") f:close() end
    else
        os.remove(FLAG_FILE)
    end
end

-- Text -------------------------------------------------------------------------------------------------------------

local function Ms(v) return v and string.format("%.1f", v) or "n/a" end

local function ShortName(name)
    local n = Config.NameChars
    if #name <= n then return name end
    return "~" .. name:sub(-(n - 1))
end

local function Header(s, npc, luaMs)
    local lines = {}
    if not s then
        lines[1] = "Waiting for SNMAS_Native stats"
        lines[2] = "Needs SNMAS_Native on and overlay = 1 in its native.cfg"
    else
        lines[1] = string.format("FPS %.0f   frame avg %s ms   worst %s ms", s.fps or 0, Ms(s.frame_avg_ms), Ms(s.frame_worst_ms))
        if s.game_ms or s.render_ms or s.gpu_ms then
            lines[2] = string.format("Game %s   Render %s   GPU %s ms   (max %s / %s / %s)", Ms(s.game_ms), Ms(s.render_ms), Ms(s.gpu_ms),
                Ms(s.game_max_ms), Ms(s.render_max_ms), Ms(s.gpu_max_ms))
        else
            lines[2] = "Game, render and GPU times not found in this build"
        end
    end
    if npc then lines[#lines + 1] = string.format("NPCs ticking %d of %d   visible %d", npc.ticking, npc.total, npc.visible) end
    if s then
        local hooks = tostring(s.hooks or "0000")
        local on = hooks:find("1", 1, true) ~= nil
        lines[#lines + 1] = string.format("Profiler cost %.1f ms/s (%.1f%% of a second)%s   overlay %.1f ms/s", s.cost_ms_s or 0,
            (s.cost_ms_s or 0) / 10, on and "" or ", no hooks on", luaMs or 0)
    end
    return table.concat(lines, "\n")
end

local function Columns(s)
    local names, ms, calls = { "Top cost (self)" }, { "ms/s" }, { "calls/s" }
    if s then
        for i, r in ipairs(s.rows) do
            if i > Config.Rows then break end
            names[#names + 1] = r.kind .. " " .. ShortName(r.name)
            ms[#ms + 1] = string.format("%.2f", r.ms)
            calls[#calls + 1] = string.format("%.0f", r.calls)
        end
        if #s.rows == 0 then names[2], ms[2], calls[2] = "no hooks on, see native.cfg", "", "" end
        if #s.loops > 0 then
            names[#names + 1], ms[#ms + 1], calls[#calls + 1] = "Top Lua callbacks (mod file:line)", "ms/s", "calls/s"
            for i, r in ipairs(s.loops) do
                if i > Config.LoopRows then break end
                names[#names + 1] = ShortName(r.name)
                ms[#ms + 1] = string.format("%.2f", r.ms)
                calls[#calls + 1] = string.format("%.0f", r.calls)
            end
        end
    end
    return table.concat(names, "\n"), table.concat(ms, "\n"), table.concat(calls, "\n")
end

-- NPC counts -------------------------------------------------------------------------------------------------------

local function CountNpcs()
    local total, ticking, visible, scanned = 0, 0, 0, 0
    for class in pairs(Config.NpcClasses) do
        for _, o in ipairs(FindAllOf(class) or {}) do
            if scanned >= Config.MaxNpcScan then break end
            if Valid(o) then
                scanned = scanned + 1
                total = total + 1
                if try(function() return o[N.ActorTickEnabled.name](o) end) == true then ticking = ticking + 1 end
                if try(function() return o[N.WasRecentlyRendered.name](o, Config.VisibleWithin) end) == true then visible = visible + 1 end
            end
        end
    end
    return { total = total, ticking = ticking, visible = visible }
end

-- Widget -----------------------------------------------------------------------------------------------------------

local ui -- { host, header, names, ms, calls }
local shown = false

local function NewWidget(className, host)
    local cls = StaticFindObject(N[className].name)
    local tree = try(function() return host.WidgetTree end)
    if not (Valid(cls) and Valid(tree)) then return nil end
    local w = try(function() return StaticConstructObject(cls, tree) end)
    return Valid(w) and w or nil
end

local function GameFont()
    local cls = StaticFindObject(N.FontClass.name)
    local cdo = Valid(cls) and try(function() return cls:GetCDO() end)
    return Valid(cdo) and try(function() return cdo[N.FontProperty.name] end) or nil
end

local function MakeText(host, font, justification)
    local tb = NewWidget("TextBlockClass", host)
    if not tb then return nil end
    if font then
        pcall(function() font.Size = Config.FontSize tb:SetFont(font) end)
    end
    pcall(function() tb:SetColorAndOpacity({ SpecifiedColor = Config.TextColor, ColorUseRule = 0 }) end)
    if justification then pcall(function() tb:SetJustification(justification) end) end
    return tb
end

local CORNERS = { TopLeft = { 0, 0 }, TopRight = { 1, 0 }, BottomLeft = { 0, 1 }, BottomRight = { 1, 1 } }

local function Build()
    local cls = StaticFindObject(N.HostClass.name)
    if not Valid(cls) then pcall(LoadAsset, N.HostClass.asset) cls = StaticFindObject(N.HostClass.name) end
    local wbl = StaticFindObject(N.WidgetBlueprintLibrary.name)
    if not (Valid(cls) and Valid(wbl)) then log("the host widget class was not found") return nil end
    local host = try(function() return wbl:Create(UEHelpers.GetWorld(), cls, UEHelpers.GetPlayerController()) end)
    if not Valid(host) then log("could not create the host widget") return nil end
    local tree = try(function() return host.WidgetTree end)
    local canvas = Valid(tree) and NewWidget("CanvasPanelClass", host)
    if not (canvas and pcall(function() tree.RootWidget = canvas end)) then log("could not build the canvas") return nil end
    local border, box, row = NewWidget("BorderClass", host), NewWidget("VerticalBoxClass", host), NewWidget("HorizontalBoxClass", host)
    if not (border and box and row) then log("could not build the layout") return nil end
    local font = GameFont()
    if not font then log("the game's font was not found, the overlay uses the engine font") end
    local u = { host = host, header = MakeText(host, font, 0), names = MakeText(host, font, 0), ms = MakeText(host, font, 2),
        calls = MakeText(host, font, 2) }
    if not (u.header and u.names and u.ms and u.calls) then log("could not build the text lines") return nil end
    pcall(function() border:SetBrushColor(Config.BackgroundColor) end)
    local pad = Config.Padding
    pcall(function() border:SetPadding({ Left = pad, Top = pad, Right = pad, Bottom = pad }) end)
    pcall(function() border:SetContent(box) end)
    pcall(function() box:AddChildToVerticalBox(u.header) end)
    pcall(function() box:AddChildToVerticalBox(row) end)
    for _, col in ipairs({ u.names, u.ms, u.calls }) do
        local slot = try(function() return row:AddChildToHorizontalBox(col) end)
        if slot and col ~= u.names then pcall(function() slot:SetPadding({ Left = 14, Top = 0, Right = 0, Bottom = 0 }) end) end
    end
    local at = CORNERS[Config.Corner] or CORNERS.TopLeft
    local slot = try(function() return canvas:AddChildToCanvas(border) end)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = at[1], Y = at[2] }, Maximum = { X = at[1], Y = at[2] } })
        slot:SetAlignment({ X = at[1], Y = at[2] })
        slot:SetAutoSize(true)
        slot:SetPosition({ X = at[1] == 0 and Config.Margin.X or -Config.Margin.X, Y = at[2] == 0 and Config.Margin.Y or -Config.Margin.Y })
    end)
    pcall(function() host:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    pcall(function() border:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
    pcall(function() host:AddToViewport(Config.ZOrder) end)
    pcall(function() ModRef:SetSharedVariable(SHARED_WIDGET, host) end)
    return u
end

local function Destroy()
    if ui and Valid(ui.host) then pcall(function() ui.host:RemoveFromParent() end) end
    ui = nil
    pcall(function() ModRef:SetSharedVariable(SHARED_WIDGET, nil) end)
end

local lastSeq, same, luaMs = nil, 0, 0

local function Draw(s, npc)
    if not Valid(ui.host) then return end
    pcall(function() ui.header:SetText(FText(Header(s, npc, luaMs))) end)
    local names, ms, calls = Columns(s)
    pcall(function() ui.names:SetText(FText(names)) end)
    pcall(function() ui.ms:SetText(FText(ms)) end)
    pcall(function() ui.calls:SetText(FText(calls)) end)
end

local function Update()
    if not shown then return end
    local t0 = os.clock()
    if not (ui and Valid(ui.host)) then ui = Build() if not ui then shown = false SetFlag(false) return end end
    local s = ParseStats(ReadStats())
    if s then
        if s.seq == lastSeq then same = same + 1 else same, lastSeq = 0, s.seq end
        if same >= Config.StaleUpdates then s = nil end
    end
    local npc = Config.NpcCounts and try(CountNpcs) or nil
    Draw(s, npc)
    luaMs = (os.clock() - t0) * 1000 / (Config.UpdateMs / 1000)
end

local function Show()
    if shown then return end
    shown, lastSeq, same = true, nil, 0
    SetFlag(true)
    log("overlay shown, profiling on")
    Update()
end

local function Hide()
    if not shown then return end
    shown = false
    SetFlag(false)
    Destroy()
    log("overlay hidden, profiling off")
end

local function Toggle() if shown then Hide() else Show() end end

-- Startup ----------------------------------------------------------------------------------------------------------

local old = try(function() return ModRef:GetSharedVariable(SHARED_WIDGET) end)
if Valid(old) then
    pcall(function() old:RemoveFromParent() end)
    pcall(function() ModRef:SetSharedVariable(SHARED_WIDGET, nil) end)
end
SetFlag(false)

-- Replace this call with the shared key helper when it lands. The id and label stay.
C.Keys.Claim({
    mod = "SNMAS_ProfilerOverlay", id = "Toggle", label = "profiler overlay", configured = Config.ToggleKey, configName = "ToggleKey",
    onPress = Toggle,
})

LoopInGameThreadWithDelay(Config.UpdateMs, function()
    local ok, err = pcall(Update)
    if not ok then log("update failed: %s", tostring(err)) end
end)
if Config.ShowOnStart then ExecuteInGameThread(Show) end
log("loaded")
