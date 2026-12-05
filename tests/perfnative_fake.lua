-- A stand-in for the SNMAS_Perf* functions of SNMAS_Native (native/SNMAS_Native/src/perfstep.c), written in Lua over the
-- mock objects. It follows the C code step by step, so the mock tests can run the Lua glue against a native pass.
-- Install(objs, mode): mode "ready" registers every function, "notready" answers false to SNMAS_PerfReady.
local M = {}

function M.Install(objs, mode)
  local cfg, rules = { bands = {} }, {}
  local items, owners, ownerIdx, nitems = {}, {}, {}, 0
  local queue, cursor, passes, passSent = {}, 1, 0, 0
  local on, coop, paused = false, false, false
  local pawn, others = nil, {}
  local hitches, after, frames = 0, 0, 0
  M.faults = 0
  local function obj(addr) return objs[addr] end
  local function valid(addr) local o = objs[addr] return o ~= nil and o.valid end
  local function loc(addr) return objs[addr].dist or 0 end
  local function setIv(it, v)
    local o = obj(it.obj)
    if it.kind == 1 then o.aiv = v else o.iv = v end
    it.cur = v
  end
  local function push(h) local it = items[h] if not it.queued then it.queued = true queue[#queue + 1] = h end end
  local function setOff(h, off, force)
    local it = items[h]
    if it.off == off and not force then return end
    it.off = off
    it.apply = (it.apply or 0) | 4
    it.pend.apply = true
    push(h)
  end
  local function tickState(it)
    local o = obj(it.obj)
    local en = it.kind == 1 and o.aen or o.en
    return en == false and 0 or 1
  end
  local function farHidden(h)
    local it = items[h]
    local again
    if not it.off then again = true
    elseif cfg["stateOk" .. it.kind] == 1 then again = tickState(it) ~= 0
    else again = passes - it.offPass >= cfg.reassert end
    if again then setOff(h, true, true) it.offPass = passes end
  end
  local function farSeen(h)
    local it, r = items[h], rules[items[h].rule]
    if it.off then setOff(h, false, false) end
    local want = math.max(it.orig, r.visInt)
    if want ~= it.cur then setIv(it, want) end
  end
  local function intervalFor(d, cap)
    local iv = 0
    for _, b in ipairs(cfg.bands) do if d >= b[1] then iv = b[2] end end
    if cap >= 0 and iv > cap then iv = cap end
    return iv
  end
  local function near(h, d, dh, dr)
    local it, r = items[h], rules[items[h].rule]
    if it.off then setOff(h, false, false) end
    local nearD, cap, isNear, inRemote = cfg.near, r.cap, false, false
    local zone = coop and not r.localOnly and cfg.remoteRate > 0 and not r.exempt
    if coop and not r.localOnly then
      nearD = cfg.coopNear
      if cfg.coopMax >= 0 then cap = math.min(cap >= 0 and cap or cfg.coopMax, cfg.coopMax) end
      local dd = zone and dh or d
      isNear = dd < nearD or (it.nearCoop and dd < nearD + cfg.coopHyst)
      it.nearCoop = isNear
      if zone and not isNear then
        local rn = cfg.remoteDist > 0 and cfg.remoteDist or cfg.coopNear
        inRemote = dr < rn or (it.nearRemote and dr < rn + cfg.coopHyst)
        it.nearRemote = inRemote
      end
    else
      isNear = d < nearD
    end
    local want
    if isNear then want = math.max(it.orig, cfg.floor)
    elseif inRemote then want = math.max(it.orig, cfg.floor, 1 / cfg.remoteRate)
    else want = math.max(it.orig, cfg.floor, intervalFor(d, cap)) end
    if want ~= it.cur then setIv(it, want) end
    if r.health then
      local far = d >= cfg.hbFar or (it.slow and d >= cfg.hbFar - cfg.hbHyst)
      if far ~= it.slow or (far and passes - it.hbPass >= cfg.reassert) then
        it.hbPass, it.slow = passes, far
        it.apply = (it.apply or 0) | 8
        it.pend.apply = true
        push(h)
      end
    end
  end
  local function compact()
    local keep = {}
    ownerIdx = {}
    for _, o in ipairs(owners) do
      local list = {}
      for _, h in ipairs(o.items) do if items[h].state ~= "free" or items[h].queued then list[#list + 1] = h end end
      o.items = list
      if #list > 0 then keep[#keep + 1] = o ownerIdx[o.addr] = #keep end
    end
    owners = keep
  end
  local function visit(o, pl, ol)
    if o.dead then return end
    local ok = valid(o.addr)
    if ok and (not o.hasLoc or o.moving or passes - o.locPass >= cfg.recheck) then
      local l = loc(o.addr)
      if o.hasLoc then o.moving = math.abs(l - o.loc) > 10 end
      o.loc, o.hasLoc, o.locPass = l, true, passes
    end
    if not ok then
      o.dead = true
      for _, h in ipairs(o.items) do
        local it = items[h]
        if it.state == "active" then it.state = "ownerdead" it.pend.owner = true push(h) end
      end
      return
    end
    local dh = math.abs(o.loc - pl)
    local dn, dr = dh, math.huge
    for _, ox in ipairs(ol) do
      local dl = math.abs(o.loc - ox)
      dn, dr = math.min(dn, dl), math.min(dr, dl)
    end
    for _, h in ipairs(o.items) do
      local it = items[h]
      if it.state == "active" then
        local r = rules[it.rule]
        local d = r.localOnly and dh or dn
        if not valid(it.obj) then
          it.state = "dead" it.pend.dead = true push(h)
        elseif r.hasOff and d >= r.offDist then
          if r.visInt > 0 and d < r.maxVis then
            if not it.pend.render then it.pend.render = true push(h) end
          else
            it.pend.render = nil
            farHidden(h)
          end
        else
          it.pend.render = nil
          near(h, d, dh, dr)
        end
      end
    end
  end
  local lastFrame
  function M.Frame()
    if mode ~= "ready" then return end
    local active = on and not paused
    M.frames = (M.frames or 0) + 1
    if not active or not pawn or #owners == 0 then return end
    if not valid(pawn) then return end
    local pl, ol = loc(pawn), {}
    for _, a in ipairs(others) do if valid(a) then ol[#ol + 1] = loc(a) end end
    local limit = math.min(#owners, cfg.perFrame)
    local visited = 0
    while visited < limit do
      if cursor > #owners then
        cursor = 1
        passes = passes + 1
        compact()
        if #owners == 0 then break end
      end
      local o = owners[cursor]
      cursor = cursor + 1
      visited = visited + 1
      visit(o, pl, ol)
    end
  end

  function SNMAS_PerfReady() return mode == "ready" end
  function SNMAS_PerfProbeTick(addr, kind) local o = objs[addr] return (kind == 1 and o.aiv or o.iv) or 0 end
  function SNMAS_PerfProbeState(addr, kind) return tickState({ obj = addr, kind = kind }) end
  function SNMAS_PerfCalibrate() return true end
  function SNMAS_PerfConfig(s)
    for k, v in s:gmatch("(%w+)=([^;]*);") do
      if k == "bands" then
        cfg.bands = {}
        for a, b in v:gmatch("([%d%.]+):([%d%.]+)") do cfg.bands[#cfg.bands + 1] = { tonumber(a), tonumber(b) } end
      else cfg[k] = tonumber(v) end
    end
  end
  function SNMAS_PerfRule(id, s)
    local r = { cap = -1, visInt = 0, maxVis = 0 }
    for k, v in s:gmatch("(%w+)=([^;]*);") do
      if k == "cap" then r.cap = tonumber(v)
      elseif k == "offDist" then r.offDist, r.hasOff = tonumber(v), true
      elseif k == "visInt" then r.visInt = tonumber(v)
      elseif k == "maxVis" then r.maxVis = tonumber(v)
      elseif k == "local" then r.localOnly = true
      elseif k == "exempt" then r.exempt = true
      elseif k == "health" then r.health = true end
    end
    rules[id] = r
  end
  function SNMAS_PerfReset()
    items, owners, ownerIdx, nitems, queue, cursor, passes, passSent = {}, {}, {}, 0, {}, 1, 0, 0
  end
  function SNMAS_PerfAdd(owner, o, kind, rule, orig, cur, off)
    local oi = ownerIdx[owner]
    if not oi then
      owners[#owners + 1] = { addr = owner, items = {}, locPass = 0 }
      oi = #owners
      ownerIdx[owner] = oi
    end
    nitems = nitems + 1
    items[nitems] = { obj = o, kind = kind, rule = rule, orig = orig, cur = cur, off = off ~= 0, state = "active",
                      pend = {}, offPass = 0, hbPass = 0, slow = false }
    table.insert(owners[oi].items, nitems)
    return nitems
  end
  function SNMAS_PerfForget(h, restore)
    local it = items[h]
    if not it or it.state == "free" then return 0 end
    local bits = (it.off and 1 or 0) | (it.slow and 2 or 0)
    if restore ~= 0 and valid(it.obj) then setIv(it, it.orig) end
    it.state, it.off, it.slow, it.apply, it.pend = "free", false, false, 0, {}
    return bits
  end
  function SNMAS_PerfFree(h) SNMAS_PerfForget(h, 0) end
  function SNMAS_PerfSet(o, c) on, coop = o ~= 0, c ~= 0 end
  function SNMAS_PerfPause(p) paused = p ~= 0 end
  function SNMAS_PerfPawn(addr) pawn = addr end
  function SNMAS_PerfPlayers(s) others = {} for a in s:gmatch("(%d+);") do others[#others + 1] = tonumber(a) end end
  function SNMAS_PerfDrain(max, scanned)
    local out = {}
    if passes ~= passSent then passSent = passes out[1] = "P" .. passes .. ";" end
    local n = 0
    while #queue > 0 and n < max do
      local h = table.remove(queue, 1)
      local it = items[h]
      it.queued = false
      if it.state ~= "free" then
        local p = it.pend
        if p.dead then out[#out + 1] = "d" .. h .. ";" end
        if p.owner then out[#out + 1] = "o" .. h .. ";" end
        if p.render then out[#out + 1] = "r" .. h .. ";" end
        if p.apply then
          local bits = (it.off and 1 or 0) | (it.slow and 2 or 0) | ((it.apply or 0) & 12)
          out[#out + 1] = "a" .. h .. ":" .. bits .. ";"
          it.apply = 0
        end
        it.pend = { render = p.render }
        n = n + 1
      end
    end
    return table.concat(out)
  end
  function SNMAS_PerfRendered(s)
    for h, seen in s:gmatch("(%d+):(%d);") do
      h = tonumber(h)
      local it = items[h]
      if it and it.state == "active" and it.pend.render then
        it.pend.render = nil
        if valid(it.obj) then if seen == "1" then farSeen(h) else farHidden(h) end end
      end
    end
  end
  function SNMAS_PerfStats()
    local hist, keys = {}, {}
    local live = 0
    for _, it in ipairs(items) do
      if it.state == "active" then
        live = live + 1
        local k = it.off and "off" or string.format("%.3f", it.cur)
        if not hist[k] then hist[k] = 0 keys[#keys + 1] = k end
        hist[k] = hist[k] + 1
      end
    end
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = k .. ":" .. hist[k] .. "," end
    return string.format("passes=%d hitches=0 after=0 owners=%d items=%d frames=%d us=1.0 worst=2 faults=0 hist=%s",
      passes, #owners, live, M.frames or 0, table.concat(parts))
  end
end

return M
