local sky = require("arcade/sky")
local lightning = require("arcade/lightning")
local roof = require("arcade/roof")
local streetLights = require("arcade/streetLights")
local game = require("arcade/game")
local net = require("arcade/net")
local clock = require("arcade/clock")
local prefs = require("arcade/prefs")
local traffic = require("arcade/traffic")
local tags = require("arcade/tags")
local lights = require("arcade/lights")
local locks = require("arcade/locks")
local spectate = require("arcade/spectate")
local cars = require("arcade/cars")
local apps = require("arcade/apps")
local resets = require("arcade/resets")
local units = require("arcade/units")
local world = require("arcade/world")
local settingsGlobal = require("arcade/settingsGlobal")
local settingsList = require("arcade/settingsList")

resets.add("tags", tags)
resets.add("cars", cars)
resets.add("spectate", spectate)
resets.add("world", world)
resets.add("lights", lights)
resets.add("traffic", traffic)
resets.add("locks", locks)
resets.add("apps", apps)

local GAME_EXTENSION = "copsAndRobbers"

local conditions = {
  label = sky.label, prepLabel = sky.prepLabel, weather = sky.weather,
  weatherBlend = sky.weatherBlend, isNight = sky.isNight, isBadWeather = sky.isBadWeather,
  forecast = sky.forecast, WEATHER = sky.WEATHER, startClock = sky.startClock,
  restore = sky.restore, drop = sky.drop,
  units = {
    unit = units.unit, read = units.read, temperatureUnit = units.temperatureUnit,
    temperature = units.temperature, distance = units.distance,
  },
  streetLights = {
    beginMissionIndex = streetLights.beginMissionIndex, advance = streetLights.advance,
    strength = streetLights.strength, clear = streetLights.clear,
  },
  roof = { new = roof.new, step = roof.step },
}
local M = {
  net = net, conditions = conditions, world = world, traffic = traffic, tags = tags, locks = locks, spectate = spectate, cars = cars,
  lights = {
    startRound = lights.startRound, stop = lights.stop,
    headlightStep = lights.headlightStep, syncStep = lights.syncStep,
  },
  prefs = { declare = prefs.declare, values = prefs.values, FILE = prefs.FILE },
}
local replacingGame, roundRole, recoveryAttempt, presentation
M.game = {
  attach = function(hooks, display)
    presentation = display or presentation
    game.attach(hooks, replacingGame)
    if not replacingGame then
      apps.refreshApps()
      apps.start()
    end
  end,
  detach = game.detach,
  unloaded = game.unloaded,
  setClock = game.setClock,
  run = game.run,
  setRole = function(role) roundRole = role end,
  retiring = function() return replacingGame or game.quarantined() ~= nil end,
}
M.apps = {
  open = apps.open, close = apps.close, toggle = apps.toggle, isOpen = apps.isOpen,
  dismissed = apps.dismissed, placed = apps.placed, update = apps.update,
  helpSeen = apps.helpSeen, setRoute = apps.setRoute, clearRoute = apps.clearRoute,
  leave = apps.leave,
}
local lightningState = lightning.new()
local registeredEvents = {}
local startupRefused = false
local pendingSkyMission

function conditions.apply(p, prep)
  if sky.apply(p, prep) then lightning.clear(lightningState) end
end

function conditions.update(dt)
  return sky.update(dt, lightning.hasVisualTail(lightningState))
end

function conditions.lightningStep()
  local p, lo, hi, covered, intersectsStorm = sky.lightningFrame()
  lightning.tick(lightningState, p, lo, hi, prefs.values().lightning ~= false, covered, intersectsStorm)
end

function conditions.hideLightning()
  lightning.hide(lightningState)
end

function conditions.clearLightning()
  lightning.clear(lightningState)
end

local function errorText(err)
  local ok, text = pcall(tostring, err)
  if ok and type(text) == "string" then return text end
  return "(error object could not be converted)"
end

local function protectedCleanup(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then log("E", "arcade", errorText(err)) end
  return ok, err
end

function conditions.reset()
  if not (sky.busy() or lightningState.seed) then return end
  protectedCleanup(conditions.clearLightning)
  protectedCleanup(conditions.restore, true)
end

local function recoverRound(failure)
  local scope, role = failure.scope, roundRole
  roundRole = nil
  protectedCleanup(net.recoverRound, scope, failure.operation)
  protectedCleanup(resets.recoverRound, scope, role, presentation and presentation.hud)
  protectedCleanup(conditions.reset)
  if ui_message and presentation and presentation.failure then
    protectedCleanup(ui_message, presentation.failure)
  end
  protectedCleanup(net.requestState)
end

game.onFault(recoverRound)

function conditions.retryRestore()
  if pendingSkyMission and scenetree and pendingSkyMission == scenetree.MissionGroup then conditions.reset() end
end

local function castUp(pos, range)
  return castRayStatic(pos, vec3(0, 0, 1), range)
end

function conditions.roofedAt(pos)
  return roof.roofed(pos, castUp)
end

local function noGate(reason)
  return reason == "detached" or reason == "missing"
end

local function onSky(data)
  local _, active, whyActive = game.call("active")
  if active ~= true then
    local _, spectating, whySpectating = game.call("spectating")
    if spectating ~= true then
      if noGate(whyActive) and noGate(whySpectating) then
        log("E", "arcade", "cnr_sky received without a game gate")
      end
      return
    end
  end
  local decoded = jsonDecode(data) or {}
  conditions.apply(decoded)
  traffic.setWeather(conditions.weather())
  game.call("onSky", decoded)
end

local function onTrafficStart(data)
  if not game.attached() then return end
  local ok, held = game.call("trafficHeld")
  if not ok then return end
  local decoded = jsonDecode(data) or {}
  traffic.start(decoded.count, held == true, clock.now())
end

local function onRoundCars(data)
  if not game.attached() then return end
  local previous = traffic.roundCarOwners()
  local snapshot = jsonDecode(data) or {}
  traffic.setRoundCars(snapshot.keys, snapshot.instances)
  cars.roundCarsChanged()
  game.call("onRoundCars", previous)
end

local function onParkBystanderCars(data)
  if not game.attached() then return end
  local activeOK, active = game.call("active")
  if not activeOK or active ~= false then return end
  local spectatingOK, spectating = game.call("spectating")
  if not spectatingOK or spectating ~= false then return end
  local decoded = jsonDecode(data) or {}
  if decoded.on == true and not spectate.bystanderParking() then
    spectate.startBystander()
    cars.scheduleCleanup()
  elseif decoded.on == false and spectate.bystanderParking() then
    spectate.stopBystander()
    cars.cancelCleanup()
    spectate.restore()
  end
end

local function registerEvent(name, handler, operation)
  net.on(name, function(data, scope) return game.run(name, handler, scope, data, scope) end, "arcade", operation)
  registeredEvents[#registeredEvents + 1] = name
end

local function clearModules(root, includeRoot)
  local prefix = "^" .. root .. "/"
  for name in pairs(package.loaded) do
    if name:find(prefix) or (includeRoot and name == root) then package.loaded[name] = nil end
  end
end

local function unloadGame(stale)
  protectedCleanup(setExtensionUnloadMode, GAME_EXTENSION, "auto")
  local ok, err = pcall(extensions.unload, GAME_EXTENSION)
  local unloadError = not ok and errorText(err) or nil
  if unloadError and not stale then log("E", "arcade", unloadError) end
  local checked, loaded = pcall(extensions.isExtensionLoaded, GAME_EXTENSION)
  local gone = checked and not loaded
  if not checked then
    if stale and unloadError then log("E", "arcade", unloadError) end
    log("E", "arcade", errorText(loaded))
  elseif loaded then
    local message = "game extension is still loaded after unload"
    if stale and unloadError then message = message .. ": " .. unloadError end
    log("E", "arcade", message)
  elseif stale and unloadError then
    log("E", "arcade", unloadError)
  end
  resets.reset()
  protectedCleanup(conditions.reset)
  if not stale then protectedCleanup(streetLights.clear) end
  protectedCleanup(M.game.detach)
  protectedCleanup(clearModules, GAME_EXTENSION, true)
  return gone
end

local function replaceFailedGame(scope)
  if recoveryAttempt and recoveryAttempt.authority == scope.authority and recoveryAttempt.session == scope.session then return false end
  recoveryAttempt = scope
  replacingGame = true
  local ok, err = pcall(function()
    extensions.unload(GAME_EXTENSION)
    if extensions.isExtensionLoaded(GAME_EXTENSION) then error("failed game extension is still loaded", 0) end
    clearModules(GAME_EXTENSION, true)
    extensions.load(GAME_EXTENSION)
    setExtensionUnloadMode(GAME_EXTENSION, "manual")
  end)
  replacingGame = nil
  if not ok then log("E", "arcade", "recover game: " .. errorText(err)) end
  return ok and game.attached()
end

function M.onExtensionLoaded()
  local staleGame = extensions.isExtensionLoaded(GAME_EXTENSION)
  startupRefused = staleGame and not unloadGame(true)
  if startupRefused then return false end
  if not staleGame then protectedCleanup(cars.leave) end
  if AddEventHandler then
    registerEvent("cnr_sky", onSky)
    registerEvent("cnr_trafficStart", onTrafficStart, { kind = "traffic", reply = "cnr_trafficCars", continuous = true })
    registerEvent("cnr_roundCars", onRoundCars)
    registerEvent("cnr_vehicleRegistration", function(data, scope) cars.vehicleRegistrations(jsonDecode(data), scope) end)
    registerEvent("cnr_parkBystanderCars", onParkBystanderCars)
    registerEvent("cnr_lightningPositions", function(data) sky.setLightningPositions(jsonDecode(data)) end)
    registerEvent("cnr_lightningClock", function(data) sky.syncLightningClock(jsonDecode(data)) end)
    net.on("cnr_restorePersonalReady", function(data, scope)
      protectedCleanup(spectate.restoreReady, jsonDecode(data), scope)
    end, "arcade")
    registeredEvents[#registeredEvents + 1] = "cnr_restorePersonalReady"
  end
  prefs.load()
  cars.load()
  extensions.load(GAME_EXTENSION)
  setExtensionUnloadMode(GAME_EXTENSION, "manual")
  net.start(function(snapshot, scope, _, announce)
    if type(snapshot.view) ~= "table" then return end
    local view = snapshot.view
    local failure = game.quarantined()
    if view.recovered then net.recoverRound(scope) end
    if failure then
      local origin = failure.scope
      local sameRound = origin and origin.authority == scope.authority and origin.session == scope.session
      if sameRound and view.round and view.role ~= "spectator" then return false end
      if not replaceFailedGame(scope) then return false end
    elseif snapshot.initial and not next(snapshot.operations or {}) and not view.recovered then
      return
    end
    game.call("snapshot", view, scope, announce)
    if game.quarantined() then return false end
    if view.vehicleRegistration then cars.vehicleRegistrations(view.vehicleRegistration, scope) end
    if view.roundCars then game.run("cnr_roundCars", onRoundCars, scope, jsonEncode(view.roundCars)) end
    if view.round and not cars.roundCar() then
      local ok, driving = game.call("active")
      if ok and driving and cars.adoptReplacement(view.round.practice) then cars.freeze(cars.frozen(), true) end
    end
    return function()
      if view.trafficCount and not traffic.running() then
        game.run("cnr_trafficStart", onTrafficStart, scope, jsonEncode({ count = view.trafficCount }))
      end
      if view.lightning then sky.setLightningPositions(view.lightning) end
      if (view.role == "bystander" and not view.recovered) or spectate.bystanderParking() then
        game.run("cnr_parkBystanderCars", onParkBystanderCars, scope,
          jsonEncode({ on = view.role == "bystander" and not view.recovered }))
      end
    end
  end, function()
    game.lifecycle("serverRestart")
    protectedCleanup(conditions.reset)
  end, function(scope)
    if game.quarantined() then net.requestState() else game.call("scopeChanged", scope) end
  end)
end

function M.onUpdate(dtReal, dtSim)
  net.update(dtReal)
  protectedCleanup(cars.recoveryStep, dtReal)
  if game.attached() and not game.quarantined() then game.run("vehicleReports", cars.vehicleReportStep) end
  protectedCleanup(traffic.recoveryStep, dtReal)
  protectedCleanup(locks.recoveryStep, dtReal)
  protectedCleanup(spectate.recoveryStep, dtReal or 0)
  if game.quarantined() then protectedCleanup(spectate.hitchStep, dtSim or dtReal or 0) end
end

function M.onClientEndMission()
  local _, _, failure = game.lifecycle("missionEnd")
  protectedCleanup(conditions.drop)
  if failure == "error" then
    game.lifecycle("leaveAfterFailure")
    protectedCleanup(conditions.clearLightning)
  end
  protectedCleanup(streetLights.clear)
  resets.leave()
end

function M.onBeamMPServerLeave()
  net.leave()
  roundRole, recoveryAttempt = nil, nil
  local _, _, failure = game.lifecycle("serverLeave")
  if failure == "error" then game.lifecycle("leaveAfterFailure") end
  resets.leave()
  protectedCleanup(conditions.reset)
end

local function runEngine(operation, fn, ...)
  if game.attached() then return game.run(operation, fn, nil, ...) end
  return protectedCleanup(fn, ...)
end

local function vehicleSpawned(id)
  cars.vehicleSpawned(id)
  spectate.vehicleSpawned(id)
end

function M.onVehicleSpawned(id)
  return runEngine("vehicleSpawned", vehicleSpawned, id)
end

local function vehicleReplaced(id)
  spectate.forgetVehicle(id)
  cars.vehicleReplaced(id)
  locks.forget(id)
  world.vehicleGone(id)
end

function M.onBeforeVehicleReplaced(id)
  runEngine("vehicleReplaced", vehicleReplaced, id)
end

local function beginVehicleDestroyed(id)
  local managerDeleted, stale = cars.forget(id)
  if stale then return end
  local placement = id == cars.roundCar() and cars.roundPlacement()
  spectate.forgetVehicle(id)
  return { managerDeleted = managerDeleted, placement = placement }
end

local function finishVehicleDestroyed(id, placement)
  if id == cars.roundCar() then
    if cars.roundPlacement() ~= placement then return end
    cars.retire(id)
  end
  locks.forget(id)
  world.vehicleGone(id)
end

function M.onVehicleDestroyed(id)
  local ok, destruction = runEngine("vehicleDestroyed", beginVehicleDestroyed, id)
  if not ok or not destruction then return end
  if not destruction.managerDeleted then
    local called, err = pcall(game.call, "vehicleDestroyed", id)
    if not called then
      protectedCleanup(finishVehicleDestroyed, id, destruction.placement)
      error(err, 0)
    end
  end
  runEngine("vehicleDestroyed", finishVehicleDestroyed, id, destruction.placement)
end

function M.onVehicleResetted(id)
  runEngine("nativeReset", cars.nativeReset, id)
end

function M.onSetClusterPosRelRot(id)
  runEngine("clusterMoved", cars.clusterMoved, id)
end

local function vehicleCycleSwitch(dir, player, vehId)
  if (player or 0) ~= 0 then return end
  local spectatingOK, spectating = game.call("spectating")
  if not spectatingOK or spectating ~= true then return end
  local cmds = rawget(_G, "commands")
  if spectate.keepPersonal() and spectate.personalCar() then
    if cmds and cmds.setFreeCamera then cmds.setFreeCamera() end
    return
  end
  local ok, ids, reason = game.call("watchable")
  if reason == "error" then return end
  local id = spectate.cycleTarget(ok and ids or {}, spectate.watched(), vehId, dir)
  local target = id and getObjectByID(id)
  if target and be and be.enterVehicle then be:enterVehicle(0, target) end
  if cmds and cmds.isFreeCamera and cmds.isFreeCamera() and cmds.setGameCamera then cmds.setGameCamera() end
end

function M.onVehicleCycleSwitchPerformedByUser(dir, player, vehId)
  runEngine("vehicleCycleSwitch", vehicleCycleSwitch, dir, player, vehId)
end

function M.onGameStateUpdate()
  if game.attached() then apps.layoutChanged() end
end

function M.onWorldReadyState(state)
  if game.attached() and state == 2 then apps.start() end
end

local function buildList(action, build, ...)
  local ok, result = pcall(build, ...)
  if ok then return result end
  log("E", "arcade", action .. " build failed: " .. errorText(result))
end

function M.ui(msg)
  if not game.attached() or type(msg) ~= "table" then return end
  if msg.action == "settingsList" then
    local _, display = game.call("settingsDisplay")
    if type(display) == "table" then
      local list = buildList(msg.action, settingsList.build, settingsGlobal, display)
      if list then guihooks.trigger("ArcadeSettingsList", list) end
    end
    return
  end
  if msg.action == "prefsList" then
    local rows = buildList(msg.action, prefs.rows)
    if rows then guihooks.trigger("ArcadePrefsList", { rows = rows }) end
    return
  end
  local changed = false
  if msg.action == "setting" then
    changed = prefs.set(msg.key, msg.value)
    if changed and msg.key == "lightning" and msg.value == false then conditions.hideLightning() end
  end
  if msg.action == "toggleApp" then
    apps.toggle(msg.name)
  end
  if msg.action == "help" then
    if msg.open == true then
      apps.open("howto")
    else
      apps.close("howto")
      apps.markHelpSeen()
    end
  end
  game.call("ui", msg, changed)
end

function M.requestReset(kind)
  game.call("requestReset", kind)
end

function M.vehicleModes(data, id, placement)
  runEngine("vehicleModes", cars.vehicleModes, data, id, placement)
end

function M.onExtensionUnloaded()
  protectedCleanup(net.stop)
  if not startupRefused then unloadGame() end
  if sky.busy() then pendingSkyMission = scenetree and scenetree.MissionGroup end
  for _, name in ipairs(world.pending()) do
    log("E", "arcade", "could not remove scene object: " .. name)
  end
  world.retire()
  for _, operation in ipairs(apps.pending()) do
    log("E", "arcade", "could not " .. operation.kind .. " layout: " .. operation.layout)
  end
  if RemoveEventHandler then
    for _, name in ipairs(registeredEvents) do protectedCleanup(RemoveEventHandler, name, "arcade") end
  end
  registeredEvents = {}
  protectedCleanup(clearModules, "arcade")
  cars.preservePendingDisposables()
  locks.preservePendingGroups()
end

return M
