local HELP_FILE = "settings/cnr_help_seen.json"
local HELP_BACKUP = "settings/cnr_help_seen.playtest-backup.json"
local MODES_FILE = "/settings/cnr_vehicle_modes.json"
local MODES_TEST_FILE = "/settings/cnr_vehicle_modes.playtest.json"
local MODES_LEGACY_BACKUP = "/settings/cnr_vehicle_modes.playtest-backup.json"
local modes = {KEY = "grb_bhv", OTHER = {arcade = "realistic", realistic = "arcade"}}
local HELI_OBJECTS = {"cnr_heli_light", "cnr_heli_sound", "cnr_heli_van"}

local function restoreFile(path, saved)
  if saved.contents ~= nil then
    writeFile(path, saved.contents)
    assert(readFile(path) == saved.contents, "could not restore " .. path)
  elseif FS:fileExists(path) then
    FS:removeFile(path)
    assert(not FS:fileExists(path), "could not remove " .. path)
  end
end

function modes.recoverLegacy(ctx)
  if not FS:fileExists(MODES_LEGACY_BACKUP) then return end
  local kept = readFile(MODES_LEGACY_BACKUP)
  local exists = FS:fileExists(MODES_FILE)
  local current, problem
  if exists then current = readFile(MODES_FILE) end
  if kept == nil then
    problem = "the backup copy could not be read"
  elseif exists and current == nil then
    problem = MODES_FILE .. " could not be read"
  elseif exists and current ~= kept then
    problem = "the two files differ"
  elseif not exists then
    writeFile(MODES_FILE, kept)
    if readFile(MODES_FILE) ~= kept then problem = "the copy written to " .. MODES_FILE .. " did not read back completely" end
  end
  if not problem then
    FS:removeFile(MODES_LEGACY_BACKUP)
    if FS:fileExists(MODES_LEGACY_BACKUP) then problem = "the backup copy could not be removed" end
  end
  if problem then
    ctx.note("An interrupted earlier run left " .. MODES_LEGACY_BACKUP .. " next to " .. MODES_FILE .. ": " .. problem ..
      ". Both files are kept as they are; compare them by hand.")
  elseif not exists then
    ctx.note("Put the saved vehicle modes from " .. MODES_LEGACY_BACKUP .. ", left by an interrupted earlier run, back in " .. MODES_FILE .. ".")
  end
end

function modes.useTest()
  restoreFile(MODES_TEST_FILE, {})
  if arcade.cars.load(MODES_TEST_FILE) ~= MODES_TEST_FILE then
    arcade.cars.load()
    error("this build cannot keep vehicle modes in a test file; your saved vehicle modes were left alone", 0)
  end
end

function modes.ownsManager(watch)
  return arcade == watch.host and arcade.cars == watch.manager
end

function modes.leaveTest(watch)
  if not modes.ownsManager(watch) then return end
  local placement = watch.manager.roundPlacement and watch.manager.roundPlacement()
  if arcade.vehicleModes == watch.wrapper then
    local original = watch.original
    if placement == nil or placement ~= watch.placement then
      arcade.vehicleModes = original
    else
      arcade.vehicleModes = function(data, id, from, ...)
        if from ~= placement then return original(data, id, from, ...) end
      end
    end
  end
  local file = watch.manager.load()
  restoreFile(MODES_TEST_FILE, {})
  assert(file == MODES_FILE, "the manager did not return to " .. MODES_FILE)
end

function modes.change(watch, id, placement, object, original, target)
  local change = {id = id, placement = placement, object = object, original = original, target = target}
  watch.changes[id] = change
  return change
end

function modes.current(watch, change)
  if not modes.ownsManager(watch) or be:getObjectByID(change.id) ~= change.object then return false end
  return watch.changes[change.id] == change and (watch.manager.roundCar() ~= change.id or watch.manager.roundPlacement() == change.placement)
end

function modes.undoCommand(change)
  return string.format("if (controller.getState() or {}).%s == %q then controller.setState({%s = %q}) end ",
    modes.KEY, change.target, modes.KEY, change.original)
end

function modes.baselineReading(replies, id)
  local number, model, mode = tostring(replies[id]):match("^(%d+)|([^|]*)|(.*)$")
  if number then return {number = tonumber(number), model = model, mode = mode} end
end

function modes.undrive(watch)
  for _, change in pairs(watch.changes) do
    if modes.current(watch, change) then
      if change.replies then
        local read = modes.baselineReading(change.replies, change.id)
        if read and read.number == change.lastRead and read.model == change.model then change.original = read.mode end
      end
      if modes.OTHER[change.original] == change.target then change.object:queueLuaCommand(modes.undoCommand(change)) end
    end
  end
end

function modes.watch()
  local original = arcade.vehicleModes
  assert(type(original) == "function", "arcade.vehicleModes is unavailable")
  local watch = {original = original, host = arcade, manager = arcade.cars, captures = {}, changes = {}}
  watch.wrapper = function(data, id, placement, ...)
    if modes.ownsManager(watch) and id ~= nil and id == watch.manager.roundCar() and placement == watch.manager.roundPlacement() then
      local object = be:getObjectByID(id)
      local change = watch.changes[id]
      if change and (placement ~= change.placement or object ~= change.object) then watch.changes[id] = nil end
      watch.captures[#watch.captures + 1] = {id = id, placement = placement, object = object, data = data}
    end
    return original(data, id, placement, ...)
  end
  modes.useTest()
  arcade.vehicleModes = watch.wrapper
  return watch
end

function modes.captures(watch, id, placement, object)
  local count, last = 0, nil
  if id == nil or placement == nil then return count end
  for _, capture in ipairs(watch.captures) do
    if capture.id == id and capture.placement == placement and (not object or capture.object == object) then
      count, last = count + 1, capture.data
    end
  end
  return count, last
end

function modes.settings(model, data)
  local ok, carModes = pcall(require, "arcade/carModes")
  if not ok or type(carModes) ~= "table" or type(carModes.new) ~= "function" or type(carModes.remember) ~= "function" then return nil end
  local state, remembered
  ok, remembered = pcall(function()
    state = carModes.new()
    return carModes.remember(state, model, data)
  end)
  if not ok then return nil end
  return remembered == true and state.byModel[tostring(model)] or false
end

function modes.same(a, b)
  if type(a) == "number" and type(b) == "number" then
    return math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a), math.abs(b))
  end
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for key, value in pairs(a) do
    if not modes.same(value, b[key]) then return false end
  end
  for key in pairs(b) do
    if a[key] == nil then return false end
  end
  return true
end

function modes.captured(data)
  return type(data) == "table" and type(data.controller) == "table" and data.controller[modes.KEY] or nil
end

function modes.gameDefault()
  local game = settings
  return type(game) == "table" and type(game.getValue) == "function" and game.getValue("defaultGearboxBehavior") or nil
end

function modes.saved(model)
  local saved = jsonReadFile(MODES_TEST_FILE)
  return type(saved) == "table" and type(saved.byModel) == "table" and saved.byModel[model] or nil
end

-- Store absence explicitly so recovery can also remove a flag created by the test.
local function restoreHelp()
  local saved = jsonReadFile(HELP_BACKUP)
  assert(type(saved) == "table" and type(saved.seen) == "boolean"
    and (saved.contents == false or type(saved.contents) == "string"), "could not read " .. HELP_BACKUP)
  restoreFile(HELP_FILE, {contents = saved.contents or nil})
  require("arcade/apps").restoreHelpSeen(saved.seen)
  restoreFile(HELP_BACKUP, {})
end

local function saveHelp()
  if FS:fileExists(HELP_BACKUP) then restoreHelp() end
  local contents = readFile(HELP_FILE)
  assert(contents ~= nil or not FS:fileExists(HELP_FILE), "could not read " .. HELP_FILE)
  local saved = {contents = contents or false, seen = arcade.apps.helpSeen()}
  jsonWriteFile(HELP_BACKUP, saved, true)
  local copy = jsonReadFile(HELP_BACKUP)
  assert(type(copy) == "table" and copy.contents == saved.contents and copy.seen == saved.seen,
    "could not verify " .. HELP_BACKUP)
end

local function legacyPreferences(decoded)
  local prefs = {headlights = true, siren = false, beam = true, sound = true, model = true, lightning = true, hudHidden = false}
  for key in pairs(prefs) do
    if type(decoded[key]) == "boolean" then prefs[key] = decoded[key] end
  end
  local route = decoded.route
  prefs.route = (route == "always" or route == "never") and route or "sight"
  prefs.sighting = decoded.sighting == "distance" and "distance" or "place"
  return prefs
end

local function trafficData()
  return gameplay_traffic and gameplay_traffic.getTrafficData and gameplay_traffic.getTrafficData()
end

local function helicopterObjects(present, warm)
  for _, name in ipairs(HELI_OBJECTS) do
    if (scenetree.findObject(name) ~= nil) ~= present then return false end
  end
  return not warm or scenetree.findObject("cnr_heli_van_warm") == nil
end

local function blocked(action)
  local filter = core_input_actionFilter
  if filter and filter.isActionBlocked then return filter.isActionBlocked(action) == true end
end

local function unlocked()
  local filter = core_input_actionFilter
  if not (filter and filter.getGroup and filter.isActionBlocked) then return nil end
  for _, group in ipairs({"cnr_locked", "cnr_parts", "cnr_lightbar", "cnr_resetKey"}) do
    for _, action in ipairs(filter.getGroup(group) or {}) do
      if blocked(action) then return false end
    end
  end
  return true
end

local function observed(ctx, name, ok, detail)
  if ok == nil then ctx.skip(name, detail) else ctx.check(name, ok, detail) end
end

local cnr_lib = {}

function cnr_lib.send(ctx, event, payload, scope)
  local net = arcade and arcade.net
  if net then return net.send(event, payload, scope or net.scope()) end
  return ctx.send(event, payload)
end

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function flashes(on)
  arcade.ui({action = "setting", key = "lightning", value = on})
end

local function sitOut(on)
  arcade.ui({action = "sitOut", on = on})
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

local function unfreezeAI(ctx)
  local frozen = ctx.state.frozenAI
  if not frozen then return end
  local runners, cops = false, false
  for id, role in pairs(frozen) do
    local obj = be:getObjectByID(id)
    if obj then
      obj:queueLuaCommand("controller.setFreeze(0)")
      if role == "runner" then runners = true elseif role == "cop" then cops = true end
    end
  end
  if runners or cops then
    local ai = require("copsAndRobbers/ai")
    if runners then ai.releaseRunner() end
    if cops then
      local player = be:getPlayerVehicle(0)
      ai.releaseCops(player and player:getID() or nil)
    end
  end
  ctx.state.frozenAI, ctx.state.freezeEntries, ctx.state.nextFreezeAt = nil, nil, nil
end

local function freezeAI(ctx, entries)
  local frozen = ctx.state.frozenAI or {}
  ctx.state.frozenAI = frozen
  ctx.state.freezeEntries = ctx.state.freezeEntries or {}
  local ai = require("copsAndRobbers/ai")
  for _, entry in ipairs(entries) do
    if entry.role == "runner" or entry.role == "cop" then
      local id = entry.obj:getID()
      frozen[id] = entry.role
      ctx.state.freezeEntries[id] = entry.id
      ai.penalty(entry.id)
      entry.obj:queueLuaCommand('ai.setMode("disabled") controller.setFreeze(1)')
    end
  end
end

local restoredRig, trailerOf

local function restorePanel(saved)
  if not saved.open then
    arcade.apps.close("panel")
  elseif not arcade.apps.isOpen("panel") then
    arcade.ui({action = "toggleApp", name = "panel"})
  end
end

local function restoreNightHeadlights(saved)
  if not saved then return end
  for id, entry in pairs(saved) do
    local car = be:getObjectByID(id)
    if entry.lights ~= nil and car == entry.car then
      car:queueLuaCommand("electrics.setLightsState(" .. entry.lights .. ")")
    end
    saved[id] = nil
  end
end

local function cleanup(ctx, continuing)
  local s = ctx.state
  s.noteDarkRelease = nil
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn, s[key])
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  undo("frozenAI", function() unfreezeAI(ctx) end)
  undo("throttleId", function(id)
    local car = be:getObjectByID(id)
    if car then car:queueLuaCommand('input.event("throttle", 0, 2)') end
  end)
  undo("nightHeadlightReader", function(reader)
    if _G.cnrNightHeadlightReading == reader.callback then
      _G.cnrNightHeadlightReading = reader.previous
    end
  end)
  undo("nightHeadlights", restoreNightHeadlights)
  s.samplingNightRanges = nil
  s.nightRanges = nil
  undo("stopSightObservations", function(unsubscribe) unsubscribe() end)
  undo("originalSend", function(fn) require("copsAndRobbers/game").sendServer = fn end)
  undo("probeLoaded", function(name) extensions.unload(name) end)
  undo("vehicleProbe", function(reader)
    if _G.cnrReleaseVehicleReading == reader.callback then _G.cnrReleaseVehicleReading = reader.value end
  end)
  undo("unloaded", function()
    extensions.load("arcade")
    require("copsAndRobbers/hudfeed").connect(true)
    ctx.note("Reconnected HUD after reload (workaround for #117)")
  end)
  undo("helpBackup", restoreHelp)
  undo("reloadRoute", function(value) arcade.ui({action = "setting", key = "route", value = value}) end)
  local watch = s.modesWatch
  if not continuing then
    s.modeDriven = nil
    undo("modeUndo", modes.undrive)
  end
  undo("round", function()
    if watch then
      if not modes.ownsManager(watch) then return end
      local placement = watch.manager.roundPlacement and watch.manager.roundPlacement()
      if placement and watch.placement and placement ~= watch.placement then return end
      watch.placement = placement
    end
    command(ctx, "stop")
  end)
  if not continuing then undo("modesWatch", modes.leaveTest) end
  undo("panelLayout", restorePanel)
  undo("localSettings", function(values)
    for key, value in pairs(values) do arcade.ui({action = "setting", key = key, value = value}) end
  end)
  undo("paintBackup", function(saved) arcade.ui({action = "color", hex = saved.hex}) end)
  undo("flashesOff", function() flashes(true) end)
  undo("prefChanged", function() flashes(s.originalFlashes) end)
  undo("sittingOut", function() sitOut(false) end)
  undo("spareId", function(id)
    local vehicle = be:getObjectByID(id)
    if vehicle and vehicle:getID() == id then vehicle:delete() end
  end)
  if continuing then return end
  if not s.rigComplete then
    local tracked = false
    for _, key in ipairs({"spawnedTrailerId", "spawnedTruckId"}) do
      local id = s[key]
      local vehicle = id and be:getObjectByID(id)
      if vehicle and vehicle:getID() == id then tracked = true end
      undo(key, function(vid)
        local car = be:getObjectByID(vid)
        if car and car:getID() == vid then car:delete() end
      end)
    end
    if not tracked and s.truckPose and s.trailerPose then
      local found, truck, trailer, matches = pcall(restoredRig, s)
      if not found then
        ctx.fail("clean up restored rig", tostring(truck) .. "; remove the test truck and trailer by hand")
      elseif truck then
        for _, car in ipairs({trailer, truck}) do
          local id = car:getID()
          local ok, err = pcall(car.delete, car)
          if not ok then ctx.fail("clean up restored rig", "could not delete vehicle " .. id .. " (" .. tostring(err) .. "); remove it by hand") end
        end
      elseif matches > 1 then
        ctx.fail("clean up restored rig", matches .. " hitched rigs match the test rig's position; remove the test truck and trailer by hand")
      end
    end
  end
  if s.changed and next(s.changed) then
    local values, detail = originals(ctx)
    ctx.note("Original settings for the host to verify: " .. detail)
    if not s.leftServer then
      local ok, err = pcall(cnr_lib.send, ctx, "cnr_panel", {action = "settings", id = "step3-cleanup", values = values})
      if ok then s.changed = {} else ctx.fail("restore settings", tostring(err)) end
    end
  end
  undo("panelOpen", function() cnr_lib.send(ctx, "cnr_panel", {action = "close"}) end)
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

local function upvalue(fn, name)
  local i = 1
  while type(fn) == "function" do
    local key, value = debug.getupvalue(fn, i)
    if not key then return end
    if key == name then return value end
    i = i + 1
  end
end

local function eventTriggers()
  return assert(upvalue(AddEventHandler, "eventTriggers"), "AddEventHandler has no eventTriggers table")
end

local localFixtures = {
  cnr_lastSeen = true, cnr_boardState = true, cnr_panelState = true, cnr_stationList = true,
}

function cnr_lib.deliverFixture(event, payload)
  assert(localFixtures[event], "no local fixture for " .. event)
  local bytes = jsonEncode(payload)
  if not (arcade and arcade.net) then return TriggerClientEvent(event, bytes) end
  assert(arcade.net.scope(), "the local fixture needs an attached client")
  for _, callback in ipairs(eventTriggers()[event] or {}) do
    if callback.source == "copsAndRobbers" then
      local handler = assert(upvalue(callback.func, "handler"), "missing business handler for " .. event)
      return handler(bytes)
    end
  end
  error("missing " .. event .. " client handler")
end

local function checkHandlers(ctx, active)
  local targets = eventTriggers()
  local owners = {cnr_sky = "arcade", cnr_lightningPositions = "arcade", cnr_lightningClock = "arcade",
    cnr_trafficStart = "arcade", cnr_roundCars = "arcade", cnr_parkBystanderCars = "arcade"}
  if arcade and arcade.net then
    for _, event in ipairs({ "cnr_sessionChallenge", "cnr_sessionOffer", "cnr_sessionRestart",
      "cnr_sessionSnapshot", "cnr_sessionChanged" }) do owners[event] = "arcade" end
  end
  local gameEvents = [[planStart pickVehicle roundSetup spectate release heli countdown runnerGo
    paint penalty setupAI runnerShown notice top autoNext mode rules lobby myColor sitOut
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

local function stormObjects()
  local bolts, thunder = {}, {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if name:match("^cnr_lightning_bolt_") then bolts[name] = true end
    if name:match("^cnr_thunder_") then
      local emitter = scenetree.findObject(name)
      if emitter then thunder[emitter:getID()] = true end
    end
  end
  return bolts, thunder
end

local function recordNew(seen, current, baseline)
  for key in pairs(current) do
    if not baseline or not baseline[key] then seen[key] = true end
  end
end

local function boltCounts(bolts)
  local serials, segments = {}, 0
  for name in pairs(bolts) do
    segments = segments + 1
    local serial = name:match("^cnr_lightning_bolt_(%d+)_")
    if serial then serials[serial] = true end
  end
  local count = 0
  for _ in pairs(serials) do count = count + 1 end
  return count, segments
end

local function countSet(set)
  local count = 0
  for _ in pairs(set) do count = count + 1 end
  return count
end

local function remainingObjects(ctx, all)
  local left = {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if all and name:match("^cnr_") or name:match("^cnr_lightning") or name:match("^cnr_thunder") or
        name == "cnr_precipitation" or name == "cnr_rain_sound" then left[#left + 1] = name end
  end
  ctx.check("scene cleanup", #left == 0, #left .. " remaining " .. table.concat(left, ", "))
end

function trailerOf(truck)
  if not truck then return end
  local entry = core_trailerRespawn.getTrailerData()[truck:getID()]
  local id = type(entry) == "table" and entry.trailerId or entry
  if type(id) == "number" then return be:getObjectByID(id) end
end

local function pose(car)
  local d = car:getDirectionVector()
  return {model = car:getJBeamFilename(), pos = car:getPosition(), heading = math.deg((math.atan2 or math.atan)(d.x, d.y))}
end

function restoredRig(s)
  local function matches(car, saved)
    return car and saved and car:getJBeamFilename() == saved.model and car:getPosition():distance(saved.pos) <= 5
  end
  local own = MPVehicleGE and MPVehicleGE.isOwn
  local function owned(car)
    return not own or own(car:getID()) == true
  end
  local foundTruck, foundTrailer, count = nil, nil, 0
  for i = 0, be:getObjectCount() - 1 do
    local truck = be:getObject(i)
    if matches(truck, s.truckPose) and owned(truck) then
      local trailer = trailerOf(truck)
      if trailer and matches(trailer, s.trailerPose) and owned(trailer) then
        foundTruck, foundTrailer, count = truck, trailer, count + 1
      end
    end
  end
  if count == 1 then return foundTruck, foundTrailer, 1 end
  return nil, nil, count
end

local function checkPose(ctx, name, car, saved)
  if not car then ctx.fail(name, "vehicle missing") return end
  local current = pose(car)
  local distance = current.pos:distance(saved.pos)
  local angle = math.abs((current.heading - saved.heading + 180) % 360 - 180)
  ctx.check(name, current.model == saved.model and distance <= 0.5 and angle <= 2,
    string.format("%s (expected %s), %.3f m, %.2f degrees", current.model, saved.model, distance, angle))
end

local function receiveNightRange(ranges, row)
  if type(row.lamps) ~= "boolean"
      or type(row.street) ~= "number" or not (row.street >= 0 and row.street < math.huge)
      or type(row.range) ~= "number"
      or not (row.range >= 0 and row.range < math.huge) then return end
  if row.street > 0 and row.lamps then return end
  local key = row.street > 0 and "lit" or (row.lamps and "lamps" or "dark")
  local sample = ranges[key]
  if sample then
    sample.min, sample.max = math.min(sample.min, row.range), math.max(sample.max, row.range)
  else
    ranges[key] = {min = row.range, max = row.range}
  end
end

local function captureSight(ctx, probeName)
  local s = ctx.state
  local note = ctx.note
  s.sightRows = {}
  local game = require("copsAndRobbers/game")
  s.originalSend = game.sendServer
  local send, last = s.originalSend, {}
  game.sendServer = function(event, payload, ...)
    if event == "cnr_sight" and type(payload) == "table" then
      local who = payload.aiId ~= nil and tostring(payload.aiId) or "human"
      local state = payload.seen and "in" or "out"
      if last[who] ~= state then
        last[who] = state
        local line = "cnr_sight cop " .. who .. ": runner " .. (payload.seen and "in sight" or "out of sight")
        s.sightRows[#s.sightRows + 1] = line
        note(line)
      end
    end
    return send(event, payload, ...)
  end
  probeName = probeName or "cnrCopSightProbe"
  local alreadyLoaded = loaded(probeName)
  if not alreadyLoaded then pcall(extensions.load, probeName) end
  local probe = _G[probeName]
  s.sightProbeStatus = nil
  s.probeLoaded = probe ~= nil and not alreadyLoaded and probeName
  if not probe then
    s.sightProbeStatus = "Optional cnrCopSightProbe missing."
  elseif type(probe.subscribeObservations) ~= "function" then
    s.sightProbeStatus = "Optional cnrCopSightProbe needs the version with observation subscriptions."
  else
    local lastRangeAt
    local ok, err = pcall(function()
      s.stopSightObservations = probe.subscribeObservations(function(row, encoded)
        if s.samplingNightRanges then receiveNightRange(s.nightRanges, row) end
        if not lastRangeAt or ctx.t - lastRangeAt >= 2 then
          lastRangeAt = ctx.t
          note("cnrCopSightProbe observation " .. encoded)
        end
      end)
      probe.trace()
    end)
    if not ok then s.sightProbeStatus = "Optional cnrCopSightProbe could not trace: " .. tostring(err) end
  end
  if s.sightProbeStatus then note(s.sightProbeStatus) end
end

local SIGHT_MAX = 400

local SPOTS = {
  west_coast_usa = {
    lookBack = {
      player = {x = -454.4, y = -61.0, z = 108.7, dx = 0.693, dy = 0.721},
      runner = {x = -634.6, y = -248.5, z = 105.8, dx = 0.693, dy = 0.721},
    },
    side = {
      player = {x = -454.4, y = -61.0, z = 108.7, dx = -0.721, dy = 0.693},
      runner = {x = -634.6, y = -248.5, z = 105.8, dx = 0.693, dy = 0.721},
    },
    wall = {
      player = {x = -648.4, y = -262.9, z = 105.6, dx = -0.01, dy = -1.0},
      runner = {x = -649.7, y = -392.9, z = 104.9, dx = -0.96, dy = -0.29},
    },
    rainCovered = {x = -704.5, y = 750.3, z = 88.3, dx = 0.20, dy = -0.98},
    rainOpen = {x = -723.7, y = 725.2, z = 91.7, dx = 0.20, dy = -0.98},
    helicopter = {x = -483.7, y = 493.3, z = 97.5, dx = 0.71, dy = 0.70},
    nightLit = {x = -92.5, y = 665.2, z = 74.7, dx = -1.0, dy = 0.0},
    nightDark = {x = -305.4, y = 173.8, z = 90.8, dx = -0.731, dy = -0.683},
    rig = {x = -164.4, y = -128.7, z = 119.4, dx = -0.809, dy = -0.588},
  },
}

local function chooseNightDistance(darkOff, darkOn, litOff)
  local high = math.min(darkOn, litOff)
  if high > darkOff then return (darkOff + high) / 2 end
end

local function groundPose(spot, ahead, reversed)
  local length = math.sqrt(spot.dx * spot.dx + spot.dy * spot.dy)
  local hx, hy = spot.dx / length, spot.dy / length
  local x, y = spot.x + hx * (ahead or 0), spot.y + hy * (ahead or 0)
  local down = vec3(0, 0, -1)
  local origin = vec3(x, y, spot.z + 3)
  local distance = castRayStatic(origin, down, 10)
  local reach = 10
  if type(distance) ~= "number" or distance < 0 or distance >= reach then
    origin = vec3(x, y, spot.z + 30)
    reach = 80
    distance = castRayStatic(origin, down, reach)
  end
  assert(type(distance) == "number" and distance >= 0 and distance < reach, "no ground at the spot")
  local sign = reversed and -1 or 1
  return vec3(x, y, origin.z - distance + 0.5), vec3(hx * sign, hy * sign, 0)
end

local function placeCars(ctx, list)
  ctx.state.placed, ctx.state.placedTargets = {}, {}
  for _, item in ipairs(list) do
    local pos, dir = groundPose(item.spot, item.ahead, item.reversed)
    local rotation = quatFromDir(dir, vec3(0, 0, 1))
    if item.keep then
      ctx.state.placed[#ctx.state.placed + 1] = item.obj:getID()
      ctx.state.placedTargets[item.obj:getID()] = pos
      goto continue
    end
    local player = be:getPlayerVehicle(0)
    local isPlayer = player and player:getID() == item.obj:getID()
    if item.preservePhysics then
      local node = item.obj:getRefNodeId()
      local target = quat(0, 0, 1, 0) * rotation
      local delta = quat(item.obj:getClusterRotationSlow(node)):inversed() * target
      item.obj:setClusterPosRelRot(node, pos.x, pos.y, pos.z, delta.x, delta.y, delta.z, delta.w)
      item.obj:applyClusterVelocityScaleAdd(node, 0, 0, 0, 0)
    elseif spawn and spawn.safeTeleport and not isPlayer then
      spawn.safeTeleport(item.obj, pos, rotation)
    else
      item.obj:setPositionRotation(pos.x, pos.y, pos.z, rotation.x, rotation.y, rotation.z, rotation.w)
    end
    ctx.state.placed[#ctx.state.placed + 1] = item.obj:getID()
    ctx.state.placedTargets[item.obj:getID()] = pos
    ::continue::
  end
end

local function aiRunner()
  for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
    if entry.role == "runner" then return entry.obj end
  end
  error("AI runner missing", 0)
end

local function markSight(ctx)
  ctx.state.sightMark = #ctx.state.sightRows
end

local function sightSince(ctx, text, from)
  local rows = ctx.state.sightRows
  for i = (from or ctx.state.sightMark) + 1, #rows do
    if rows[i]:find(text, 1, true) then return i end
  end
end

local function lastSightState(ctx, who, upto)
  local rows = ctx.state.sightRows
  local prefix = "cnr_sight cop " .. tostring(who) .. ": runner "
  for i = math.min(upto or #rows, #rows), 1, -1 do
    local row = rows[i]
    if row:sub(1, #prefix) == prefix then
      local rest = row:sub(#prefix + 1)
      if rest:sub(1, 2) == "in" then return "in" end
      if rest:sub(1, 3) == "out" then return "out" end
    end
  end
end

local function copState(ctx, id)
  return lastSightState(ctx, id)
end

local function alignRig(truck, trailer)
  local caches = core_vehicles.vehsCouplerCache
  for towNode, ball in pairs(caches[truck:getID()]) do
    for trailerNode, socket in pairs(caches[trailer:getID()]) do
      if ball.couplerTag and socket.tag == ball.couplerTag then
        local pos = truck:getPosition() + truck:getNodePosition(towNode) - trailer:getNodePosition(trailerNode)
        trailer:setClusterPosRelRot(-1, pos.x, pos.y, pos.z, 0, 0, 0, 1)
        return
      end
    end
  end
  error("no matching coupler nodes", 0)
end

return function(helpers, areas, options)
  if helpers == nil then return cnr_lib end
  if type(areas) ~= "table" then
    error("cnr_lib is a library, not a suite; run cnr_all or one of the area suites (cnr_weather, cnr_reload, cnr_rig, cnr_throttle, cnr_helicopter, cnr_howtoplay, cnr_sight, cnr_night, cnr_traffic, cnr_locks, cnr_cars, cnr_mapchange) or cnr_vehicle_modes", 0)
  end
  local steps = {cleanup = cleanup, SPOTS = SPOTS, chooseNightDistance = chooseNightDistance, lastSightState = lastSightState}
  local group = "preflight"
  local condition

  local function when(cond, fn)
    local outer = condition
    condition = outer and function(ctx) return outer(ctx) and cond(ctx) end or cond
    fn()
    condition = outer
  end
  local spots = options and options.spots or SPOTS
  local function currentSpots()
    local file = getMissionFilename and getMissionFilename()
    local level = type(file) == "string" and file:lower():match("levels/([^/]+)/")
    return level and spots[level] or nil
  end
  local function onSpots() return currentSpots() ~= nil end
  local function noSpots() return currentSpots() == nil end
  local function onNight(ctx) return currentSpots() ~= nil and ctx.state.night ~= nil end

  local function add(step, question)
    local section = group
    local cond = condition
    step.active = function(ctx)
      if not cond then return true end
      return cond(ctx) and true or false
    end
    if not step.description then
      step.description, step.generic = "Waiting for " .. step.name .. ".", true
    end
    local enter, poll, timedOut = step.enter, step.poll, step.onTimeout
    local nextStatus, lastStatus = 0, nil
    local function guarded(ctx, fn)
      local ok, value = pcall(fn, ctx)
      if ok then return value end
      cleanup(ctx, true)
      ctx.fail(step.name, tostring(value))
      ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, nil
      return true
    end
    step.enter = function(ctx)
      nextStatus, lastStatus = 0, nil
      if not step.active(ctx) then return end
      if ctx.state.failedGroup == section then
        ctx.skip(step.name, "skipped after " .. ctx.state.failedStep .. " failed" .. (ctx.state.failedReason and ": " .. ctx.state.failedReason or ""))
      elseif ctx.state.round and ctx.state.unexpectedRoundEnd then
        cleanup(ctx, true)
        ctx.fail(step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd))
        ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd)
      elseif enter then
        return guarded(ctx, enter)
      end
    end
    step.poll = function(ctx)
      if not step.active(ctx) then return true end
      if ctx.state.freezeEntries and ctx.t >= (ctx.state.nextFreezeAt or 0) then
        guarded(ctx, function(c)
          local ai = require("copsAndRobbers/ai")
          for _, id in pairs(c.state.freezeEntries) do ai.penalty(id) end
          c.state.nextFreezeAt = c.t + 0.5
        end)
      end
      if ctx.state.failedGroup == section then return step.fatal and "abort" or true end
      if ctx.state.round and ctx.state.unexpectedRoundEnd then
        cleanup(ctx, true)
        ctx.fail(step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd))
        ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd)
        return step.fatal and "abort" or true
      end
      if not poll then return true end
      local result = guarded(ctx, function(c)
        local say = c.say
        if say then
          c.say = function(text)
            if text ~= lastStatus and c.t >= nextStatus then nextStatus, lastStatus = c.t + 5, text say(text) end
          end
        end
        local ok, value = pcall(poll, c)
        c.say = say
        if not ok then error(value, 0) end
        return value
      end)
      if step.fatal and ctx.state.failedGroup == section then return "abort" end
      return result
    end
    step.onTimeout = function(ctx)
      if question then return timedOut(ctx) end
      cleanup(ctx, true)
      ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, nil
      if timedOut then timedOut(ctx) end
    end
    steps[#steps + 1] = step
  end

  local function run(label, description, fn)
    local step = helpers.action(group .. " / " .. label, fn)
    step.description = description
    add(step)
  end
  local function wait(seconds, label, description)
    local step = helpers.wait(group .. " / " .. (label or "wait " .. seconds .. " s"), seconds)
    step.description = description or "Waiting " .. seconds .. " seconds for the current scene to settle."
    step.generic = not description
    add(step)
  end
  local function ask(label, question, description, timeout)
    local step = helpers.ask(group .. " / " .. label, question, timeout or 300)
    step.description = description
    add(step, true)
  end
  local function poll(label, timeout, description, fn, enter, fatal)
    local step = {name = group .. " / " .. label, timeout = timeout, description = description, enter = enter, poll = fn, fatal = fatal}
    add(step)
    return step
  end
  local function idle(ctx) return ctx.state.panel.phase == "idle" end
  local function awaitIdle(label)
    poll(label, 30, "Waiting up to 30 seconds for the server to return to idle after the practice.", function(ctx) if idle(ctx) then return true end end)
  end
  local function settle(label, notePositions)
    local quietSince
    local step = poll(label, 30, "Waiting up to 30 seconds for the placed cars to stand still (under 0.3 m/s for one second).", function(ctx)
      local moving = false
      for _, id in ipairs(ctx.state.placed or {}) do
        local car = be:getObjectByID(id)
        local speed = car and car:getVelocity():length()
        if speed and speed > 100 then return end
        if not speed or speed >= 0.3 then moving = true end
      end
      if moving then
        quietSince = nil
        return
      end
      quietSince = quietSince or ctx.t
      if ctx.t - quietSince < 1 then return end
      if notePositions then notePositions(ctx, "at settle") end
      for id, target in pairs(ctx.state.placedTargets or {}) do
        local car = be:getObjectByID(id)
        local off = car and car:getPosition():distance(target)
        if not off or off > 5 then
          error(string.format("placement did not hold: car %d is %s m from its spot", id, off and string.format("%.0f", off) or "missing"), 0)
        end
      end
      return true
    end, function(ctx)
      quietSince = nil
      if notePositions then notePositions(ctx, "entering settle") end
    end)
    if notePositions then
      local timeout = step.onTimeout
      step.onTimeout = function(ctx)
        local ok, err = pcall(notePositions, ctx, "at settle timeout")
        timeout(ctx)
        if not ok then error(err, 0) end
      end
    end
  end
  local function waitSightOut(label, who)
    poll(label, 12, "Waiting up to ten seconds until the cop no longer sees the runner, so the next check starts from out of sight.", function(ctx)
      local id = who(ctx)
      if lastSightState(ctx, id) ~= "in" then return true end
      if ctx.elapsed() >= 10 then
        ctx.state.stillSeen = ctx.state.stillSeen or {}
        ctx.state.stillSeen[tostring(id)] = true
        return true
      end
    end, function(ctx) if ctx.state.stillSeen then ctx.state.stillSeen[tostring(who(ctx))] = nil end end)
  end
  local function awaitAI(role, description)
    poll("AI released", 15, description, function(ctx)
      if not ctx.state.releaseSeen or ctx.state.panel.phase ~= "running" then return end
      local found = false
      for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
        if entry.role == role then found = true end
        if (entry.role == role or role == "runner" and entry.role == "cop") and not entry.reported then return end
      end
      return found
    end)
  end
  local function placePlayer(ctx, spot)
    placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot}})
  end
  local function settings(values, restoring, fatal)
    local name = restoring and "restore host settings" or group .. " settings"
    local id = "step3-" .. name
    local sent = false
    poll(name, 30, (restoring and "Restoring" or "Saving") .. " host settings and waiting up to 30 seconds for confirmation.", function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        if restoring then values = originals(ctx) end
        if type(values) == "function" then values = values(s) end
        if not values then return true end
        for key in pairs(values) do
          assert(s.saved[key] ~= nil, "missing original " .. key)
          s.changed[key] = true
        end
        cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = id, values = values})
        sent = true
      end
      local r = s.replies[id]
      if not r then return end
      assert(r.ok == true, tostring(r.text))
      ctx.pass(name, tostring(r.text or "accepted"))
      if restoring then s.changed = {} end
      return true
    end, nil, restoring or fatal)
  end
  local function startPractice(ctx, role, spectator)
    local s = ctx.state
    s.sittingOut = spectator
    sitOut(spectator)
    s.round = true
    s.releaseSeen = false
    s.expectedRoundEnd, s.unexpectedRoundEnd = nil, nil
    command(ctx, "test " .. role)
  end
  local function practice(role, spectator, label)
    local sent = false
    poll(label or "practice prep", 90, "Starting a " .. role .. " practice and waiting up to 90 seconds for preparation.", function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        startPractice(ctx, role, spectator)
        sent = true
      end
      if s.panel.phase == "prep" or s.panel.phase == "ready" then
        ctx.pass(label or "practice prep", "test " .. role .. ", phase " .. s.panel.phase)
        return true
      end
    end)
  end
  local function go(after, before)
    poll("go", 60, "The suite presses GO itself as soon as the round allows it; nothing to do.", function(ctx)
      local p = ctx.state.panel
      if (p.phase == "prep" or p.phase == "ready") and p.can and p.can.go and not p.goBlocked then
        if before then before(ctx) end
        command(ctx, "go")
        if after then after(ctx) end
        return true
      end
    end)
  end
  local function finishRound(how, ready)
    run(how .. " round", "Ending the round with " .. how .. ".", function(ctx) ctx.state.expectedRoundEnd = true command(ctx, how) end)
    poll("back to idle after " .. how, 20, ready and "Waiting up to 20 seconds for the round to end and the rig to return to its original position." or "Waiting up to 20 seconds for the round to end and the server to return to idle.", function(ctx)
      if idle(ctx) and (not ready or ready(ctx)) then
        ctx.state.round = nil
        cleanup(ctx, true)
        return true
      end
    end)
  end

  poll("connected and idle", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.", function(ctx)
    local s = ctx.state
    if not s.panel then return end
    if not idle(ctx) then
      ctx.fail("preflight", "stop the round first (phase " .. tostring(s.panel.phase) .. ")")
      return "abort"
    end
    assert(type(s.panel.settings) == "table", "missing panel settings")
    s.saved, s.changed = s.panel.settings, {}
    s.static, s.sliding = grip()
    local prefs = arcade and arcade.prefs and arcade.prefs.values()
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
    ctx.listen("cnr_release", function()
      s.releaseSeen = true
      local note = s.noteDarkRelease
      if note then
        s.noteDarkRelease = nil
        note(ctx, "on cnr_release")
      end
    end)
    ctx.listen("cnr_roundEnd", function(data)
      if s.round and not s.expectedRoundEnd then s.unexpectedRoundEnd = tostring(data and data.reason) end
    end)
    s.panelOpen = true
    cnr_lib.send(ctx, "cnr_panel", {action = "open"})
  end, true)

  settings(function(s)
    return {catchHoldSeconds = 3600, runnerCountdownSeconds = 0, headStartSeconds = 0, carMode = s.saved.carMode == "evolving" and "random" or nil}
  end, false, true)


  local function localSetting(ctx, key, value)
    local s = ctx.state
    s.localSettings = s.localSettings or {}
    if s.localSettings[key] == nil then s.localSettings[key] = arcade.prefs.values()[key] end
    arcade.ui({action = "setting", key = key, value = value})
  end

  local function vehicleReader(ctx)
    local token, replies = tostring({}), {}
    if not ctx.state.vehicleProbe then ctx.state.vehicleProbe = {value = _G.cnrReleaseVehicleReading} end
    ctx.state.vehicleProbe.callback = function(key, id, value)
      if key == token then replies[id] = value end
    end
    _G.cnrReleaseVehicleReading = ctx.state.vehicleProbe.callback
    return token, replies
  end

  local function askVehicle(object, token, id, expression, before)
    local callback = string.format("if cnrReleaseVehicleReading then cnrReleaseVehicleReading(%q,%d,", token, id)
    object:queueLuaCommand((before or "") .. "local value = (" .. expression .. "); obj:queueGameEngineLua(" ..
      string.format("%q", callback) .. " .. tostring(value) .. ' ) end')")
  end

  local function vehicleRead(label, description, ids, expression, matches, originals)
    local token, replies, nextRead
    poll(label, 15, description, function(ctx)
      local targets = ids(ctx)
      local expected = originals and originals(ctx)
      if expected then
        for _, id in ipairs(targets or {}) do
          local current = be:getObjectByID(id)
          if current == nil or current ~= expected[id] then
            ctx.check(label, false, "vehicle " .. tostring(id) .. (current and " was replaced by another vehicle" or " disappeared") ..
              " before the reading finished")
            return true
          end
        end
      end
      if ctx.elapsed() >= 14 then
        local complete = targets and #targets > 0
        for _, id in ipairs(targets or {}) do
          if replies[id] == nil then complete = false end
        end
        if complete then ctx.check(label, false, "vehicle readings did not reach the expected state")
        else ctx.skip(label, "required vehicles or vehicle Lua replies were unavailable") end
        return true
      end
      if not targets or #targets == 0 then return end
      local all = true
      for _, id in ipairs(targets) do
        if replies[id] == nil or not matches(replies[id], ctx) then all = false end
      end
      if all then ctx.pass(label, #targets .. " vehicle Lua replies matched") return true end
      if ctx.t < nextRead then return end
      nextRead = ctx.t + 0.5
      for _, id in ipairs(targets) do
        local object = be:getObjectByID(id)
        if object then askVehicle(object, token, id, expression) end
      end
    end, function(ctx)
      token, replies = vehicleReader(ctx)
      nextRead = 0
    end)
  end

  local function placedRoundCar(ctx)
    local car = arcade.cars.roundCar()
    return car and not arcade.cars.pending() and be:getObjectByID(car) and {car} or nil
  end

  local function trafficIds()
    local ids = {}
    for id, entry in pairs(trafficData() or {}) do
      if entry.isAi and be:getObjectByID(id) then ids[#ids + 1] = id end
    end
    return ids
  end

  local function checkNoTraffic(ctx)
    local data = trafficData()
    if type(data) ~= "table" then return ctx.skip("traffic cleared", "gameplay_traffic.getTrafficData unavailable") end
    ctx.check("traffic cleared", not next(data), "gameplay_traffic.getTrafficData")
  end

  local function waitHelicopter()
    poll("helicopter objects live", 32, "Waiting up to 30 seconds for the helicopter light, sound and model to appear.", function(ctx)
      if helicopterObjects(true) then
        ctx.state.heliSeen = true
        ctx.pass("helicopter objects live", table.concat(HELI_OBJECTS, ", "))
        return true
      end
      if ctx.elapsed() >= 30 then
        ctx.fail("helicopter objects live", "light, sound and model were not all present")
        return true
      end
    end, function(ctx) ctx.state.heliSeen = nil end)
  end

  local function requireStorm(ctx)
    local phase, weather = ctx.state.panel.phase, arcade.conditions.weather()
    assert(phase == "running" and weather == "thunderstorm",
      "expected an active thunderstorm chase, saw " .. tostring(phase) .. " / " .. tostring(weather))
  end
  local function awaitStormRunning()
    poll("storm chase running", 30, "Waiting up to 30 seconds for the thunderstorm chase to start.", function(ctx)
      if ctx.state.panel.phase == "running" then
        requireStorm(ctx)
        return true
      end
    end)
  end
  local function awaitStormEffects()
    local nextScan, seenBolts, seenThunder = 0, {}, {}
    poll("storm effects ready", 30, "Waiting up to 30 seconds for rain, a lightning bolt and thunder before continuing.", function(ctx)
      if ctx.t < nextScan then return end
      nextScan = ctx.t + 0.25
      local bolts, thunder = stormObjects()
      recordNew(seenBolts, bolts)
      recordNew(seenThunder, thunder)
      if scenetree.findObject("cnr_precipitation") and next(seenBolts) and next(seenThunder) then return true end
    end, function() nextScan, seenBolts, seenThunder = 0, {}, {} end)
  end

  local areas_ = {}
  areas_.weather = function()
    group = "#73 load"
    run("extensions and handlers", "Checking that the extensions and event handlers are loaded.", function(ctx)
      ctx.check("extensions loaded", loaded("arcade") and loaded("copsAndRobbers"), "arcade=" .. tostring(loaded("arcade")) .. ", copsAndRobbers=" .. tostring(loaded("copsAndRobbers")))
      checkHandlers(ctx, true)
    end)
    ask("HUD and panel", "Are the Cops and Robbers HUD and host panel showing?", "Check that the HUD and host panel are visible, then answer in the app within five minutes.")

    group = "#73 rain roof"
    settings({weather = "rain", timeOfDay = "noon", weatherChanges = false,
      runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0})
    practice("cop", false)
    local nextRainCheck = 0
    poll("wet asphalt and rain objects", 20, "Waiting up to 20 seconds for rain and wet asphalt to appear in preparation.", function(ctx)
      if ctx.t < nextRainCheck then return end
      nextRainCheck = ctx.t + 0.25
      local static = grip()
      if static < ctx.state.static and scenetree.findObject("cnr_precipitation") and scenetree.findObject("cnr_rain_sound") then
        ctx.pass("rain in prep", "precipitation and rain sound present, asphalt " .. static .. " below dry " .. ctx.state.static)
        return true
      end
    end)
    go()
    when(noSpots, function()
      ask("rain under cover", "Can you see and hear rain? Drive under a roof (canopy, bridge, tunnel): does the rain go quiet, and come back outside?", "Drive under cover and back into the rain, then answer about the sound and visuals within five minutes.")
    end)
    local function roofCheck(name, expected)
      return function(ctx)
        local roofed = arcade.conditions.roofedAt(assert(be:getPlayerVehicle(0), "player vehicle missing"):getPosition())
        ctx.check(name, roofed == expected, "roofedAt=" .. tostring(roofed))
      end
    end
    when(onSpots, function()
      poll("wait for release", 15, "Waiting up to 15 seconds for the release, so the game keeps the move.", function(ctx)
        return ctx.state.releaseSeen and ctx.state.panel.phase == "running"
      end)
      run("place at covered spot", "Placing your car on level 2 of the parking garage, under a roof.", function(ctx) placePlayer(ctx, currentSpots().rainCovered) end)
      settle("settle under cover")
      run("check roof overhead", "Checking that the game sees a roof above your car.", roofCheck("under a roof", true))
      ask("rain quiet under cover", "Is the rain quiet here?", "Listen to the rain under the garage roof, then answer within five minutes.")
    end)
    finishRound("end")

    group = "#73 rain roof open"
    when(onSpots, function()
      practice("cop", false)
      go()
      poll("wait for release", 15, "Waiting up to 15 seconds for the release, so the game keeps the move.", function(ctx)
        return ctx.state.releaseSeen and ctx.state.panel.phase == "running"
      end)
      run("place at open spot", "Placing your car outside the garage, in the open, right after GO so the game keeps the move.", function(ctx) placePlayer(ctx, currentSpots().rainOpen) end)
      settle("settle in the open")
      run("check open sky", "Checking that the game sees no roof above your car.", roofCheck("open sky", false))
      ask("rain back in the open", "Does the rain come back?", "Listen to the rain in the open, then answer within five minutes.")
      finishRound("end")
    end)

    group = "#73 rain"
    settings({weather = "rain", timeOfDay = "noon", weatherChanges = true,
      weatherChangeMinMinutes = 1, weatherChangeMaxMinutes = 1, badWeatherChancePercent = 0,
      runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0})
    practice("cop", false)
    go()
    poll("weather changes from rain", 120, "Waiting up to two minutes for the rain to start clearing, about 60 seconds after GO.", function(ctx)
      local weather = arcade.conditions.weather()
      if ctx.say then ctx.say("Weather: " .. tostring(weather) .. "; phase: " .. tostring(ctx.state.panel.phase)) end
      local target
      if arcade.conditions.weatherBlend then
        local from
        from, target = arcade.conditions.weatherBlend()
      end
      if ctx.state.panel.phase == "running" and ((target and target ~= "rain") or (weather and weather ~= "rain")) then
        ctx.pass("weather change", "rain -> " .. tostring(target or weather))
        return true
      end
    end)
    ask("weather notice", "Did a weather-change notice show on the HUD?", "Check whether the weather-change notice appeared, then answer within five minutes.")
    finishRound("end")
    group = "#73 rain restoration"
    poll("rain cleanup settled", 10, "Waiting up to ten seconds for dry grip, rain cleanup and environment control to return.", function(ctx)
      local a, b = grip()
      if a == ctx.state.static and b == ctx.state.sliding and not scenetree.findObject("cnr_precipitation")
          and not scenetree.findObject("cnr_rain_sound") and core_environment.canChange() then return true end
    end)
    run("dry environment", "Checking that the rain effects and road grip have reset.", function(ctx)
      checkDry(ctx, "grip after rain")
      remainingObjects(ctx, false)
      checkEnvironment(ctx, "environment after rain")
    end)

    group = "#73 thunderstorm"
    settings(function(s)
      return {weather = "thunderstorm", timeOfDay = "night", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2,
        weatherChangeMinMinutes = s.saved.weatherChangeMinMinutes, weatherChangeMaxMinutes = s.saved.weatherChangeMaxMinutes,
        badWeatherChancePercent = s.saved.badWeatherChancePercent, runnerCountdownSeconds = 0,
        headStartSeconds = 0, roundTimeLimitSeconds = s.saved.roundTimeLimitSeconds}
    end)
    run("enable flashes", "Enabling lightning flashes.", function(ctx)
      ctx.state.prefChanged = true
      flashes(true)
    end)
    practice("cop", true)
    go()
    local function stormSample(off)
      local bolts, thunder, baseBolts, baseThunder, nextScan
      local label = off and "flashes disabled for 20 s" or "lightning and thunder"
      poll(label, off and 22 or 30, off and "Watching for thunder without flashes for 20 seconds; look at the sky." or "Watching for lightning and thunder for up to 30 seconds; look at the sky.", function(ctx)
        if ctx.t < nextScan then return end
        nextScan = ctx.t + 0.25
        local b, t = stormObjects()
        recordNew(bolts, b, baseBolts)
        recordNew(thunder, t, baseThunder)
        requireStorm(ctx)
        if ctx.say then
          local count, segments = boltCounts(bolts)
          ctx.say(string.format("%d bolts (%d segments), %d thunders", count, segments, countSet(thunder)))
        end
        if off and ctx.elapsed() >= 20 or not off and next(bolts) and next(thunder) then
          local count, segments = boltCounts(bolts)
          local detail = string.format("%d bolts (%d segments), %d thunders", count, segments, countSet(thunder))
          ctx.check(label, (not off or not next(bolts)) and next(thunder) ~= nil, detail)
          return true
        end
      end, function(ctx)
        bolts, thunder, nextScan = {}, {}, ctx.t
        if off then
          baseBolts, baseThunder = stormObjects()
          nextScan = ctx.t + 0.25
          ctx.state.flashesOff = true
          flashes(false)
        end
      end)
    end
    awaitStormRunning()
    stormSample(false)
    ask("storm effects", "Did you see lightning flashes and hear thunder?", "Watch the sky and listen for thunder, then answer within five minutes.")
    stormSample(true)
    ask("thunder only", "With flashes off: thunder still, no flashes?", "Watch and listen with flashes disabled, then answer within five minutes.")
    run("enable lightning again", "Turning lightning flashes back on.", function(ctx) flashes(true) ctx.state.flashesOff = nil end)
    finishRound("stop")

    group = "#73 prep sky"
    settings({weather = "random", timeOfDay = "random", dayLength = "off"})
    practice("cop", false)
    wait(4, "wait for prep sky to settle", "Waiting four seconds for the initial sky to settle before you inspect it.")
    ask("observe original sky", "Note the sky and the HUD weather line, then press Pass.", "Observe the sky and HUD weather line, then press Pass within five minutes.")
    run("record sky", "Recording the current sky and time.", function(ctx)
      ctx.state.weather, ctx.state.time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
      assert(ctx.state.weather and ctx.state.time, "missing prep sky")
    end)
    run("request new sky", "Requesting a new sky.", function(ctx) command(ctx, "sky") end)
    wait(4, nil, "Waiting four seconds for the new sky to settle before comparing it.")
    run("compare sky", "Comparing the new sky with the original.", function(ctx)
      local s = ctx.state
      local weather, time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
      local delta = math.abs((time - s.time + 0.5) % 1 - 0.5)
      ctx.check("new sky", weather and (weather ~= s.weather or delta > 0.01),
        string.format("%s at %.3f -> %s at %.3f", s.weather, s.time, tostring(weather), time))
    end)
    ask("sky and HUD", "Did the sky and the HUD line change?", "Compare the sky and HUD with the earlier view, then answer within five minutes.")
    finishRound("stop")
  end

  areas_.reload = function()
    group = "#73 reload"
    run("enable flashes", "Enabling flashes for the reload storm check.", function(ctx) ctx.state.prefChanged = true flashes(true) end)
    settings({weather = "thunderstorm", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2})
    practice("cop", true)
    go()
    awaitStormEffects()
    run("unload arcade", "Unloading the arcade extension during the storm.", function(ctx)
      requireStorm(ctx)
      local prefs = arcade.prefs
      local current = prefs.values()
      ctx.state.reloadRoute = current.route
      local changed = current.route == "never" and "always" or "never"
      arcade.ui({action = "setting", key = "route", value = changed})
      local readOk, written = pcall(jsonReadFile, prefs.FILE)
      assert(readOk and type(written) == "table" and written.route == changed, "could not save test route preference")
      local expected = legacyPreferences(written)
      ctx.state.reloadPreferences = expected
      ctx.state.unloaded = true
      extensions.unload("arcade")
    end)
    wait(1, nil, "Waiting one second for the extensions to unload before checking cleanup.")
    run("inspect after unload", "Checking that the storm and handlers were cleaned up.", function(ctx)
      local a, c = loaded("arcade"), loaded("copsAndRobbers")
      ctx.check("extensions unloaded", not a and not c, "arcade=" .. tostring(a) .. ", copsAndRobbers=" .. tostring(c))
      remainingObjects(ctx, false)
      checkDry(ctx, "grip after unload")
      checkEnvironment(ctx, "environment after unload")
      checkHandlers(ctx, false)

    end)
    ask("storm vanished", "Did the storm vanish cleanly, without errors on screen?", "Check that the storm disappeared without errors, then answer within five minutes.")
    run("reload arcade", "Reloading the arcade extension and reconnecting the HUD.", function(ctx)
      extensions.load("arcade")
      assert(loaded("arcade") and loaded("copsAndRobbers"), "both extensions should reload")
      ctx.pass("reload", "arcade and copsAndRobbers loaded")
      checkHandlers(ctx, true)
      require("copsAndRobbers/hudfeed").connect(true)
      ctx.note("Reconnected HUD after reload (workaround for #117); colour, rules and lobby are expected to be missing until #117 is fixed.")
      ctx.state.unloaded = nil
      if not be:getPlayerVehicle(0) then ctx.note("Player car is missing after the reload (known issue #124).") end
    end)
    run("local preferences kept after reload", "Checking that the reloaded game retained the saved local preferences.", function(ctx)
      local live = arcade and arcade.prefs
      if not live then return ctx.skip("local preferences kept after reload", "arcade preferences unavailable after reload") end
      local loadedPrefs, source = live.values(), "reloaded arcade preferences versus the saved settings"
      assert(type(loadedPrefs) == "table", "could not read preferences from " .. source)
      local expected, differences = ctx.state.reloadPreferences, {}
      for key, value in pairs(expected) do
        if loadedPrefs[key] ~= value then differences[#differences + 1] = key end
      end
      for key in pairs(loadedPrefs) do
        if expected[key] == nil then differences[#differences + 1] = key end
      end
      table.sort(differences)
      ctx.check("local preferences kept after reload", #differences == 0,
        "source: " .. source .. ", " .. (#differences == 0 and "all keys match" or "different keys: " .. table.concat(differences, ", ")))
    end)
    run("restore route preference", "Restoring the original route preference.", function(ctx)
      arcade.ui({action = "setting", key = "route", value = ctx.state.reloadRoute})
      ctx.state.reloadRoute = nil
    end)
    finishRound("stop")
    practice("cop", true, "practice after reload")
    run("stop reloaded practice", "Stopping the practice after the reload.", function(ctx) cleanup(ctx, true) end)
    awaitIdle("reloaded practice idle")
    run("check player car after reload", "Checking for the known missing-car issue after the reload.", function(ctx)
      if not be:getPlayerVehicle(0) then ctx.note("Player car is missing after the reload (known issue #124).") end
    end)

    group = "#110 reload"
    run("enable helicopter effects", "Enabling the helicopter model, sound and beam for the unload check.", function(ctx)
      for _, key in ipairs({"model", "sound", "beam"}) do localSetting(ctx, key, true) end
      localSetting(ctx, "route", "always")
    end)
    settings({weather = "clear", weatherChanges = false, timeOfDay = "night", dayLength = "off",
      helicopter = true, helicopterArrivalSeconds = 0, helicopterUpSeconds = 120, trafficPerPlayer = 3, trafficRunnerOnly = false})
    practice("cop", false)
    go()
    waitHelicopter()
    run("unload with helicopter and traffic", "Recording the chase effects and unloading arcade while the helicopter and traffic are active.", function(ctx)
      local s, ai = ctx.state, {}
      for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do ai[#ai + 1] = entry.obj:getID() end
      local car = arcade.cars.roundCar()
      local object = car and be:getObjectByID(car)
      s.reloadRelease = {ai = ai, car = car, object = object, known = object ~= nil, disposable = object and arcade.cars.isDisposable(object)}
      local minimap = ui_apps_minimap_vehicles
      local draw = minimap and minimap.drawOtherVehicles
      if type(draw) == "function" then
        local index = 1
        while true do
          local key, value = debug.getupvalue(draw, index)
          if not key then break end
          if key == "original" and type(value) == "function" then s.reloadRelease.minimap = value break end
          index = index + 1
        end
      end
      if helicopterObjects(true) and #trafficIds() > 0 then
        ctx.pass("release unload setup", "helicopter and traffic were active at unload")
      else
        ctx.skip("release unload setup", "helicopter and traffic were not both active at unload")
      end
      s.unloaded = true
      extensions.unload("arcade")
    end)
    wait(2, "cleanup settle", "Waiting two seconds for the engine to finish the unload cleanup.")
    run("inspect effects after unload", "Checking the engine scene, action groups, traffic, tags, minimap and layout after unloading.", function(ctx)
      local before = ctx.state.reloadRelease
      ctx.check("extensions unloaded during helicopter round", not loaded("arcade") and not loaded("copsAndRobbers"))
      remainingObjects(ctx, true)
      checkNoTraffic(ctx)
      observed(ctx, "action groups cleared on unload", unlocked(), "engine action filter")
      local vehicles = MPVehicleGE and MPVehicleGE.getVehicles and MPVehicleGE.getVehicles()
      local clean = type(vehicles) == "table" and true or nil
      for _, entry in pairs(vehicles or {}) do if entry.hideNametag then clean = false end end
      observed(ctx, "name tags cleared on unload", clean, "BeamMP vehicle entries")
      local minimap = ui_apps_minimap_vehicles
      if before.minimap and minimap then
        ctx.check("minimap unwrapped on unload", minimap.drawOtherVehicles == before.minimap)
      else
        ctx.skip("minimap unwrapped on unload", "the wrapped minimap function was unavailable before unload")
      end
      local route = core_groundMarkers and core_groundMarkers.currentlyHasTarget
      if route then ctx.check("route cleared on unload", not route())
      else ctx.skip("route cleared on unload", "ground marker API unavailable") end
      local layout = ui_appLayouts and ui_appLayouts.getCurrentLayout and ui_appLayouts.getCurrentLayout()
      if layout and type(layout.apps) == "table" then
        local autoPlaced = false
        for _, app in ipairs(layout.apps) do
          if app.settings and app.settings.cnrAutoPlaced then autoPlaced = true break end
        end
        ctx.check("auto-placed apps cleared on unload", not autoPlaced)
      else
        ctx.skip("auto-placed apps cleared on unload", "current app layout unavailable")
      end
      for _, id in ipairs(before.ai) do
        ctx.check("AI car " .. id .. " cleared on unload", be:getObjectByID(id) == nil)
      end
      if not before.known then
        ctx.skip("round car kept on unload", before.car and "round car " .. tostring(before.car) .. " was already missing before unload"
          or "no round car was registered before unload")
      elseif before.disposable then
        ctx.check("disposable round car removed on unload", be:getObjectByID(before.car) == nil)
      else
        local current = be:getObjectByID(before.car)
        before.kept = current ~= nil and current == before.object
        ctx.check("round car kept on unload", before.kept, "round car " .. tostring(before.car) ..
          (before.kept and " is still present" or current and " was replaced by another vehicle" or " disappeared"))
      end
    end)
    when(function(ctx) return ctx.state.reloadRelease and ctx.state.reloadRelease.kept end, function()
      vehicleRead("round car released on unload", "Reading the surviving round car's freeze state, recovery patch and light bar.", function(ctx)
        return {ctx.state.reloadRelease.car}
      end, "electrics.values.freezeState == false and cnrOrig == nil and (electrics.values.lightbar or 0) == 0",
        function(value) return value == true end, function(ctx)
          local before = ctx.state.reloadRelease
          return {[before.car] = before.object}
        end)
    end)
    run("reload after helicopter", "Reloading arcade and verifying the game and event handlers returned.", function(ctx)
      extensions.load("arcade")
      assert(loaded("arcade") and loaded("copsAndRobbers"), "both extensions should reload")
      ctx.state.unloaded = nil
      checkHandlers(ctx, true)
      require("copsAndRobbers/hudfeed").connect(true)
    end)
    finishRound("stop")
    group = "#110 reloaded game"
    practice("cop", true, "practice after helicopter reload")
    go()
    finishRound("end")
  end

  areas_.rig = function()
    group = "#12 spectating with a rig"
    local carPrompt = helpers.ask(group .. " / replace missing car", "Your car was removed by the reload check (known issue #124). Spawn any car and get in, then press Pass.", 300)
    carPrompt.description = "If your car is missing after reload, spawn one and get in, then press Pass within five minutes."
    local promptPoll, carPresent = carPrompt.poll, false
    carPrompt.enter = function(ctx)
      carPresent = be:getPlayerVehicle(0) ~= nil
      if carPresent then ctx.note("Player car is present after the reload; no replacement needed.") end
    end
    carPrompt.poll = function(ctx)
      if carPresent then return true end
      if promptPoll then return promptPoll(ctx) end
    end
    add(carPrompt, true)
    run("spawn rig", "Spawning a truck and a trailer lined up behind it; on a level with a rig spot you are moved there first and the truck stands 25 m ahead.", function(ctx)
      local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
      local spot = currentSpots() and currentSpots().rig
      local d, p
      if spot then
        placeCars(ctx, {{obj = car, spot = spot}})
        p, d = groundPose(spot, 25)
      else
        local direction = car:getDirectionVector()
        d = vec3(direction.x, direction.y, 0):normalized()
        p = car:getPosition() + d:cross(vec3(0, 0, 1)) * 15
      end
      local truck = assert(core_vehicles.spawnNewVehicle("us_semi", {pos = p, rot = quatFromDir(d), autoEnterVehicle = false}), "truck spawn failed")
      ctx.state.spawnedTruckId = truck:getID()
      local trailer = assert(core_vehicles.spawnNewVehicle("dryvan", {pos = p, rot = quatFromDir(d), autoEnterVehicle = false}), "trailer spawn failed")
      ctx.state.spawnedTrailerId = trailer:getID()
      local truckDirection = truck:getDirectionVector()
      local dTruck = vec3(truckDirection.x, truckDirection.y, 0):normalized()
      local truckPos = truck:getPosition()
      local trailerPos = truckPos - dTruck * 13
      trailerPos.z = truckPos.z + 1
      local q = quatFromDir(-dTruck, vec3(0, 0, 1))
      trailer:setPositionRotation(trailerPos.x, trailerPos.y, trailerPos.z, q.x, q.y, q.z, q.w)
    end)
    run("hitch rig automatically", "Moving the trailer coupler to the truck's hitch and coupling the rig.", function(ctx)
      local s = ctx.state
      local truck, trailer = be:getObjectByID(s.spawnedTruckId), be:getObjectByID(s.spawnedTrailerId)
      local ok, err = pcall(alignRig, truck, trailer)
      s.autoHitchTried = ok
      if ok then
        truck:queueLuaCommand("beamstate.activateAutoCoupling()")
      else
        ctx.note("Could not place the trailer at the hitch (" .. tostring(err) .. "); asking for a manual hitch.")
      end
    end)
    poll("rig hitched automatically", 15, "Waiting up to ten seconds for the truck and trailer to couple; if they do not, you hitch by hand.", function(ctx)
      local s = ctx.state
      if not s.autoHitchTried then return true end
      local truck = be:getObjectByID(s.spawnedTruckId)
      local trailer = trailerOf(truck)
      if trailer and trailer:getID() == s.spawnedTrailerId then
        s.autoHitched = true
        ctx.note("The spawned rig coupled by itself.")
        be:enterVehicle(0, truck)
        return true
      end
      if ctx.elapsed() >= 10 then
        ctx.note("The spawned rig did not couple within 10 s; asking for a manual hitch.")
        return true
      end
    end)
    when(function(ctx) return not ctx.state.autoHitched end, function()
      ask("hitch spawned rig", "Get in the truck and reverse onto the trailer to hitch it (or press the couple key). Then drive a little so the rig stands at an angle, and press Pass.", "Hitch the spawned rig and drive it to an angle, then press Pass within five minutes.", 300)
    end)
    when(function(ctx) return ctx.state.autoHitched == true end, function()
      ask("bend the hitched rig", "The truck and trailer are hitched and you are in the truck. Drive on into the open paddock and turn until the trailer clearly stands at an angle (15 degrees or more), then stop and press Pass.", "Drive the hitched rig into the open and turn until the trailer stands at a clear angle, then press Pass within five minutes.", 300)
    end)
    run("check spawned hitch", "Checking that the spawned truck is hitched to its trailer.", function(ctx)
      local truck = be:getPlayerVehicle(0)
      local trailer = trailerOf(truck)
      if not truck or truck:getID() ~= ctx.state.spawnedTruckId or not trailer or trailer:getID() ~= ctx.state.spawnedTrailerId then
        error("rig not hitched", 0)
      end
      ctx.pass("rig hitched", "spawned truck and trailer are coupled")
    end)
    run("record hitch and poses", "Recording the hitched rig and its position.", function(ctx)
      local truck = be:getObjectByID(ctx.state.spawnedTruckId)
      local trailer = trailerOf(truck)
      assert(trailer and trailer:getID() == ctx.state.spawnedTrailerId, "the spawned truck is no longer hitched to its trailer; skipping rig practice")
      ctx.state.truckPose, ctx.state.trailerPose = pose(truck), pose(trailer)
      local bend = math.abs((ctx.state.truckPose.heading - ctx.state.trailerPose.heading + 180) % 360 - 180)
      ctx.check("rig stands at an angle", bend >= 10, string.format("truck and trailer differ by %.0f degrees", bend))
      ctx.pass("original coupling", truck:getID() .. " -> " .. trailer:getID())
    end)
    practice("cop", true)
    go()
    wait(5, nil, "Watching the spectator chase for five seconds before ending the round.")
    finishRound("end", function(ctx)
      local truck, trailer = restoredRig(ctx.state)
      return truck ~= nil and trailer ~= nil
    end)
    poll("inspect restored rig", 15, "Waiting up to 15 seconds for the game to hitch the restored trailer again, then checking the rig's position and angle.", function(ctx)
      local truck, trailer = restoredRig(ctx.state)
      if not truck then
        ctx.state.coupledAt = nil
        return
      end
      if truck:getID() ~= ctx.state.spawnedTruckId or trailer:getID() ~= ctx.state.spawnedTrailerId then ctx.state.coupledAt = nil end
      ctx.state.spawnedTruckId, ctx.state.spawnedTrailerId = truck:getID(), trailer:getID()
      ctx.state.coupledAt = ctx.state.coupledAt or ctx.t
      if ctx.t - ctx.state.coupledAt < 1 then return end
      ctx.state.coupledAt = nil
      ctx.pass("restored coupling", truck:getID() .. " -> " .. trailer:getID())
      local towId, trailerId = truck:getID(), trailer:getID()
      local couplers = core_vehicles.attachedCouplers
      if type(couplers) == "table" then
        local hitched = false
        for _, pair in ipairs(couplers) do
          if (pair[1] == towId and pair[2] == trailerId) or (pair[1] == trailerId and pair[2] == towId) then hitched = true end
        end
        ctx.check("restored rig engine hitch", hitched)
      else
        ctx.skip("restored rig engine hitch", "core_vehicles.attachedCouplers unavailable")
      end
      local seat = be:getPlayerVehicle(0)
      ctx.check("restored rig seat", seat ~= nil and seat:getID() == towId)
      checkPose(ctx, "restored truck", truck, ctx.state.truckPose)
      checkPose(ctx, "restored trailer", trailer, ctx.state.trailerPose)
      return true
    end)
    ask("pull away", "Drive the truck away: does the trailer follow?", "Drive the restored truck away and answer whether the trailer follows within five minutes.")

    group = "#12 driving with a rig"
    ask("hitch rig", "Re-hitch the rig if needed, then Pass.", "Re-hitch the rig if needed, then press Pass within five minutes.")
    run("spawn spare and save IDs", "Spawning a spare vehicle and recording the vehicle IDs.", function(ctx)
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
      ctx.note(string.format("lobby truck %d, trailer %d, spare %d", s.truckId, s.trailerId, s.spareId))
    end)
    settings({trafficPerPlayer = 3})
    practice("cop", false)
    poll("round vehicles ready", 30, "Waiting up to 30 seconds for at least two other round vehicles to spawn.", function(ctx)
      local car = be:getPlayerVehicle(0)
      local trailer, spare = be:getObjectByID(ctx.state.trailerId), be:getObjectByID(ctx.state.spareId)
      local others = be:getObjectCount() - (car and 1 or 0) - (trailer and 1 or 0) - (spare and 1 or 0)
      return car and others >= 2
    end)
    run("inspect round vehicles", "Checking the vehicles spawned for the round.", function(ctx)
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
    wait(5, nil, "Waiting five seconds during the chase before ending the round.")
    finishRound("end")
    run("inspect player's round car", "Checking that the player kept the round car.", function(ctx)
      local car = be:getPlayerVehicle(0)
      local id = car and car:getID()
      ctx.check("kept round car", id == ctx.state.truckId, ctx.state.truckId .. " -> " .. tostring(id))
      ctx.state.rigComplete = true
    end)
  end

  areas_.throttle = function()
    group = "#12 throttle"
    local dusk = {weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopterArrivalSeconds = 0, helicopterRefuelSeconds = 0, runnerCountdownSeconds = 3, headStartSeconds = 7}
    settings(dusk)
    practice("cop", false)
    local hold = 'input.event("throttle", 1, 2) input.event("parkingbrake", 0, 2) input.event("brake", 0, 2)'
    go(function(ctx)
      local s = ctx.state
      local car = assert(be:getPlayerVehicle(0), "no player vehicle at go")
      s.throttleId, s.goAt, s.lastFrameAt = car:getID(), ctx.t, ctx.t
      s.releaseIndex = #ctx.events("cnr_release") + 1
      s.startPos = car:getPosition()
      s.lastPos, s.maxFrame, s.beforeRelease, s.firstMove = s.startPos, 0, 0, nil
      s.jump = nil
      car:queueLuaCommand(hold)
    end)
    poll("hold from go", 20, "Holding the throttle until five seconds after release or movement; do not touch the controls.", function(ctx)
      local s = ctx.state
      if ctx.say then ctx.say("Sampling throttle and vehicle position.") end
      local car = assert(be:getObjectByID(s.throttleId), "held vehicle disappeared")
      car:queueLuaCommand(hold)
      local pos = car:getPosition()
      local distance = pos:distance(s.startPos)
      local released = ctx.events("cnr_release")[s.releaseIndex]
      if not released then s.beforeRelease = math.max(s.beforeRelease, distance) end
      if distance > 0.1 and not s.firstMove then s.firstMove = ctx.t - s.goAt end
      local moved = pos:distance(s.lastPos)
      local dt = ctx.t - s.lastFrameAt
      local limit = math.max(3, car:getVelocity():length() * dt * 1.5 + 1)
      if moved > limit and not s.jump then
        s.jump = string.format("%.3f m in %.3f s, limit %.3f m", moved, dt, limit)
      end
      s.maxFrame = math.max(s.maxFrame, moved)
      s.lastPos, s.lastFrameAt = pos, ctx.t
      local sampleStart = released and released.at or (s.firstMove and s.goAt + s.firstMove)
      if s.firstMove and released then sampleStart = math.min(released.at, s.goAt + s.firstMove) end
      if not sampleStart or ctx.t - sampleStart < 5 then return end
      local release = released and released.at - s.goAt
      ctx.check("held in slot until cop release", release and s.beforeRelease <= 0.1,
        string.format("maximum displacement %.3f m before release at %s s", s.beforeRelease, tostring(release)))
      ctx.check("drives after release", release and s.firstMove and s.firstMove >= release, "first movement at " .. tostring(s.firstMove) .. " s")
      ctx.check("no second teleport", not s.jump, s.jump or string.format("largest frame %.3f m", s.maxFrame))
      ctx.note("First movement over 0.1 m after go: " .. tostring(s.firstMove) .. " s")
      cleanup(ctx, true)
      return true
    end)
    awaitIdle("idle after throttle release")
  end

  areas_.helicopter = function()
    group = "#12 helicopter at dusk"
    when(noSpots, function()
      ask("drive downtown", "Drive downtown, near a hillside, then Pass.", "Drive downtown near a hillside, then press Pass within five minutes.")
    end)
    run("enable helicopter effects", "Enabling the helicopter light, sound and model.", function(ctx)
      for _, key in ipairs({"beam", "sound", "model"}) do localSetting(ctx, key, true) end
    end)
    settings({weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopter = true,
      helicopterArrivalSeconds = 0, helicopterUpSeconds = 360, helicopterRefuelSeconds = 0, runnerCountdownSeconds = 0, headStartSeconds = 0})
    practice("cop", false)
    go()
    when(onSpots, function()
      awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
      run("place at helicopter spot", "Placing you downtown next to the tallest tower and the AI runner 80 m ahead of you.", function(ctx)
        local spot = currentSpots().helicopter
        placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot}, {obj = aiRunner(), spot = spot, ahead = 80}})
      end)
    end)
    waitHelicopter()
    when(function(ctx) return ctx.state.heliSeen end, function()
      ask("helicopter light sound and model", "Can you see the helicopter model and its light, and hear its rotor?", "Watch and listen to the helicopter and answer within five minutes.")
    end)
    ask("roof and hillside clearance", "Chase toward the hillside and over roofs: does the helicopter clear roofs and slopes smoothly, then settle back?", "Chase near roofs and the hillside and answer about helicopter clearance within five minutes.")
    ask("searchlight at dusk", "At dusk, do the searchlight, glare and beam brighten together over about one second?", "Watch the helicopter searchlight at dusk and answer about its transition within five minutes.")
    ask("HUD readability", "Are the HUD and announcements readable, with no clipped text, and no invisible area swallowing clicks?", "Inspect the HUD and announcements and answer about readability and clicks within five minutes.")
    finishRound("stop")
    run("helicopter cleanup", "Checking the light, sound emitter, model and warm-up object are gone.", function(ctx)
      ctx.check("helicopter objects cleared", helicopterObjects(false, true))
    end)
  end

  areas_.howtoplay = function()
    group = "#12 How to play"
    run("reset help flag", "Saving the help flag and reloading arcade for a first-join check.", function(ctx)
      local s = ctx.state
      saveHelp()
      s.helpBackup = true
      restoreFile(HELP_FILE, {})
      s.unloaded = true
      ctx.listen("cnr_mode", function() s.modeCount = (s.modeCount or 0) + 1 end)
      extensions.unload("arcade")
      extensions.load("arcade")
      assert(loaded("arcade") and loaded("copsAndRobbers"), "could not reload the extensions")
      s.unloaded = nil
    end)
    poll("first rejoin", 302, "Rejoin the multiplayer server without restarting BeamNG. Waiting up to five minutes for cnr_mode and the apps.", function(ctx)
      local s = ctx.state
      if (s.modeCount or 0) > 0 and arcade.apps.placed() and arcade.apps.isOpen("howto") then
        s.helpFirst = true
        ctx.check("apps placed on first join", arcade.apps.isOpen("hud") and arcade.apps.isOpen("announce"))
        ctx.pass("How to play opens on first join")
        return true
      end
      if ctx.elapsed() >= 300 then
        if (s.modeCount or 0) > 0 and arcade.apps.placed() then
          ctx.fail("How to play opens on first join", "cnr_mode arrived but the app did not open")
        else
          ctx.skip("first rejoin", "cnr_mode or the layout was unavailable")
        end
        return true
      end
    end)
    when(function(ctx) return ctx.state.helpFirst end, function()
      ask("close How to play", "Open the leaderboard, move it in the layout editor, and save its position. Then click Close on How to play. Did Close dismiss it?", "Move and save the leaderboard, then use the How to play Close button within five minutes.")
      poll("second rejoin", 302, "Rejoin the same server again without restarting BeamNG. Waiting for the next cnr_mode and layout.", function(ctx)
        local s = ctx.state
        if not s.closedHelp then
          ctx.skip("How to play opens only once", "Close did not save the help flag")
          return true
        end
        if (s.modeCount or 0) > s.firstMode and arcade.apps.placed() then
          s.helpRejoined = true
          ctx.check("How to play opens only once", not arcade.apps.isOpen("howto") and arcade.apps.helpSeen())
          return true
        end
        if ctx.elapsed() >= 300 then ctx.skip("second rejoin", "cnr_mode or the layout was unavailable") return true end
      end, function(ctx)
        ctx.state.firstMode = ctx.state.modeCount
        ctx.state.closedHelp = arcade.apps.helpSeen() and not arcade.apps.isOpen("howto")
      end)
      when(function(ctx) return ctx.state.helpRejoined end, function()
        ask("moved app after rejoin", "Reopen the leaderboard. Is it in the position you saved before rejoining?", "Compare the leaderboard position after reopening it and answer within five minutes.")
      end)
    end)
    run("restore help flag", "Restoring the original How to play flag.", function(ctx)
      restoreHelp()
      ctx.state.helpBackup = nil
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    end)
    poll("host panel ready", 12, "Opening the Host Panel and waiting up to ten seconds for its layout entry.", function(ctx)
      if arcade.apps.isOpen("panel") then
        ctx.state.closePanelReady = true
        return true
      end
      if ctx.elapsed() >= 10 then ctx.skip("Host Panel Close", "the panel did not appear in the layout") return true end
    end, function(ctx)
      local open = arcade.apps.isOpen("panel")
      ctx.state.panelLayout = {open = open}
      if not open then arcade.ui({action = "toggleApp", name = "panel"}) end
    end)
    when(function(ctx) return ctx.state.closePanelReady end, function()
      ask("Host Panel Close", "Click Close on the Host Panel. Did the panel disappear?", "Try the Host Panel's Close button and answer within five minutes.")
    end)
    run("restore panel and subscription", "Returning the Host Panel to its earlier state and reopening the suite's host subscription.", function(ctx)
      restorePanel(ctx.state.panelLayout)
      ctx.state.panelLayout = nil
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    end)
    ask("saved layout", "In the BeamNG layout editor, enlarge the HUD and move and resize How to play. Save, close and reopen How to play: does it return to the saved rectangle?", "Resize and save the HUD layout, reopen How to play, and answer within ten minutes.", 600)
  end

  areas_.daylight = function()
    group = "#12 daylight sight"
    settings({weather = "clear", timeOfDay = "noon", sightMaxMeters = SIGHT_MAX, dayLength = "off", weatherChanges = false})
    when(noSpots, function()
      practice("cop", false)
      run("record sight lines", "Starting the daylight sight recording before GO, so every sight change is captured.", captureSight)
      go()
      ask("stop on straight", "Drive to an open road that runs straight for at least 260 m behind your car and stop facing along it. Press Pass when stopped.", "Stop on an open road with at least 260 m of straight road behind you, then press Pass within five minutes.")
      awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
        run("freeze AI", "Placing the AI runner behind you and freezing all AI cars.", function(ctx)
          local ai = require("copsAndRobbers/ai")
          local entries = ai.objects()
          local runner
          for _, entry in ipairs(entries) do if entry.role == "runner" then runner = entry.obj break end end
          assert(runner, "AI runner missing")
          local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
          local facing = car:getDirectionVector()
          local d = vec3(facing.x, facing.y, 0):normalized()
          local p = car:getPosition() - d * 260
          local origin = vec3(p.x, p.y, p.z + 200)
          local distance = castRayStatic(origin, vec3(0, 0, -1), 400)
          assert(type(distance) == "number" and distance >= 0 and distance < 400, "no ground below AI runner")
          p.z = origin.z - distance + 0.5
          local rotation = quatFromDir(d, vec3(0, 0, 1))
          if spawn and spawn.safeTeleport then
            spawn.safeTeleport(runner, p, rotation)
          else
            runner:setPositionRotation(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w)
          end
          freezeAI(ctx, entries)
        end)
        ask("look back", "The AI runner now stands 260 m behind you. Look ahead, then directly back: does sight acquire on the look back?", "Look ahead and then back at the frozen runner, and answer within five minutes.")
        ask("side street", "The AI runner is frozen. Drive to a spot where it stands 200–400 m down an open side street, then look toward it and away: is sight acquired, then lost after grace? Put the car behind a wall and orbit the camera over it: still no sight?", "Test sight along a side street and behind a wall while the runner is frozen, then answer within five minutes.")
        run("unfreeze AI", "Returning the AI cars to normal control.", unfreezeAI)
      finishRound("stop")
    end)
    local function human() return "human" end
    local function legRound(label, key, question, description, check, extra)
      group = "#12 daylight sight " .. label
      when(onSpots, function()
        practice("cop", false)
        run("record sight lines", "Starting the sight recording before GO, so every sight change is captured.", captureSight)
        go()
        awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
        run("freeze all AI", "Freezing all AI cars before anything is moved.", function(ctx) freezeAI(ctx, require("copsAndRobbers/ai").objects()) end)
        run("place at " .. label .. " spot", "Placing your car and the frozen AI runner at the " .. label .. " spot, right after release so the game keeps the move.", function(ctx)
          local spot = currentSpots()[key]
          placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot.player}, {obj = aiRunner(), spot = spot.runner}})
        end)
        settle("settle at " .. label .. " spot")
        if extra then extra() end
        if label ~= "side" then waitSightOut("wait until out of sight", human) end
        run("mark " .. label .. " sight", "Starting to watch the sight lines for the " .. label .. " test.", markSight)
        ask(label .. " sight", question, description)
        run("check " .. label .. " sight", "Checking the recorded sight lines for the " .. label .. " test.", check)
        run("unfreeze AI", "Returning the AI cars to normal control.", unfreezeAI)
        finishRound("stop")
      end)
    end
    legRound("look-back", "lookBack", "The AI runner stands 260 m behind you. Look ahead, then directly back: does sight acquire on the look back?",
      "Look ahead and then back at the frozen runner, and answer within five minutes.", function(ctx)
        local facingAway = lastSightState(ctx, "human", ctx.state.sightMark) ~= "in"
        local seen = sightSince(ctx, "cop human: runner in sight") ~= nil
        ctx.check("look-back sight", facingAway and seen, not facingAway and "cop human still saw the runner while facing away from it"
          or seen and "cop human acquired the runner when looking back" or "cop human did not acquire the runner when looking back")
      end, function()
        poll("AI stays put", 10, "Watching the frozen AI cars for three seconds to see that none of them moves.", function(ctx)
          if ctx.elapsed() < 3 then return end
          local worst, count = 0, 0
          for id, start in pairs(ctx.state.aiStart) do
            local car = be:getObjectByID(id)
            worst = math.max(worst, car and car:getPosition():distance(start) or math.huge)
            count = count + 1
          end
          ctx.check("AI stays put", count > 0 and worst < 1, string.format("largest move %.2f m in 3 s, %d AI cars", worst, count))
          return true
        end, function(ctx)
          ctx.state.aiStart = {}
          for id in pairs(ctx.state.frozenAI or {}) do ctx.state.aiStart[id] = be:getObjectByID(id):getPosition() end
        end)
      end)
    legRound("side", "side", "Your car now faces across the road; the runner stands 260 m to your right. Look forward, then right at the runner, then forward again.",
      "Look forward, right at the runner and forward again, then answer within five minutes.", function(ctx)
        local seen = sightSince(ctx, "cop human: runner in sight")
        local lost = seen and sightSince(ctx, "cop human: runner out of sight", seen)
        ctx.check("side sight", lost ~= nil, lost and "cop human saw the runner when looking right and lost it when looking forward"
          or seen and "cop human saw the runner but did not lose it when looking forward" or "cop human did not see the runner when looking right")
      end)
    legRound("wall", "wall", "The runner stands 130 m away behind an embankment. Look toward it and orbit the camera over the embankment: is the runner still unseen?",
      "Look toward the runner and orbit the camera over the embankment, then answer within five minutes.", function(ctx)
        local reported = lastSightState(ctx, "human") ~= nil
        local unseen = reported and lastSightState(ctx, "human", ctx.state.sightMark) ~= "in" and sightSince(ctx, "cop human: runner in sight") == nil
        ctx.check("wall sight", unseen, not reported and "no human sight report arrived in this round"
          or unseen and "cop human did not see the runner through the embankment" or "cop human saw the runner through the embankment")
      end)
  end

  areas_.night = function()
    local darkGroup = "#12 night sight dark"
    local function noteDarkPositions(ctx, stage, runnerId, copId, targets)
      local function xyz(p) return string.format("(%.1f,%.1f,%.1f)", p.x, p.y, p.z) end
      local function position(role, id)
        if not id then return role .. " unavailable" end
        local car = be:getObjectByID(id)
        local pos = car and car:getPosition()
        local target = targets and targets[id]
        local text = role .. " " .. id .. " at " .. (pos and xyz(pos) or "missing")
        if target then
          text = text .. " target " .. xyz(target)
          if pos then text = text .. string.format(" off %.1f m", pos:distance(target)) end
        end
        return text
      end
      local rows = {position("runner", runnerId)}
      if copId then
        rows[2] = position("cop", copId)
      else
        -- Until range measurement selects a cop, any registered cop could be the one placed.
        for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
          if entry.role == "cop" then rows[#rows + 1] = position("cop", entry.obj:getID()) end
        end
        if #rows == 1 then rows[2] = "cop unavailable" end
      end
      ctx.note("Dark road " .. stage .. ": " .. table.concat(rows, "; "))
    end
    local function noteCurrentDarkPositions(ctx, stage)
      local runner = be:getPlayerVehicle(0)
      noteDarkPositions(ctx, stage, runner and runner:getID())
    end
    local function beforeDarkGo(ctx)
      noteCurrentDarkPositions(ctx, "before GO")
      ctx.state.noteDarkRelease = noteCurrentDarkPositions
    end

    group = "#12 night sight"
    settings({weather = "clear", timeOfDay = "night", sightMaxMeters = SIGHT_MAX, dayLength = "off", helicopter = false, weatherChanges = false})
    local function saveHeadlights(label)
      poll(label, 5, "Reading your vehicle's current headlight state before changing it.", function(ctx)
        local car = be:getPlayerVehicle(0)
        if not car then return true end
        local saved = ctx.state.nightHeadlights and ctx.state.nightHeadlights[car:getID()]
        return saved and saved.car == car and saved.lights ~= nil
      end, function(ctx)
        local car = be:getPlayerVehicle(0)
        if not car then return end
        local s, id = ctx.state, car:getID()
        s.nightHeadlights = s.nightHeadlights or {}
        local saved = s.nightHeadlights[id]
        if saved and saved.car == car then return end
        saved = {car = car}
        s.nightHeadlights[id] = saved
        local token = tostring(saved)
        local previous, reader = _G.cnrNightHeadlightReading, s.nightHeadlightReader
        if reader and previous == reader.callback then previous = reader.previous end
        local function receive(reply, lights)
          if reply ~= token then return end
          if lights == 0 or lights == 1 or lights == 2 then saved.lights = lights end
        end
        s.nightHeadlightReader = {callback = receive, previous = previous}
        _G.cnrNightHeadlightReading = receive
        car:queueLuaCommand(string.format(
          "local lights = electrics.values.lights_state " ..
            "if lights == 0 or lights == 1 or lights == 2 then obj:queueGameEngineLua(%q .. lights .. ') end') end",
          string.format("if cnrNightHeadlightReading then cnrNightHeadlightReading(%q, ", token)))
      end)
    end
    local function nightRound(fn)
      saveHeadlights("save headlights before practice")
      practice("runner", false)
      run("record night sight lines", "Starting the night sight recording before GO, so every sight change is captured.", function(ctx)
        captureSight(ctx, options and options.sightProbeName)
      end)
      local dark = group == darkGroup
      go(nil, dark and beforeDarkGo)
      awaitAI("cop", "Waiting up to 15 seconds for release and the AI cops to be ready.")
      run("freeze AI", "Freezing the AI cops so they will not chase you during the night test.", function(ctx)
        local cops = {}
        for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do if entry.role == "cop" then cops[#cops + 1] = entry end end
        if dark then noteCurrentDarkPositions(ctx, "AI ready, before freeze") end
        assert(#cops > 0, "AI cops missing")
        freezeAI(ctx, cops)
      end)
      saveHeadlights("save headlights")
      fn()
      run("unfreeze AI", "Returning the AI cops to normal control.", unfreezeAI)
      finishRound("stop")
    end
    when(noSpots, function()
      nightRound(function()
        local sample = helpers.ask(group .. " / sample night ranges",
          "Sample with lamps off under a streetlight, then in darkness with lamps off and with low beams on. Press Pass after sampling all three.", 300)
        sample.description = "Drive through the lit and dark areas with the requested lamp states, then press Pass within five minutes."
        sample.enter = function(ctx)
          ctx.state.nightRanges = {}
          ctx.state.samplingNightRanges = true
        end
        local skipSample = sample.onTimeout
        sample.onTimeout = function(ctx)
          ctx.state.samplingNightRanges = nil
          skipSample(ctx)
          restoreNightHeadlights(ctx.state.nightHeadlights)
        end
        add(sample, true)
        local unavailable = "Press Skip when numeric readings are unavailable."
        local nightPrompt = helpers.ask(group .. " / night ranges", unavailable, 300)
        run("show captured lines", "Showing the recorded night sight ranges.", function(ctx)
          local s = ctx.state
          local ranges = s.nightRanges or {}
          s.samplingNightRanges, s.nightRanges = nil, nil
          local function fmt(key)
            local range = ranges[key]
            if not range then return "unavailable" end
            if range.min == range.max then return string.format("%.0f m", range.min) end
            return string.format("%.0f–%.0f m", range.min, range.max)
          end
          local summary = string.format("Streetlight, lamps off: %s. Dark, lamps off: %s. Dark, lamps on: %s.",
            fmt("lit"), fmt("dark"), fmt("lamps"))
          if s.sightProbeStatus then summary = s.sightProbeStatus .. " " .. summary end
          nightPrompt.question = summary .. "\n" .. (ranges.lit and ranges.dark and ranges.lamps
            and "Did the range shrink outside the streetlight and grow with low beam on?" or unavailable)
          ctx.note(nightPrompt.question)
          ctx.toast(nightPrompt.question, 30)
        end)
        nightPrompt.description = "Compare the recorded night sight ranges and answer within five minutes, or skip if ranges are unavailable."
        add(nightPrompt, true)
      end)
    end)
    local function pickCop(ctx)
      for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
        if entry.role == "cop" then return entry end
      end
      error("AI cop missing", 0)
    end
    local function nightCop(ctx) return ctx.state.night.copId end
    local function placeNight(ctx, key, copFacesAway)
      local night, spot = ctx.state.night, currentSpots()[key]
      placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot},
        {obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = not copFacesAway}})
    end
    local function lamps(ctx, on)
      local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
      local saved = ctx.state.nightHeadlights and ctx.state.nightHeadlights[car:getID()]
      assert(saved and saved.car == car and saved.lights ~= nil, "headlight state was not saved for this vehicle")
      car:queueLuaCommand("electrics.setLightsState(" .. (on and 1 or 0) .. ")")
    end
    local function watch(label, description, expectSeen, name)
      poll(label, 8, description, function(ctx)
        local id = ctx.state.night.copId
        if expectSeen and ctx.state.stillSeen and ctx.state.stillSeen[tostring(id)] then
          ctx.skip(name, "the cop still saw the runner before the check, so it cannot show a change")
          return true
        end
        local seen = sightSince(ctx, "cop " .. id .. ": runner in sight") ~= nil or copState(ctx, id) == "in"
        if seen or ctx.elapsed() >= 5 then
          ctx.check(name, seen == expectSeen, "cop " .. id .. (seen and " reported" or " did not report") .. " the runner in sight within 5 s")
          return true
        end
      end, markSight)
    end
    group = darkGroup
    when(onSpots, function()
      nightRound(function()
        local function placeRunner(placeAndSwitchLamps)
          run("place at dark spot, lamps off", "Placing you in the dark with your lamps off, right after release.", function(ctx)
            local runnerId = assert(be:getPlayerVehicle(0), "player vehicle missing"):getID()
            noteDarkPositions(ctx, "after freeze, before runner placement", runnerId)
            placeAndSwitchLamps(ctx)
            noteDarkPositions(ctx, "after runner placement", runnerId, nil, ctx.state.placedTargets)
          end)
        end
        placeRunner(function(ctx)
          placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = currentSpots().nightDark, preservePhysics = true}})
          lamps(ctx, false)
        end)
        run("measure night ranges", "Computing how far a cop sees in the dark and under a streetlight, and choosing a cop distance.", function(ctx)
          local s, spots = ctx.state, currentSpots()
          s.night = nil
          local runner = assert(be:getPlayerVehicle(0), "player vehicle missing")
          local cop = pickCop(ctx)
          local day, _, fog, precipitation = require("copsAndRobbers/sightConditions").sample(runner)
          local streetLights, visibility = require("arcade/streetLights"), require("copsAndRobbers/visibility")
          streetLights.beginMissionIndex()
          for _ = 1, 2000 do streetLights.advance() end
          local function street(spot) return streetLights.strength(groundPose(spot) + vec3(0, 0, 1), castRayStatic) end
          local darkStreet, litStreet = street(spots.nightDark), street(spots.nightLit)
          local darkOff = visibility.range(SIGHT_MAX, 1, 1, day, false, darkStreet, fog, precipitation)
          local darkOn = visibility.range(SIGHT_MAX, 1, 1, day, true, darkStreet, fog, precipitation)
          local litOff = visibility.range(SIGHT_MAX, 1, 1, day, false, litStreet, fog, precipitation)
          local detail = string.format("dark %.0f m lamps off and %.0f m on, lit %.0f m lamps off", darkOff, darkOn, litOff)
          local distance = chooseNightDistance(darkOff, darkOn, litOff)
          if not distance then
            ctx.skip("night sight checks", "the night ranges leave no gap (" .. detail .. ")")
            return
          end
          for _, key in ipairs({"nightDark", "nightLit"}) do
            local from = groundPose(spots[key]) + vec3(0, 0, 1.5)
            local to = groundPose(spots[key], distance) + vec3(0, 0, 1.5)
            local length = from:distance(to)
            local hit = castRayStatic(from, (to - from):normalized(), length)
            if type(hit) ~= "number" or hit < length - 0.5 then
              ctx.skip("night sight checks", "the line of sight between runner and cop is blocked at the " .. key .. " spot")
              return
            end
          end
          s.night = {copId = cop.id, copVehicleId = cop.obj:getID(), distance = distance}
          ctx.note(string.format("Night ranges: %s; cop placed %.0f m from the runner.", detail, distance))
        end)
        when(onNight, function()
          run("place the cop", "Placing the frozen cop down the road, facing you.", function(ctx)
            local night, spot = ctx.state.night, currentSpots().nightDark
            local runner = assert(be:getPlayerVehicle(0), "player vehicle missing")
            noteDarkPositions(ctx, "before cop placement", runner:getID(), night.copVehicleId, ctx.state.placedTargets)
            placeCars(ctx, {{obj = runner, spot = spot, keep = true},
              {obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = true}})
            noteDarkPositions(ctx, "after cop placement", runner:getID(), night.copVehicleId, ctx.state.placedTargets)
          end)
          settle("settle at dark spot", function(ctx, stage)
            local placed = ctx.state.placed
            noteDarkPositions(ctx, stage, placed[1], placed[2], ctx.state.placedTargets)
          end)
          waitSightOut("wait until the cop lost sight", nightCop)
          watch("dark, lamps off: cop must not see", "Watching for five seconds that the cop does not see you in the dark with your lamps off.", false, "dark, lamps off: cop out of sight")
          run("lamps on in the dark", "Switching your lamps on.", function(ctx) lamps(ctx, true) end)
          watch("dark, lamps on: cop must see", "Waiting up to five seconds for the cop to see you with your lamps on.", true, "dark, lamps on: cop in sight")
          run("lamps off", "Switching your lamps off again.", function(ctx) lamps(ctx, false) end)
        end)
      end)
    end)
    group = "#12 night sight lit"
    when(onNight, function()
      nightRound(function()
        run("pick the cop", "Choosing the frozen cop for this round; the AI cars are new each round.", function(ctx)
          local cop = pickCop(ctx)
          ctx.state.night.copId, ctx.state.night.copVehicleId = cop.id, cop.obj:getID()
        end)
        run("place at lit spot, lamps off", "Placing you under the street lamp with your lamps off and the frozen cop facing away from you, right after release.", function(ctx)
          placeNight(ctx, "nightLit", true)
          lamps(ctx, false)
        end)
        settle("settle at lit spot")
        waitSightOut("wait until the cop lost sight", nightCop)
        run("turn the cop toward you", "Turning the frozen cop to face you; under the lamp it should now see you.", function(ctx)
          local night, spot = ctx.state.night, currentSpots().nightLit
          placeCars(ctx, {{obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = true}})
        end)
        settle("settle after the turn")
        watch("lit, lamps off: cop must see", "Waiting up to five seconds for the cop to see you under the street lamp.", true, "lit, lamps off: cop in sight")
      end)
    end)

    group = "#110 night lights"
    run("enable headlights and siren", "Enabling automatic headlights and the siren for a cop practice.", function(ctx)
      localSetting(ctx, "headlights", true)
      localSetting(ctx, "siren", true)
    end)
    settings({timeOfDay = "night", dayLength = "off", weather = "clear", weatherChanges = false, sirensAllowed = true})
    practice("cop", false)
    vehicleRead("cop headlights after placement", "Reading the placed cop car's headlights at night before GO.",
      placedRoundCar, "electrics.values.lights_state", function(v) return v == 1 end)
    local sirenSignal = "v.data.soundscape and v.data.soundscape.siren and electrics.values.lightbar or nil"
    vehicleRead("cop light bar before release", "Reading the light bar in a cop car with a siren before release.", function(ctx)
      local ids = placedRoundCar(ctx)
      ctx.state.lightCar = ids
      return ids
    end, sirenSignal, function(v) return v == 1 end)
    go()
    vehicleRead("cop siren after release", "Reading the same siren-capable car after the cops are released.", function(ctx)
      return ctx.state.releaseSeen and ctx.state.lightCar
    end, sirenSignal, function(v) return v == 2 end)
    finishRound("stop")
    vehicleRead("cop light bar after round", "Reading the light bar on the same cop car after round end.", function(ctx)
      return ctx.state.lightCar
    end, sirenSignal, function(v) return v == 0 end)
  end

  areas_.traffic = function()
    group = "#110 traffic"
    settings({trafficPerPlayer = 3, trafficRunnerOnly = false, timeOfDay = "night", dayLength = "off", weather = "clear", weatherChanges = false})
    practice("runner", false)
    vehicleRead("traffic frozen before GO", "Reading the freeze state of three traffic cars before GO.", function(ctx)
      local ids = trafficIds()
      if #ids < 3 then return end
      ctx.state.heldTraffic = ids
      return ids
    end, "electrics.values.freezeState", function(value) return value == true end)
    when(function(ctx) return ctx.state.heldTraffic ~= nil end, function()
      ask("traffic headlights", "Do the traffic cars have their headlights on?", "Look at the traffic in the night setup and answer within five minutes.")
    end)
    go()
    vehicleRead("traffic unfrozen after GO", "Reading the same traffic cars after GO.", function(ctx)
      return ctx.state.heldTraffic
    end, "electrics.values.freezeState", function(value) return value == false end)
    finishRound("stop")
    run("traffic cleanup", "Checking that the engine traffic table is empty after the round.", checkNoTraffic)
  end

  areas_.locks = function()
    group = "#110 locks"
    practice("runner", false)
    go()
    awaitAI("cop", "Waiting up to 15 seconds for the chase to begin and the AI cops to be released.")
    run("check action groups", "Reading the action filter during the chase.", function(ctx)
      observed(ctx, "vehicle selection locked", blocked("vehicle_selector"), "engine action filter")
      observed(ctx, "native reload locked", blocked("reload_vehicle"), "engine action filter")
    end)
    ask("reset through game rules", "Use your bound Reset button. Does it reset you under the game's reset rules, with the reset feedback in the HUD?", "Try the bound Reset button during the chase and answer within five minutes.")
    finishRound("stop")
    run("check action groups released", "Reading the action filter after the round.", function(ctx)
      observed(ctx, "action groups released", unlocked(), "engine action filter")
    end)
  end

  local modeSteps = {}

  local function placedRound(ctx)
    local ids = placedRoundCar(ctx)
    local car = ids and be:getObjectByID(ids[1])
    local placement = car and arcade.cars.roundPlacement()
    if placement == nil then return end
    local watch = ctx.state.modesWatch
    if watch and modes.ownsManager(watch) then watch.placement = placement end
    return ids[1], placement, car
  end

  function modeSteps.evidence(ctx)
    ctx.state.modeEvidence = ctx.state.modeEvidence or {}
    return ctx.state.modeEvidence
  end

  function modeSteps.watch()
    run("watch vehicle modes", "Keeping this check's vehicle modes in a test file of its own and watching the mode captures of this run.", function(ctx)
      local s = ctx.state
      modes.recoverLegacy(ctx)
      s.modeEvidence = {}
      s.modesWatch = modes.watch()
    end)
  end

  function modeSteps.drive()
    local drive = {}
    poll("drive a nondefault mode", 32, "Reading the first car's own gearbox behaviour from a mode capture, then switching it to the other one through the car's controller.", function(ctx)
      local s, label = ctx.state, "nondefault mode driven"
      local watch = s.modesWatch
      if not watch then
        ctx.skip(label, "the mode captures of this run were not being watched")
        return true
      end
      if not modes.ownsManager(watch) then
        ctx.skip(label, "the manager changed during the gearbox check")
        return true
      end
      local id, placement, car = placedRound(ctx)
      if drive.change then
        local change = drive.change
        local captures, last = modes.captures(watch, change.id, change.placement, change.object)
        if captures > drive.captures and modes.captured(last) == change.target then
          s.modeDriven = {default = change.original, value = change.target}
          modeSteps.evidence(ctx).driven = {id = change.id, placement = change.placement, model = drive.model,
            default = change.original, value = change.target}
          ctx.pass(label, string.format("%s switched from %s to %s on round car %s, placement %s, and captured from that car",
            modes.KEY, change.original, change.target, tostring(change.id), tostring(change.placement)))
          return true
        elseif car and (id ~= change.id or placement ~= change.placement or car ~= change.object) then
          ctx.skip(label, "the first car was replaced before its gearbox switch was observed")
          return true
        end
      elseif car then
        local captures, last = modes.captures(watch, id, placement, car)
        if captures > 0 then
          local current, default = modes.captured(last), modes.gameDefault()
          if not modes.OTHER[current] then
            ctx.skip(label, "the first round car reports no gearbox behaviour to switch")
            return true
          elseif default ~= current then
            ctx.skip(label, default == nil and "the game's default gearbox behaviour could not be read, so what a new car starts with is not known"
              or string.format("the first round car's own gearbox behaviour %s differs from the game's default %s, so what a new car starts with is not known",
                tostring(current), tostring(default)))
            return true
          end
          drive.change = modes.change(watch, id, placement, car, current, modes.OTHER[current])
          drive.model, drive.captures = car:getJBeamFilename(), captures
          s.modeUndo = watch
          car:queueLuaCommand(string.format("controller.setState({%s = %q})", modes.KEY, drive.change.target))
        end
      end
      if ctx.elapsed() < 30 then return end
      ctx.skip(label, not car and "the first round car was not placed" or drive.change and "the first round car did not take the switched gearbox behaviour"
        or "no mode capture arrived from the first round car")
      return true
    end, function() drive = {} end)
  end

  function modeSteps.saved()
    local first = {}
    poll("vehicle modes saved", 22, "Waiting up to 20 seconds for a mode capture from the first practice car to reach the modes file.", function(ctx)
      local s, label = ctx.state, "vehicle modes saved"
      local watch = s.modesWatch
      if not watch then
        ctx.skip(label, "the mode captures of this run were not being watched")
        return true
      end
      local id, placement, car = placedRound(ctx)
      if not car then
        first.since = nil
      elseif id ~= first.id or placement ~= first.placement or not first.since then
        first = {id = id, placement = placement, model = car:getJBeamFilename(), since = ctx.t}
      end
      local captures, last = modes.captures(watch, first.id, first.placement)
      local captured, entry
      if captures > 0 then captured = modes.settings(first.model, last) end
      if captured then entry = modes.saved(first.model) end
      local driven = s.modeDriven
      local lasting = not driven or modes.captured(last) == driven.value
      if captured and entry ~= nil and modes.same(entry, captured) and lasting then
        s.modeModel, s.modeEntry, s.modePlacement = first.model, entry, first.placement
        modeSteps.evidence(ctx).saved = {id = first.id, placement = first.placement, model = first.model, captures = captures, mode = modes.captured(entry)}
        ctx.pass(label, string.format("%s: new entry equal to the settings of %d captures from round car %s, placement %s",
          first.model, captures, tostring(first.id), tostring(first.placement)))
        return true
      end
      if ctx.elapsed() < 20 and not s.carRoundEnd then return end
      if captures == 0 then
        if car and not s.carRoundEnd and ctx.t - first.since >= 10 then
          ctx.check(label, false, string.format("no mode capture arrived from round car %s, placement %s, although it stood placed for %.0f seconds",
            tostring(first.id), tostring(first.placement), ctx.t - first.since))
        else
          ctx.skip(label, "the first round car was not placed long enough for a mode capture")
        end
      elseif captured == nil then
        ctx.skip(label, "captures arrived without a matching saved entry, and their settings could not be inspected")
      elseif captured == false then
        ctx.skip(label, "the first round car reported no carry-over settings")
      elseif entry ~= nil and modes.same(entry, captured) then
        ctx.skip(label, "the first round car no longer reports the switched gearbox behaviour " .. tostring(driven.value))
      else
        ctx.check(label, false, string.format("%d captures with carry-over settings arrived from round car %s, but %s has %s for %s",
          captures, tostring(first.id), MODES_TEST_FILE, entry == nil and "no entry" or "other values", tostring(first.model)))
      end
      return true
    end, function() first = {} end)
  end

  function modeSteps.second()
    local reset
    poll("start second round from the default mode", 12, "Discarding the first round's captures and putting the cars this check switched back to their own gearbox behaviour, so that only a restore can bring the switched one back.", function(ctx)
      local driven = ctx.state.modeDriven
      if not driven then return true end
      local waiting = 0
      for id, change in pairs(reset.cars) do
        if not modes.current(ctx.state.modesWatch, change) then
          reset.cars[id] = nil
          reset.gone = reset.gone + 1
        elseif reset.replies[id] ~= true then
          waiting = waiting + 1
        end
      end
      if waiting == 0 then
        local read = 0
        for id in pairs(reset.cars) do
          ctx.state.modesWatch.changes[id] = nil
          read = read + 1
        end
        driven.before = string.format("%d switched cars were read back without %s and %d were gone", read, tostring(driven.value), reset.gone)
        return true
      end
      if ctx.elapsed() >= 10 then return true end
      if ctx.t < reset.next then return end
      reset.next = ctx.t + 0.5
      for id, change in pairs(reset.cars) do
        if reset.replies[id] ~= true then
          askVehicle(change.object, reset.token, id, string.format("(controller.getState() or {}).%s == %q", modes.KEY, change.original),
            modes.undoCommand(change))
        end
      end
    end, function(ctx)
      local s = ctx.state
      if s.modesWatch then s.modesWatch.captures = {} end
      local entry = s.modeModel and modes.saved(s.modeModel)
      if entry then s.modeEntry = entry end
      if s.modeDriven then
        s.modeDriven.before = nil
        s.modeDriven.saved = modes.captured(entry)
      end
      s.modeBaseline, s.modeBaselineMissing = nil, nil
      reset = {next = 0, gone = 0, cars = {}}
      if s.modeUndo then
        for id, change in pairs(s.modeUndo.changes) do reset.cars[id] = change end
      end
      reset.token, reset.replies = vehicleReader(ctx)
    end)
    local base
    poll("second practice before the restore", 90, "Starting the second runner practice and reading the new car's own gearbox behaviour on every frame until the manager puts the saved modes back.", function(ctx)
      local s, label = ctx.state, "second car read before the restore"
      if not base.sent then
        if not idle(ctx) then return end
        startPractice(ctx, "runner", false)
        base.sent = true
      end
      local cars = arcade.cars
      local id = cars.roundCar()
      local car = id and be:getObjectByID(id)
      local placement = car and cars.roundPlacement and cars.roundPlacement()
      if placement ~= nil and placement ~= s.modePlacement then
        if s.modesWatch and modes.ownsManager(s.modesWatch) then s.modesWatch.placement = placement end
        if id ~= base.id or placement ~= base.placement or car ~= base.object then
          base.id, base.placement, base.object, base.model = id, placement, car, car:getJBeamFilename()
          base.token, base.replies = vehicleReader(ctx)
          base.asked, base.closed, base.read = 0, nil, nil
          base.change = nil
          local saved = base.saved
          local target = saved and modes.captured((saved.byModel or {})[base.model] or saved.last)
          target = target or (s.modeDriven and s.modeDriven.value)
          if modes.OTHER[target] and modes.ownsManager(s.modesWatch) then
            base.change = modes.change(s.modesWatch, id, placement, car, nil, target)
            base.change.model, base.change.replies = base.model, base.replies
            s.modeUndo = s.modesWatch
          end
        end
        local placing
        if type(cars.placing) == "function" then placing = cars.placing() == true end
        if placing and not base.closed then
          base.asked = base.asked + 1
          if base.change then base.change.lastRead = base.asked end
          askVehicle(car, base.token, id, string.format(
            "string.format('%%q', %d .. '|' .. tostring(v and v.data and v.data.model) .. '|' .. tostring((controller.getState and controller.getState() or {}).%s))",
            base.asked, modes.KEY))
        elseif not base.closed then
          base.closed = ctx.t
          base.known = placing ~= nil
        end
        base.read = modes.baselineReading(base.replies, id)
      end
      local phase = s.panel.phase
      if phase ~= "prep" and phase ~= "ready" then return end
      base.prep = base.prep or ctx.t
      local missing
      if not base.id then
        if ctx.t - base.prep < 30 then return end
        missing = "no newly placed second car appeared within 30 seconds of preparation"
      elseif not base.closed then
        return
      elseif not base.known then
        missing = "this build cannot tell when a round car is still being placed"
      elseif base.asked == 0 then
        missing = "the second car was first seen after the manager had already put the saved modes back"
      elseif not base.read or base.read.number ~= base.asked then
        if ctx.t - base.closed < 5 then return end
        missing = string.format("the last of %d readings queued before the restore was not answered", base.asked)
      elseif base.read.model ~= base.model then
        missing = string.format("the reading was answered by a %s, not by the second car, a %s", tostring(base.read.model), tostring(base.model))
      end
      if missing then
        s.modeBaselineMissing = missing
        ctx.skip(label, missing)
      else
        s.modeBaseline = {id = base.id, placement = base.placement, object = base.object, model = base.model, mode = base.read.mode, reads = base.asked}
        modeSteps.evidence(ctx).baseline = {id = base.id, placement = base.placement, model = base.model, mode = base.read.mode, reads = base.asked}
        ctx.pass(label, string.format("%s car %s, placement %s: %s %s in reading %d of %d, the last one queued before the restore",
          tostring(base.model), tostring(base.id), tostring(base.placement), modes.KEY, tostring(base.read.mode), base.read.number, base.asked))
      end
      return true
    end, function(ctx)
      local watch = ctx.state.modesWatch
      base = {saved = watch and modes.ownsManager(watch) and jsonReadFile(MODES_TEST_FILE)}
    end)
    local second = {}
    poll("vehicle modes kept across rounds", 47, "Waiting for a mode capture from the second placed car, then comparing it with the car's own behaviour before the restore and reading the modes file again.", function(ctx)
      local s, label = ctx.state, "vehicle modes kept across rounds"
      local watch = s.modesWatch
      if not (s.modeModel and watch) then
        ctx.skip(label, "the first car had no recorded modes")
        return true
      end
      local driven = s.modeDriven
      local default = modes.gameDefault()
      local baseline = s.modeBaseline
      local unproven = not driven and "no nondefault mode was driven on the first car, so a restore cannot be told from the default"
        or driven.saved ~= driven.value and "the first round ended with " .. tostring(driven.saved) .. " saved, not the switched " .. tostring(driven.value)
        or not driven.before and "a car left from the first round still reported " .. tostring(driven.value) .. " before the second round"
        or default ~= driven.default and "the game's default gearbox behaviour is now " .. tostring(default) .. ", not the " .. tostring(driven.default) .. " the first car started with"
        or not baseline and "the second car's own gearbox behaviour before the restore is not known: " .. tostring(s.modeBaselineMissing or "it was not read")
      if unproven then
        ctx.skip(label, unproven)
        return true
      end
      local id, placement, car = placedRound(ctx)
      if car and (id ~= baseline.id or placement ~= baseline.placement or car ~= baseline.object) then
        ctx.skip(label, string.format("round car %s, placement %s, is not the car that was read before the restore (car %s, placement %s)",
          tostring(id), tostring(placement), tostring(baseline.id), tostring(baseline.placement)))
        return true
      end
      if not car then
        second = {}
        if ctx.elapsed() < 30 then return end
        ctx.skip(label, "the second car was not placed")
        return true
      end
      if id ~= second.id or placement ~= second.placement then
        second = {id = id, placement = placement, since = ctx.t}
      end
      local model = car:getJBeamFilename()
      local captures, last = modes.captures(watch, id, placement)
      local captured
      if captures > 0 then captured = modes.settings(model, last) end
      if not captured then
        if ctx.t - second.since < 15 then return end
        if captures == 0 then
          ctx.check(label, false, "no mode capture arrived from the second round car " .. tostring(id) .. ", placement " .. tostring(placement) ..
            ", within 15 seconds of its placement")
        elseif captured == nil then
          ctx.skip(label, "the second car's captures could not be inspected")
        elseif model == s.modeModel then
          ctx.check(label, false, string.format("%d captures from the second %s held no carry-over settings, although the first one did", captures, tostring(model)))
        else
          ctx.skip(label, "the second round car (" .. tostring(model) .. ") reported no carry-over settings")
        end
        return true
      end
      local mode = modes.captured(last)
      if mode == nil then
        ctx.skip(label, "the second round car (" .. tostring(model) .. ") reports no gearbox behaviour, so the restore cannot be read from it")
        return true
      end
      local firstEntry, secondEntry = modes.saved(s.modeModel), modes.saved(model)
      local problem
      if mode ~= driven.value then
        problem = string.format("the second car reports %s %s, not the restored %s", modes.KEY, tostring(mode), tostring(driven.value))
      elseif firstEntry == nil or not modes.same(firstEntry, s.modeEntry) then
        problem = "the saved " .. tostring(s.modeModel) .. " entry changed"
      elseif secondEntry == nil or not modes.same(secondEntry, captured) then
        problem = "the saved " .. tostring(model) .. " entry differs from the second car's captured settings"
      elseif model == s.modeModel and not modes.same(captured, s.modeEntry) then
        problem = "the second car's settings differ from the first car's"
      end
      if not problem then
        local unchanged = modes.OTHER[baseline.mode] ~= driven.value and (baseline.mode == driven.value and string.format(
            "the second car, a %s, already reported %s before the restore, so the restore cannot be told from the car's own behaviour",
            tostring(baseline.model), tostring(baseline.mode))
          or "the second car, a " .. tostring(baseline.model) .. ", reported no gearbox behaviour before the restore")
        if unchanged then
          ctx.skip(label, unchanged)
          return true
        end
        modeSteps.evidence(ctx).restored = {id = id, placement = placement, model = model, mode = mode, captures = captures}
      end
      ctx.check(label, problem == nil, string.format("%s after %d captures from the second round car %s (%s), placement %s; its own %s before the restore was %s; before the round %s",
        problem or (modes.KEY .. " " .. tostring(mode) .. " restored and entries kept"), captures, tostring(id), tostring(model),
        tostring(placement), modes.KEY, tostring(baseline.mode), driven.before))
      return true
    end, function() second = {} end)
  end

  function modeSteps.restore()
    run("restore saved vehicle modes", "Putting the cars this check switched back to their own gearbox behaviour, removing the capture watch and returning the manager to your saved vehicle modes.", function(ctx)
      local s = ctx.state
      s.modeDriven = nil
      if s.modeUndo then
        modes.undrive(s.modeUndo)
        s.modeUndo = nil
      end
      if s.modesWatch then
        modes.leaveTest(s.modesWatch)
        s.modesWatch = nil
      end
    end)
  end

  function modeSteps.required()
    run("required mode observations", "Checking that this run itself observed the switch, the save, the second car before the restore and the restored mode.", function(ctx)
      local label, e = "vehicle mode restore observed", ctx.state.modeEvidence or {}
      local missing = {}
      for _, part in ipairs({{"driven", "the switch on the first car"}, {"saved", "the saved switched mode"},
        {"baseline", "the second car's own behaviour before the restore"}, {"restored", "the restored mode on the second car"}}) do
        if not e[part[1]] then missing[#missing + 1] = part[2] end
      end
      if #missing > 0 then
        ctx.check(label, false, "not observed in this run: " .. table.concat(missing, "; "))
        return
      end
      local d, saved, before, after = e.driven, e.saved, e.baseline, e.restored
      local consistent = d.value ~= d.default and saved.mode == d.value and before.mode ~= d.value and after.mode == d.value
        and d.id == saved.id and d.placement == saved.placement
        and before.id == after.id and before.placement == after.placement and after.placement ~= saved.placement
      ctx.check(label, consistent, string.format(
        "first car %s (%s), placement %s: %s %s switched to %s, saved as %s after %d captures; second car %s (%s), placement %s: %s in %d readings before the restore, %s after it in %d captures",
        tostring(d.id), tostring(d.model), tostring(d.placement), modes.KEY, tostring(d.default), tostring(d.value), tostring(saved.mode), saved.captures,
        tostring(after.id), tostring(after.model), tostring(after.placement), tostring(before.mode), before.reads, tostring(after.mode), after.captures))
    end)
  end

  areas_.cars = function()
    group = "#110 cars first round"
    run("check existing build", "Checking for an existing evolving build to use in two practices.", function(ctx)
      ctx.state.hasBuild = type(ctx.state.panel.build) == "table"
      if not ctx.state.hasBuild then ctx.skip("evolving rebuild", "an existing evolving build is required") end
    end)
    modeSteps.watch()
    settings(function(s)
      return {carMode = s.hasBuild and "evolving" or "random", explodeOnCatch = true, catchHoldSeconds = 3,
        helicopter = false, trafficPerPlayer = 0, weather = "clear", weatherChanges = false}
    end)
    practice("runner", false)
    vehicleRead("round car placed and frozen", "Waiting for arcade to place the round car and reading its vehicle Lua freeze state.",
      placedRoundCar, "electrics.values.freezeState", function(value) return value == true end)
    run("change paint", "Saving your paint preference and sending a different colour through the HUD bridge.", function(ctx)
      local setter = require("copsAndRobbers/hudfeed").color
      local index = 1
      while true do
        local key, value = debug.getupvalue(setter, index)
        if not key then ctx.skip("paint changes", "could not read the original paint preference") return end
        if key == "color" then
          ctx.state.paintBackup = {hex = value}
          local hex = value and value:upper() == "#FF0088" and "#00CCFF" or "#FF0088"
          arcade.ui({action = "color", hex = hex})
          ctx.note("Test paint requested: " .. hex)
          return
        end
        index = index + 1
      end
    end)
    when(function(ctx) return ctx.state.paintBackup ~= nil end, function()
      ask("paint changes", "Did your placed car visibly change to the test colour?", "Inspect the car's paint in preparation and answer within five minutes.")
    end)
    when(function(ctx) return ctx.state.hasBuild end, function()
      poll("evolving rebuild", 62, "Applying the evolving build and waiting up to a minute for the rebuild and car placement.", function(ctx)
        local s = ctx.state
        if s.rebuild and s.panel.phase == "ready" and placedRoundCar(ctx) then
          ctx.pass("evolving rebuild", "rebuild " .. tostring(s.rebuild))
          return true
        end
        if ctx.elapsed() >= 60 then
          ctx.skip("evolving rebuild", "no completed rebuild was observed")
          return true
        end
      end, function(ctx)
        ctx.listen("cnr_rebuild", function(data) ctx.state.rebuild = data.rebuild end)
        arcade.ui({action = "apply"})
      end)
    end)
    modeSteps.drive()
    run("mark catch", "Listening for the car explosion on a real catch. Stay still after GO.", function(ctx)
      ctx.listen("cnr_roundEnd", function(data) ctx.state.carRoundEnd = data end)
      ctx.state.expectedRoundEnd = true
    end)
    go()
    modeSteps.saved()
    poll("wait for catch", 242, "Stay still while the AI cops try to catch the runner, for up to four minutes.", function(ctx)
      local ended = ctx.state.carRoundEnd
      if ended and ended.reason == "caught" and ended.explode == true then
        ctx.state.explosion = true
      elseif ended or ctx.elapsed() >= 240 then
        ctx.skip("explosion on catch", "a catch with explode enabled did not arrive")
      else
        return
      end
      return true
    end)
    when(function(ctx) return ctx.state.explosion end, function()
      ask("explosion on catch", "Did the runner's car explode when caught?", "Answer based on the catch you just watched.")
    end)
    finishRound("stop")

    group = "#110 cars second round"
    modeSteps.second()
    finishRound("stop")
    modeSteps.restore()
  end

  areas_.modes = function()
    group = "#110 vehicle modes first round"
    modeSteps.watch()
    settings(function() return {helicopter = false, trafficPerPlayer = 0, weather = "clear", weatherChanges = false} end)
    practice("runner", false)
    modeSteps.drive()
    modeSteps.saved()
    finishRound("stop")
    group = "#110 vehicle modes second round"
    modeSteps.second()
    finishRound("stop")
    modeSteps.restore()
    modeSteps.required()
  end

  areas_.sight = function()
    areas_.daylight()
    areas_.night()
  end

  areas_.mapchange = function()
    group = "#73 map change"
    run("enable flashes", "Enabling flashes for the map-change storm check.", function(ctx) ctx.state.prefChanged = true flashes(true) end)
    settings(function(s)
      return {weather = "thunderstorm", timeOfDay = "night", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2, runnerCountdownSeconds = 0, headStartSeconds = 0, catchHoldSeconds = 3600, carMode = s.saved.carMode == "evolving" and "random" or nil}
    end)
    practice("cop", true)
    go()
    awaitStormRunning()
    awaitStormEffects()
    run("leave server for Gridmap", "Leaving the server and loading Gridmap; you will be disconnected.", function(ctx)
      requireStorm(ctx)
      local s = ctx.state
      local _, detail = originals(ctx)
      ctx.note("After leaving, check catchHoldSeconds is " .. tostring(s.saved.catchHoldSeconds) .. " and restore these original host settings: " .. detail)
      sitOut(false)
      s.sittingOut = nil
      cnr_lib.send(ctx, "cnr_panel", {action = "close"})
      s.panelOpen = nil
      freeroam_freeroam.startFreeroam("/levels/gridmap_v2/info.json")
      s.leftServer = true
    end)
    local readySince
    poll("Gridmap loaded", 180, "Loading Gridmap after leaving the server and waiting up to three minutes for the map to settle.", function(ctx)
      local mission = getMissionFilename()
      local path = mission and mission:lower():gsub("^/+", ""):gsub("^levels/", "")
      if not (path and path:match("^gridmap_v2/") and scenetree.MissionGroup and be:getPlayerVehicle(0)) then
        readySince = nil
        return
      end
      readySince = readySince or ctx.t
      if ctx.t - readySince < 3 then return end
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
    ask("clean Gridmap", "Gridmap loaded cleanly: no rain, storm or errors?", "Check Gridmap for weather effects and errors, then answer within five minutes.")
  end

  for _, name in ipairs(areas) do
    assert(areas_[name], "unknown playtest area " .. tostring(name))
  end
  for _, name in ipairs(areas) do
    if name ~= "mapchange" then areas_[name]() end
  end

  group = "restore"
  run("restore local settings", "Restoring local flash and spectator preferences.", function(ctx)
    sitOut(false)
    flashes(ctx.state.originalFlashes)
  end)
  settings(nil, true)

  for _, name in ipairs(areas) do
    if name == "mapchange" then areas_.mapchange() end
  end
  return steps
end
