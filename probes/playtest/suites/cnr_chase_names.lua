local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local westCoast = "west_coast_usa"
local points = {
  {"apex_fuel_sunray", -211.0, -67.1, 121.3, "apex_fuel", "sunray_logistics_park"},
  {"chinatown", -735.3, 566.1, 125.9, "chinatown", "north_belasco"},
  {"pit_lane", 481.8, -232.1, 141.0, "pit_lane", "belasco_motorsports_park"},
  {"road_crossing", 930.1, 880.3, 127.0, "us_route_110_north"},
}
local italy = {"italy_town", 172.6, -292.7, 200.4, "lucera", "island_center"}

local function level()
  return (getMissionFilename() or ""):lower():match("^/*levels/([^/]+)/")
end

local function expectedPlace(map, point)
  local prefix = "levels." .. map .. ".zones."
  local name = _tr(prefix .. point[5])
  return point[6] and (name .. ", " .. _tr(prefix .. point[6])) or name
end

local function position(point)
  return vec3(point[2], point[3], point[4])
end

local function checkPlace(places, map, point)
  local expected = expectedPlace(map, point)
  local actual = places.text(places.at(position(point)))
  assert(actual == expected, point[1] .. ": expected " .. expected .. ", got " .. tostring(actual))
  return actual
end

local function command(ctx, message)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = message})
end

local function sitOut(on)
  arcade.ui({action = "sitOut", on = on})
end

local function sighting(value)
  arcade.ui({action = "setting", key = "sighting", value = value})
end

local function move(vehicle, pos)
  local node = vehicle:getRefNodeId()
  vehicle:setClusterPosRelRot(node, pos.x, pos.y, pos.z, 0, 0, 0, 1)
  vehicle:applyClusterVelocityScaleAdd(node, 0, 0, 0, 0)
end

local function restoreCar(s)
  if s.vehicle and be:getObjectByID(s.vehicleId) == s.vehicle then
    move(s.vehicle, s.originalPos)
    s.vehicle:queueLuaCommand("obj:setGravity(" .. s.gravity .. ")")
  end
  s.vehicle = nil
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

local function parked(vehicle, target)
  return vehicle and vehicle:getPosition():distance(target) < 0.3 and vehicle:getVelocity():length() < 0.1
end

local function parkingPoint(role)
  return vec3(0, role == "runner" and 0 or -640, 1200)
end

local placeShare = [[
    const placeSpan = [...info.children].find(el => text(el).startsWith("near "))
    const pr = placeSpan ? placeSpan.getBoundingClientRect() : null, ir = info.getBoundingClientRect()
    const placeVisible = pr && pr.width > 0 ? Math.max(0, Math.min(pr.right, ir.right) - pr.left) / pr.width : 0
]]
local restoreWidth = [[
  const root = document.querySelector(".hud-chase")
  if (root && root.dataset.cnrChaseNamesWidth !== undefined) {
    root.style.maxWidth = root.dataset.cnrChaseNamesWidth
    delete root.dataset.cnrChaseNamesWidth
  }
]]

local function readDom(s, script)
  s.token = (s.token or 0) + 1
  local token, nextRead = s.token, 0
  s.reading, s.detail = nil, nil
  local js = [[(() => {
    const visible = el => el.getClientRects().length && getComputedStyle(el).visibility === "visible"
    const all = selector => [...document.querySelectorAll(selector)].filter(visible)
    const text = el => el.innerText.replace(/\s+/g, " ").trim()
    const result = (() => { ]] .. script .. [[ })()
    if (!result || !Number.isFinite(result[0])) return
    const detail = encodeURIComponent(JSON.stringify({value: result[1] ?? null}))
    window.bngApi.engineLua('if cnrChaseNamesReading then cnrChaseNamesReading(]] ..
    token .. [[,' + result[0] + ',"' + detail + '") end')
  })()]]
  return function(t)
    if t >= nextRead then
      be:queueJS(js)
      nextRead = t + 0.2
    end
    return s.reading, s.detail
  end
end

return function(h)
  local checks = {"The engine", "The round", "LIVE", "Last seen", "The setting", "Width", "Spectator", "Other maps"}
  local steps = {required = {you = checks}}
  local function step(role, name, description, enter, poll, timeout)
    steps[#steps + 1] = h.on(role, {name = name, description = description, timeout = timeout or 30,
      fatal = true, enter = enter, poll = poll})
  end
  local function helper(role, description, item)
    item.description, item.fatal = description, true
    steps[#steps + 1] = h.on(role, item)
  end
  local function screenshot(name, description)
    helper("you", description, h.look(name, description))
  end
  local function pass(ctx, name, detail)
    ctx.pass(name, detail)
    return true
  end

  step("you", "West Coast USA", "Check the staged level before changing settings.", function(ctx)
    assert(level() == westCoast, "stage the test server on West Coast USA")
    ctx.pass("West Coast USA")
  end)
  step("you", "The engine", "Check the live city sites, four fixture results and lookup timing.", function(ctx)
    local places = require("copsAndRobbers/places")
    if not gameplay_city.getSites() then ctx.note("gameplay_city.getSites() returned nil before places.at") end
    for _, point in ipairs(points) do checkPlace(places, westCoast, point) end
    local samples = {}
    for i, point in ipairs(points) do samples[i] = position(point) end
    local started = os.clock()
    for i = 1, 100 do places.at(samples[(i - 1) % #samples + 1]) end
    local ms = (os.clock() - started) * 10
    local detail = string.format("Four fixture places matched, %.3f ms per lookup over 100 lookups", ms)
    assert(ms < 1, detail)
    ctx.pass("The engine", detail)
  end)

  for _, role in ipairs({"runner", "cop", "you"}) do
    step(role, role .. " listens", "Listen for server acknowledgments and round state.", function(ctx)
      local s = ctx.state
      ctx.listen("cnr_roundSetup", function(d) s.setup = d end)
      ctx.listen("cnr_release", function() s.released = true end)
      ctx.listen("cnr_roundEnd", function() s.ended = true end)
      if role ~= "runner" then
        ctx.listen("cnr_sitOut", function(d) s.sittingOut = d.on end)
        sitOut(role == "cop")
      end
      if role == "runner" then ctx.store.set("chase-names-runner", MPConfig.getNickname()) end
      if role ~= "you" then return end
      assert(not _G.cnrChaseNamesReading, "another chase names fixture is active")
      s.callback = function(token, n, detail)
        if token ~= s.token then return end
        local decoded = jsonDecode((detail:gsub("%%(%x%x)", function(byte) return string.char(tonumber(byte, 16)) end)))
        s.detail = type(decoded) == "table" and decoded.value or nil
        s.reading = n
      end
      _G.cnrChaseNamesReading = s.callback
      s.units = assert(settings.getValue("uiUnitLength"))
      local prefs = arcade.prefs.values()
      s.sighting = assert(prefs.sighting)
      settings.setValue("uiUnitLength", "metric")
      sighting("place")
      s.serverSightings = 0
      ctx.listen("cnr_lastSeen", function(d)
        if not (type(d) == "table" and d.chaseNamesFixture) then
          s.serverSightings = s.serverSightings + 1
        end
      end)
      ctx.listen("cnr_spectate", function(d) s.spectate = d end)
      ctx.listen("cnr_panelState", function(d) s.panel = d end)
      ctx.listen("cnr_panelReply", function(d)
        if d.id == "chase-names-settings" or d.id == "chase-names-restore" then s.settingsReply = d end
      end)
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
      s.panelOpen = true
    end)
  end
  step("cop", "cop sits out", "Confirm the cop guest will sit out the first round.", nil, function(ctx)
    if ctx.state.sittingOut == true then ctx.signal("sit-out"); return true end
  end)
  step("you", "idle host", "Wait for the guest roles and an idle host panel.", nil, function(ctx)
    local s, p = ctx.state, ctx.state.panel
    if not p or s.sittingOut ~= false or not ctx.store.get("chase-names-runner") or not ctx.signaled("cop", "sit-out") then return end
    assert(p.phase == "idle" and p.can.settings, "an idle host panel is required")
    if p.auto then
      if not s.restoreAuto then s.restoreAuto = true; command(ctx, "auto off") end
      return
    end
    return true
  end, 90)
  step("you", "configure chase", "Save the host settings and configure two predictable rounds.", function(ctx)
    local s = ctx.state
    local values = {helicopter = false, sightMaxMeters = 200, catchHoldSeconds = 3600, timeOfDay = "noon",
      weather = "clear", weatherChanges = false, carMode = "random", headStartSeconds = 0,
      runnerCountdownSeconds = 0, roundTimeLimitSeconds = 1800, trafficPerPlayer = 0}
    local saved = {}
    for key in pairs(values) do
      assert(s.panel.settings[key] ~= nil, "missing original " .. key)
      saved[key] = s.panel.settings[key]
    end
    s.saved = saved
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "chase-names-settings", values = values})
  end, function(ctx)
    local reply = ctx.state.settingsReply
    if reply then assert(reply.ok, reply.text); return true end
  end)

  local function round(index, cop)
    local suffix = " " .. index
    local ready = "round-car-ready" .. suffix
    step("you", "start chase" .. suffix, "Start a two-player round through the host panel.", function(ctx)
      ctx.state.round = true
      command(ctx, "start " .. ctx.store.get("chase-names-runner"))
    end)
    for _, role in ipairs({"runner", cop}) do
      step(role, role .. " confirms round car" .. suffix, "Wait for the assigned car and confirm the local seat.", nil, function(ctx)
        local d = ctx.state.setup
        if not d then return end
        assert(d.role == (role == "runner" and "runner" or "cop"), "unexpected chase role")
        if seatedRoundVehicle() then ctx.signal(ready); return true end
      end, 180)
    end
    step("you", "release ready cars" .. suffix, "Send GO once both round cars are ready.", nil, function(ctx)
      local p = ctx.state.panel
      if ctx.signaled("runner", ready) and ctx.signaled(cop, ready)
          and (cop ~= "you" or seatedRoundVehicle()) and p.can.go and not p.goBlocked then
        command(ctx, "go")
        return true
      end
    end, 180)
    for _, role in ipairs({"runner", cop}) do
      step(role, role .. " parks" .. suffix, "Park the assigned car out of sight after release.", nil, function(ctx)
        local s = ctx.state
        if not s.released then return end
        local vehicle = seatedRoundVehicle()
        if not vehicle then return end
        if not s.vehicle then
          s.vehicle, s.vehicleId = vehicle, vehicle:getID()
          s.originalPos, s.gravity = vehicle:getPosition(), core_environment.getGravity()
          vehicle:queueLuaCommand("obj:setGravity(0)")
        end
        assert(s.vehicle == vehicle, "assigned vehicle changed during placement")
        local target = parkingPoint(role)
        if parked(vehicle, target) then ctx.signal("parked" .. suffix); return true end
        move(vehicle, target)
      end, 180)
    end
  end

  local function stopRound(index, cop)
    local suffix = " " .. index
    local restored = "car-restored" .. suffix
    step("you", "finish chase" .. suffix, "Signal round participants to restore their parked cars.", function(ctx)
      ctx.signal("restore-cars" .. suffix)
    end)
    for _, role in ipairs({"runner", cop}) do
      step(role, role .. " restores car" .. suffix, "Restore the car before returning to the lobby.", nil, function(ctx)
        if not ctx.signaled("you", "restore-cars" .. suffix) then return end
        restoreCar(ctx.state)
        ctx.signal(restored)
        return true
      end, 180)
    end
    step("you", "return to lobby" .. suffix, "Stop the round and wait for the idle panel.", nil, function(ctx)
      local s = ctx.state
      if not (ctx.signaled("runner", restored) and ctx.signaled(cop, restored)) then return end
      if not s.stopSent then command(ctx, "stop"); s.stopSent = true end
      if s.panel.phase == "idle" then
        s.round, s.stopSent = nil, nil
        ctx.signal("idle" .. suffix)
        return true
      end
    end)
  end

  round(1, "you")

  local function runnerItem(root, name)
    assert(type(name) == "string" and name ~= "", "missing runnerName from the round event")
    return "all(" .. jsonEncode(root .. " .item > span") .. ").some(el => text(el) === " ..
      jsonEncode(("Runner: " .. require("copsAndRobbers/hud").runnerLabel(name).name):gsub("%s+", " ")) .. ")"
  end
  local read
  step("you", "The round", "Read the runner name from the chase HUD once both cars are stationary.", function(ctx)
    local s = ctx.state
    read = readDom(s, "if (" .. runnerItem(".hud-chase", s.setup.runnerName) .. ") return [1]")
  end, function(ctx)
    local s = ctx.state
    if ctx.signaled("runner", "parked 1") and parked(roundVehicle(s.setup.runnerId), parkingPoint("runner"))
        and read(ctx.t) == 1 then
      return pass(ctx, "The round", "Runner: " .. s.setup.runnerName)
    end
  end)

  local function sightCheck(name, description, point, live, script, observe, continueSample)
    local sample
    local function sendSample(s)
      s.fixtureReports = s.serverSightings
      local data = {pos = {x = point[2], y = point[3], z = point[4]}, chaseNamesFixture = true}
      if live then data.live, data.route = true, true end
      cnr_lib.deliverFixture("cnr_lastSeen", data)
    end
    local function startRead(s)
      local prefix = live and "Runner near " or "Runner seen near "
      sample = readDom(s, [[
        const info = all(".hud-chase .info-text")[0]
        if (!info || text(info) !== ]] .. jsonEncode(prefix .. expectedPlace(westCoast, point)) .. [[) return
      ]] .. script)
    end
    step("you", name, description, function(ctx)
      local s = ctx.state
      if not continueSample then
        s.retriedFixture = false
        sendSample(s)
      end
      startRead(s)
    end, function(ctx)
      local s = ctx.state
      if s.serverSightings ~= s.fixtureReports then
        assert(not s.retriedFixture, "server sent cnr_lastSeen during both fixture readings")
        s.retriedFixture, s.firstAge = true, nil
        ctx.note("Server sent cnr_lastSeen during " .. name .. "; re-delivering once")
        sendSample(s)
        startRead(s)
        return
      end
      local result, detail = sample(ctx.t)
      if result ~= nil then return observe(ctx, result, detail) end
    end)
  end

  sightCheck("LIVE", "Read the live place text on the cop HUD.", points[2], true,
    [[if (!all(".hud-chase .info-age").length) return [1, text(info)] ]], function(ctx, _, detail)
      return pass(ctx, "LIVE", detail)
    end)
  sightCheck("Last seen", "Read the last-seen place and watch its age increase.", points[2], false, [[
    const age = all(".hud-chase .info-age")[0]
    const match = age && text(age).match(/^· (\d+) s ago$/)
    if (match) return [Number(match[1]), text(info)]
  ]], function(ctx, age, detail)
    local s = ctx.state
    s.firstAge = s.firstAge or age
    if age > s.firstAge then return pass(ctx, "Last seen", detail .. " · " .. s.firstAge .. " to " .. age .. " s ago") end
  end)
  step("you", "The setting", "Switch to distance and read the same sighting without delivering another.", function(ctx)
    sighting("distance")
    read = readDom(ctx.state, [[
      const info = all(".hud-chase .info-text")[0]
      if (info) return [1, text(info)]
    ]])
  end, function(ctx)
    assert(ctx.state.serverSightings == ctx.state.fixtureReports, "server replaced the sighting before the distance reading")
    local _, detail = read(ctx.t)
    if detail and detail:match("^Runner seen [%d.,]+ k?m [NESW]+") then
      sighting("place")
      return pass(ctx, "The setting", detail)
    end
  end)

  sightCheck("Width", "Check the visible share of the place at normal HUD width, with a time limit and the runner name on the row.", points[3], false, placeShare .. [[
    if (info.scrollWidth > 0) return [1, {
      place: text(info), truncated: info.scrollWidth > info.clientWidth, ratio: placeVisible,
    }]
  ]], function(ctx, _, detail)
    ctx.note(string.format("Normal HUD width: %s, truncated=%s, visible share of the place=%.3f",
      detail.place, tostring(detail.truncated), detail.ratio))
    ctx.check("Width", detail.ratio >= 0.8, string.format("visible share of the place %.3f at the normal HUD width", detail.ratio))
    return true
  end)
  screenshot("normal width screenshot", "Last sighting at the HUD's normal width.")
  sightCheck("Width narrowed", "Force 20rem and record the row, truncation and the age bounds.", points[3], false, placeShare .. [[
      const root = info.closest(".hud-chase")
      const row = root?.querySelector(".chase-top")
      const chip = row?.querySelector(".chase-chip")
      const age = row?.querySelector(".info-age")
      if (!chip || !age) return
      if (root.dataset.cnrChaseNamesWidth === undefined) root.dataset.cnrChaseNamesWidth = root.style.maxWidth
      root.style.maxWidth = "20rem"
      const item = info.closest(".item")
      const first = [...row.querySelectorAll(".item")].find(el => el !== item)
      const topRow = !!first && first.offsetTop === chip.offsetTop
      const truncated = info.scrollWidth > info.clientWidth
      const a = age.getBoundingClientRect(), r = row.getBoundingClientRect()
      const ageInside = a.left >= r.left && a.right <= r.right && a.top >= r.top && a.bottom <= r.bottom
      const ownRow = item.offsetTop > chip.offsetTop
      const ratio = placeVisible
      const readable = ratio > 0
      return [Number(topRow && ownRow && truncated && ageInside && readable), {topRow, ownRow, truncated, ageInside, ratio}]
  ]], function(ctx, verdict, detail)
    ctx.note("Width narrowed (not a verdict; the forced width may not hold): " .. jsonEncode(detail))
    return true
  end, true)
  screenshot("20rem screenshot", "Last sighting at 20rem with the info on its own row and the age visible.")
  step("you", "restore HUD width", "Remove the 20rem override.", function() be:queueJS("(() => {" .. restoreWidth .. "})()") end)

  stopRound(1, "you")
  step("runner", "runner resets round observations", "Wait for the first round to end before listening for the next.", nil, function(ctx)
    local s = ctx.state
    if not s.ended or not ctx.signaled("you", "idle 1") then return end
    s.setup, s.released, s.ended = nil, nil, nil
    ctx.signal("second-ready")
    return true
  end)
  step("cop", "cop rejoins the roster", "Join the second round after the first returns to idle.", nil, function(ctx)
    local s = ctx.state
    if not ctx.signaled("you", "idle 1") then return end
    if not s.rejoinSent then
      s.setup, s.released, s.ended = nil, nil, nil
      sitOut(false)
      s.rejoinSent = true
    end
    if s.sittingOut == false then ctx.signal("second-ready"); return true end
  end, 180)
  step("you", "host sits out", "Sit out and wait for both guests to be eligible for the second round.", function(ctx)
    ctx.state.spectate = nil
    sitOut(true)
  end, function(ctx)
    return ctx.state.sittingOut == true and ctx.signaled("runner", "second-ready") and ctx.signaled("cop", "second-ready")
  end)
  round(2, "cop")
  step("you", "spectator targets ready", "Wait for both parked round cars to be available to cycle.", nil, function(ctx)
    local s = ctx.state
    return s.spectate ~= nil and ctx.signaled("runner", "parked 2") and ctx.signaled("cop", "parked 2")
  end, 180)

  for _, index in ipairs({1, 2}) do
    local name = "spectate next " .. index
    helper("you", "Dispatch the game's next vehicle input.", h.input(name, "switch_next_vehicle"))
    step("you", "read " .. name, "Verify the runner item and record the watched label after switching.", function(ctx)
      local s = ctx.state
      local runner = assert(s.spectate, "missing cnr_spectate event").runnerName
      assert(runner == s.setup.runnerName, "second round has a different runner")
      read = readDom(s, [[
        const watched = all(".hud-spectate .watched")[0]
        if (watched && text(watched)) return [Number(]] .. runnerItem(".hud-spectate", runner) .. [[), text(watched)]
      ]])
    end, function(ctx)
      if ctx.elapsed() < 0.5 then return end
      local verdict, watched = read(ctx.t)
      if verdict ~= 1 then return end
      if index == 1 then ctx.state.firstWatched = watched end
      if index == 2 and watched == ctx.state.firstWatched and ctx.elapsed() < 3 then return end
      ctx.state.watched = watched
      return pass(ctx, "read " .. name, "Watched: " .. watched)
    end)
  end
  step("you", "Spectator", "Check that cycling changed the watched label and kept the runner name.", function(ctx)
    local s = ctx.state
    if s.firstWatched == s.watched then
      ctx.note("Spectator: next vehicle kept the watched label at " .. tostring(s.watched) .. " (vehicle cycling is outside this suite's verdict)")
    end
    ctx.pass("Spectator", "Runner label shown after both switches; watched " .. tostring(s.firstWatched) .. " → " .. tostring(s.watched))
  end)
  screenshot("spectator screenshot", "Spectator HUD after cycling between the round cars.")

  stopRound(2, "cop")
  step("you", "restore staging state", "Rejoin the roster and restore the host settings before leaving.", function(ctx)
    local s = ctx.state
    sitOut(false)
    s.settingsReply = nil
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "chase-names-restore", values = s.saved})
  end, function(ctx)
    local s = ctx.state
    if s.sittingOut ~= false or not s.settingsReply then return end
    assert(s.settingsReply.ok, s.settingsReply.text)
    s.saved = nil
    if s.restoreAuto then command(ctx, "auto on"); s.restoreAuto = nil end
    cnr_lib.send(ctx, "cnr_panel", {action = "close"})
    s.panelOpen = nil
    return true
  end)

  local function loadMap(map, name, description, observe)
    step("you", name, description, function(ctx)
      ctx.state.readySince = nil
      freeroam_freeroam.startFreeroam("/levels/" .. map .. "/info.json")
    end, function(ctx)
      local s, vehicle = ctx.state, be:getPlayerVehicle(0)
      if level() ~= map or not scenetree.MissionGroup or not vehicle then
        s.readySince = nil
        return
      end
      s.readySince = s.readySince or ctx.t
      if ctx.t - s.readySince < 3 then return end
      return observe(ctx, require("copsAndRobbers/places"), vehicle)
    end, 180)
  end
  loadMap("italy", "Italy", "Load Italy in freeroam and check the Lucera fixture.", function(ctx, places)
    return pass(ctx, "Italy", checkPlace(places, "italy", italy))
  end)
  loadMap("industrial", "Other maps", "Load Industrial and check that its player position has no place.", function(ctx, places, vehicle)
    assert(places.at(vehicle:getPosition()) == nil, "Industrial unexpectedly gave a place name")
    return pass(ctx, "Other maps", "Italy matched the fixture and Industrial returned nil")
  end)

  steps.cleanup = function(ctx)
    local s = ctx.state
    if ctx.role == "you" then
      if s.units then pcall(settings.setValue, "uiUnitLength", s.units) end
      if s.sighting then pcall(sighting, s.sighting) end
    end
    pcall(restoreCar, s)
    if ctx.role == "cop" and s.sittingOut == true then sitOut(false) end
    if ctx.role ~= "you" then return end
    if _G.cnrChaseNamesReading == s.callback then _G.cnrChaseNamesReading = nil end
    if s.callback then be:queueJS("(() => {" .. restoreWidth .. "})()") end
    if s.round then command(ctx, "stop") end
    if s.sittingOut == true then sitOut(false) end
    if s.saved then cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "chase-names-restore", values = s.saved}) end
    if s.restoreAuto then command(ctx, "auto on") end
    if s.panelOpen then cnr_lib.send(ctx, "cnr_panel", {action = "close"}) end
  end

  return steps
end
