local panel = require("arcade.panel")
local autoRounds = require("arcade.autoRounds")
local M = {}
local unpack = table.unpack or unpack

local function pack(...)
  return { n = select("#", ...), ... }
end

local faultLabels = { panelState = "panel update failed", lobbyFields = "lobby update failed", boardView = "board update failed" }
local allowRecovery = panel.allowList({ exact = {}, prefixes = { "start " } })

local replies = {
  cnr_vehiclePicked = "pick", cnr_startGrid = "grid", cnr_setup = "setup",
  cnr_myVehicle = "car", cnr_stations = "stations", cnr_aiVehicles = "ai",
  cnr_trafficCars = "traffic",
}

local phaseBound = { pick = true, grid = true, setup = true }


function M.parseVehicleData(data)
  if type(data) ~= "string" then return nil end
  local start = data:find("{", 1, true)
  if not start then return nil end
  local json = data:sub(start)
  local ok, decoded = pcall(Util.JsonDecode, json)
  if ok and type(decoded) == "table" then return decoded end
  return nil
end

function M.new(services, manifest)
  local y, ctx = {}, {}
  for key, service in pairs(services) do ctx[key] = service end
  local game, lastIssuer, roundIssuer, roundDelay, roundSession
  local state, degraded = "lobby", false
  local executing, fault, recovering
  local lastResult, resultAudience, resultRows, resultAt, resultAttempted
  local checkpoint, pendingSave, recover
  local actions, clientEvents, allow
  local transport, session = services.panel, services.session
  local now = ctx.clock.now
  local refusalLoggedAt = ctx.roster:perPlayer("refusalLoggedAt", "early")
  ctx.round, ctx.panel = {}, {}
  ctx.version = manifest.version

  function y:context() return ctx end
  function y:attach(instance) game = instance end
  function y:state() return state end

  local function flushAccepted()
    if not pendingSave then return end
    pendingSave = nil
    ctx.leaderboard:persist()
  end

  function y:run(operation, fn, ...)
    if recovering then return end
    if fault then error(fault, 0) end
    local outer = not executing
    executing = true
    local args = pack(...)
    local function capture(err)
      if not fault then
        local ok, detail = pcall(tostring, err)
        fault = { operation = operation, detail = debug.traceback(ok and detail or "unprintable error", 2) }
      end
      return fault
    end
    local ok, values = xpcall(function()
      local results = pack(fn(unpack(args, 1, args.n)))
      if outer and not fault and state == "results" and ctx.cars.closeRound then ctx.cars:closeRound() end
      return results
    end, capture)
    if not outer then
      if fault then error(fault, 0) end
      return unpack(values, 1, values.n)
    end
    executing = nil
    if fault then
      local failure = fault
      fault, recovering = nil, true
      recover(failure)
      recovering = nil
    elseif ok then
      return unpack(values, 1, values.n)
    end
  end

  local function rethrow(err)
    if fault and err == fault then error(fault, 0) end
  end
  ctx.messages.rethrowFault = rethrow

  function y:dispatch(hook, ...)
    if not game then return end
    return self:run(hook, function(...)
      local handler = game[hook]
      if handler then return handler(game, ...) end
    end, ...)
  end

  function y:onPlayerJoin(pid)
    self:run("join", function()
      if game then
        self:dispatch("join", pid, ctx.roster:name(pid), now())
      else
        ctx.messages.send(pid, "cnr_mode", { version = ctx.version, startGrid = true })
        ctx.playerColors:sendMine(pid)
        ctx.panel:pushLobby(pid)
      end
    end)
  end

  function y:onPlayerDisconnect(pid)
    local lost = ctx.roster:lostParticipation(pid, roundSession)
    ctx.roster:leaveEarly(pid)
    if ctx.cars.ownerGone then ctx.cars:ownerGone(pid) end
    self:run("leave", function()
      if not lost or self:dispatch("clientParticipant", pid) then self:dispatch("leave", pid, now()) end
    end)
    ctx.roster:leaveLate(pid)
    if game then self:run("disconnect publication", ctx.cars.publish, ctx.cars) end
  end

  local function declaredNames(names)
    local declared = {}
    for _, name in ipairs(names) do declared[name] = true end
    return declared
  end

  local function installManifest(declared)
    local commandAllowed = panel.allowList(declared.commands)
    local panelActions = declaredNames(declared.actions)
    local events = declaredNames(declared.clientEvents)
    if services.installEvents then services.installEvents(declared.clientEvents) end
    manifest, allow, actions, clientEvents = declared, commandAllowed, panelActions, events
  end
  installManifest(manifest)

  function y:initialize(restoring)
    return self:run("initialize", function()
      local module = self:run("load game", services.loadGame)
      self:run("manifest", function() installManifest(module.manifest(ctx.version)) end)
      local instance = self:run("new", function() return module.new(ctx, checkpoint) end)
      self:run("loadBuild", function() instance:loadBuild() end)
      self:run("loadStations", function() instance:loadStations() end)
      ctx.leaderboard:attach(instance, function(hook, ...) return self:dispatch(hook, ...) end)
      self:attach(instance)
      if restoring then self:dispatch("rulesChanged") end
      degraded = false
      return true
    end)
  end

  function y:policy(event, pid, packet)
    local kind = replies[event]
    if kind then
      local pending = session:pending(kind, pid)
      if kind == "car" and not pending and packet._cnr and type(packet._cnr) == "table"
        and packet._cnr.operation == nil and packet.rebuild == nil and ctx.cars:confirmed(pid) then
        return { phase = true }
      end
      return { operation = pending or false, phase = pending and pending.continuous == true }
    end
    if event == "cnr_clientFault" or event == "cnr_restorePersonal" then return {} end
    if event == "cnr_panel" or event == "cnr_board" then
      local action = packet.action
      return { phase = action ~= "open" and action ~= "close" and action ~= "snapshot" }
    end
    return { phase = true }
  end

  function y:onClientEvent(name, pid, bytes, scope, packet)
    if clientEvents[name] then self:dispatch("clientEvent", name, pid, bytes, scope, packet) end
  end

  local function panelSettings(pid, values, id)
    if type(id) ~= "number" and type(id) ~= "string" then id = nil end
    local function answer(ok, text, keys) ctx.messages.send(pid, "cnr_panelReply", { ok = ok, text = text, keys = keys, id = id }) end
    if state == "round" then return answer(false, "Stop the round first") end
    local keys, err = ctx.settings:apply(values)
    if not keys then return answer(false, err) end
    ctx.settings:load()
    answer(true, "Saved", keys)
    y:dispatch("settingsChanged", keys)
  end

  local function onPanel(self, pid, msg, scope)
    if type(msg) ~= "table" or type(msg.action) ~= "string" then return end
    if msg.action == "open" then
      ctx.panel:push(pid)
    elseif msg.action == "snapshot" then
      ctx.panel:snapshot(pid)
    elseif msg.action == "close" then
      transport:close(pid)
    elseif msg.action == "settings" then
      panelSettings(pid, msg.values, msg.id)
    elseif msg.action == "command" then
      msg.text = (degraded and allowRecovery or allow)(msg.text)
      if not msg.text then
        return ctx.messages.send(pid, "cnr_panelReply", { text = "Not available from the panel", tone = "warn" })
      end
      if degraded and not panel.managerCommand(msg.text) then
        self:retryCleanup()
        self:initialize(true)
        if not allow(msg.text) then return end
      end
      local ran, err
      if panel.managerCommand(msg.text) then
        ran, err = ctx.messages.mirrored(pid, transport.run, transport, pid, msg.text)
      else
        ran, err = ctx.messages.mirrored(pid, self.dispatch, self, "panelAction", pid, msg.action, msg, scope)
      end
      if not ran then error(err, 0) end
      ctx.panel:push()
    elseif actions[msg.action] then
      self:dispatch("panelAction", pid, msg.action, msg, scope)
    end
  end

  function y:onPanel(pid, msg, scope) return self:run("panel", onPanel, self, pid, msg, scope) end

  local function vehicleFacts(pid, vid)
    local cars = ctx.cars
    return {
      permitted = cars:permitted(pid), placementPending = cars:placementPending(pid),
      confirmed = cars:confirmed(pid), replacementAllowed = cars:replacementAllowed(pid),
      activeVid = cars:activeVid(pid), preRound = cars:isPreRound(pid, vid),
      trafficOpen = ctx.traffic:openCount(pid),
    }
  end

  local function refuseVehicle(kind, pid, vid, model, reason, at)
    local last = refusalLoggedAt[pid]
    if not last or at - last >= 10 then
      refusalLoggedAt[pid] = at
      ctx.messages.log(string.format("%s %s %s (vid %s): refused", ctx.roster:name(pid) or tostring(pid),
        kind == "spawn" and "spawned" or "edited", tostring(model or "?"), tostring(vid)))
    end
    ctx.messages.refuse(pid, reason or "Only the round car is allowed")
    return 1
  end

  local function checkVehicle(kind, pid, vid, data)
    if not game then
      if kind == "spawn" then ctx.cars:forgetRecoveryVehicle(pid, vid) end
      return 0
    end
    local decoded = M.parseVehicleData(data)
    if kind == "spawn" and session then
      local player = session.players[pid]
      if player and ctx.cars:admitPersonalRestore(pid, vid, decoded, session.session, player.attachment) then return 0 end
    end
    local facts, at = vehicleFacts(pid, vid), now()
    local prior = kind == "spawn" and ctx.cars:cleanupRegistration(pid, vid)
    local verdict = y:dispatch("checkVehicle", kind, pid, vid, decoded, facts)
    if not verdict.allow then
      local model = verdict.roundCar ~= false and decoded and decoded.jbm
      return refuseVehicle(kind, pid, vid, model, verdict.reason, at)
    end
    if kind == "spawn" then
      if verdict.roundCar then
        local right, replaced = ctx.cars:claim(pid, vid)
        if not right then return refuseVehicle(kind, pid, vid, decoded and decoded.jbm, verdict.reason, at) end
        if replaced then y:dispatch("onVehicle", "replaced", pid, vid, nil, facts, at) end
      end
      ctx.cars:forgetPreRound(pid, vid)
    end
    if session and state == "round" and ctx.spectators:isParked(pid) and not ctx.roster:faulted(pid, session.session)
      and not verdict.roundCar and not facts.confirmed and not facts.trafficOpen then
      if not ctx.cars:recordBystanderVehicle(pid, session.session, vid, kind, decoded) then
        return refuseVehicle(kind, pid, vid, decoded and decoded.jbm, "Too many parked vehicles", at)
      end
    end
    if verdict.notify then y:dispatch("onVehicle", kind, pid, vid, decoded, facts, at) end
    if kind == "spawn" then
      ctx.cars:retireCleanup(prior)
      ctx.cars:forgetRecoveryVehicle(pid, vid)
    end
    return 0
  end

  function y:onVehicleSpawn(pid, vid, data)
    return self:run("vehicle spawn", checkVehicle, "spawn", pid, vid, data) or 1
  end
  function y:onVehicleEdited(pid, vid, data)
    return self:run("vehicle edit", checkVehicle, "edit", pid, vid, data) or 0
  end

  function y:onVehicleDeleted(pid, vid)
    self:run("vehicle delete", function()
      local facts, at = vehicleFacts(pid, vid), now()
      ctx.cars:vehicleGone(pid, vid)
      ctx.cars:forgetPreRound(pid, vid)
      if facts.activeVid == vid and ctx.cars:setActive(pid, nil) then
        self:dispatch("onVehicle", "replaced", pid, vid, nil, facts, at)
        ctx.cars:publish()
      end
      self:dispatch("onVehicle", "delete", pid, vid, nil, facts, at)
    end)
  end

  function y:onVehicleReset(pid, vid)
    self:run("vehicle reset", function()
      self:dispatch("onVehicle", "reset", pid, vid, nil, vehicleFacts(pid, vid), now())
    end)
  end

  function ctx.round:compatiblePlayers()
    local players = ctx.roster:compatible()
    if session and state == "round" then
      for pid in pairs(players) do
        if ctx.roster:faulted(pid, session.session) then players[pid] = nil end
      end
    end
    return players
  end

  function ctx.round:rememberParked(pid)
    if session then ctx.cars:rememberParked(pid, session.session, M.parseVehicleData) end
  end

  function y:onRestorePersonal(pid, packet, scope)
    local parkedSession = packet.parkedSession
    if type(parkedSession) ~= "number" or parkedSession > scope.session then return end
    if state == "round" and self:dispatch("clientParticipant", pid) then return end
    if parkedSession == scope.session and not ctx.roster:faulted(pid, parkedSession) then return end
    if ctx.cars:requestPersonalRestore(pid, parkedSession, packet.slot, packet.vid, packet.restoredVid, scope, M.parseVehicleData) then
      ctx.messages.send(pid, "cnr_restorePersonalReady", {
        parkedSession = parkedSession, slot = packet.slot, vid = packet.vid, restoredVid = packet.restoredVid,
      })
    end
  end

  function ctx.round:operation(kind, pid, shared)
    if not session then return end
    local record = session:operation(kind, pid, shared)
    record.continuous = kind == "ai" or kind == "traffic"
    return record.id
  end

  function ctx.round:pending(kind, pid)
    return session and session:pending(kind, pid)
  end

  function ctx.round:deliver(kind, pid, id, event, payload, deadline)
    if not session then return ctx.messages.send(pid, event, payload) end
    local record = session:pending(kind, pid)
    if not record or record.id ~= id then return false, "operation expired" end
    record.event, record.payload = event, payload
    record.deadline = deadline
    return ctx.messages.send(pid, event, payload, id)
  end

  function ctx.round:receipt(kind, pid, scope)
    if session and scope then
      local record = session:pending(kind, pid)
      if record and record.id == scope.operation then
        if record.continuous then
          record.event, record.payload = nil, nil
        else
          session:forget(kind, pid, scope.operation)
        end
      end
    end
  end

  function ctx.round:cancelOperation(kind, pid)
    if session then session:forget(kind, pid) end
  end

  function y:operations(pid)
    local pending = {}
    local slots = session.operations[pid] or {}
    for kind, record in pairs(slots) do
      if record.attachment == session.players[pid].attachment then
        pending[#pending + 1] = {
          id = record.id, kind = kind, phaseRev = record.phaseRev,
          event = record.event, payload = record.payload,
        }
      end
    end
    table.sort(pending, function(a, b) return a.id < b.id end)
    return pending
  end

  function y:attachmentChanged(pid)
    local slots = session.operations[pid]
    if not slots then return end
    local attachment = session.players[pid].attachment
    for kind, record in pairs(slots) do
      if record.attachment ~= attachment then
        if record.continuous and not record.event then
          record.attachment = attachment
        else
          session:forget(kind, pid)
          self:dispatch("operationExpired", kind, pid, record.event)
        end
      end
    end
  end

  function ctx.round:phase(name)
    if not session then return end
    session:phase(name)
    for pid, slots in pairs(session.operations) do
      for kind, record in pairs(slots) do
        if phaseBound[kind] or (kind == "car" and (name == "picking" or record.event == "cnr_rebuild")) then
          session:forget(kind, pid)
        elseif kind == "car" then
          record.deadline = nil
        end
      end
    end
    ctx.messages.send(-1, "cnr_sessionChanged", { phase = name })
  end

  function ctx.round:start(request)
    local prepared, reason = y:dispatch("canStart", request)
    if not prepared then return nil, reason end
    if not prepared.solo and #prepared.participants < manifest.minPlayers then
      reason = "Not enough players"
      ctx.messages.refuse(request.caller or request.issuer, reason)
      return nil, reason
    end
    y:dispatch("beforeStart", prepared, now())
    local snapshot = ctx.settings:snapshot()
    roundDelay = snapshot.autoNextDelaySeconds
    roundIssuer = request.issuer
    if not ctx.autoRounds:pending() then lastIssuer = roundIssuer end
    state = "round"
    lastResult, resultAudience, resultRows, resultAt, resultAttempted = nil, nil, nil, nil, nil
    if ctx.beginSession then ctx.beginSession("picking") end
    roundSession = session and session.session
    ctx.cars:setPublishing(true)
    y:dispatch("start", prepared, snapshot, now())
    return true
  end

  function ctx.round:resultRows(pid, rows) resultRows[pid] = rows end

  function ctx.round:finish(result, audience, scheduleNext, settlement, participants)
    if state ~= "round" then return false end
    local delay = scheduleNext and ctx.settings:get("autoNextRound") and roundDelay
    local payload = {}
    for key, value in pairs(result) do payload[key] = value end
    if delay then payload.autoNextSeconds = delay end
    local acceptedAt = now()
    local record = settlement and settlement.record
    local progress = settlement and settlement.checkpoint
    if record then
      ctx.leaderboard:append(record)
      pendingSave = true
    end
    if progress ~= nil then checkpoint = progress end
    lastResult, resultAudience, resultRows, resultAt = payload, audience, {}, acceptedAt
    state = "results"
    if result.reason ~= "cancelled" then
      for pid in pairs(participants or {}) do
        if ctx.roster:attached(pid) and (not session or not ctx.roster:faulted(pid, session.session)) then
          ctx.roster:healthyRound(pid)
        end
      end
    end

    if ctx.beginSession then ctx.beginSession("results") end
    ctx.spectators:releaseAll()
    resultAttempted = true
    ctx.messages.send(audience, "cnr_roundEnd", payload)
    ctx.cars:clearRound(true)
    ctx.traffic:clearRound()
    ctx.cars:clearPublished()
    if delay then
      lastIssuer = roundIssuer
      ctx.autoRounds:schedule(now() + delay)
    end
    ctx.cars:setPublishing(false)
    ctx.conditions:finish()
    y:dispatch("roundFinished")
    flushAccepted()
    return true
  end

  function y:startNext(caller)
    local players = ctx.roster:compatible()
    local issuer = lastIssuer
    if not players[issuer] then
      issuer = nil
      for pid in pairs(players) do
        if not issuer or pid < issuer then issuer = pid end
      end
    end
    if issuer then return ctx.round:start({ issuer = issuer, caller = caller, command = "next" }) end
  end

  local function lobbyPlayers()
    local ok, players = pcall(ctx.roster.players, ctx.roster)
    if ok then return players end
    players = {}
    for pid in pairs(session and session.players or {}) do
      local named, name = pcall(ctx.roster.name, ctx.roster, pid)
      if named and name then players[pid] = name end
    end
    return players
  end

  local function lobbyState()
    if game then return y:dispatch("lobbyFields") end
    local online = 0
    for _ in pairs(lobbyPlayers()) do online = online + 1 end
    return { online = online, active = false, recovering = true }
  end

  local function panelState()
    if game then return y:dispatch("panelState") end
    local settings = ctx.settings:snapshot()
    local players = {}
    local counts = services.progressCounts and services.progressCounts(checkpoint) or {}
    for pid, name in pairs(lobbyPlayers()) do
      players[#players + 1] = { name = name, runs = counts[ctx.roster:key(pid)] or 0, sitOut = ctx.roster:sittingOut(pid) or nil }
    end
    table.sort(players, function(a, b) return a.name:lower() < b.name:lower() end)
    return { version = ctx.version, map = ctx.map, phase = "idle", recovering = true, players = players,
      settings = settings, defaults = services.settingsDefaults, auto = settings.autoNextRound == true,
      can = { start = true, settings = true }, stationCount = 0 }
  end

  function y:snapshot(pid)
    local view
    if game then
      view = self:dispatch("snapshot", pid, now())
    else
      local color = ctx.playerColors:get(pid)
      view = { version = ctx.version, color = color and color.hex, role = "lobby" }
    end
    view.lobby = lobbyState()
    view.settings = ctx.settings:snapshot()
    view.trafficCount = game and ctx.traffic:openCount(pid) or nil
    view.panel = transport:subscribed(pid) and panelState() or nil
    view.board = ctx.leaderboard:snapshot(pid)
    view.sitOut = ctx.roster:sittingOut(pid)
    if session and ctx.roster:faulted(pid, session.session) then view.recovered = true end
    view.roundCars = game and ctx.cars:snapshot() or { keys = {} }
    view.lightning = game and ctx.conditions:snapshot(pid) or nil
    if lastResult and (resultAudience == -1 or resultAudience == pid) then
      if state == "results" then view.role = "result" end
      view.result = lastResult
      view.resultRows = resultRows[pid]
      view.resultAge = now() - resultAt
      local nextAt = ctx.autoRounds:pending()
      view.autoNextSeconds = nextAt and math.max(0, nextAt - now())
    end
    return view
  end

  function ctx.panel:snapshot(pid) ctx.messages.send(pid, "cnr_panelState", panelState()) end
  function ctx.panel:push(pid) transport:push(panelState, pid) end
  function ctx.panel:pushLobby(pid) transport:pushLobby(lobbyState, pid) end

  local function cleanup(operation, fn, ...)
    local ok, value = pcall(fn, ...)
    if not ok then
      pcall(function() ctx.messages.log(operation .. " cleanup failed: " .. tostring(value)) end)
    end
    return ok, value
  end

  function y:onClientFault(pid, packet, scope)
    local operation = packet.operation
    if type(operation) ~= "string" or #operation > 48 or not operation:match("^[%w_ %-]+$") then return end
    local participant = state == "round" and self:dispatch("clientParticipant", pid) == true
    if not ctx.roster:clientFault(pid, scope.session, participant) then return end
    ctx.messages.log(string.format("client %d recovered after %s failed", pid, operation))
    ctx.cars:recoverParked(pid, scope.session)
    if not participant then return end
    local pending = session.operations[pid]
    if pending then
      for kind in pairs(pending) do
        if kind ~= "stations" then session:forget(kind, pid) end
      end
    end
    ctx.cars:captureParticipant(pid)
    ctx.traffic:removePlayer(pid)
    self:dispatch("leave", pid, now())
    cleanup("participant car entry", ctx.cars.removeParticipant, ctx.cars, pid)
    cleanup("participant vehicles", ctx.cars.releaseRecovery, ctx.cars, cleanup, pid)
    ctx.cars:publish()
    if ctx.roster:sittingOut(pid) then
      ctx.messages.send(pid, "cnr_sitOut", { on = true })
    end
    ctx.panel:push()
  end

  function y:retryCleanup()
    if ctx.cars.releaseRecovery then cleanup("owned vehicles", ctx.cars.releaseRecovery, ctx.cars, cleanup) end
    if ctx.spectators.releaseRecovery then cleanup("parked spectators", ctx.spectators.releaseRecovery, ctx.spectators, cleanup) end
  end

  recover = function(failure)
    local wasDegraded, wasRound = degraded, state == "round"
    game, state, degraded = nil, "lobby", true
    local label = faultLabels[failure.operation] or (failure.operation .. " failed")
    pcall(ctx.messages.log, label .. ": " .. failure.detail)
    local countdown = lastResult and lastResult.autoNextSeconds
    if ctx.autoRounds then
      local ok, previous = cleanup("automatic round", ctx.autoRounds.cancel, ctx.autoRounds)
      countdown = countdown or (ok and previous)
    end
    if session then session.operations = {} end
    if ctx.cars.captureRecovery then cleanup("capture vehicles", ctx.cars.captureRecovery, ctx.cars) end
    if ctx.leaderboard then cleanup("board providers", ctx.leaderboard.attach, ctx.leaderboard) end
    cleanup("leaderboard", flushAccepted)
    cleanup("vehicle publication", ctx.cars.setPublishing, ctx.cars, false)
    cleanup("round cars", ctx.cars.clearRound, ctx.cars)
    cleanup("traffic", ctx.traffic.clearRound, ctx.traffic)
    cleanup("conditions", ctx.conditions.finish, ctx.conditions)
    if not wasDegraded and ctx.beginSession then cleanup("lobby session", ctx.beginSession, "lobby") end
    y:retryCleanup()
    cleanup("published cars", ctx.cars.clearPublished, ctx.cars)
    if wasDegraded then return end
    if lastResult then lastResult.autoNextSeconds = nil end
    if not resultAttempted and (wasRound or lastResult) then
      resultAttempted = true
      cleanup("round end", ctx.messages.send, resultAudience or -1, "cnr_roundEnd", lastResult or { reason = "cancelled" })
    end
    if countdown then cleanup("automatic round view", ctx.messages.send, -1, "cnr_autoNext", {}) end
    cleanup("lobby view", transport.pushLobby, transport, lobbyState, nil, true)
    cleanup("panel view", ctx.panel.push, ctx.panel)
    cleanup("failure notice", ctx.messages.send, -1, "cnr_notice", { msg = "Cops and Robbers returned to the lobby after a server error.", tone = "warn" })
  end

  local startScheduled = autoRounds.register(transport, {
    settings = ctx.settings, a = ctx.autoRounds, send = ctx.messages.send,
    isActive = function() return state == "round" end,
    startNext = function(caller) return y:startNext(caller) end,
    reloadRound = function() return ctx.settings:load() end,
    pushRules = function() y:dispatch("rulesChanged") end,
  })

  local function tick(self)
    transport:tick(panelState, lobbyState, rethrow)
    if ctx.autoRounds:due(now()) then startScheduled() end
    if state == "round" then self:dispatch("tick", now()) end
    if session then
      local at = now()
      for pid, slots in pairs(session.operations) do
        for kind, record in pairs(slots) do
          if record.deadline and at >= record.deadline and session:forget(kind, pid, record.id) then
            self:dispatch("operationExpired", kind, pid, record.event)
          end
        end
        if state ~= "round" then break end
      end
    end
  end

  function y:tick() return self:run("tick", tick, self) end

  return y
end

return M
