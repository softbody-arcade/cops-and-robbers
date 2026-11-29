local PRESS_SECONDS = 5
local PATCH_SECONDS = 25
local HOLD_SECONDS = 8
local AFTER_SECONDS = 2

local EXPRESSIONS = {signal = "electrics.values.lightbar or 0", orig = "cnrOrig ~= nil"}

local LIGHT_BAR_UNMET = "light-bar keys locked for the runner (main:325) and forced off (main:879-880)"

local function client()
  return rawget(_G, "CNR_110_CLIENT") == "second" and "second" or "first"
end

local function gap(ctx)
  local s = ctx.state
  if not s.gap then
    s.gap = {restore = {}, reads = {}, changed = {}, c1 = {}, c3a = {}, c4 = {}, watch = {}}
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

local function inRoundCar(id, runnerId)
  if id == nil then return false end
  local ok, found = pcall(function()
    for key, vehicle in pairs(MPVehicleGE.getVehicles()) do
      if tonumber(vehicle.gameVehicleID) == id then
        local owner = tostring(key):match("^(%d+)%-")
        local round = owner and require("copsAndRobbers/traffic").roundCarOwners()[owner]
        return round == key and (runnerId == nil or tostring(runnerId) == owner)
      end
    end
    return false
  end)
  return ok and found == true
end

local function sample(ctx)
  local w = gap(ctx).watch
  local id = seatedId()
  local own = false
  local mp = MPVehicleGE
  if id and mp and mp.isOwn then own = mp.isOwn(id) == true end
  local spectator = require("copsAndRobbers/spectator")
  return {
    id = id, own = own, free = commands and commands.isFreeCamera and commands.isFreeCamera() == true or false,
    spot = spectator.spot() ~= nil, inRound = not own and inRoundCar(id, w.runnerId), t = ctx.t,
  }
end

local function describeSeat(s)
  return string.format("seated %s, own %s, free camera %s", tostring(s.id), tostring(s.own), tostring(s.free))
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
  local function pause(side, name, seconds, description)
    return add(side, helpers.wait(name, seconds), description)
  end
  local function poll(side, name, timeout, description, fn, enter, onTimeout)
    return add(side, {name = name, timeout = timeout, poll = fn, enter = enter, onTimeout = onTimeout}, description)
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

  local function practiceStep(name, description, role, key, ready)
    local sent = false
    poll("first", name, 90, description, function(ctx)
      local g = gap(ctx)
      if ready and not ready(g) then return true end
      if not sent then
        if phase(ctx) ~= "idle" then return end
        g.lobbyId = seatedId()
        g.round = true
        command(ctx, "test " .. role)
        sent = true
        return
      end
      local p = phase(ctx)
      local id = seatedId()
      if (p == "prep" or p == "ready") and id and id ~= g.lobbyId then
        g[key].car = id
        return true
      end
    end, function() sent = false end, function(ctx)
      gap(ctx)[key].unplaced = true
    end)
  end

  local function goStep(name, description, key, settle)
    local sent, since = false, nil
    poll("first", name, 60 + (settle or 0), description, function(ctx)
      local g = gap(ctx)
      if not g.round then return true end
      local p, panel = phase(ctx), ctx.state.panel
      if (p == "prep" or p == "ready") and panel.can and panel.can.go and not panel.goBlocked and not sent then
        command(ctx, "go")
        sent = true
      end
      if p == "running" then
        since = since or ctx.t
        if ctx.t - since >= (settle or 0) then
          g[key].running = seatedId()
          return true
        end
      end
    end, function() sent, since = false, nil end)
  end

  local function endStep(label, description, key, after)
    local sent = false
    poll("first", label .. " / end round", 30, description, function(ctx)
      local g = gap(ctx)
      local p = phase(ctx)
      if not sent and p == "running" then
        command(ctx, "end")
        sent = true
        return
      end
      if p == "idle" then
        g.round = nil
        g[key].endAt = g[key].endAt or ctx.t
        if after then return after(ctx, g) end
        return true
      end
    end, function() sent = false end)
  end

  act(nil, "setup / client", "Reading which client this is and installing the reply hook for vehicle queries.", function(ctx)
    local g = gap(ctx)
    ctx.note("gap suite running on the " .. client() .. " client")
    _G.cnr110Reply = function(id, key, value)
      g.reads[key] = {id = id, value = value}
    end
    addRestore(g, "reply hook", function() _G.cnr110Reply = nil end)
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

  act("second", "check 3b / record removeTraffic targets", "Recording every gameplay_traffic.removeTraffic target with whether it is your own car.", function(ctx)
    local g = gap(ctx)
    local traffic = gameplay_traffic
    local original = traffic.removeTraffic
    g.removeCalls = {}
    traffic.removeTraffic = function(id, ...)
      local own
      local mp = MPVehicleGE
      if mp and mp.isOwn then own = mp.isOwn(id) == true end
      g.removeCalls[#g.removeCalls + 1] = {id = id, own = own, at = ctx.t}
      return original(id, ...)
    end
    addRestore(g, "removeTraffic", function() traffic.removeTraffic = original end)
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
    ctx.note("check 2 and 3b inconclusive: the normal round did not reach preparation (it needs the second client as a participant)")
  end)

  poll("second", "check 2 / watch the round", 900, "Cycle to the runner's car as a late joiner and stay seated there until the round ends. This client samples its seat every frame.", function(ctx)
    local w = gap(ctx).watch
    w.cur = sample(ctx)
    for _, call in ipairs(gap(ctx).removeCalls or {}) do
      if call.own ~= true and call.exists2 == nil and ctx.t - call.at >= AFTER_SECONDS then
        call.exists2 = exists(call.id)
      end
    end
    if w.endAt and not w.after and ctx.t - w.endAt >= AFTER_SECONDS then
      w.after = w.cur
      for _, call in ipairs(gap(ctx).removeCalls or {}) do
        if call.own ~= true and call.exists2 == nil then call.exists2 = exists(call.id) end
      end
      return true
    end
  end, function(ctx)
    local w = {events = {}, ownAtEntry = ownCount()}
    gap(ctx).watch = w
    ctx.listen("cnr_spectate", function(data)
      local d = data
      if type(d) == "string" and jsonDecode then d = jsonDecode(d) end
      d = type(d) == "table" and d or {}
      w.runnerId = d.runnerId or w.runnerId
      local n = ownCount()
      if n > 0 then w.ownSeen = true end
      w.events[#w.events + 1] = {at = ctx.t, before = w.cur, own = n}
    end)
    ctx.listen("cnr_roundEnd", function()
      w.endAt = w.endAt or ctx.t
      w.beforeEnd = w.beforeEnd or w.cur
    end)
    say(ctx, "Cycle to the runner's car and stay in it")
  end, function(ctx)
    gap(ctx).watch.timedOut = true
  end)

  poll("first", "check 3b / New car", 600, "When the second client is watching your round car as a late joiner, press New car in the host panel. The suite waits up to ten minutes for your car to change.", function(ctx)
    local g = gap(ctx)
    if not g.normalRound then return true end
    local id = seatedId()
    if id and id ~= g.normalFrom then
      ctx.note("check 3b: New car pressed, round car " .. tostring(g.normalFrom) .. " -> " .. tostring(id))
      g.reroll = true
      return true
    end
  end, function(ctx)
    if gap(ctx).normalRound then say(ctx, "Press New car once the second client watches your car") end
  end, function(ctx)
    ctx.note("check 3b inconclusive on this client: New car was not pressed within ten minutes")
  end)

  goStep("round / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "normal")
  pause("first", "round / hold", HOLD_SECONDS, "Holding the round for a few seconds so the second client samples its seat before the end.")
  endStep("round", "Ending the round and waiting up to 30 seconds for the server to return to idle.", "normal")

  act("second", "check 2 / observe", "Checking where the late joiner sits after the round.", function(ctx)
    local w = gap(ctx).watch
    if not w.after or not w.beforeEnd then
      ctx.note("check 2 inconclusive: the round end was not observed on this client")
      return
    end
    local before, reasons = w.beforeEnd, {}
    if w.ownAtEntry ~= 0 or w.ownSeen then
      reasons[#reasons + 1] = "getOwnMap() was not empty at spectator entry, so the late joiner has a car to park"
    end
    if before.spot then
      reasons[#reasons + 1] = "spectator.spot() was set before round end, so a parked car would re-seat the player"
    end
    if not (before.id and before.inRound and not before.free) then
      reasons[#reasons + 1] = "the seat before round end was not the runner's current round car (" .. describeSeat(before) ..
        ", in a round car: " .. tostring(before.inRound) .. ")"
    end
    if #reasons > 0 then
      ctx.note("check 2 inconclusive: " .. table.concat(reasons, "; "))
      return
    end
    local after = w.after
    local seatedElsewhere = after.id ~= nil and not after.own and not after.free
    ctx.check("check 2 seat after the round", not seatedElsewhere,
      "precondition: no own car, no parked car, seated in runner's car " .. before.id .. " before the end; observation " ..
      AFTER_SECONDS .. " s after round end: " .. describeSeat(after))
  end)

  act("second", "check 3b / observe", "Checking whether removeTraffic was called on another player's car.", function(ctx)
    local g = gap(ctx)
    local w, repick = g.watch, nil
    for _, event in ipairs(w.events or {}) do
      local b = event.before
      if not repick and b and b.id and b.inRound and not b.free then repick = event end
    end
    if not repick then
      ctx.note("check 3b inconclusive: no cnr_spectate arrived while seated in the runner's car (the late joiner did not cycle to it before New car, or New car was not pressed)")
      return
    end
    local targets, nonOwn, unknown = {}, {}, false
    for _, call in ipairs(g.removeCalls or {}) do
      if call.at >= repick.at then
        targets[#targets + 1] = tostring(call.id) .. " own=" .. tostring(call.own)
        if call.own == nil then unknown = true elseif call.own == false then nonOwn[#nonOwn + 1] = call end
      end
    end
    if unknown then
      ctx.note("check 3b inconclusive: MPVehicleGE.isOwn was unavailable when removeTraffic ran")
      return
    end
    local survivors = {}
    for _, call in ipairs(nonOwn) do survivors[#survivors + 1] = tostring(call.id) .. " exists " .. AFTER_SECONDS .. " s later=" .. tostring(call.exists2) end
    ctx.check("check 3b removeTraffic targets", #nonOwn == 0,
      "precondition: re-pick seen while seated in runner's car " .. tostring(repick.before.id) .. "; observation: " ..
      (#targets > 0 and table.concat(targets, ", ") or "no removeTraffic call") ..
      (#nonOwn > 0 and "; another player's car was targeted (" .. table.concat(survivors, ", ") .. ")" or ""))
  end)

  practiceStep("check 1 / practice as runner", "Starting a runner practice and waiting up to 90 seconds for your placed round car.", "runner", "c1")
  goStep("check 1 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c1")

  poll("first", "check 1 / press the light-bar key", PRESS_SECONDS, "Press your own light-bar key now. You have five seconds.", function(ctx)
    local g = gap(ctx)
    local c = g.c1
    if not c.car then return true end
    local r = reading(ctx, "press", c.car)
    if r and not r.unusable and tonumber(r.value) and tonumber(r.value) > 0 then
      c.met = true
      ctx.note("check 1 precondition met: signal " .. tostring(r.value) .. " on car " .. c.car)
      return true
    end
    if ctx.t >= (c.nextAt or 0) then
      c.nextAt = ctx.t + 0.5
      request(ctx, c.car, "press", "signal")
    end
  end, function(ctx)
    gap(ctx).c1.nextAt = nil
    say(ctx, "Press your light-bar key now")
  end, function(ctx)
    local r = gap(ctx).reads.press
    gap(ctx).c1.lastSignal = r and r.value
  end)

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
      ctx.note("check 1 inconclusive: " .. LIGHT_BAR_UNMET .. (c.lastSignal and "; last signal " .. tostring(c.lastSignal) or ""))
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
      "precondition: signal above 0 on car " .. c.car .. " within " .. PRESS_SECONDS .. " s; observation: signal " ..
      tostring(c.atEnd) .. " at round end, " .. tostring(r.value) .. " " .. AFTER_SECONDS .. " s later")
    return true
  end, nil, function(ctx)
    ctx.note("check 1 inconclusive: no reply from the round car after round end")
  end)

  settingsStep("check 3a / traffic settings", "Saving the traffic setting for the practice and waiting up to 30 seconds for confirmation.", function()
    return {trafficPerPlayer = 3}
  end)

  poll("first", "check 3a / allow switching into traffic cars", 120, "Switch into a traffic car in the lobby (the suite turns lobby switching on). The suite waits up to two minutes.", function(ctx)
    local g = gap(ctx)
    local id = seatedId()
    local data = gameplay_traffic.getTrafficData and gameplay_traffic.getTrafficData() or {}
    if id and data[id] then
      g.c3a.lobbyCar = id
      ctx.note("check 3a precondition met: seated in traffic car " .. id)
      return true
    end
  end, function(ctx)
    local g = gap(ctx)
    if g.switchSaved == nil then
      local saved = settings.getValue("trafficEnableSwitching")
      g.switchSaved = {value = saved}
      addRestore(g, "trafficEnableSwitching", function() settings.setValue("trafficEnableSwitching", saved) end)
    end
    settings.setValue("trafficEnableSwitching", true)
    say(ctx, "Switch into a traffic car")
  end, function(ctx)
    ctx.note("check 3a: no lobby traffic car was entered within two minutes")
  end)

  local function lobbyCar(g) return g.c3a.lobbyCar ~= nil end
  practiceStep("check 3a / practice with traffic", "Starting a cop practice with traffic and waiting up to 90 seconds for preparation.", "cop", "c3a", lobbyCar)
  goStep("check 3a / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c3a", 3)

  endStep("check 3a", "Ending the round and noting whether the round car survived traffic start.", "c3a", function(ctx, g)
    local c = g.c3a
    if c.car and c.aliveRunning == nil then c.aliveRunning = exists(c.car) end
    return true
  end)

  poll("first", "check 3a / observe", 15, "Checking that the round car still exists two seconds after the round ended.", function(ctx)
    local g = gap(ctx)
    local c = g.c3a
    if not c.lobbyCar then
      ctx.note("check 3a inconclusive: no lobby traffic car was entered, so the protection could not be exercised")
      return true
    end
    if not c.car then
      ctx.note("check 3a inconclusive: the round car was not seen")
      return true
    end
    if c.car ~= c.lobbyCar then
      ctx.note("check 3a inconclusive: the round car " .. c.car .. " is not the lobby traffic car " .. c.lobbyCar .. ", so object reuse was not exercised")
      return true
    end
    if ctx.t - (c.endAt or ctx.t) < AFTER_SECONDS then return end
    local alive = exists(c.car)
    ctx.check("check 3a round car survives traffic", alive and c.aliveRunning == true,
      "precondition: seated in traffic car " .. c.lobbyCar .. " before the round and reused as round car; observation: exists after traffic start " ..
      tostring(c.aliveRunning) .. ", exists " .. AFTER_SECONDS .. " s after round end " .. tostring(alive))
    return true
  end)

  practiceStep("check 4 / practice as cop", "Starting a cop practice and waiting up to 90 seconds for preparation.", "cop", "c4")
  goStep("check 4 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c4")

  poll("first", "check 4 / patch reading", PATCH_SECONDS, "Waiting for the recovery patch on your car to show up, up to 25 seconds. Do not switch cars yet.", function(ctx)
    local g = gap(ctx)
    local c = g.c4
    if not g.round then return true end
    c.first = c.first or c.running or seatedId()
    local r = reading(ctx, "c4patch", c.first)
    if r and not r.unusable and r.value == true then
      c.patchSeen = true
      ctx.note("check 4 precondition met: cnrOrig set on car " .. c.first .. " before any seat change")
      return true
    end
    if ctx.t >= (c.nextAt or 0) then
      c.nextAt = ctx.t + 1
      request(ctx, c.first, "c4patch", "orig")
    end
  end, function(ctx) gap(ctx).c4.nextAt = nil end)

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
  end)

  endStep("check 4", "Ending the round.", "c4")

  poll("first", "check 4 / observe", 15, "Reading the recovery patch and the light-bar signal on the first car after the round.", function(ctx)
    local g = gap(ctx)
    local c = g.c4
    if not c.patchSeen then
      ctx.note("check 4 inconclusive: no cnrOrig reading was taken on the first car before the seat change")
      return true
    end
    if not c.switched then
      ctx.note("check 4 inconclusive: the seat never changed away from car " .. tostring(c.first) .. " (the locks may block the switch)")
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
    local detail = "precondition: cnrOrig set on car " .. c.first .. " before the seat change to " .. tostring(c.second) .. "; observation: "
    ctx.check("check 4 recovery patch after the round", orig.value == false, detail .. "cnrOrig ~= nil is " .. tostring(orig.value))
    ctx.check("check 4 light bar after the round", tonumber(light.value) == 0, detail .. "light-bar signal " .. tostring(light.value))
    return true
  end, nil, function(ctx)
    ctx.note("check 4 inconclusive: no reply from the first car after round end")
  end)

  return steps
end
