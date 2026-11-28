local function command(ctx, text)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function flashes(on)
  copsAndRobbers.ui({action = "setting", key = "lightning", value = on})
end

local function sitOut(on)
  copsAndRobbers.ui({action = "sitOut", on = on})
end

local function originals(ctx)
  local values, rows = {}, {}
  for key in pairs(ctx.state.changed) do
    values[key] = ctx.state.saved[key]
    rows[#rows + 1] = key .. "=" .. tostring(values[key])
  end
  table.sort(rows)
  return values, table.concat(rows, ", ")
end

local function cleanup(ctx, continuing)
  local s = ctx.state
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn, s[key])
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  undo("throttleId", function(id)
    local car = be:getObjectByID(id)
    if car then car:queueLuaCommand('input.event("throttle", 0, 2)') end
  end)
  undo("originalLog", function(fn) _G.log = fn end)
  undo("probeLoaded", function() extensions.unload("cnrCopSightProbe") end)
  undo("unloaded", function()
    extensions.load("arcade")
    require("copsAndRobbers/hudfeed").connect(true)
    ctx.note("Reconnected HUD after reload (workaround for #117)")
  end)
  undo("round", function() command(ctx, "stop") end)
  undo("flashesOff", function() flashes(true) end)
  undo("prefChanged", function() flashes(s.originalFlashes) end)
  undo("sittingOut", function() sitOut(false) end)
  undo("spare", function(spare)
    local vehicle = be:getObjectByID(s.spareId)
    if vehicle and vehicle == spare then vehicle:delete() end
  end)
  if continuing then return end
  if s.changed and next(s.changed) then
    local values, detail = originals(ctx)
    ctx.note("Original settings for the host to verify: " .. detail)
    if not s.leftServer then
      local ok, err = pcall(ctx.send, "cnr_panel", {action = "settings", id = "step3-cleanup", values = values})
      if ok then s.changed = {} else ctx.fail("restore settings", tostring(err)) end
    end
  end
  undo("panelOpen", function() ctx.send("cnr_panel", {action = "close"}) end)
end

local function loaded(name)
  return extensions.isExtensionLoaded(name)
end

local function grip()
  local data = be:getGroundModel("ASPHALT").data
  return data.staticFrictionCoefficient, data.slidingFrictionCoefficient
end

local function checkDry(ctx, name)
  local a, b = grip()
  local s = ctx.state
  ctx.check(name, a == s.static and b == s.sliding,
    string.format("asphalt %.4f/%.4f, dry %.4f/%.4f", a, b, s.static, s.sliding))
end

local function checkEnvironment(ctx, name)
  local allowed = core_environment.canChange()
  ctx.check(name, allowed, "canChange=" .. tostring(allowed))
end

local function checkHandlers(ctx, active)
  local targets
  local i = 1
  while true do
    local key, value = debug.getupvalue(AddEventHandler, i)
    if key == "eventTriggers" then targets = value break end
    if not key then break end
    i = i + 1
  end
  assert(targets, "AddEventHandler has no eventTriggers table")
  local owners = {cnr_sky = "arcade", cnr_lightningPositions = "arcade", cnr_lightningClock = "arcade"}
  local gameEvents = [[planStart pickVehicle roundSetup spectate parkBystanderCars release heli countdown runnerGo
    paint penalty setupAI trafficStart roundCars runnerShown notice top autoNext mode rules lobby myColor sitOut
    lastSeen nearestCop spotted requestSetup rebuild applied queued penaltyEnd state roundEnd requestStations
    boardState panelState stationList panelReply]]
  for suffix in gameEvents:gmatch("%S+") do owners["cnr_" .. suffix] = "copsAndRobbers" end
  for event in pairs(targets) do
    if event:match("^cnr_") and not owners[event] then owners[event] = "copsAndRobbers" end
  end
  local wrong, count = {}, 0
  for event, owner in pairs(owners) do
    local sources = {}
    for _, callback in ipairs(targets[event] or {}) do
      if callback.source ~= "arcadePlaytest" then sources[#sources + 1] = tostring(callback.source) end
    end
    count = count + #sources
    if active and (#sources ~= 1 or sources[1] ~= owner) or not active and #sources ~= 0 then
      wrong[#wrong + 1] = event .. "=[" .. table.concat(sources, ",") .. "]"
    end
  end
  table.sort(wrong)
  ctx.check("cnr handler ownership", #wrong == 0, count .. " handlers " .. table.concat(wrong, " "))
end

local function stormNames()
  local bolts, thunder = {}, {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if name:match("^cnr_lightning_bolt_") then bolts[name] = true end
    if name:match("^cnr_thunder_") then thunder[name] = true end
  end
  return bolts, thunder
end

local function newNames(seen, current, baseline)
  for name in pairs(current) do
    if not baseline or not baseline[name] then seen[name] = true end
  end
end

local function names(set)
  local list = {}
  for name in pairs(set) do list[#list + 1] = name end
  table.sort(list)
  return table.concat(list, ", ")
end

local function remainingObjects(ctx, all)
  local left = {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if all and name:match("^cnr_") or name:match("^cnr_lightning") or name:match("^cnr_thunder") or
        name == "cnr_precipitation" or name == "cnr_rain_sound" then left[#left + 1] = name end
  end
  ctx.check("scene cleanup", #left == 0, #left .. " remaining " .. table.concat(left, ", "))
end

local function trailerOf(truck)
  if not truck then return end
  local entry = core_trailerRespawn.getTrailerData()[truck:getID()]
  local id = type(entry) == "table" and entry.trailerId or entry
  if type(id) == "number" then return be:getObjectByID(id) end
end

local function pose(car)
  local d = car:getDirectionVector()
  return {model = car:getJBeamFilename(), pos = car:getPosition(), heading = math.deg(math.atan2(d.x, d.y))}
end

local function checkPose(ctx, name, car, saved)
  if not car then ctx.fail(name, "vehicle missing") return end
  local current = pose(car)
  local distance = current.pos:distance(saved.pos)
  local angle = math.abs((current.heading - saved.heading + 180) % 360 - 180)
  ctx.check(name, current.model == saved.model and distance <= 0.5 and angle <= 2,
    string.format("%s (expected %s), %.3f m, %.2f degrees", current.model, saved.model, distance, angle))
end

local function captureSight(ctx)
  local s = ctx.state
  s.originalLog = _G.log
  local original = s.originalLog
  s.lastRangeAt, s.sightRows = nil, {}
  _G.log = function(level, tag, message, ...)
    original(level, tag, message, ...)
    if tag == "cnr_sight" or tag == "cnrCopSightProbe" and (not s.lastRangeAt or ctx.t - s.lastRangeAt >= 2) then
      if tag == "cnrCopSightProbe" then s.lastRangeAt = ctx.t end
      local line = tag .. " " .. tostring(message)
      s.sightRows[#s.sightRows + 1] = line
      ctx.note(line)
    end
  end
  local alreadyLoaded = loaded("cnrCopSightProbe")
  if not alreadyLoaded then pcall(extensions.load, "cnrCopSightProbe") end
  if cnrCopSightProbe then
    s.probeLoaded = not alreadyLoaded
    cnrCopSightProbe.trace()
  else
    ctx.note("Optional cnrCopSightProbe unavailable. Recording cnr_sight transitions.")
  end
end

return function(helpers)
  local steps = {cleanup = cleanup}
  local group = "preflight"

  local function add(step)
    local section = group
    local enter, poll, timedOut = step.enter, step.poll, step.onTimeout
    local function guarded(ctx, fn)
      local ok, value = pcall(fn, ctx)
      if ok then return value end
      cleanup(ctx, true)
      ctx.fail(step.name, tostring(value))
      ctx.state.failedGroup = section
      return true
    end
    step.enter = function(ctx)
      if ctx.state.failedGroup ~= section and enter then return guarded(ctx, enter) end
    end
    step.poll = function(ctx)
      if ctx.state.failedGroup == section then return step.fatal and "abort" or true end
      if not poll then return true end
      local result = guarded(ctx, poll)
      if step.fatal and ctx.state.failedGroup == section then return "abort" end
      return result
    end
    step.onTimeout = function(ctx)
      cleanup(ctx, true)
      ctx.state.failedGroup = section
      if timedOut then timedOut(ctx) end
    end
    steps[#steps + 1] = step
  end

  local function run(label, fn)
    add(helpers.action(group .. " / " .. label, fn))
  end
  local function wait(seconds)
    add(helpers.wait(group .. " / wait " .. seconds .. " s", seconds))
  end
  local function ask(label, question, timeout)
    add(helpers.ask(group .. " / " .. label, question, timeout or 300))
  end
  local function poll(label, timeout, fn, enter, fatal)
    add({name = group .. " / " .. label, timeout = timeout, enter = enter, poll = fn, fatal = fatal})
  end
  local function idle(ctx) return ctx.state.panel.phase == "idle" end
  local function awaitIdle(label)
    poll(label, 30, function(ctx) if idle(ctx) then return true end end)
  end
  local function settings(values, restoring)
    local name = restoring and "restore host settings" or group .. " settings"
    local id = "step3-" .. name
    local sent = false
    poll(name, 30, function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        if restoring then values = originals(ctx) end
        for key in pairs(values) do
          assert(s.saved[key] ~= nil, "missing original " .. key)
          s.changed[key] = true
        end
        ctx.send("cnr_panel", {action = "settings", id = id, values = values})
        sent = true
      end
      local r = s.replies[id]
      if not r then return end
      assert(r.ok == true, tostring(r.text))
      ctx.pass(name, tostring(r.text or "accepted"))
      if restoring then s.changed = {} end
      return true
    end, nil, restoring)
  end
  local function practice(role, spectator, label)
    local sent = false
    poll(label or "practice prep", 90, function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        s.sittingOut = spectator
        sitOut(spectator)
        s.round = true
        command(ctx, "test " .. role)
        sent = true
      end
      if s.panel.phase == "prep" or s.panel.phase == "ready" then
        ctx.pass(label or "practice prep", "test " .. role .. ", phase " .. s.panel.phase)
        return true
      end
    end)
  end
  local function go(after)
    poll("go", 60, function(ctx)
      local p = ctx.state.panel
      if (p.phase == "prep" or p.phase == "ready") and p.can and p.can.go and not p.goBlocked then
        command(ctx, "go")
        if after then after(ctx) end
        return true
      end
    end)
  end
  local function finishRound(how, seconds)
    run(how .. " round", function(ctx) command(ctx, how) end)
    if seconds then wait(seconds) end
    poll("back to idle after " .. how, 30, function(ctx)
      if idle(ctx) then
        ctx.state.round = nil
        cleanup(ctx, true)
        return true
      end
    end)
  end

  poll("connected and idle", 15, function(ctx)
    local s = ctx.state
    if not s.panel then return end
    if not idle(ctx) then
      ctx.fail("preflight", "stop the round first (phase " .. tostring(s.panel.phase) .. ")")
      return "abort"
    end
    assert(type(s.panel.settings) == "table", "missing panel settings")
    s.saved, s.changed = s.panel.settings, {}
    s.static, s.sliding = grip()
    local prefs = copsAndRobbers.prefs
    if not prefs and jsonReadFile then
      local ok, saved = pcall(jsonReadFile, "settings/cnr_settings.json")
      if ok and type(saved) == "table" then prefs = saved end
    end
    s.originalFlashes = not prefs or prefs.lightning ~= false
    ctx.pass("preflight", string.format("idle, dry asphalt %.4f/%.4f, flashes %s", s.static, s.sliding, tostring(s.originalFlashes)))
    return true
  end, function(ctx)
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    assert(loaded("arcade") and loaded("copsAndRobbers"), "arcade and copsAndRobbers must be loaded")
    local s = ctx.state
    s.replies = {}
    ctx.listen("cnr_panelState", function(data) s.panel = data end)
    ctx.listen("cnr_panelReply", function(data) if data.id then s.replies[data.id] = data end end)
    ctx.listen("cnr_release", function() s.releaseAt = ctx.t end)
    s.panelOpen = true
    ctx.send("cnr_panel", {action = "open"})
  end, true)

  group = "#73 load"
  run("extensions and handlers", function(ctx)
    ctx.check("extensions loaded", loaded("arcade") and loaded("copsAndRobbers"), "arcade=" .. tostring(loaded("arcade")) .. ", copsAndRobbers=" .. tostring(loaded("copsAndRobbers")))
    checkHandlers(ctx, true)
  end)
  ask("HUD and panel", "Are the Cops and Robbers HUD and host panel showing?")

  group = "#73 rain"
  settings({weather = "rain", timeOfDay = "noon", weatherChanges = true})
  practice("cop", false)
  local nextRainCheck = 0
  poll("wet asphalt and rain objects", 20, function(ctx)
    if ctx.t < nextRainCheck then return end
    nextRainCheck = ctx.t + 0.25
    local static = grip()
    if static < ctx.state.static and scenetree.findObject("cnr_precipitation") and scenetree.findObject("cnr_rain_sound") then
      ctx.pass("rain in prep", "precipitation and rain sound present, asphalt " .. static .. " below dry " .. ctx.state.static)
      return true
    end
  end)
  go()
  ask("rain under cover", "Can you see and hear rain? Drive under a roof (canopy, bridge, tunnel): does the rain go quiet, and come back outside?")
  poll("weather changes from rain", 660, function(ctx)
    local weather = arcade.conditions.weather()
    if weather and weather ~= "rain" and ctx.state.panel.phase == "running" then
      ctx.pass("weather change", "rain -> " .. weather)
      return true
    end
  end)
  ask("weather notice", "Did a weather-change notice show on the HUD?")
  finishRound("end", 4)
  run("dry environment", function(ctx)
    checkDry(ctx, "grip after rain")
    remainingObjects(ctx, false)
    checkEnvironment(ctx, "environment after rain")
  end)

  group = "#73 thunderstorm"
  settings({weather = "thunderstorm", timeOfDay = "night", weatherChanges = false})
  run("enable flashes", function(ctx)
    ctx.state.prefChanged = true
    flashes(true)
  end)
  practice("cop", true)
  go()
  local function requireStorm(ctx)
    local phase, weather = ctx.state.panel.phase, arcade.conditions.weather()
    assert(phase == "running" and weather == "thunderstorm",
      "expected an active thunderstorm chase, saw " .. tostring(phase) .. " / " .. tostring(weather))
  end
  poll("storm chase running", 30, function(ctx)
    if ctx.state.panel.phase == "running" then
      requireStorm(ctx)
      return true
    end
  end)
  local function stormSample(off)
    local bolts, thunder, baseBolts, baseThunder, nextScan
    local label = off and "flashes disabled for 60 s" or "lightning and thunder"
    poll(label, off and 62 or 120, function(ctx)
      if ctx.t < nextScan then return end
      nextScan = ctx.t + 0.25
      local b, t = stormNames()
      newNames(bolts, b, baseBolts)
      newNames(thunder, t, baseThunder)
      requireStorm(ctx)
      if off and ctx.elapsed() >= 60 or not off and next(bolts) and next(thunder) then
        local detail = "bolts=[" .. names(bolts) .. "], thunder=[" .. names(thunder) .. "]"
        ctx.check(label, (not off or not next(bolts)) and next(thunder) ~= nil, detail)
        return true
      end
    end, function(ctx)
      bolts, thunder, nextScan = {}, {}, ctx.t
      if off then
        baseBolts, baseThunder = stormNames()
        nextScan = ctx.t + 0.25
        ctx.state.flashesOff = true
        flashes(false)
      end
    end)
  end
  stormSample(false)
  ask("storm effects", "Did you see lightning flashes and hear thunder?")
  stormSample(true)
  ask("thunder only", "With flashes off: thunder still, no flashes?")
  run("enable lightning again", function(ctx) flashes(true) ctx.state.flashesOff = nil end)
  finishRound("stop")

  group = "#73 prep sky"
  settings({weather = "random", timeOfDay = "random", dayLength = "off"})
  practice("cop", false)
  run("record sky", function(ctx)
    ctx.state.weather, ctx.state.time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
    assert(ctx.state.weather and ctx.state.time, "missing prep sky")
  end)
  ask("observe original sky", "Note the sky and the HUD weather line, then press Pass.")
  run("request new sky", function(ctx) command(ctx, "sky") end)
  wait(4)
  run("compare sky", function(ctx)
    local s = ctx.state
    local weather, time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
    local delta = math.abs((time - s.time + 0.5) % 1 - 0.5)
    ctx.check("new sky", weather and (weather ~= s.weather or delta > 0.01),
      string.format("%s at %.3f -> %s at %.3f", s.weather, s.time, tostring(weather), time))
  end)
  ask("sky and HUD", "Did the sky and the HUD line change?")
  finishRound("stop")

  group = "#73 reload"
  settings({weather = "thunderstorm"})
  practice("cop", true)
  go()
  wait(25)
  run("unload arcade", function(ctx)
    requireStorm(ctx)
    ctx.state.unloaded = true
    extensions.unload("arcade")
  end)
  wait(1)
  run("inspect after unload", function(ctx)
    local a, c = loaded("arcade"), loaded("copsAndRobbers")
    ctx.check("extensions unloaded", not a and not c, "arcade=" .. tostring(a) .. ", copsAndRobbers=" .. tostring(c))
    remainingObjects(ctx, false)
    checkDry(ctx, "grip after unload")
    checkEnvironment(ctx, "environment after unload")
    checkHandlers(ctx, false)
  end)
  ask("storm vanished", "Did the storm vanish cleanly, without errors on screen?")
  run("reload arcade", function(ctx)
    extensions.load("arcade")
    assert(loaded("arcade") and loaded("copsAndRobbers"), "both extensions should reload")
    ctx.pass("reload", "arcade and copsAndRobbers loaded")
    checkHandlers(ctx, true)
    require("copsAndRobbers/hudfeed").connect(true)
    ctx.note("Reconnected HUD after reload (workaround for #117)")
    ctx.state.unloaded = nil
  end)
  finishRound("stop")
  practice("cop", true, "practice after reload")
  run("stop reloaded practice", function(ctx) cleanup(ctx, true) end)
  awaitIdle("reloaded practice idle")

  group = "#12 spectating with a rig"
  ask("park rig", "Park a hitched truck and trailer at an angle beside a landmark, then press Pass.", 600)
  run("record hitch and poses", function(ctx)
    local truck = be:getPlayerVehicle(0)
    local trailer = trailerOf(truck)
    assert(trailer, "no trailer coupled to the player's truck; skipping rig practice")
    ctx.state.truckPose, ctx.state.trailerPose = pose(truck), pose(trailer)
    ctx.pass("original coupling", truck:getID() .. " -> " .. trailer:getID())
  end)
  practice("cop", true)
  go()
  wait(30)
  finishRound("end", 8)
  run("inspect restored rig", function(ctx)
    local truck = be:getPlayerVehicle(0)
    local trailer = trailerOf(truck)
    ctx.check("restored coupling", trailer ~= nil, trailer and (truck:getID() .. " -> " .. trailer:getID()) or "no trailer on player's truck")
    checkPose(ctx, "restored truck", truck, ctx.state.truckPose)
    checkPose(ctx, "restored trailer", trailer, ctx.state.trailerPose)
  end)
  ask("pull away", "Drive the truck away: does the trailer follow?")

  group = "#12 driving with a rig"
  ask("hitch rig", "Re-hitch the rig if needed, then Pass.")
  run("spawn spare and save IDs", function(ctx)
    local truck = be:getPlayerVehicle(0)
    local trailer = trailerOf(truck)
    assert(trailer, "no trailer coupled to the player's truck; skipping driving practice")
    local offset = truck:getDirectionVector():cross(truck:getDirectionVectorUp()) * 10
    local spare = core_vehicles.spawnNewVehicle("covet", {
      pos = truck:getPosition() + offset + vec3(0, 0, 0.5),
      rot = quatFromDir(truck:getDirectionVector()), autoEnterVehicle = false,
    })
    local s = ctx.state
    s.truckId, s.trailerId, s.spareId = truck:getID(), trailer:getID(), spare:getID()
    s.spare = spare
    ctx.note(string.format("lobby truck %d, trailer %d, spare %d", s.truckId, s.trailerId, s.spareId))
  end)
  settings({trafficPerPlayer = 3})
  practice("cop", false)
  wait(12)
  run("inspect round vehicles", function(ctx)
    local s = ctx.state
    local car = be:getPlayerVehicle(0)
    local id = car and car:getID()
    local trailer, spare = be:getObjectByID(s.trailerId), be:getObjectByID(s.spareId)
    ctx.check("trailer and spare removed", not trailer and not spare,
      "trailer present=" .. tostring(trailer ~= nil) .. ", spare present=" .. tostring(spare ~= nil))
    ctx.check("player kept lobby id", id == s.truckId, s.truckId .. " -> " .. tostring(id))
    local others = be:getObjectCount() - (car and 1 or 0) - (trailer and 1 or 0) - (spare and 1 or 0)
    ctx.check("AI and traffic vehicles", others >= 2, others .. " other vehicles")
  end)
  go()
  wait(20)
  finishRound("end", 8)
  run("inspect player's round car", function(ctx)
    local car = be:getPlayerVehicle(0)
    local id = car and car:getID()
    ctx.check("kept round car", id == ctx.state.truckId, ctx.state.truckId .. " -> " .. tostring(id))
  end)

  group = "#12 throttle"
  local dusk = {weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopterArrivalSeconds = 0, helicopterRefuelSeconds = 0}
  settings(dusk)
  practice("cop", false)
  local hold = 'input.event("throttle", 1, 2) input.event("parkingbrake", 0, 2) input.event("brake", 0, 2)'
  go(function(ctx)
    local s = ctx.state
    local car = assert(be:getPlayerVehicle(0), "no player vehicle at go")
    s.throttleId, s.goAt, s.releaseAt = car:getID(), ctx.t, nil
    s.startPos = car:getPosition()
    s.lastPos, s.maxFrame, s.beforeRelease, s.firstMove = s.startPos, 0, 0, nil
    car:queueLuaCommand(hold)
  end)
  poll("hold from go", 30, function(ctx)
    local s = ctx.state
    local car = assert(be:getObjectByID(s.throttleId), "held vehicle disappeared")
    car:queueLuaCommand(hold)
    local pos = car:getPosition()
    local distance = pos:distance(s.startPos)
    if not s.releaseAt then s.beforeRelease = math.max(s.beforeRelease, distance) end
    if distance > 0.1 and not s.firstMove then s.firstMove = ctx.t - s.goAt end
    s.maxFrame = math.max(s.maxFrame, pos:distance(s.lastPos))
    s.lastPos = pos
    if ctx.t - s.goAt < 25 then return end
    local release = s.releaseAt and s.releaseAt - s.goAt
    ctx.check("held in slot until cop release", release and s.beforeRelease <= 0.1,
      string.format("maximum displacement %.3f m before release at %s s", s.beforeRelease, tostring(release)))
    ctx.check("drives after release", release and s.firstMove and s.firstMove >= release, "first movement at " .. tostring(s.firstMove) .. " s")
    ctx.check("no second teleport", s.maxFrame <= 3, string.format("largest frame %.3f m", s.maxFrame))
    ctx.note("First movement over 0.1 m after go: " .. tostring(s.firstMove) .. " s")
    cleanup(ctx, true)
    return true
  end)
  awaitIdle("idle after throttle release")

  group = "#12 helicopter at dusk"
  ask("drive downtown", "Drive downtown, near a hillside, then Pass.")
  settings({weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopter = true,
    helicopterArrivalSeconds = 0, helicopterRefuelSeconds = 0})
  practice("cop", false)
  go()
  ask("roof and hillside clearance", "Chase toward the hillside and over roofs: does the helicopter clear roofs and slopes smoothly, then settle back?")
  ask("searchlight at dusk", "At dusk, do the searchlight, glare and beam brighten together over about one second?")
  ask("HUD readability", "Are the HUD and announcements readable, with no clipped text, and no invisible area swallowing clicks?")
  finishRound("stop")

  group = "#12 How to play"
  ask("saved layout", "In the BeamNG layout editor, enlarge the HUD and move and resize How to play. Save, close and reopen How to play: does it return to the saved rectangle?", 600)

  group = "#12 daylight sight"
  settings({weather = "clear", timeOfDay = "noon", sightMaxMeters = 400, dayLength = "off"})
  practice("cop", false)
  go()
  run("record sight lines", captureSight)
  ask("look back", "Keep the AI runner about 260 m behind on an open straight. Look ahead, then directly back: does sight acquire on the look back?")
  ask("side street", "With the runner 200–400 m down an open side street, look toward them, then away: is sight acquired, then lost after grace? Put the car behind a wall and orbit the camera over it: still no sight?")
  finishRound("stop")

  group = "#12 night sight"
  settings({weather = "clear", timeOfDay = "night", sightMaxMeters = 400, dayLength = "off"})
  practice("runner", false)
  go()
  run("record night sight lines", captureSight)
  ask("sample night ranges", "Cross from a working streetlight into darkness and toggle low beam. Press Pass when you have driven both sections.")
  run("show captured lines", function(ctx)
    local rows = ctx.state.sightRows
    ctx.note("Night sight before comparison: " .. (#rows > 0 and table.concat(rows, "\n") or "no sight or probe lines received"))
  end)
  ask("night ranges", "As the runner, cross from a working streetlight into darkness and toggle low beam: do the logged ranges get shorter outside the light and longer with headlights on?")
  finishRound("stop")

  group = "restore"
  run("restore local settings", function(ctx)
    sitOut(false)
    flashes(ctx.state.originalFlashes)
  end)
  settings(nil, true)

  group = "#73 map change"
  settings({weather = "thunderstorm", timeOfDay = "night"})
  practice("cop", true)
  go()
  wait(20)
  run("leave server for Gridmap", function(ctx)
    requireStorm(ctx)
    local s = ctx.state
    ctx.note("The weather and timeOfDay settings stay thunderstorm/night on the server until restored: " ..
      "weather=" .. tostring(s.saved.weather) .. ", timeOfDay=" .. tostring(s.saved.timeOfDay))
    sitOut(false)
    s.sittingOut = nil
    ctx.send("cnr_panel", {action = "close"})
    s.panelOpen = nil
    freeroam_freeroam.startFreeroam("/levels/gridmap_v2/info.json")
    s.leftServer = true
  end)
  poll("Gridmap loaded", 180, function(ctx)
    local mission = getMissionFilename()
    if not mission or not mission:lower():find("/levels/gridmap_v2/", 1, true) then return end
    local a, c = loaded("arcade"), loaded("copsAndRobbers")
    ctx.check("extensions after map change", a and c, "arcade=" .. tostring(a) .. ", copsAndRobbers=" .. tostring(c))
    remainingObjects(ctx, true)
    checkDry(ctx, "grip on Gridmap")
    checkEnvironment(ctx, "environment on Gridmap")
    local weather = arcade.conditions.weather()
    ctx.check("round weather cleared", weather == nil, "weather=" .. tostring(weather))
    ctx.pass("Gridmap loaded", mission)
    ctx.state.round = nil
    cleanup(ctx, true)
    return true
  end)
  ask("clean Gridmap", "Gridmap loaded cleanly: no rain, storm or errors?")
  return steps
end
