local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function car()
  return assert(require("copsAndRobbers/game").ownVehicle(), "no seated local vehicle")
end

local function move(vehicle, pos)
  local node = vehicle:getRefNodeId()
  vehicle:setClusterPosRelRot(node, pos.x, pos.y, pos.z, 0, 0, 0, 1)
  vehicle:applyClusterVelocityScaleAdd(node, 0, 0, 0, 0)
end

local function suspend(s, vehicle)
  s.vehicle, s.vehicleId = vehicle, vehicle:getID()
  s.originalPos, s.gravity = vehicle:getPosition(), core_environment.getGravity()
  vehicle:queueLuaCommand("obj:setGravity(0)")
end

local function restoreCar(s)
  if s.vehicle and be:getObjectByID(s.vehicleId) == s.vehicle then
    move(s.vehicle, s.originalPos)
    s.vehicle:queueLuaCommand("obj:setGravity(" .. s.gravity .. ")")
  end
  s.vehicle = nil
end

local function point(pos)
  return vec3(pos.x, pos.y, pos.z)
end

local function near(a, b)
  return a:distance(b) < 0.3
end

local function roundVehicle(pid)
  local key = arcade.traffic.roundCar(pid)
  local entry = key and MPVehicleGE.getVehicles()[key]
  local id = entry and not entry.isDeleted and entry.isSpawned ~= false and tonumber(entry.gameVehicleID)
  return id and be:getObjectByID(id)
end

local function seatedRoundVehicle()
  local assigned = roundVehicle(MPConfig.getPlayerServerID())
  if assigned and assigned == require("copsAndRobbers/game").ownVehicle() then return assigned end
end

local function chaseCar(s)
  assert(s.vehicle and s.vehicle == seatedRoundVehicle(), "left the assigned chase vehicle")
  return s.vehicle
end

local function readDom(s, script)
  s.token = (s.token or 0) + 1
  local token = s.token
  s.reading = nil
  local nextRead = 0
  local js = [[(() => {
    const visible = el => el.getClientRects().length && getComputedStyle(el).visibility === "visible"
    const all = selector => [...document.querySelectorAll(selector)].filter(visible)
    const text = el => el.innerText.replace(/\s+/g, " ").trim()
    const tab = (root, label) => {
      const item = all(root + " .tab-item").find(el => text(el) === label)
      if (!item) return false
      if (item.classList.contains("tab-active-tab")) return true
      item.click()
      return false
    }
    const result = (() => { ]] .. script .. [[ })()
    if (Number.isFinite(result)) window.bngApi.engineLua("if cnrDisplayReading then cnrDisplayReading(]] ..
    token .. [[," + result + ") end")
  })()]]
  return function(t)
    if t >= nextRead then be:queueJS(js); nextRead = t + 0.2 end
    return s.reading
  end
end

local function openApp(s, name)
  local apps = arcade.apps
  if not apps.isOpen(name) then
    s.opened[name] = true
    apps.open(name)
  end
end

return function(h)
  local steps = {required = {you = {}, runner = {}}}
  local function step(role, name, description, enter, poll, timeout)
    steps[#steps + 1] = h.on(role, {name = name, description = description, timeout = timeout or 30,
      fatal = true, enter = enter, poll = poll})
  end
  local function observed(name, detail, ctx)
    ctx.pass(name, detail)
    return true
  end
  local function requireCheck(role, name)
    local checks = steps.required[role]
    checks[#checks + 1] = name
  end
  local function uiCheck(name, description, enter, script)
    requireCheck("you", name)
    local read
    step("you", name, description, function(ctx)
      if enter then enter(ctx) end
      read = readDom(ctx.state, script)
    end, function(ctx)
      if read(ctx.t) == 1 then return observed(name, description, ctx) end
    end)
  end

  step("you", "host session attached", "Wait for the host to be able to send Cops and Robbers requests.", nil, function()
    local net = arcade and arcade.net
    return not net or net.scope() ~= nil
  end)

  for _, role in ipairs({"runner", "you"}) do
    step(role, role .. " listens", "Listen for round setup and release before starting the round.", function(ctx)
      local s = ctx.state
      ctx.listen("cnr_roundSetup", function(d) s.setup = d end)
      ctx.listen("cnr_release", function() s.released = true end)
      if role == "runner" then
        ctx.store.set("177-runner", MPConfig.getNickname())
      else
        assert(not _G.cnrDisplayReading, "another display fixture is active")
        s.callback = function(token, n) if token == s.token then s.reading = n end end
        _G.cnrDisplayReading = s.callback
        s.opened = {}
        s.units = assert(settings.getValue("uiUnitLength"))
        settings.setValue("uiUnitLength", "metric")
        s.sighting = arcade.prefs.values().sighting
        arcade.ui({action = "setting", key = "sighting", value = "distance"})
        ctx.listen("cnr_lastSeen")
        ctx.listen("cnr_panelState", function(d) if not s.fixture then s.panel = d end end)
        ctx.listen("cnr_panelReply", function(d) if d.id == "177-settings" then s.settingsReply = d end end)
        cnr_lib.send(ctx, "cnr_panel", {action = "open"})
      end
    end)
  end

  step("you", "idle host", "Wait for the guest and the host's idle panel.", nil, function(ctx)
    local p = ctx.state.panel
    if not p or not ctx.store.get("177-runner") then return end
    assert(p.phase == "idle" and p.can.settings, "an idle host panel is required")
    if p.auto then
      if not ctx.state.restoreAuto then
        ctx.state.restoreAuto = true
        command(ctx, "auto off")
      end
      return
    end
    return true
  end, 90)
  step("you", "configure chase", "Disable the helicopter and use a daylight chase with a protected catch interval.", function(ctx)
    local s = ctx.state
    local values = {helicopter = false, sightMaxMeters = 200, catchHoldSeconds = 3600, timeOfDay = "noon",
      weather = "clear", weatherChanges = false, carMode = "random", headStartSeconds = 0, runnerCountdownSeconds = 0,
      roundTimeLimitSeconds = 0, trafficPerPlayer = 0}
    s.saved = {}
    for key in pairs(values) do
      assert(s.panel.settings[key] ~= nil, "missing original " .. key)
      s.saved[key] = s.panel.settings[key]
    end
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "177-settings", values = values})
  end, function(ctx)
    if not ctx.state.settingsReply then return end
    assert(ctx.state.settingsReply.ok, ctx.state.settingsReply.text)
    return true
  end)
  step("you", "start chase", "Start a two-player round with the guest as runner.", function(ctx)
    ctx.state.round = true
    command(ctx, "start " .. ctx.store.get("177-runner"))
  end)
  for _, role in ipairs({"runner", "you"}) do
    step(role, role .. " confirms round car", "Wait for server assignment, local spawn and the correct seat.", nil, function(ctx)
      local setup = ctx.state.setup
      if not setup then return end
      assert(setup.role == (role == "you" and "cop" or "runner"), "unexpected chase role")
      if not seatedRoundVehicle() then return end
      ctx.signal("round-car-ready")
      return true
    end, 180)
  end
  step("you", "release ready cars", "Send GO once both clients have confirmed their assigned seats.", nil, function(ctx)
    local p = ctx.state.panel
    if ctx.signaled("runner", "round-car-ready") and seatedRoundVehicle() and p.can.go and not p.goBlocked then
      command(ctx, "go")
      return true
    end
  end, 180)

  for _, role in ipairs({"runner", "you"}) do
    step(role, role .. " takes position", "Wait for release and place the stationary cars in clear sight above the map.", nil, function(ctx)
      local s = ctx.state
      if not s.released then return end
      local vehicle = seatedRoundVehicle()
      if not vehicle then return end
      if not s.vehicle then suspend(s, vehicle) end
      assert(s.vehicle == vehicle, "assigned vehicle changed during placement")
      local target = vec3(0, role == "you" and -16 or 0, 1200)
      if near(vehicle:getPosition(), target) and vehicle:getVelocity():length() < 0.1 then
        if role == "runner" then ctx.signal("runner-stationary") end
        return true
      end
      move(vehicle, target)
    end, 180)
  end
  step("you", "wait for stationary runner", "Wait for the guest to settle and its round car to arrive on the cop client.", nil, function(ctx)
    if not ctx.signaled("runner", "runner-stationary") then return end
    local runner = roundVehicle(ctx.state.setup.runnerId)
    return runner and near(runner:getPosition(), vec3(0, 0, 1200)) or false
  end)
  step("you", "acquire then lose sight", "Wait for consecutive stationary live reports and place the cop 640 m south of the reported point.", nil, function(ctx)
    local s, events = ctx.state, ctx.events("cnr_lastSeen")
    if not s.liveIndex then s.liveIndex = #events; return end
    local stationary = false
    for i = s.liveIndex + 1, #events do
      local data = events[i].data
      local pos = data.live and data.pos and point(data.pos) or nil
      stationary = pos and s.livePoint and near(s.livePoint, pos)
      s.liveIndex, s.livePoint = i, pos
    end
    if stationary then
      move(chaseCar(s), s.livePoint + vec3(0, -640, 0))
      return true
    end
  end)
  step("you", "record single lost sighting", "Record the first lost report after that move and its original time.", nil, function(ctx)
    local s, events = ctx.state, ctx.events("cnr_lastSeen")
    for i = s.liveIndex + 1, #events do
      local data = events[i].data
      if data.live then
        assert(data.pos and near(point(data.pos), s.livePoint), "live report moved before sight was lost")
      else
        s.lostIndex, s.lostAt, s.target = i, events[i].at, point(events[i].data.pos)
        assert(near(s.target, s.livePoint), "lost report differs from the stationary live sighting")
        return true
      end
    end
  end)

  local function hud(name, expected, offset, minimumAge, after)
    requireCheck("you", name)
    local read
    step("you", name, "Read " .. expected .. " and the original sighting age on the visible chase HUD.", function(ctx)
      read = readDom(ctx.state, [[
        const row = all(".hud-chase .info")[0]
        const match = row && text(row).match(/\b]] .. expected .. [[\s*· (\d+) s ago$/)
        if (match) return Number(match[1])
      ]])
    end, function(ctx)
      local s = ctx.state
      assert(#ctx.events("cnr_lastSeen") == s.lostIndex, "a second sight report invalidated this sample")
      assert(near(chaseCar(s):getPosition(), s.target + vec3(0, offset, 0)), "cop moved away from its observation point")
      local age = read(ctx.t)
      if age and math.abs(age - (ctx.t - s.lostAt)) < 1.8 and age >= math.max(minimumAge, s.minAge or 0) then
        s.minAge = age + 1
        if after then after(ctx) end
        return observed(name, expected .. ", " .. age .. " s ago", ctx)
      end
    end)
  end

  hud("initial lost reading", "640 m N", -640, 0, function(ctx) ctx.signal("move-runner") end)
  requireCheck("runner", "hidden runner moved")
  step("runner", "hidden runner moved", "Move only the hidden runner and verify its new position before signaling the cop.", nil, function(ctx)
    if not ctx.signaled("you", "move-runner") then return end
    local target = vec3(350, 0, 1200)
    local vehicle = chaseCar(ctx.state)
    if not near(vehicle:getPosition(), target) then move(vehicle, target); return end
    ctx.signal("runner-moved")
    return observed("hidden runner moved", "350 m east of the sighting", ctx)
  end, 120)
  step("you", "wait for hidden runner", "Confirm the new runner position on the cop client.", nil, function(ctx)
    if not ctx.signaled("runner", "runner-moved") then return end
    local obj = roundVehicle(ctx.state.setup.runnerId)
    return obj and near(obj:getPosition(), vec3(350, 0, 1200)) or false
  end)
  hud("hidden movement keeps reading", "640 m N", -640, 4)
  step("you", "move cop past sighting", "Move only the cop to 60 m north of the recorded coordinates.", function(ctx)
    move(chaseCar(ctx.state), ctx.state.target + vec3(0, 60, 0))
  end, function(ctx) return near(chaseCar(ctx.state):getPosition(), ctx.state.target + vec3(0, 60, 0)) end)
  hud("cop movement changes reading", "60 m S", 60, 8, function(ctx) ctx.signal("restore-runner") end)
  step("runner", "restore runner", "Return the runner car to its starting pose before the round ends.", nil, function(ctx)
    if not ctx.signaled("you", "restore-runner") then return end
    restoreCar(ctx.state)
    ctx.signal("runner-restored")
    return true
  end, 120)
  step("you", "return to lobby", "Stop the test round after the runner has restored its car.", nil, function(ctx)
    local s = ctx.state
    if not ctx.signaled("runner", "runner-restored") then return end
    if s.round then restoreCar(s); command(ctx, "stop"); s.round = false end
    return s.panel.phase == "idle"
  end)

  step("you", "mount idle views", "Open the Map panel, leaderboard and How to play in the idle lobby.", function(ctx)
    local s = ctx.state
    s.fixture = true
    openApp(s, "panel")
    openApp(s, "board")
    local apps = arcade.apps
    s.helpWasOpen = apps.isOpen("howto")
    require("copsAndRobbers/hudfeed").help(true)
    openApp(s, "howto")
    require("copsAndRobbers/hudfeed").pushNow()
  end)
  uiCheck("idle views ready", "Wait for the mounted apps to receive their initial data.", nil, [[
    if (tab(".cnr-panel", "Map") && all(".cnr-board .b-filter").length && all(".how-to-play .tab-item").length) return 1
  ]])
  step("you", "isolate panel fixtures", "Close live subscriptions before delivering disposable map and station responses.", function(ctx)
    cnr_lib.send(ctx, "cnr_panel", {action = "close"})
    cnr_lib.send(ctx, "cnr_board", {action = "close"})
    local s = ctx.state
    suspend(s, car())
    move(car(), vec3(0, 0, 1200))
    s.panelHandler = copsAndRobbers.panel
    copsAndRobbers.panel = function(msg)
      if msg.action ~= "stations" then return s.panelHandler(msg) end
      if not s.stationMap then return end
      local pos = car():getPosition()
      if not s.station then s.station = pos + vec3(50, 0, 0) end
      local distance = pos:distance(s.station)
      if math.abs(distance - s.distance) > 0.001 or (distance <= 50) ~= (s.distance == 50) then return end
      cnr_lib.deliverFixture("cnr_stationList", {map = s.stationMap, stations = {{x = s.station.x, y = s.station.y, z = s.station.z}}})
      s.sampledMap, s.sampledDistance = s.stationMap, distance
    end
  end, function() return near(car():getPosition(), vec3(0, 0, 1200)) end)

  for _, distance in ipairs({50, 50.4}) do
    local name = "station at " .. distance .. " m"
    requireCheck("you", name)
    local read
    step("you", name, "Measure the car's 3D separation on a fresh station request and read the Map tab's button.", function(ctx)
      local s = ctx.state
      if s.station then move(car(), s.station - vec3(distance, 0, 0)) end
      s.distance, s.stationMap, s.sampledMap = distance, "fixture_" .. (distance == 50 and "inside" or "outside"), nil
      cnr_lib.deliverFixture("cnr_panelState", {phase = "idle", map = s.stationMap, stationCount = 1, can = {settings = true}})
      read = readDom(s, [[
        const button = all(".cnr-panel button").find(el => text(el) === "Remove nearest")
        const labels = all(".cnr-panel .p-row .p-mono")
        const outside = all(".cnr-panel .p-why").some(el => text(el) === "No station within 50 m to remove")
        const disabled = ]] .. tostring(distance > 50) .. [[;
        if (labels.length === 1 && text(labels[0]) === "50 m" && button && button.disabled === disabled && outside === disabled) return 1
      ]])
    end, function(ctx)
      if ctx.state.sampledMap == ctx.state.stationMap and read(ctx.t) == 1 then
        return observed(name, string.format("sample %.4f m, label 50 m, Remove nearest %s",
          ctx.state.sampledDistance, distance == 50 and "enabled" or "disabled"), ctx)
      end
    end)
  end

  for _, map in ipairs({{"garage_v2", "Garage"}, {"showroom_v2", "Showroom - Legacy"}}) do
    local id, title = map[1], map[2]
    uiCheck("panel " .. title, "Read the stock title in the current-map display.", function(ctx)
      ctx.state.stationMap = nil
      cnr_lib.deliverFixture("cnr_panelState", {phase = "idle", map = id, stationCount = 0})
    end, [[if (all(".cnr-panel .p-state .p-grow").some(el => text(el).startsWith("]] .. title .. [[ ·"))) return 1]])
    uiCheck("leaderboard " .. title, "Open the map filter and read the non-current map option.", function()
      cnr_lib.deliverFixture("cnr_boardState", {map = "west_coast_usa", filter = "west_coast_usa", maps = {id}})
    end, [[
      const options = all(".bng-dropdown-content .dropdown-option").map(text)
      if (options.includes("This map") && options.includes("]] .. title .. [[")) return 1
      if (!options.length) all(".cnr-board .bng-dropdown.b-filter")[0]?.click()
    ]])
  end
  for _, units in ipairs({"metric", "imperial"}) do
    for _, role in ipairs({"Runner", "Cop"}) do
      uiCheck(role .. " help in " .. units, "Read the rocking threshold on the active How to play tab.", function()
        settings.setValue("uiUnitLength", units)
      end, [[
        if (tab(".how-to-play", "]] .. role .. [[") && all(".how-to-play .htp-tab").some(el =>
          text(el).includes("rocking back and forth within ]] .. (units == "metric" and "3 m" or "10 ft") .. [[ in 4 s"))) return 1
      ]])
    end
  end

  steps.cleanup = function(ctx)
    local s = ctx.state
    restoreCar(s)
    if ctx.role ~= "you" then return end
    if s.panelHandler then copsAndRobbers.panel = s.panelHandler end
    if s.round then command(ctx, "stop") end
    if s.saved then cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "177-restore", values = s.saved}) end
    if s.restoreAuto then command(ctx, "auto on") end
    if s.units then settings.setValue("uiUnitLength", s.units) end
    if s.sighting then arcade.ui({action = "setting", key = "sighting", value = s.sighting}) end
    if s.helpWasOpen ~= nil then require("copsAndRobbers/hudfeed").help(s.helpWasOpen) end
    for name in pairs(s.opened or {}) do arcade.apps.close(name) end
    if s.opened then
      local apps = arcade.apps
      cnr_lib.send(ctx, "cnr_panel", {action = apps.isOpen("panel") and "open" or "close"})
      cnr_lib.send(ctx, "cnr_board", {action = apps.isOpen("board") and "open" or "close"})
    end
    if _G.cnrDisplayReading == s.callback then _G.cnrDisplayReading = nil end
  end
  return steps
end
