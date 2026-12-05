return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers
local Restore, Compact = P.Restore, P.Compact

local function MenuSettings()
    local list = {}
    if Config.MenuFrameCap and Config.MenuFrameCap > 0 then
        list[#list + 1] = { N.FrameCapCVar.name, Config.MenuFrameCap }
    end
    if Config.MenuScreenPercentage then
        list[#list + 1] = { N.ScreenPercentageCVar.name, Config.MenuScreenPercentage }
    end
    return list
end

-- Saved values are read live, so a cap F9 set earlier (FrameCap) is what comes back on leaving the menu.
local function SetMenu(inMenu)
    if inMenu == opt.inMenu then return end
    opt.inMenu = inMenu
    log("main menu map %s", inMenu and "up, limiting frame rate" or "left, settings restored")
    local list = MenuSettings()
    if #list == 0 and inMenu then return end
    C.SetCVars(inMenu and list or { { N.FrameCapCVar.name, 0 }, { N.ScreenPercentageCVar.name, 0 } }, inMenu, "SNMAS.menu")
end

local function IsMenuMap(name)
    if type(name) ~= "string" then return false end
    for _, m in ipairs(Config.MenuMaps) do
        if name:find(m, 1, true) then return true end
    end
    return false
end

local function CheckMenu(now)
    if now - (opt.menuCheckAt or -1e9) < Config.MenuCheckSeconds then return end
    opt.menuCheckAt = now
    SetMenu(IsMenuMap(try(function() return UEHelpers.GetWorld():GetFullName() end)))
end

-- Other players' pawns, found again every PlayerScanSeconds. A single player skips the search.
local function OtherPlayerLocations(pawn)
    local now = os.clock()
    if now - (opt.playerScan or -1e9) >= Config.PlayerScanSeconds then
        opt.playerScan = now
        local f0 = os.clock()
        opt.others = {}
        local gs = try(function() return UEHelpers.GetGameStateBase() end)
        local arr = gs and try(function() return gs.PlayerArray end)
        local n = arr and try(function() return #arr end)
        local mine = pawn:GetAddress()
        local function add(o)
            if o and o:IsValid() and o:GetAddress() ~= mine then opt.others[#opt.others + 1] = o end
        end
        if n ~= nil and n > 0 then
            -- Each player state knows its pawn, so no search through every object is needed.
            for k = 1, n do
                local ps = try(function() return arr[k] end)
                if ps and ps:IsValid() then
                    -- The server also knows each player's controller, which knows the pawn.
                    local p = try(function() return ps:GetPawn() end)
                        or try(function() return ps.PawnPrivate end)
                        or try(function() return ps:GetOwner():K2_GetPawn() end)
                    add(p)
                end
            end
            -- The list has more players than pawns found: search for them, but only every ScanFallbackSeconds.
            if #opt.others + 1 < n and now - (opt.lastFallback or -1e9) >= Config.ScanFallbackSeconds then
                opt.lastFallback = now
                for _, o in ipairs(FindAllOf(N.PlayerPawnClass.name) or {}) do
                    local seen = false
                    for _, e in ipairs(opt.others) do if e:GetAddress() == o:GetAddress() then seen = true end end
                    if not seen and not tostring(try(function() return o:GetFName():ToString() end)):find("Default__", 1, true) then add(o) end
                end
                opt.viaSearch = true
            end
        elseif n == nil then
            -- The player list cannot be read, so search for the pawns the slow way. Rare, because it costs a few ms.
            for _, o in ipairs(FindAllOf(N.PlayerPawnClass.name) or {}) do
                if o:IsValid() and not tostring(try(function() return o:GetFName():ToString() end)):find("Default__", 1, true) then add(o) end
            end
        end
        local known = { [mine] = true }
        local _, localPc = C.PlayerObjects()
        if localPc then known[localPc:GetAddress()] = true end
        for _, o in ipairs(opt.others) do
            known[o:GetAddress()] = true
            local c = try(function() return o:GetController() end)
            if c and c:IsValid() then known[c:GetAddress()] = true end
        end
        opt.playerAddrs = known
        opt.players = (n or 0)
        opt.scanMs = math.max(opt.scanMs or 0, (os.clock() - f0) * 1000)
    end
    local locs = {}
    for _, o in ipairs(opt.others or {}) do
        if o:IsValid() then
            local ok, l = pcall(o.K2_GetActorLocation, o)
            if ok and l then locs[#locs + 1] = { l.X, l.Y, l.Z } end
        end
    end
    opt.otherLocs = locs
    return locs
end

-- Solo, co-op host, or client. Changing mode moves the settings that only suit one player, and turns off the
-- skeletal mesh animation changes on a host with company, whose guest sees those meshes through the network.
local function RevertURO()
    for _, rec in ipairs(opt.owners) do
        for _, e in ipairs(rec.items) do
            if e.uro ~= nil and e.obj:IsValid() then
                pcall(function()
                    e.obj.bEnableUpdateRateOptimizations = e.uro
                    e.obj.VisibilityBasedAnimTickOption = e.vis
                end)
                P.uroSaved[e.addr] = nil
                e.uro = nil
                P.uroDirty = true
            end
        end
    end
end

local function UpdateMode(others)
    local mode = opt.client and "client" or ((others > 0 or (opt.players or 0) > 1) and "coop" or "solo")
    if mode == opt.mode then return end
    opt.mode = mode
    opt.coop = mode == "coop"
    log("mode is now %s", mode)
    C.SetCVars(Config.SoloOnlyCVars, mode == "solo", "SNMAS.solo")
    if opt.coop then RevertURO() end
    -- Which classes are tracked depends on the mode, so rebuild the list and search again.
    P.BuildClasses()
    -- Whatever the new class list no longer covers goes back to the game's values and stops being tracked.
    -- Going back to solo needs nothing here: BuildClasses lists the classes again and the search finds them.
    local managed = {}
    for _, mc in ipairs(opt.classes) do managed[mc.name] = true end
    for _, rec in ipairs(opt.owners) do
        for _, e in ipairs(rec.items) do
            if not managed[e.name] then Restore(e) e.dead = true end
        end
    end
    Compact()
    opt.pending = nil
    opt.scanQueue = {}
    for i, mc in ipairs(opt.classes) do opt.scanQueue[i] = mc end
end

P.MenuSettings = MenuSettings
P.SetMenu = SetMenu
P.CheckMenu = CheckMenu
P.OtherPlayerLocations = OtherPlayerLocations
P.UpdateMode = UpdateMode
end
