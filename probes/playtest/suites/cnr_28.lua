local OBSERVATION_SECONDS = 10

local function command(ctx, text)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function setMode(ctx, mode, id)
  ctx.send("cnr_panel", {action = "settings", id = id, values = {carMode = mode}})
end

local function idle(panel)
  return panel and panel.phase == "idle" and not panel.autoNext
end

local function onStagedServer(s)
  local net = MPCoreNetwork
  if not s.port or not (net and net.isMPSession and net.isMPSession() and net.getCurrentServer) then return false end
  local server = net.getCurrentServer()
  return type(server) == "table" and server.ip == "127.0.0.1" and tonumber(server.port) == s.port
end

local function singleHost(s, panel)
  local players = panel and panel.players
  return type(players) == "table" and #players == 1 and players[1].name == s.nick
    and panel.auto == false and not panel.autoNext
end

local function exclusive(s)
  if s.approved and not s.revoked and onStagedServer(s) and singleHost(s, s.panel) then return true end
  s.revoked = true
  return false
end

local function requireIdle(s)
  assert(exclusive(s) and idle(s.panel), "exclusive test server must still be idle with automatic rounds disabled")
end

local function samePractice(s)
  local panel, case = s.panel, s.case
  return panel and panel.test == true and panel.runner == s.nick and panel.evolving == case.evolving
end

local function canStop(s)
  local case, panel = s.case, s.panel
  return case and case.owned and not case.stopping and samePractice(s)
    and (panel.phase == "prep" or panel.phase == "applying" or panel.phase == "ready")
end

local function reject(case, reason)
  case.starting, case.owned, case.conflict = nil, nil, reason
end

local function updateOwnership(s)
  local case, panel = s.case, s.panel
  if not case or not panel then return end
  if case.owned and not case.stopping and not canStop(s) then
    reject(case, "Practice panel state changed")
  elseif case.starting then
    local phase = panel.phase
    if panel.autoNext or (phase ~= "idle"
        and (not samePractice(s) or (phase ~= "picking" and phase ~= "prep"))) then
      reject(case, "another round is active")
    elseif case.setup and phase == "prep" then
      case.starting, case.owned = nil, true
    end
  end
end

local function seat(pid)
  local car = be:getPlayerVehicle(0)
  local id = car and car:getID()
  if not id or not MPVehicleGE.isOwn(id) then return end
  local record = MPVehicleGE.getVehicleByGameID(id)
  local key = record and record.serverVehicleString
  local owner, vid
  if type(key) == "string" then owner, vid = key:match("^(%d+)%-(%d+)$") end
  if owner == pid then return {id = id, key = key, vid = tonumber(vid)} end
end

local function describe(car)
  return car and ("gameId=" .. car.id .. " vid=" .. car.vid .. " key=" .. car.key) or "no owned seated car"
end

local function timestamp(ctx)
  return string.format("%s +%.3fs", os.date("!%Y-%m-%dT%H:%M:%SZ"), ctx.t)
end

local function record(ctx, case, message)
  case.rows[#case.rows + 1] = case.name .. " " .. timestamp(ctx) .. " " .. message
end

local function flush(ctx, case)
  if not case then return end
  for _, row in ipairs(case.rows) do ctx.note(row) end
  case.rows = {}
end

local function attach(ctx)
  local s = ctx.state
  local sender = TriggerServerEvent
  local runner, invalidate = arcadePlaytest, extensions.hookUpdate
  assert(type(sender) == "function" and type(runner) == "table" and type(invalidate) == "function",
    "BeamMP and the playtest runner must be loaded")
  local destroyed = runner.onVehicleDestroyed
  local function onDestroyed(id, ...)
    local case = s.observing
    if case then
      if id == case.before.id then case.destroyed = case.destroyed + 1 end
      record(ctx, case, "onVehicleDestroyed gameId=" .. tostring(id))
    end
    if destroyed then return destroyed(id, ...) end
  end
  local function onSend(event, payload, ...)
    local case = s.observing
    if event ~= "cnr_myVehicle" or not case then return sender(event, payload, ...) end
    local ok, data = pcall(jsonDecode, payload)
    if ok and type(data) == "table" then
      local seated, current = pcall(seat, s.pid)
      if not seated then current = nil end
      local vid, rebuild = tonumber(data.vid), tonumber(data.rebuild)
      record(ctx, case, string.format("cnr_myVehicle send attempted vid=%s rebuild=%s, seat %s",
        tostring(vid), tostring(data.rebuild), describe(current)))
      local matchesAction = (case.name == "repaint" and data.rebuild == nil)
        or (case.name == "rebuild" and rebuild == case.rebuild)
      if case.actionSeen and not case.conflict and vid and vid >= 0 and vid % 1 == 0 and matchesAction then
        case.sendAttempted = true
      end
    end
    return sender(event, payload, ...)
  end
  s.detach = function()
    if TriggerServerEvent == onSend then TriggerServerEvent = sender end
    if runner.onVehicleDestroyed == onDestroyed then
      runner.onVehicleDestroyed = destroyed
      invalidate("onVehicleDestroyed")
    end
  end
  TriggerServerEvent = onSend
  runner.onVehicleDestroyed = onDestroyed
  invalidate("onVehicleDestroyed")
end

local function savedColour()
  local hud = require("copsAndRobbers/hudfeed")
  local trigger, found, colour = guihooks.trigger, false, nil
  guihooks.trigger = function(event, data, ...)
    if event == "CnRHud" and type(data) == "table" and data.visible == true then
      found, colour = true, data.color
    end
    return trigger(event, data, ...)
  end
  local ok, err = pcall(hud.pushNow)
  guihooks.trigger = trigger
  assert(ok, err)
  assert(found and (colour == nil or type(colour) == "string"), "saved HUD colour unavailable")
  return colour or ""
end

local function restoreColour(ctx)
  copsAndRobbers.ui({action = "color", hex = ctx.state.originalColour})
end

local function cleanup(ctx)
  local s = ctx.state
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn)
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  undo("observing", function() flush(ctx, s.observing) end)
  flush(ctx, s.case)
  undo("detach", function() s.detach() end)
  local case = s.case
  local safe = s.approved and exclusive(s)
  local ambiguous = case and (case.starting or case.stopCheck or case.stopping or case.conflict)
  local restoring = safe and idle(s.panel) and not ambiguous
  if safe and not ambiguous and canStop(s) then
    local ok, err = pcall(command, ctx, "stop")
    if ok then s.case.stopping = true else ctx.fail("cleanup stop", tostring(err)) end
  end
  if case and (case.starting or case.owned or case.conflict) and not restoring then
    ctx.note("Practice stop unconfirmed. Verify the isolated server and inspect the active round before cancelling it manually.")
  end
  if restoring then
    undo("changedColour", function() restoreColour(ctx) end)
    undo("changedMode", function() setMode(ctx, s.originalMode, "cnr28-cleanup-mode") end)
    undo("changedSitOut", function() copsAndRobbers.ui({action = "sitOut", on = true}) end)
  else
    if s.changedColour then ctx.note("Restore saved colour when idle to " .. (s.originalColour ~= "" and s.originalColour or "empty")) end
    if s.changedMode then ctx.note("Restore host car mode when idle to " .. s.originalMode) end
    if s.changedSitOut then ctx.note("Restore host sit-out when idle to true") end
  end
  if s.openedPanel and onStagedServer(s) then
    undo("openedPanel", function() ctx.send("cnr_panel", {action = "close"}) end)
  end
end

return function()
  local steps = {cleanup = cleanup}
  local function add(name, timeout, description, enter, poll, fatal)
    steps[#steps + 1] = {name = name, timeout = timeout, description = description,
      enter = enter, poll = poll, fatal = fatal}
  end

  add("Open host panel", 15, "Read idle host state and the original saved colour.", function(ctx)
    local s = ctx.state
    local port = rawget(_G, "cnr28ExclusivePort")
    _G.cnr28ExclusivePort = nil
    assert(type(port) == "number" and port >= 1 and port <= 65535 and port % 1 == 0,
      "cnr_28 requires one-run coordinator confirmation of exclusive test-server staging")
    s.port = port
    assert(onStagedServer(s), "cnr_28 is not connected to the confirmed loopback test port")
    local pid = tonumber(MPConfig.getPlayerServerID())
    assert(pid and pid >= 0, "BeamMP player ID unavailable")
    s.pid, s.nick = tostring(pid), MPConfig.getNickname()
    s.replies = {}
    ctx.listen("cnr_panelState", function(data)
      s.panel = data
      if s.approved and not exclusive(s) then
        if s.case then reject(s.case, "exclusive staging was lost") end
      else
        updateOwnership(s)
      end
    end)
    ctx.listen("cnr_panelReply", function(data)
      if data.id then s.replies[data.id] = data end
      local case = s.case
      if case and (case.starting or case.owned) and not data.id and data.tone == "warn" then
        reject(case, tostring(data.text or "Practice start refused"))
      end
    end)
    ctx.listen("cnr_roundEnd", function()
      local case = s.case
      if case and not case.stopping and (case.starting or case.owned) then reject(case, "Practice ended") end
    end)
    ctx.listen("cnr_sitOut", function(data) s.sitOut = data.on end)
    ctx.listen("cnr_myColor", function(data) s.colourReply = data end)
    ctx.listen("cnr_roundSetup", function(data)
      local case = s.case
      if not case or not case.starting or case.setup then
        s.revoked = true
        if case then reject(case, "received an unexpected round setup") end
      elseif data.practice ~= true or data.role ~= "runner" or data.phase ~= "prep"
          or tostring(data.runnerId) ~= s.pid or (data.evolving == true) ~= case.evolving then
        reject(case, "round setup does not match the requested Practice")
      else
        case.setup, case.keys = data, nil
        updateOwnership(s)
      end
    end)
    ctx.listen("cnr_roundCars", function(data)
      local case = s.case
      if case and case.setup then case.keys = data.keys end
    end)
    ctx.listen("cnr_paint", function(data)
      local case = s.observing
      if case and case.name == "repaint" and data.color and data.color.hex == s.testColour then
        case.actionSeen = true
        record(ctx, case, "received cnr_paint")
      end
    end)
    ctx.listen("cnr_rebuild", function(data)
      local case = s.observing
      if case and case.name == "rebuild" and type(data.rebuild) == "number" then
        case.actionSeen, case.rebuild = true, data.rebuild
        case.sendAttempted = false
        record(ctx, case, "received cnr_rebuild rebuild=" .. data.rebuild)
      end
    end)
    s.openedPanel = not require("copsAndRobbers/apps").isOpen("panel")
    ctx.send("cnr_panel", {action = "open"})
  end, function(ctx)
    local s = ctx.state
    if not s.panel then return end
    assert(singleHost(s, s.panel) and idle(s.panel) and onStagedServer(s),
      "cnr_28 requires the host alone on the confirmed test port with no active or scheduled round and auto-next disabled")
    s.approved = true
    s.originalMode = assert(s.panel.settings.carMode, "host car mode unavailable")
    s.originalColour = savedColour()
    s.testColour = s.originalColour == "#d126fe" and "#19c5fa" or "#d126fe"
    attach(ctx)
    return true
  end, true)

  add("Join Practice roster", 15, "Make sure the host plays as the Practice runner.", function(ctx)
    local s = ctx.state
    requireIdle(s)
    s.changedSitOut = require("copsAndRobbers/hudfeed").sittingOut()
    if s.changedSitOut then copsAndRobbers.ui({action = "sitOut", on = false}) end
  end, function(ctx)
    return not ctx.state.changedSitOut or ctx.state.sitOut == false
  end, true)

  local function leg(name, mode)
    local id = "cnr28-" .. name
    add(name .. " / select car mode", 15, "Select " .. mode .. " cars and wait for the host settings readback.", function(ctx)
      local s = ctx.state
      requireIdle(s)
      local case = {name = name, evolving = mode == "evolving", rows = {}, destroyed = 0}
      s.case = case
      if mode == "evolving" and not s.panel.build then
        case.unavailable = "an existing evolving build is required"
      elseif s.panel.settings.carMode ~= mode then
        s.changedMode, case.setting = true, true
        setMode(ctx, mode, id)
      end
    end, function(ctx)
      local s = ctx.state
      if s.case.unavailable or not s.case.setting then return true end
      local reply = s.replies[id]
      if not reply then return end
      assert(reply.ok == true, tostring(reply.text))
      return s.panel.settings.carMode == mode
    end, true)

    add(name .. " / acknowledged prep car", 90, "Start a fresh Practice round and wait for the server to publish the seated runner's car.", function(ctx)
      local s = ctx.state
      if s.case.unavailable then return end
      requireIdle(s)
      s.case.starting = true
      command(ctx, "test runner")
    end, function(ctx)
      local s = ctx.state
      local case, p = s.case, s.panel
      if case.unavailable then return true end
      assert(not case.conflict, case.conflict)
      if not case.owned or not case.keys or p.phase ~= "prep" then return end
      local car = seat(s.pid)
      if not car then return end
      for _, key in ipairs(case.keys) do
        if key == car.key then
          case.before = car
          record(ctx, case, "initial server registration host=" .. tostring(s.nick) .. " " .. describe(car))
          return true
        end
      end
    end)

    add(name .. " / observe replacement", 12, "Trigger " .. name .. " in prep and record vehicle destruction and placement traffic for ten seconds.", function(ctx)
      local s = ctx.state
      local case, p, current = s.case, s.panel, seat(s.pid)
      if case.unavailable or not case.before then return end
      if not exclusive(s) or not canStop(s) or p.phase ~= "prep" or not current or current.id ~= case.before.id or current.key ~= case.before.key then
        case.unavailable = "the acknowledged prep car changed before the action"
        return
      end
      s.observing = case
      record(ctx, case, "action started " .. describe(case.before))
      if name == "repaint" then
        s.colourReply, s.changedColour = nil, true
        copsAndRobbers.ui({action = "color", hex = s.testColour})
      else
        copsAndRobbers.ui({action = "apply"})
      end
    end, function(ctx)
      local s = ctx.state
      local case = s.case
      if s.observing ~= case then
        flush(ctx, case)
        ctx.skip(name, case.unavailable or "no acknowledged car in prep")
        return true
      end
      if ctx.elapsed() < OBSERVATION_SECONDS then return end
      local colourOK = name ~= "repaint" or s.colourReply and not s.colourReply.error and s.colourReply.hex == s.testColour
      local detail = "after " .. describe(seat(s.pid)) .. ", destruction callbacks for initial ID=" .. case.destroyed
      record(ctx, case, detail)
      s.observing = nil
      flush(ctx, case)
      ctx.check(name, case.sendAttempted == true and colourOK == true and not case.conflict,
        detail .. (case.sendAttempted and ", matching placement send attempted, confirm acknowledgement in server log"
          or ", no matching placement send attempt observed")
          .. (case.conflict and ", " .. case.conflict or "")
          .. (colourOK and "" or ", colour save unconfirmed"))
      return true
    end)

    add(name .. " / stop practice", 25, "Refresh host state before stopping the confirmed Practice and wait for idle.", function(ctx)
      local s = ctx.state
      assert(not s.case.conflict, s.case.conflict)
      assert(exclusive(s), "exclusive staging was lost")
      if not canStop(s) then
        assert(not s.case.starting and idle(s.panel), "no owned Practice to stop")
        return
      end
      s.case.stopCheck = s.panel
      ctx.send("cnr_panel", {action = "open"})
    end, function(ctx)
      local s = ctx.state
      local case = s.case
      assert(exclusive(s), "exclusive staging was lost")
      assert(not case.conflict, case.conflict)
      if not case.stopCheck then return true end
      if s.panel == case.stopCheck then return end
      if case.stopping then
        if idle(s.panel) then
          case.owned, case.stopCheck, case.stopping = nil, nil, nil
          return true
        end
        assert(samePractice(s), "another round replaced Practice while stopping")
        return
      end
      assert(canStop(s), case.conflict or "no owned Practice to stop")
      case.stopping, case.stopCheck = true, s.panel
      command(ctx, "stop")
    end, true)
  end

  leg("repaint", "random")
  add("Restore saved colour", 15, "Restore the original saved colour while idle and wait for server confirmation.", function(ctx)
    if ctx.state.changedColour then
      requireIdle(ctx.state)
      ctx.state.colourReply = nil
      restoreColour(ctx)
    end
  end, function(ctx)
    local s = ctx.state
    if not s.changedColour then return true end
    local reply = s.colourReply
    if not reply then return end
    assert(not reply.error, tostring(reply.error))
    if (reply.hex or "") == s.originalColour then
      s.changedColour = nil
      return true
    end
  end, true)
  leg("rebuild", "evolving")

  add("Restore host car mode", 15, "Restore the original host car mode and wait for the settings readback.", function(ctx)
    local s = ctx.state
    if s.changedMode then
      requireIdle(s)
      setMode(ctx, s.originalMode, "cnr28-restore-mode")
    end
  end, function(ctx)
    local s = ctx.state
    if not s.changedMode then return true end
    local reply = s.replies["cnr28-restore-mode"]
    if not reply then return end
    assert(reply.ok == true, tostring(reply.text))
    if s.panel.settings.carMode == s.originalMode then
      s.changedMode = nil
      return true
    end
  end, true)
  add("Restore Practice roster", 15, "Restore the host's original sit-out setting and wait for server confirmation.", function(ctx)
    if ctx.state.changedSitOut then
      requireIdle(ctx.state)
      copsAndRobbers.ui({action = "sitOut", on = true})
    end
  end, function(ctx)
    local s = ctx.state
    if not s.changedSitOut or s.sitOut == true then
      s.changedSitOut = nil
      return true
    end
  end, true)
  return steps
end
