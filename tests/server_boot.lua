local function encode(v, canonical)
  if type(v) == "table" then
    local n = 0
    for _ in pairs(v) do n = n + 1 end
    if n > 0 and n == #v then
      local items = {}
      for i, x in ipairs(v) do items[i] = encode(x, canonical) end
      return "[" .. table.concat(items, ",") .. "]"
    end
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = string.format("%q:%s", tostring(k), encode(x, canonical)) end
    if canonical then table.sort(parts) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif type(v) == "string" then return string.format("%q", v) end
  if canonical and type(v) == "number" then return string.format("%.10g", v) end
  return tostring(v)
end

function decodeJson(str, kinds, beammpKeys)
  local pos = 1
  local function ws() pos = str:find("%S", pos) or #str + 1 end
  local value
  local function stringValue()
    local out = {}
    pos = pos + 1
    while true do
      local c = str:sub(pos, pos)
      if c == "" then error("bad json") end
      if c == '"' then pos = pos + 1 break end
      if c == "\\" then pos = pos + 1; c = str:sub(pos, pos) end
      out[#out + 1] = c
      pos = pos + 1
    end
    return table.concat(out)
  end
  function value()
    ws()
    local c = str:sub(pos, pos)
    if c == "{" then
      local t = {}
      if kinds then kinds[t] = "object" end
      pos = pos + 1; ws()
      if str:sub(pos, pos) == "}" then pos = pos + 1 return t end
      while true do
        ws()
        if str:sub(pos, pos) ~= '"' then error("bad json") end
        local k = stringValue()
        ws()
        if str:sub(pos, pos) ~= ":" then error("bad json") end
        pos = pos + 1
        if beammpKeys and k == "" then k = #t + 1 end
        t[k] = value()
        ws()
        local d = str:sub(pos, pos)
        pos = pos + 1
        if d == "}" then return t end
        if d ~= "," then error("bad json") end
      end
    elseif c == "[" then
      local t = {}
      if kinds then kinds[t] = "array" end
      pos = pos + 1; ws()
      if str:sub(pos, pos) == "]" then pos = pos + 1 return t end
      while true do
        t[#t + 1] = value()
        ws()
        local d = str:sub(pos, pos)
        pos = pos + 1
        if d == "]" then return t end
        if d ~= "," then error("bad json") end
      end
    elseif c == '"' then
      return stringValue()
    elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
    elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
    elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
    else
      local num = str:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not num or num == "" then error("bad json") end
      pos = pos + #num
      return tonumber(num)
    end
  end
  local v = value()
  ws()
  if pos <= #str then error("bad json") end
  return v
end

local controls = {
  cnr_sessionChallenge = true, cnr_sessionOffer = true, cnr_sessionSnapshot = true,
  cnr_sessionChanged = true, cnr_sessionRestart = true, cnr_vehicleRegistration = true,
}

local function compatibility(event, packet)
  return event == "cnr_mode" and type(packet) == "table" and packet._cnr == nil
    and packet.startGrid == nil and type(packet.version) == "string"
end

local function tagBytes(bytes, scope)
  if type(bytes) ~= "string" then return bytes end
  local body = bytes:match("^%s*{%s*(.-)%s*}%s*$")
  if not body then return bytes end
  return '{"_cnr":' .. encode(scope) .. (body:match("%S") and "," .. body or "") .. "}"
end

local function fakes(env, opts)
  opts = opts or {}
  env.sent, env.wire, env.chats, env.events, env.timers = {}, {}, {}, {}, {}
  env.removed, env.logs, env.stream, env.timerOps = {}, {}, {}, {}
  env.clock, env.positions, env.vidPositions = 0, {}, {}
  env.vehicleRegistrations, env.parkedOwners = {}, {}
  env.vehicles = opts.vehicles or { [1] = { [0] = "x" }, [2] = { [0] = "x" } }

  local function recordOp(detail)
    env.stream[#env.stream + 1] = { kind = "op", t = env.clock, text = string.format("%.3f %s", env.clock, detail) }
  end

  _G.MP = {
    Settings = { Map = 4, MaxCars = 2 },
    Get = function(key)
      if key == 2 then return opts.maxCars or 1 end
      return opts.map or "/levels/west_coast_usa/info.json"
    end,
    CreateTimer = function()
      local start = env.clock
      return { GetCurrent = function()
        local elapsed = env.clock - start
        if opts.floatTimer then return (string.unpack("f", string.pack("f", elapsed))) end
        return elapsed
      end, Start = function() start = env.clock end }
    end,
    SendChatMessage = function(pid, msg)
      recordOp("chat " .. pid .. " " .. msg)
      env.chats[#env.chats + 1] = { pid, msg }
    end,
    TriggerClientEvent = function(pid, ev, data)
      env.stream[#env.stream + 1] = { kind = "send", t = env.clock, to = pid, ev = ev, data = data }
      if env.loading and env.loading[pid] then return false, "Player hasn't joined yet" end
      local sent = { pid = pid, ev = ev, data = data }
      env.wire[#env.wire + 1] = sent
      if ev == "cnr_sessionChanged" then
        local boundary = decodeJson(data)._cnr
        if not env.boundary or boundary.session ~= env.boundary.session then
          env.vehicleRegistrations, env.parkedOwners = {}, {}
        end
        env.boundary = boundary
      elseif ev == "cnr_vehicleRegistration" then
        env.vehicleRegistrations[pid] = decodeJson(data).vehicles
      elseif ev == "cnr_parkBystanderCars" then
        env.parkedOwners[pid] = decodeJson(data).on
      end
      if opts.rawTransport or (not controls[ev] and not compatibility(ev, ev == "cnr_mode" and decodeJson(data))) then
        env.sent[#env.sent + 1] = sent
      end
      return true, ""
    end,
    GetPlayers = function()
      local t = {}
      for pid, name in pairs(env.names or { "Reinder", "Bob" }) do t[pid] = name end
      return t
    end,
    GetPlayerName = function(pid) return (env.names or { "Reinder", "Bob" })[pid] end,
    GetPlayerIdentifiers = function(pid) return (env.ids or {})[pid] or {} end,
    GetPlayerVehicles = function(pid) return env.vehicles[pid] end,
    GetPositionRaw = function(pid, vid)
      local byVid = env.vidPositions[pid .. "-" .. tostring(vid)]
      if byVid then return byVid, "" end
      local p = env.positions[pid]
      if not p then return nil, "Vehicle not found" end
      return { pos = { p, 0, 0 }, vel = { 0, 0, 0 } }, ""
    end,
    RemoveVehicle = function(pid, vid)
      local vehicle = pid .. "-" .. vid
      recordOp("remove " .. vehicle)
      env.removed[#env.removed + 1] = vehicle
    end,
    RegisterEvent = function(ev, fn) env.events[ev] = fn end,
    CreateEventTimer = function(ev, ms)
      recordOp("timer create " .. ev .. " " .. ms)
      env.timerOps[#env.timerOps + 1] = { op = "create", name = ev, ms = ms }
      env.timers[ev] = ms
    end,
    CancelEventTimer = function(ev)
      recordOp("timer cancel " .. ev)
      env.timerOps[#env.timerOps + 1] = { op = "cancel", name = ev }
      env.timers[ev] = nil
    end,
  }
  _G.Util = {
    JsonEncode = encode,
    JsonDecode = function(s) return decodeJson(s, nil, true) end,
    JsonDiff = function(before, after)
      assert(before == '{"stations":[]}')
      local kinds = {}
      local document = decodeJson(after, kinds)
      if kinds[document] ~= "object" then return '[{"op":"replace","path":""}]' end
      if document.stations == nil then return '[{"op":"remove","path":"/stations"}]' end
      if kinds[document.stations] ~= "array" then return '[{"op":"replace","path":"/stations"}]' end
      if #document.stations > 0 then return '[{"op":"add","path":"/stations/-"}]' end
      return '[]'
    end,
    JsonPrettify = function(s) return s end,
  }
  _G.FS = {
    ListFiles = function(p)
      local quoted = "'" .. p:gsub("'", "'\\''") .. "'"
      local stream = assert(io.popen("find " .. quoted .. " -mindepth 1 -maxdepth 1 \\( -type f -o -type l \\) -print0"))
      local names = stream:read("*a")
      if not stream:close() then return nil end
      local files = {}
      for path in names:gmatch("([^%z]+)%z") do files[#files + 1] = path:match("[^/]+$") end
      return files
    end,
    IsFile = function(p)
      return os.execute("test -f '" .. p:gsub("'", "'\\''") .. "'") == true
    end,
    Copy = function(from, to)
      local src = "'" .. from:gsub("'", "'\\''") .. "'"
      local dst = "'" .. to:gsub("'", "'\\''") .. "'"
      if os.execute("test " .. src .. " -ef " .. dst) then return false, "Invalid argument" end
      if os.execute("test -e " .. dst .. " || test -L " .. dst) then return false, "File exists" end
      local input, err = io.open(from, "rb")
      if not input then return false, err end
      local bytes, readErr = input:read("*a")
      input:close()
      if not bytes then return false, readErr end
      local output, openErr = io.open(to, "wb")
      if not output then return false, openErr end
      local written, writeErr = output:write(bytes)
      local closed, closeErr = output:close()
      if not written or not closed then return false, writeErr or closeErr end
      return true
    end,
    CreateDirectory = function(p)
      recordOp("fs mkdir " .. p)
      os.execute("mkdir -p '" .. p .. "'")
    end,
    Remove = function(p)
      recordOp("fs remove " .. p)
      os.remove(p)
    end,
    Rename = function(a, b)
      if opts.renameFails and a:find("leaderboard.json$") then return false, "denied" end
      local content
      if a == b .. ".tmp" then
        local file = io.open(a, "rb")
        if file then
          content = file:read("*a")
          file:close()
        end
      end
      if not os.rename(a, b) then return false end
      if content ~= nil then
        local ok, value = pcall(decodeJson, content)
        if ok then content = encode(value, true) end
        recordOp("fs write " .. b .. " " .. content)
      else
        recordOp("fs rename " .. a .. " " .. b)
      end
      return true
    end,
    Exists = function(p)
      local f = io.open(p)
      if f then f:close() end
      return f ~= nil
    end,
  }

  function env.stationReply(pid, text)
    local function request()
      for i = #env.sent, 1, -1 do
        local sent = env.sent[i]
        if sent.ev == "cnr_requestStations" and sent.pid == pid then return decodeJson(sent.data) end
      end
    end
    local pending = request()
    if not pending then
      env.call("onPlayerJoin", pid)
      pending = request()
    end
    local report = decodeJson(text)
    report.requestId = pending and pending.requestId
    return env.call("cnr_stations", pid, encode(report))
  end

  function env.lastSent(ev)
    for i = #env.sent, 1, -1 do if env.sent[i].ev == ev then return env.sent[i] end end
  end
end

local function initialize(env, opts)
  os.execute("mkdir -p '" .. env.dir .. "'")
  for name, text in pairs(opts.files or {}) do
    os.execute("mkdir -p '" .. env.dir .. "data'")
    local ef = assert(io.open(env.dir .. name, "wb"))
    ef:write(text)
    ef:close()
  end
  if opts.leaderboard then
    os.execute("mkdir -p '" .. env.dir .. "data'")
    local lf = assert(io.open(env.dir .. "data/leaderboard.json", "w"))
    lf:write(opts.leaderboard)
    lf:close()
  end
  local f = assert(io.open(env.dir .. "config.json", "w"))
  f:write(opts.config or assert(io.open("server/CopsAndRobbers/config.json")):read("*a"))
  f:close()
  fakes(env, opts)

  local realPrint = print
  local function capture(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local text = table.concat(parts, " ")
    env.logs[#env.logs + 1] = text
    env.stream[#env.stream + 1] = { kind = "log", t = env.clock, text = text }
  end

  local src = assert(io.open("server/CopsAndRobbers/main.lua")):read("*a")
  local chunk = assert(load(src, env.dir .. "main.lua"))
  local scopes, hellos, acknowledgements = {}, {}, {}
  local process
  function env.reload()
    local outer = print
    print = capture
    local previous = rawget(_G, "cnrManagerProcess")
    _G.cnrManagerProcess = process
    local ok, err = pcall(chunk)
    process = _G.cnrManagerProcess
    _G.cnrManagerProcess = previous
    print = outer
    assert(ok, err)
    scopes = {}
    if not opts.rawTransport then
      for pid in pairs(MP.GetPlayers()) do env.attach(pid) end
    end
  end

  function env.rawCall(ev, ...)
    local outer = print
    print = function(...)
      capture(...)
      if outer ~= realPrint then outer(...) end
    end
    local results = table.pack(xpcall(_G[env.events[ev]], debug.traceback, ...))
    print = outer
    if not results[1] then error(results[2], 0) end
    return table.unpack(results, 2, results.n)
  end
  local function wireSince(after, event, pid)
    for i = #env.wire, after + 1, -1 do
      local entry = env.wire[i]
      if entry.ev == event and entry.pid == pid then return decodeJson(entry.data) end
    end
  end
  function env.attach(pid)
    local hello = (hellos[pid] or 0) + 1
    hellos[pid] = hello
    local offset = #env.wire
    local function control(event, packet)
      packet.version = CNR_VERSION
      return env.rawCall(event, pid, encode(packet))
    end
    control("cnr_sessionHello", { protocol = 1, request = hello })
    local challenge = wireSince(offset, "cnr_sessionChallenge", pid)
    if not challenge then return end
    control("cnr_sessionHello", { protocol = 1, challenge = challenge.challenge, hello = hello })
    local offer = wireSince(offset, "cnr_sessionOffer", pid)
    if not offer then return end
    control("cnr_sessionAck", offer)
    acknowledgements[pid] = offer
    local snapshot = wireSince(offset, "cnr_sessionSnapshot", pid)
    if not snapshot then return end
    scopes[pid] = snapshot._cnr
    scopes[pid].seq = 0
    return scopes[pid]
  end
  local requests = {
    cnr_vehiclePicked = { cnr_pickVehicle = true }, cnr_startGrid = { cnr_planStart = true },
    cnr_setup = { cnr_requestSetup = true }, cnr_stations = { cnr_requestStations = true },
    cnr_myVehicle = { cnr_roundSetup = true, cnr_rebuild = true, cnr_paint = true },
    cnr_aiVehicles = { cnr_setupAI = true, cnr_rebuild = true },
    cnr_trafficCars = { cnr_trafficStart = true },
  }
  function env.operationScope(event, pid)
    local names = requests[event]
    if not names then return end
    for i = #env.wire, 1, -1 do
      local item = env.wire[i]
      if item.pid == pid and names[item.ev] then
        local packet = decodeJson(item.data)
        if packet._cnr.session == env.boundary.session then
          if event == "cnr_aiVehicles" or event == "cnr_trafficCars" then packet._cnr.phaseRev = env.boundary.phaseRev end
          return packet._cnr, item.ev, packet
        end
        return
      elseif event == "cnr_myVehicle" and item.ev == "cnr_roundCars" then
        local packet = decodeJson(item.data)
        if packet._cnr.session == env.boundary.session then
          for _, key in ipairs(packet.keys or {}) do
            if key:match("^(%d+)%-") == tostring(pid) then return end
          end
        end
      end
    end
  end
  function env.packet(pid, bytes, event)
    local scope = scopes[pid] or env.attach(pid)
    if not scope then return bytes end
    scope.seq = scope.seq + 1
    local origin = env.operationScope(event, pid)
    if origin and origin.attachment == scope.attachment then
      origin.seq = scope.seq
      return tagBytes(bytes, origin)
    end
    scope.session = env.boundary.session
    scope.phaseRev = env.boundary.phaseRev
    return tagBytes(bytes, scope)
  end
  local spawnCandidates = {}
  local function fixtureRegistration(pid, vid)
    for _, car in ipairs(env.vehicleRegistrations[pid] or {}) do
      if vid == nil and not car.slot or car.vid == vid then return car end
    end
  end
  local function finishFixtureSpawn(pid, vid, candidate, owned)
    local previous = owned[vid]
    -- These legacy scenarios set their authoritative inventory explicitly. Show
    -- the committed packet during the post callback and retain their fixture data.
    owned[vid] = candidate
    env.rawCall("postVehicleSpawn", true, pid, vid, candidate)
    owned[vid] = previous
  end
  function env.fixtureVehicle(event, pid, vid, packet)
    local owned = env.vehicles[pid] or {}
    if event == "onVehicleSpawn" then
      local previous = owned[vid]
      if type(previous) == "string" and not previous:find("{", 1, true) and not fixtureRegistration(pid, vid) then
        owned[vid] = nil
      end
      local result = env.rawCall(event, pid, vid, packet)
      owned[vid] = previous
      if result == 0 then
        if env.parkedOwners[pid] then
          spawnCandidates[pid] = spawnCandidates[pid] or {}
          spawnCandidates[pid][vid] = packet
        else
          env.vehicles[pid] = owned
          finishFixtureSpawn(pid, vid, packet, owned)
        end
      end
      return result
    elseif event == "onVehicleDeleted" then
      local previous = owned[vid]
      local pending = spawnCandidates[pid]
      if pending and pending[vid] then
        finishFixtureSpawn(pid, vid, pending[vid], owned)
        pending[vid] = nil
      end
      owned[vid] = nil
      env.rawCall(event, pid, vid)
      owned[vid] = previous
      return
    elseif event == "onVehicleEdited" then
      local pending = spawnCandidates[pid]
      if pending and pending[vid] and owned[vid] then
        finishFixtureSpawn(pid, vid, pending[vid], owned)
        pending[vid] = nil
      end
      local result = env.rawCall(event, pid, vid, packet)
      if result ~= 0 then return result end
      if not owned[vid] then return result end
      owned[vid] = packet
      env.rawCall("postVehicleEdited", true, pid, vid, packet)
      local registration = fixtureRegistration(pid, vid)
      if not registration then return result end
      local first = assert(packet:find("{", 1, true))
      local data = decodeJson(packet:sub(first))
      env.call("cnr_vehicleReport", pid, encode({ kind = "edit", vid = vid, instance = registration.instance,
        slot = registration.slot, data = data }))
      return result
    end
    local registration = fixtureRegistration(pid, vid)
    if registration then
      env.call("cnr_vehicleReport", pid, encode({ kind = "reset", vid = vid, instance = registration.instance,
        slot = registration.slot }))
    end
  end
  local fixtureVehicleEvents = { onVehicleSpawn = true, onVehicleEdited = true, onVehicleDeleted = true, onVehicleReset = true }
  function env.call(event, ...)
    if not opts.rawTransport and (event == "cnr_tick" or (event:sub(1, 4) == "cnr_")) then
      for livePid in pairs(env.names or { "Reinder", "Bob" }) do
        if not scopes[livePid] then env.attach(livePid) end
      end
    end
    if not opts.rawTransport and not opts.rawVehicleEvents and fixtureVehicleEvents[event] then
      return env.fixtureVehicle(event, ...)
    end
    if opts.rawTransport or event:sub(1, 4) ~= "cnr_" or event == "cnr_tick" then
      local result = table.pack(env.rawCall(event, ...))
      local pid = ...
      if not opts.rawTransport and event == "onPlayerJoin" then
        if scopes[pid] then
          env.rawCall("cnr_sessionAck", pid, encode(acknowledgements[pid]))
        else
          env.attach(pid)
        end
      elseif event == "onPlayerDisconnect" then
        scopes[pid], acknowledgements[pid] = nil, nil
      end
      return table.unpack(result, 1, result.n)
    end
    local pid, bytes = ...
    if not opts.rawVehicleEvents and event == "cnr_myVehicle" and not env.operationScope(event, pid) then
      local reported, registration = decodeJson(bytes), fixtureRegistration(pid)
      if registration and registration.vid ~= reported.vid then
        reported.instance = registration.instance
        local owned = env.vehicles[pid]
        local original = owned and owned[reported.vid]
        if original and not original:find("{", 1, true) then
          owned[reported.vid] = '{"jbm":"pickup"}'
          env.rawCall(event, pid, env.packet(pid, encode(reported), event))
          owned[reported.vid] = original
          return
        end
        bytes = encode(reported)
      end
    end
    return env.rawCall(event, pid, env.packet(pid, bytes, event))
  end
  function env.connectClient(client, pid)
    local fromServer, fromClient = #env.wire, 0
    local wire = {}

    function wire:up(accept)
      local total = #client.wire
      for i = fromClient + 1, total do
        local entry = client.wire[i]
        if not accept or accept(entry) then env.rawCall(entry.ev, pid, entry.data) end
      end
      fromClient = total
    end

    function wire:down(accept)
      local total = #env.wire
      for i = fromServer + 1, total do
        local entry = env.wire[i]
        if (entry.pid == -1 or entry.pid == pid) and (not accept or accept(entry)) then
          client.run(client.rawFire, entry.ev, entry.data)
        end
      end
      fromServer = total
    end

    function wire:exchange()
      for _ = 1, 4 do self:up(); self:down() end
    end

    function wire:send(event, payload, origin)
      local net = client.manager.net
      assert(client.run(function()
        return net.send(event, payload, origin or env.operationScope(event, pid) or net.scope())
      end), event .. " was not sent by the attached client")
      self:up()
    end

    return wire
  end
  function env.noticeHas(text, tone)
    for _, m in ipairs(env.sent) do
      if m.ev == "cnr_notice" then
        local d = decodeJson(m.data)
        if d.msg:find(text, 1, true) and (tone == nil or d.tone == tone) then return true end
      end
    end
    return false
  end
  function env.replyHas(text)
    local r = env.lastSent("cnr_panelReply")
    return r ~= nil and decodeJson(r.data).text:find(text, 1, true) ~= nil
  end
  function env.caught()
    local r = env.lastSent("cnr_roundEnd")
    return r ~= nil and r.data:find('"reason":"caught"', 1, true) ~= nil
  end
  function env.logHas(text)
    for _, l in ipairs(env.logs) do if l:find(text, 1, true) then return true end end
    return false
  end
  function env.startRound()
    env.panel(2, "start rein")
    env.positions[1], env.positions[2] = 0, 5
    env.call("cnr_vehiclePicked", 2, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
  end
  function env.panel(pid, text)
    env.call("cnr_panel", pid, '{"action":"command","text":"' .. text .. '"}')
  end
  function env.go() env.panel(1, "go") end
  env.reload()
end

local function linuxHost()
  if package.config:sub(1, 1) == "\\" then return false end
  local stream = assert(io.popen("uname -s"))
  local system = stream:read("*l")
  assert(stream:close())
  return system == "Linux"
end

local isLinux = linuxHost()
local epoch = 0

local function stationFixtures(env)
  local host = require("arcade.stationHost")
  local copy, newUUID = host.copyExclusive, host.newUUID
  host.newUUID = function() return env.authoritySource() end
  local requestEpoch, checkAccess, move, claim = host.requestEpoch, host.checkAccess, host.moveExclusive, host.claimDirectory
  env.stationHost = host
  host.requestEpoch = function()
    epoch = epoch + 1
    return ("00000000-0000-4000-8000-%012x"):format(epoch)
  end
  if not isLinux and package.config:sub(1, 1) ~= "\\" then
    host.checkAccess = function() return true end
    host.moveExclusive = function(from, to)
      local _, _, code = os.rename(to, to)
      if code ~= 2 then return nil, "occupied recovery entry" end
      return os.rename(from, to)
    end
    host.claimDirectory = function(path)
      return os.execute("mkdir -m 700 '" .. path:gsub("'", "'\\''") .. "'")
    end
  end
  return function()
    host.requestEpoch, host.checkAccess, host.moveExclusive, host.claimDirectory = requestEpoch, checkAccess, move, claim
    host.copyExclusive, host.newUUID = copy, newUUID
  end
end

local authorityCounter = 0

local function boot(opts)
  opts = opts or {}
  authorityCounter = authorityCounter + 1
  local authority = ("test-manager-%d"):format(authorityCounter)
  local env = { authoritySource = opts.authoritySource or function() return authority end }
  local tmp = os.tmpname(); os.remove(tmp)
  env.dir = tmp .. "_cnr/"
  local restore = stationFixtures(env)
  function env.cleanup()
    restore()
    os.execute("rm -rf '" .. env.dir .. "'")
  end
  local ok, err = pcall(initialize, env, opts)
  if not ok then env.cleanup(); error(err, 0) end
  return env
end

serverBoot = {
  isLinux = isLinux, boot = boot, fakes = fakes, encode = encode, tagBytes = tagBytes,
  controls = controls, compatibility = compatibility,
}
