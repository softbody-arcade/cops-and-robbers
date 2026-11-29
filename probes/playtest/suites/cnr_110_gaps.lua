local PRESS_SECONDS = 5
local BASELINE_SECONDS = 5
local PATCH_SECONDS = 25
local HOLD_SECONDS = 8
local AFTER_SECONDS = 2
local END_READ_SECONDS = 5
local END_SECONDS = 40

local EXPRESSIONS = {signal = "electrics.values.lightbar or 0", orig = "cnrOrig ~= nil"}

local LIGHT_BAR_UNMET = "light-bar keys locked for the runner (main:325) and forced off (main:879-880)"

local function client()
  return rawget(_G, "CNR_110_CLIENT") == "second" and "second" or "first"
end

local function gap(ctx)
  local s = ctx.state
  if not s.gap then
    s.gap = {restore = {}, reads = {}, changed = {}, c1 = {}, c3a = {}, c4 = {}, normal = {}, watch = {}}
  end
  return s.gap
end

local function say(ctx, text)
  if ctx.say then ctx.say(text) end
end

local function command(ctx, text)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function phase(ctx)
  local panel = ctx.state.panel
  return panel and panel.phase
end

local function seatedId()
  local veh = be:getPlayerVehicle(0)
  return veh and veh:getID() or nil
end

local function exists(id)
  return id ~= nil and be:getObjectByID(id) ~= nil
end

local function isOwn(id)
  local mp = MPVehicleGE
  if id and mp and mp.isOwn then return mp.isOwn(id) == true end
  return false
end

local function request(ctx, id, key, what)
  local g = gap(ctx)
  g.reads[key] = nil
  local veh = be:getObjectByID(id)
  if not veh then
    g.reads[key] = {id = id, gone = true}
    return
  end
  veh:queueLuaCommand("obj:queueGameEngineLua('cnr110Reply(' .. obj:getID() .. ', \"" .. key .. "\", ' .. tostring(" ..
    EXPRESSIONS[what] .. ") .. ')')")
end

local function reading(ctx, key, id)
  local r = gap(ctx).reads[key]
  if not r then return nil end
  if r.gone or r.id ~= id then return {unusable = true} end
  return r
end

local function addRestore(g, what, fn)
  g.restore[#g.restore + 1] = {what = what, fn = fn}
end

local function cleanup(ctx)
  local g = ctx.state.gap
  if not g then return end
  local function undo(what, fn)
    local ok, err = pcall(fn)
    if not ok then ctx.fail("cleanup " .. what, tostring(err)) end
  end
  if g.round then
    g.round = nil
    undo("round", function() command(ctx, "stop") end)
  end
  for i = #g.restore, 1, -1 do
    local entry = g.restore[i]
    g.restore[i] = nil
    undo(entry.what, entry.fn)
  end
  if g.saved and next(g.changed) then
    local values = {}
    for key in pairs(g.changed) do values[key] = g.saved[key] end
    g.changed = {}
    undo("host settings", function()
      ctx.send("cnr_panel", {action = "settings", id = "gaps-cleanup", values = values})
    end)
  end
  if g.panelOpen then
    g.panelOpen = nil
    undo("panel", function() ctx.send("cnr_panel", {action = "close"}) end)
  end
end

local function ownCount()
  local mp = MPVehicleGE
  local map = mp and mp.getOwnMap and mp.getOwnMap() or {}
  local n = 0
  for _ in pairs(map) do n = n + 1 end
  return n
end

local function roundCarOf(id)
  if id == nil then return nil, false end
  local ok, owner, current = pcall(function()
    for key, vehicle in pairs(MPVehicleGE.getVehicles()) do
      if tonumber(vehicle.gameVehicleID) == id then
        local who = tostring(key):match("^(%d+)%-")
        return who, who ~= nil and require("copsAndRobbers/traffic").roundCarOwners()[who] == key
      end
    end
    return nil, false
  end)
  if not ok then return nil, false end
  return owner, current == true
end

local function myPid()
  local ok, pid = pcall(function() return MPConfig.getPlayerServerID() end)
  return ok and pid ~= nil and tostring(pid) or nil
end

local function registeredCar(pid)
  if pid == nil then return nil end
  local ok, id = pcall(function()
    local key = require("copsAndRobbers/traffic").roundCarOwners()[pid]
    local vehicle = key and MPVehicleGE.getVehicles()[key]
    return vehicle and tonumber(vehicle.gameVehicleID) or nil
  end)
  return ok and id or nil
end

local function sample(ctx)
  local id = seatedId()
  local owner, current = roundCarOf(id)
  local spectator = require("copsAndRobbers/spectator")
  return {
    id = id, own = isOwn(id), free = commands and commands.isFreeCamera and commands.isFreeCamera() == true or false,
    spot = spectator.spot() ~= nil, owner = owner, round = current, t = ctx.t,
  }
end

local function inRunnerCar(s, runnerId)
  return s ~= nil and runnerId ~= nil and s.id ~= nil and not s.own and not s.free and s.round == true and
    s.owner == tostring(runnerId)
end

local function describeSeat(s)
  return string.format("seated %s, own %s, free camera %s", tostring(s.id), tostring(s.own), tostring(s.free))
end

local function pairCleanup(g, ctx)
  local events = g.watch and g.watch.events
  if not events then return end
  for _, event in ipairs(events) do
    if event.at == ctx.t and not event.cleanup then
      for _, record in ipairs(g.cleanups or {}) do
        if record.at == ctx.t and not record.claimed then
          record.claimed, event.cleanup = true, record
          break
        end
      end
    end
  end
end

local function findRepick(w)
  for i, event in ipairs(w.events or {}) do
    if i > 1 and event.phase == "prep" and event.cleanup and inRunnerCar(event.cleanup.seat, event.runnerId) then
      return event
    end
  end
end

local function onSide(side, step)
  local enter, poll, timedOut = step.enter, step.poll, step.onTimeout
  local function other() return client() ~= side end
  step.enter = function(ctx)
    if other() then return end
    if enter then return enter(ctx) end
  end
  step.poll = function(ctx)
    if other() or not poll then return true end
    return poll(ctx)
  end
  step.onTimeout = function(ctx)
    if other() then return end
    if timedOut then timedOut(ctx) end
  end
end

return function(helpers)
  local steps = {cleanup = cleanup}

  local function add(side, step, description)
    step.side, step.description = side, description
    if side then onSide(side, step) end
    steps[#steps + 1] = step
    return step
  end
  local function act(side, name, description, fn)
    return add(side, helpers.action(name, fn), description)
  end
  local function poll(side, name, timeout, description, fn, enter, onDeadline, deadlineFirst)
    local function body(ctx)
      if deadlineFirst and onDeadline and ctx.elapsed() >= timeout then
        onDeadline(ctx)
        return true
      end
      local done = fn(ctx)
      if done then return done end
      if onDeadline and ctx.elapsed() >= timeout then
        onDeadline(ctx)
        return true
      end
    end
    return add(side, {name = name, timeout = timeout, poll = body, enter = enter}, description)
  end

  local function settingsStep(name, description, valuesFn)
    local sent = false
    local id = "gaps-" .. name
    poll("first", name, 30, description, function(ctx)
      local g = gap(ctx)
      if not sent then
        if phase(ctx) ~= "idle" then return end
        local values = valuesFn(g.saved)
        for key in pairs(values) do
          if g.saved[key] == nil then
            ctx.fail(name, "missing original " .. key)
            return "abort"
          end
          g.changed[key] = true
        end
        ctx.send("cnr_panel", {action = "settings", id = id, values = values})
        sent = true
      end
      local r = ctx.state.replies[id]
      if not r then return end
      if r.ok ~= true then
        ctx.fail(name, tostring(r.text))
        return "abort"
      end
      ctx.pass(name, tostring(r.text or "accepted"))
      return true
    end, function() sent = false end)
  end

  local function practiceStep(name, description, role, key, ready, sameCarOk)
    local sent = false
    poll("first", name, 90, description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      if ready and not ready(g) then return true end
      if not sent then
        if phase(ctx) ~= "idle" then return end
        g.lobbyId = seatedId()
        g.round = true
        g.activeKey = key
        command(ctx, "test " .. role)
        sent = true
        return
      end
      local p = phase(ctx)
      local id = seatedId()
      if (p == "prep" or p == "ready") and id and (sameCarOk or id ~= g.lobbyId) then
        c.car = id
        return true
      end
    end, function() sent = false end, function(ctx)
      gap(ctx)[key].unplaced = true
      ctx.note(name .. ": the round car was not placed within 90 seconds")
    end)
  end

  local function goStep(name, description, key, settle)
    local sent, since = false, nil
    poll("first", name, 60 + (settle or 0), description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      if not g.round or c.unplaced then return true end
      local p, panel = phase(ctx), ctx.state.panel
      if (p == "prep" or p == "ready") and panel.can and panel.can.go and not panel.goBlocked and not sent then
        command(ctx, "go")
        sent = true
      end
      if p == "running" then
        since = since or ctx.t
        if ctx.t - since >= (settle or 0) then
          c.running, c.ran = seatedId(), true
          if c.running then c.runningAlive = exists(c.running) end
          return true
        end
      end
    end, function() sent, since = false, nil end)
  end

  local function endStep(label, description, key, after)
    local sent, idleAt = false, nil
    poll("first", label .. " / end round", END_SECONDS, description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      local p = phase(ctx)
      if p == nil then return end
      if p ~= "idle" then
        if not sent then
          if p == "running" then
            command(ctx, "end")
            sent = true
          elseif not c.ran then
            command(ctx, "stop")
            sent = true
          end
        end
        return
      end
      if not idleAt then
        idleAt = ctx.t
        g.round = nil
        c.endAt = c.endAt or ctx.t
        c.ended = c.ran == true
      end
      if after and c.ended then
        if after(ctx, g) == true then return true end
        if ctx.t - idleAt >= END_READ_SECONDS or ctx.elapsed() >= END_SECONDS then
          c.endReadMissing = true
          return true
        end
        return
      end
      return true
    end, function(ctx)
      sent, idleAt = false, nil
      local g = gap(ctx)
      local c = g[key]
      g.endKey = key
      c.seq, c.roundEndSeq, c.idleSeq, c.endSeat, c.endAfterIdle = 0, nil, nil, nil, nil
      ctx.listen("cnr_roundEnd", function()
        if g.endKey ~= key or c.roundEndSeq then return end
        c.seq = c.seq + 1
        c.roundEndSeq, c.endSeat, c.endAfterIdle = c.seq, seatedId(), c.idleSeq ~= nil
      end)
      ctx.listen("cnr_panelState", function(data)
        if g.endKey ~= key or c.idleSeq or type(data) ~= "table" or data.phase ~= "idle" then return end
        c.seq = c.seq + 1
        c.idleSeq = c.seq
      end)
    end)
  end

  act(nil, "setup / client", "Reading which client this is and installing the reply hook for vehicle queries.", function(ctx)
    local g = gap(ctx)
    ctx.note("gap suite running on the " .. client() .. " client")
    local original = rawget(_G, "cnr110Reply")
    _G.cnr110Reply = function(id, key, value)
      g.reads[key] = {id = id, value = value, at = ctx.t}
    end
    addRestore(g, "reply hook", function() _G.cnr110Reply = original end)
  end)

  poll("first", "setup / panel", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.", function(ctx)
    local s = ctx.state
    if not s.panel then return end
    if s.panel.phase ~= "idle" then
      ctx.fail("preflight", "stop the round first (phase " .. tostring(s.panel.phase) .. ")")
      return "abort"
    end
    gap(ctx).saved = s.panel.settings
    ctx.pass("preflight", "idle, host settings read")
    return true
  end, function(ctx)
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    local s, g = ctx.state, gap(ctx)
    s.replies = {}
    ctx.listen("cnr_panelState", function(data) s.panel = data end)
    ctx.listen("cnr_panelReply", function(data) if data.id then s.replies[data.id] = data end end)
    g.panelOpen = true
    ctx.send("cnr_panel", {action = "open"})
  end)

  settingsStep("setup / settings", "Saving host settings for the gap checks and waiting up to 30 seconds for confirmation.", function(saved)
    return {catchHoldSeconds = 3600, runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0,
      carMode = saved.carMode == "evolving" and "random" or nil}
  end)

  act("second", "check 3b / record removeTraffic targets", "Recording each cleanup that traffic.removeOwn runs: the seat, the own cars and every gameplay_traffic.removeTraffic target it makes.", function(ctx)
    local g = gap(ctx)
    local traffic = gameplay_traffic
    local originalRemove = traffic.removeTraffic
    local module = require("copsAndRobbers/traffic")
    local originalOwn = module.removeOwn
    local current
    g.removeCalls, g.cleanups = {}, {}
    traffic.removeTraffic = function(id, ...)
      local own
      local mp = MPVehicleGE
      if mp and mp.isOwn then own = mp.isOwn(id) == true end
      local call = {id = id, own = own, at = ctx.t}
      g.removeCalls[#g.removeCalls + 1] = call
      if current then current.calls[#current.calls + 1] = call end
      return originalRemove(id, ...)
    end
    module.removeOwn = function(...)
      local record = {at = ctx.t, seat = sample(ctx), own = ownCount(), parked = require("copsAndRobbers/spectator").parked(), calls = {}}
      g.cleanups[#g.cleanups + 1] = record
      pairCleanup(g, ctx)
      local previous = current
      current = record
      local ok, err = pcall(originalOwn, ...)
      current = previous
      if not ok then error(err, 0) end
    end
    addRestore(g, "removeTraffic", function() traffic.removeTraffic = originalRemove end)
    addRestore(g, "removeOwn", function() module.removeOwn = originalOwn end)
  end)

  poll("first", "round / start", 120, "Starting a normal round with you as the runner and waiting up to two minutes for preparation. The second client must be a participant.", function(ctx)
    local g = gap(ctx)
    if not g.roundSent then
      if phase(ctx) ~= "idle" then return end
      g.round = true
      g.roundSent = true
      command(ctx, "start " .. MPConfig.getNickname())
      return
    end
    local p = phase(ctx)
    if p == "prep" or p == "ready" then
      g.normalRound = true
      g.normalFrom = seatedId()
      ctx.pass("normal round start", "phase " .. p)
      say(ctx, "Second client: rejoin as a late joiner, run its console line, and cycle to the runner's car")
      return true
    end
  end, function(ctx) gap(ctx).roundSent = false end, function(ctx)
    gap(ctx).normal.unplaced = true
    ctx.note("check 2 and 3b inconclusive: the normal round did not reach preparation (it needs the second client as a participant)")
  end)

  poll("second", "check 2 / watch the round", 900, "Cycle to the runner's car as a late joiner and stay seated there until the round ends. Start this suite before rejoining so the spectator entry is observed. This client samples its seat every frame.", function(ctx)
    local g = gap(ctx)
    local w = g.watch
    w.cur = sample(ctx)
    w.sampledTo = ctx.t
    for _, call in ipairs(g.removeCalls or {}) do
      if call.own ~= true and call.exists2 == nil and ctx.t - call.at >= AFTER_SECONDS then
        call.exists2 = exists(call.id)
      end
    end
    if w.endAt and not w.after and ctx.t > w.endAt then w.after = w.cur end
    if not w.after then return end
    for _, call in ipairs(g.removeCalls or {}) do
      if call.own ~= true and call.exists2 == nil then return end
    end
    return true
  end, function(ctx)
    local g = gap(ctx)
    local w = {events = {}}
    g.watch = w
    local start = sample(ctx)
    w.entryMissed = require("copsAndRobbers/spectator").parked() or (start.id ~= nil and not start.own)
    ctx.listen("cnr_spectate", function(data)
      local d = data
      if type(d) == "string" and jsonDecode then d = jsonDecode(d) end
      d = type(d) == "table" and d or {}
      w.events[#w.events + 1] = {at = ctx.t, phase = d.phase, runnerId = d.runnerId}
      if d.runnerId ~= nil then w.runnerId = d.runnerId end
      pairCleanup(g, ctx)
    end)
    ctx.listen("cnr_roundEnd", function()
      if w.endAt then return end
      w.endAt = ctx.t
      w.beforeEnd = sample(ctx)
    end)
    say(ctx, "Rejoin now and cycle to the runner's car, then stay in it")
  end, function(ctx)
    gap(ctx).watch.timedOut = true
    ctx.note("check 2 and 3b inconclusive: the round end was not observed on this client within 15 minutes")
  end)

  poll("first", "check 3b / New car", 600, "When the second client watches your round car as a late joiner, press New car in the host panel, then press it a second time once the second client has cycled into your new car. Only a completed New car (the panel leaves preparation and returns to it) counts. The suite waits up to ten minutes.", function(ctx)
    if not gap(ctx).normalRound then return true end
    if (gap(ctx).repicks or 0) >= 2 then return true end
  end, function(ctx)
    local g = gap(ctx)
    g.repicks, g.leftPrep, g.sawPrep = 0, false, false
    if not g.normalRound then return end
    ctx.listen("cnr_panelState", function(data)
      local p = type(data) == "table" and data.phase or nil
      if p == nil then return end
      if p == "prep" or p == "ready" then
        if g.leftPrep then
          g.leftPrep = false
          g.repicks = g.repicks + 1
          ctx.note("check 3b: New car " .. g.repicks .. " completed (the panel left preparation and returned)")
        end
        g.sawPrep = true
      elseif g.sawPrep and p ~= "idle" and p ~= "countdown" and p ~= "headstart" and p ~= "running" then
        g.leftPrep = true
      end
    end)
    say(ctx, "Press New car once the second client watches your car, then once more after it cycled into the new car")
  end, function(ctx)
    ctx.note("check 3b inconclusive on this client: New car was not completed twice within ten minutes")
  end)

  goStep("round / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "normal")
  poll("first", "round / hold", HOLD_SECONDS + 10, "Holding the round for a few seconds so the second client samples its seat before the end.", function(ctx)
    if not gap(ctx).normal.ran then return true end
    return ctx.elapsed() >= HOLD_SECONDS
  end)
  endStep("round", "Ending the round and waiting up to 40 seconds for the server to return to idle.", "normal")

  act("second", "check 2 / observe", "Checking where the late joiner sits after the round.", function(ctx)
    local w = gap(ctx).watch
    local reasons = {}
    local first = (w.events or {})[1]
    if not first then
      reasons[#reasons + 1] = "no cnr_spectate was seen, so spectator entry is unobserved"
    elseif w.entryMissed then
      reasons[#reasons + 1] = "this client was already spectating when the suite started, so the spectator entry was missed"
    elseif not first.cleanup then
      reasons[#reasons + 1] = "the own-car map at spectator entry was not captured by a traffic.removeOwn call"
    elseif first.cleanup.parked then
      reasons[#reasons + 1] = "a parked-car record existed before the first spectator entry"
    elseif first.cleanup.own ~= 0 then
      reasons[#reasons + 1] = "getOwnMap() held " .. tostring(first.cleanup.own) .. " car(s) at spectator entry, so the late joiner has a car to park"
    end
    if not findRepick(w) then
      reasons[#reasons + 1] = "no New car re-pick was confirmed (a cnr_spectate in phase prep after the entry, with the seat in the runner's current car when traffic.removeOwn ran)"
    end
    if not (w.endAt and w.after and w.beforeEnd) then
      reasons[#reasons + 1] = "the round end was not observed on this client"
    else
      local before = w.beforeEnd
      if before.spot then
        reasons[#reasons + 1] = "spectator.spot() was set at the round end event, so a parked car would re-seat the player"
      end
      if not inRunnerCar(before, w.runnerId) then
        reasons[#reasons + 1] = "the seat at the round end event was not the runner's current round car (" .. describeSeat(before) ..
          ", runner " .. tostring(w.runnerId) .. ", owner " .. tostring(before.owner) .. ", current round car " .. tostring(before.round) .. ")"
      end
    end
    if #reasons > 0 then
      ctx.note("check 2 inconclusive: " .. table.concat(reasons, "; "))
      return
    end
    local before, after = w.beforeEnd, w.after
    local seatedElsewhere = after.id ~= nil and not after.own and not after.free
    ctx.check("check 2 seat after the round", not seatedElsewhere,
      "precondition: no own car at the observed entry, re-pick confirmed, no parked car, seated in runner's current car " .. before.id ..
      " at the round end event; observation at the first sample after the round end: " .. describeSeat(after))
  end)

  act("second", "check 3b / observe", "Checking whether removeTraffic was called on another player's car.", function(ctx)
    local w = gap(ctx).watch
    local repick = findRepick(w)
    if not repick then
      ctx.note("check 3b inconclusive: no confirmed New car re-pick (a cnr_spectate in phase prep after the entry, with the seat in the runner's current car when traffic.removeOwn ran)")
      return
    end
    local cleanup = repick.cleanup
    local targets, nonOwn, unknown = {}, {}, false
    for _, call in ipairs(cleanup.calls) do
      targets[#targets + 1] = tostring(call.id) .. " own=" .. tostring(call.own)
      if call.own == nil then unknown = true elseif call.own == false then nonOwn[#nonOwn + 1] = call end
    end
    if unknown then
      ctx.note("check 3b inconclusive: MPVehicleGE.isOwn was unavailable when removeTraffic ran")
      return
    end
    local survivors = {}
    for _, call in ipairs(nonOwn) do survivors[#survivors + 1] = tostring(call.id) .. " exists " .. AFTER_SECONDS .. " s later=" .. tostring(call.exists2) end
    ctx.check("check 3b removeTraffic targets", #nonOwn == 0,
      "precondition: re-pick confirmed while seated in runner's car " .. tostring(cleanup.seat.id) .. " when traffic.removeOwn ran; observation, removals made by that call: " ..
      (#targets > 0 and table.concat(targets, ", ") or "no removeTraffic call") ..
      (#nonOwn > 0 and "; another player's car was targeted (" .. table.concat(survivors, ", ") .. ")" or ""))
  end)

  practiceStep("check 1 / practice as runner", "Starting a runner practice and waiting up to 90 seconds for your placed round car.", "runner", "c1")
  goStep("check 1 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c1")

  poll("first", "check 1 / baseline", BASELINE_SECONDS, "Reading the light-bar signal on your placed car before asking you to press anything; it must be 0.", function(ctx)
    local g = gap(ctx)
    local c = g.c1
    if not c.car or not c.ran then return true end
    local r = reading(ctx, "base", c.car)
    if r and not r.unusable and tonumber(r.value) then
      if tonumber(r.value) == 0 then
        c.baseline = 0
      else
        c.unmet = "the signal already read " .. tostring(r.value) .. " on car " .. c.car .. " before the key was pressed"
      end
      return true
    end
    if ctx.t >= (c.nextAt or 0) then
      c.nextAt = ctx.t + 0.5
      request(ctx, c.car, "base", "signal")
    end
  end, function(ctx)
    gap(ctx).c1.nextAt = nil
  end, function(ctx)
    gap(ctx).c1.unmet = "no baseline reading arrived from car " .. tostring(gap(ctx).c1.car)
  end)

  poll("first", "check 1 / press the light-bar key", PRESS_SECONDS, "Press your own light-bar key now. You have five seconds.", function(ctx)
    local g = gap(ctx)
    local c = g.c1
    if c.baseline ~= 0 then return true end
    local r = reading(ctx, "press", c.car)
    if r and not r.unusable and tonumber(r.value) and r.at - c.pressAt < PRESS_SECONDS then
      c.lastSignal = r.value
      if tonumber(r.value) > 0 then
        c.met = true
        ctx.note("check 1 precondition met: signal " .. tostring(r.value) .. " on car " .. c.car .. " after a baseline of 0")
        return true
      end
    end
    if ctx.t >= (c.nextAt or 0) then
      c.nextAt = ctx.t + 0.5
      request(ctx, c.car, "press", "signal")
    end
  end, function(ctx)
    local c = gap(ctx).c1
    c.nextAt, c.pressAt = nil, ctx.t
    if c.baseline == 0 then say(ctx, "Press your light-bar key now") end
  end, function(ctx)
    local c = gap(ctx).c1
    c.unmet = LIGHT_BAR_UNMET .. (c.lastSignal and "; last signal " .. tostring(c.lastSignal) or "")
  end, true)

  endStep("check 1", "Ending the round and reading the light-bar signal on the same car.", "c1", function(ctx, g)
    local c = g.c1
    if not c.met then return true end
    if not c.asked then
      c.asked = true
      request(ctx, c.car, "c1end", "signal")
    end
    local r = reading(ctx, "c1end", c.car)
    if not r then return end
    c.atEnd = r.unusable and "unreadable" or tonumber(r.value)
    return true
  end)

  poll("first", "check 1 / observe", 20, "Reading the light-bar signal again two seconds after the round ended.", function(ctx)
    local g = gap(ctx)
    local c = g.c1
    if not c.met then
      ctx.note("check 1 inconclusive: " .. (c.unmet or LIGHT_BAR_UNMET))
      return true
    end
    if not c.ended then
      ctx.note("check 1 inconclusive: the round end was not confirmed")
      return true
    end
    if type(c.atEnd) ~= "number" then
      ctx.note("check 1 inconclusive: the round car " .. tostring(c.car) .. " gave no reading at round end")
      return true
    end
    if ctx.t - (c.endAt or ctx.t) < AFTER_SECONDS then return end
    if not c.askedLate then
      c.askedLate = true
      request(ctx, c.car, "c1late", "signal")
    end
    local r = reading(ctx, "c1late", c.car)
    if not r then return end
    if r.unusable then
      ctx.note("check 1 inconclusive: the round car " .. tostring(c.car) .. " is gone or answered for another car " .. AFTER_SECONDS .. " s after round end")
      return true
    end
    ctx.check("check 1 light bar after the round", c.atEnd == 0 and tonumber(r.value) == 0,
      "precondition: signal 0 then above 0 on car " .. c.car .. " within " .. PRESS_SECONDS .. " s; observation: signal " ..
      tostring(c.atEnd) .. " at round end, " .. tostring(r.value) .. " " .. AFTER_SECONDS .. " s later")
    return true
  end, nil, function(ctx)
    ctx.note("check 1 inconclusive: no reply from the round car after round end")
  end)

  act("first", "check 3a / record traffic start and stop", "Recording when traffic starts and stops on this client and which car is registered as your round car at that moment.", function(ctx)
    local g = gap(ctx)
    local module = require("copsAndRobbers/traffic")
    local originalStart, originalStop = module.start, module.stop
    module.start = function(...)
      if g.activeKey == "c3a" and not g.c3a.trafficStart then
        local lobby = g.c3a.lobbyCar
        g.c3a.trafficStart = {at = ctx.t, registered = registeredCar(myPid()), seat = seatedId(), existed = exists(lobby)}
      end
      return originalStart(...)
    end
    module.stop = function(...)
      if g.activeKey == "c3a" and g.c3a.trafficStart and not g.c3a.trafficStop then
        g.c3a.trafficStop = {at = ctx.t}
      end
      return originalStop(...)
    end
    addRestore(g, "traffic start", function() module.start = originalStart end)
    addRestore(g, "traffic stop", function() module.stop = originalStop end)
  end)

  settingsStep("check 3a / traffic settings", "Saving the traffic setting for the practice and waiting up to 30 seconds for confirmation.", function()
    return {trafficPerPlayer = 3}
  end)

  poll("first", "check 3a / switch into a traffic car", 120, "Turn on lobby traffic switching in the game settings yourself, then switch into a traffic car. The suite waits up to two minutes.", function(ctx)
    local g = gap(ctx)
    local id = seatedId()
    local data = gameplay_traffic.getTrafficData and gameplay_traffic.getTrafficData() or {}
    if id and data[id] and settings.getValue("trafficEnableSwitching") == true then
      g.c3a.lobbyCar = id
      ctx.note("check 3a precondition met: seated in traffic car " .. id .. " with trafficEnableSwitching on")
      return true
    end
  end, function(ctx)
    local g = gap(ctx)
    if g.switchSaved == nil then
      local saved = settings.getValue("trafficEnableSwitching")
      g.switchSaved = {value = saved}
      addRestore(g, "trafficEnableSwitching", function()
        if settings.getValue("trafficEnableSwitching") ~= saved then settings.setValue("trafficEnableSwitching", saved) end
      end)
    end
    say(ctx, "Turn on traffic switching in the settings, then switch into a traffic car")
  end, function(ctx)
    ctx.note("check 3a inconclusive: no lobby traffic car was entered with traffic switching on within two minutes")
  end)

  local function lobbyCar(g) return g.c3a.lobbyCar ~= nil end
  practiceStep("check 3a / practice with traffic", "Starting a cop practice with traffic and waiting up to 90 seconds for preparation.", "cop", "c3a", lobbyCar, true)
  goStep("check 3a / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c3a", 3)
  endStep("check 3a", "Ending the round and noting whether the round car survived traffic start.", "c3a")

  poll("first", "check 3a / observe", 15, "Checking that the round car still exists two seconds after the round ended.", function(ctx)
    local g = gap(ctx)
    local c = g.c3a
    if not c.lobbyCar then
      ctx.note("check 3a inconclusive: no lobby traffic car was entered, so the protection could not be exercised")
      return true
    end
    if not c.ran then
      ctx.note("check 3a inconclusive: the round did not reach the running phase")
      return true
    end
    if c.car ~= c.lobbyCar or c.running ~= c.lobbyCar then
      ctx.note("check 3a inconclusive: the placed round car " .. tostring(c.car) .. " and the running seat " .. tostring(c.running) ..
        " are not both the lobby traffic car " .. c.lobbyCar .. ", so object reuse was not exercised")
      return true
    end
    if not c.trafficStart then
      ctx.note("check 3a inconclusive: traffic start was not observed on this client")
      return true
    end
    if c.trafficStart.registered ~= c.lobbyCar then
      ctx.note("check 3a inconclusive: the round car registered when traffic started was " .. tostring(c.trafficStart.registered) ..
        ", not the lobby traffic car " .. c.lobbyCar)
      return true
    end
    if not c.trafficStop then
      ctx.note("check 3a inconclusive: traffic stop was not observed on this client")
      return true
    end
    if not c.ended then
      ctx.note("check 3a inconclusive: the round end was not confirmed")
      return true
    end
    if ctx.t - (c.endAt or ctx.t) < AFTER_SECONDS then return end
    local alive = exists(c.lobbyCar)
    ctx.check("check 3a round car survives traffic", alive and c.runningAlive == true,
      "precondition: seated in traffic car " .. c.lobbyCar .. " before the round, registered as round car " .. tostring(c.trafficStart.registered) .. " when traffic started and stopped later; observation: exists while traffic ran " ..
      tostring(c.runningAlive) .. ", exists " .. AFTER_SECONDS .. " s after round end " .. tostring(alive))
    return true
  end, nil, function(ctx)
    ctx.note("check 3a inconclusive: the observation did not finish")
  end)

  practiceStep("check 4 / practice as cop", "Starting a cop practice and waiting up to 90 seconds for preparation.", "cop", "c4")
  goStep("check 4 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c4")

  poll("first", "check 4 / patch reading", PATCH_SECONDS, "Waiting for the recovery patch on your car to show up, up to 25 seconds. Do not switch cars yet.", function(ctx)
    local g = gap(ctx)
    local c = g.c4
    if not g.round or not c.ran then return true end
    c.first = c.first or c.running or seatedId()
    local r = reading(ctx, "c4patch", c.first)
    if r and not r.unusable and r.value == true then
      if not isOwn(c.first) then
        c.unmet = "car " .. tostring(c.first) .. " is not an own car"
        return true
      end
      c.patchSeen = true
      ctx.note("check 4 precondition met: cnrOrig set on own car " .. c.first .. " before any seat change")
      return true
    end
    if ctx.t >= (c.nextAt or 0) then
      c.nextAt = ctx.t + 1
      request(ctx, c.first, "c4patch", "orig")
    end
  end, function(ctx) gap(ctx).c4.nextAt = nil end, function(ctx)
    gap(ctx).c4.unmet = "no cnrOrig reading was taken on the first car before the seat change"
  end)

  poll("first", "check 4 / switch cars", 90, "Switch to another car with your own input (for example the vehicle switch key). The suite waits up to 90 seconds.", function(ctx)
    local c = gap(ctx).c4
    if not c.patchSeen then return true end
    local id = seatedId()
    if id and id ~= c.first and exists(c.first) then
      c.switched, c.second = true, id
      ctx.note("check 4 precondition met: seat changed " .. c.first .. " -> " .. id)
      return true
    end
  end, function(ctx)
    if gap(ctx).c4.patchSeen then say(ctx, "Switch to another car") end
  end, function(ctx)
    gap(ctx).c4.unmet = "the seat never changed away from car " .. tostring(gap(ctx).c4.first) .. " (the locks may block the switch)"
  end)

  endStep("check 4", "Ending the round.", "c4")

  poll("first", "check 4 / observe", 15, "Reading the recovery patch and the light-bar signal on the first car after the round.", function(ctx)
    local g = gap(ctx)
    local c = g.c4
    local reasons = {}
    if not c.patchSeen then reasons[#reasons + 1] = c.unmet or "no cnrOrig reading was taken on the first car before the seat change" end
    if not c.switched then reasons[#reasons + 1] = c.unmet or "the seat never changed away from the first car" end
    if not c.ended then reasons[#reasons + 1] = "the round end was not confirmed" end
    if not c.roundEndSeq then
      reasons[#reasons + 1] = "cnr_roundEnd was not received before the panel reported idle, so the seat at cleanup is unknown"
    elseif c.endAfterIdle then
      reasons[#reasons + 1] = "the panel's idle state arrived before cnr_roundEnd, so the order is ambiguous"
    elseif c.switched and (c.endSeat == nil or c.endSeat == c.first) then
      reasons[#reasons + 1] = "the seat at the cnr_roundEnd event was " .. tostring(c.endSeat) .. ", not a different car than " .. tostring(c.first)
    end
    if #reasons > 0 then
      ctx.note("check 4 inconclusive: " .. table.concat(reasons, "; "))
      return true
    end
    if not c.asked then
      c.asked = true
      request(ctx, c.first, "c4orig", "orig")
      request(ctx, c.first, "c4light", "signal")
    end
    local orig, light = reading(ctx, "c4orig", c.first), reading(ctx, "c4light", c.first)
    if not (orig and light) then return end
    if orig.unusable or light.unusable then
      ctx.note("check 4 inconclusive: the first car " .. tostring(c.first) .. " is gone or answered for another car after the round")
      return true
    end
    local detail = "precondition: cnrOrig set on own car " .. c.first .. " before the seat change to " .. tostring(c.second) ..
      ", seated in car " .. tostring(c.endSeat) .. " at the cnr_roundEnd event, before the panel went idle; observation: "
    ctx.check("check 4 recovery patch after the round", orig.value == false, detail .. "cnrOrig ~= nil is " .. tostring(orig.value))
    ctx.check("check 4 light bar after the round", tonumber(light.value) == 0, detail .. "light-bar signal " .. tostring(light.value))
    return true
  end, nil, function(ctx)
    ctx.note("check 4 inconclusive: no reply from the first car after round end")
  end)

  return steps
end
