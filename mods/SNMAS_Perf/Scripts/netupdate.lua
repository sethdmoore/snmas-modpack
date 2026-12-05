return function(P)
local C, N, Config, opt = P.C, P.N, P.Config, P.opt
local log, try, UEHelpers = P.log, P.try, P.UEHelpers

-- Co-op host only, and off unless Config.NetUpdateByDistance is true. NPCs far from every player send fewer network
-- updates. The game's own values are kept in a shared variable too, so a reload cannot lose them.
local netSaved = {}
for k, f, m in C.LoadShared("PerfProbe.netfreq"):gmatch("(%d+)=([%d%.]+),([%d%.]+);") do netSaved[tonumber(k)] = { tonumber(f), tonumber(m) } end
local netDirty, netSavedAt = false, 0
local function PersistNet()
    local parts = {}
    for k, t in pairs(netSaved) do parts[#parts + 1] = string.format("%d=%g,%g;", k, t[1], t[2]) end
    C.SaveShared("PerfProbe.netfreq", table.concat(parts))
    netDirty = false
end

local function RestoreNetActor(addr, t, o)
    if o and o:IsValid() then
        pcall(function()
            o.NetUpdateFrequency = t[1]
            o.MinNetUpdateFrequency = t[2]
        end)
    end
    opt.netCur[addr] = nil
    opt.netObjByAddr[addr] = nil
    netSaved[addr] = nil
    netDirty = true
end

local function RestoreNet()
    for addr, o in pairs(opt.netObjByAddr) do
        if netSaved[addr] then RestoreNetActor(addr, netSaved[addr], o) end
    end
    if netDirty then PersistNet() end
end

local function NetUpdatePass(px, py, pz, locs)
    local want = Config.NetUpdateByDistance and opt.mode == "coop"
    if not want and next(netSaved) == nil then return end
    local now = os.clock()
    if not opt.netObjs or now - (opt.netScanAt or -1e9) >= Config.NetScanSeconds then
        opt.netScanAt = now
        opt.netObjs, opt.netCursor = {}, 1
        for name in pairs(Config.NetUpdateClasses) do
            for _, o in ipairs(FindAllOf(name) or {}) do opt.netObjs[#opt.netObjs + 1] = o end
        end
    end
    local list = opt.netObjs
    for _ = 1, math.min(#list, Config.NetActorsPerFrame) do
        if opt.netCursor > #list then opt.netCursor = 1 end
        local o = list[opt.netCursor]
        opt.netCursor = opt.netCursor + 1
        if o:IsValid() then
            local addr = o:GetAddress()
            local oc = try(C.ShortClass, o)
            if not opt.playerAddrs[addr] and oc ~= N.PlayerPawnClass.name and oc ~= C.GhostClass then
                if not want then
                    if netSaved[addr] then RestoreNetActor(addr, netSaved[addr], o) end
                else
                    local orig = netSaved[addr]
                    if not orig then
                        local f, m = try(function() return o.NetUpdateFrequency end), try(function() return o.MinNetUpdateFrequency end)
                        if f and m then orig = { f, m } netSaved[addr] = orig netDirty = true end
                    end
                    local ok, l = pcall(o.K2_GetActorLocation, o)
                    if orig and ok and l then
                        local d = math.sqrt((l.X - px) ^ 2 + (l.Y - py) ^ 2 + (l.Z - pz) ^ 2)
                        for _, pl in ipairs(locs) do
                            d = math.min(d, math.sqrt((l.X - pl[1]) ^ 2 + (l.Y - pl[2]) ^ 2 + (l.Z - pl[3]) ^ 2))
                        end
                        local rate = Config.NetUpdateBands[1][2]
                        for _, b in ipairs(Config.NetUpdateBands) do if d >= b[1] then rate = b[2] end end
                        -- Never above what the game gave the actor.
                        rate = math.min(rate, orig[1])
                        if opt.netCur[addr] ~= rate then
                            pcall(function()
                                o.NetUpdateFrequency = rate
                                o.MinNetUpdateFrequency = math.min(orig[2], rate)
                            end)
                            opt.netCur[addr] = rate
                            opt.netObjByAddr[addr] = o
                        end
                    end
                end
            end
        end
    end
    if netDirty and now - netSavedAt > 5 then netSavedAt = now PersistNet() end
end

P.RestoreNet = RestoreNet
P.NetUpdatePass = NetUpdatePass
end
