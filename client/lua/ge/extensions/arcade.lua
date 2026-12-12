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
M.game = {
  attach = function(hooks)
    game.attach(hooks)
    apps.refreshApps()
    apps.start()
  end,
  detach = game.detach,
  unloaded = game.unloaded,
  setClock = game.setClock,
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
end

function conditions.reset()
  if not (sky.busy() or lightningState.seed) then return end
  protectedCleanup(conditions.clearLightning)
  protectedCleanup(conditions.restore, true)
end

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
  net.on(name, handler, "arcade", operation)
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

function M.onExtensionLoaded()
  local staleGame = extensions.isExtensionLoaded(GAME_EXTENSION)
  startupRefused = staleGame and not unloadGame(true)
  if startupRefused then return false end
  if not staleGame then protectedCleanup(cars.leave) end
  if AddEventHandler then
    registerEvent("cnr_sky", onSky)
    registerEvent("cnr_trafficStart", onTrafficStart, { kind = "traffic", reply = "cnr_trafficCars", continuous = true })
    registerEvent("cnr_roundCars", onRoundCars)
    registerEvent("cnr_parkBystanderCars", onParkBystanderCars)
    registerEvent("cnr_lightningPositions", function(data) sky.setLightningPositions(jsonDecode(data)) end)
    registerEvent("cnr_lightningClock", function(data) sky.syncLightningClock(jsonDecode(data)) end)
  end
  prefs.load()
  cars.load()
  extensions.load(GAME_EXTENSION)
  setExtensionUnloadMode(GAME_EXTENSION, "manual")
  net.start(function(snapshot, scope, _, announce)
    if type(snapshot.view) ~= "table" or (snapshot.initial and not next(snapshot.operations or {})) then return end
    local view = snapshot.view
    game.call("snapshot", view, scope, announce)
    if view.roundCars then onRoundCars(jsonEncode(view.roundCars)) end
    if view.round and not cars.roundCar() then
      local ok, driving = game.call("active")
      if ok and driving and cars.adoptReplacement(view.round.practice) then cars.freeze(cars.frozen(), true) end
    end
    return function()
      if view.trafficCount and not traffic.running() then onTrafficStart(jsonEncode({ count = view.trafficCount })) end
      if view.lightning then sky.setLightningPositions(view.lightning) end
      if view.role == "bystander" or spectate.bystanderParking() then
        onParkBystanderCars(jsonEncode({ on = view.role == "bystander" }))
      end
    end
  end, function()
    game.call("serverRestart")
    protectedCleanup(conditions.reset)
  end, function(scope)
    game.call("scopeChanged", scope)
  end)
end

function M.onUpdate(dtReal)
  net.update(dtReal)
end

function M.onClientEndMission()
  local _, _, failure = game.call("missionEnd")
  protectedCleanup(conditions.drop)
  if failure == "error" then
    game.call("leaveAfterFailure")
    protectedCleanup(conditions.clearLightning)
  end
  protectedCleanup(streetLights.clear)
  resets.leave()
end

function M.onBeamMPServerLeave()
  net.leave()
  local _, _, failure = game.call("serverLeave")
  if failure == "error" then game.call("leaveAfterFailure") end
  resets.leave()
  protectedCleanup(conditions.reset)
end

function M.onVehicleSpawned(id)
  cars.vehicleSpawned(id)
  spectate.vehicleSpawned(id)
end

function M.onBeforeVehicleReplaced(id)
  spectate.forgetVehicle(id)
  cars.vehicleReplaced(id)
  locks.forget(id)
  world.vehicleGone(id)
end

function M.onVehicleDestroyed(id)
  local managerDeleted, stale = cars.forget(id)
  if stale then return end
  local placement = id == cars.roundCar() and cars.roundPlacement()
  spectate.forgetVehicle(id)
  if not managerDeleted then game.call("vehicleDestroyed", id) end
  if id == cars.roundCar() then
    if cars.roundPlacement() ~= placement then return end
    cars.retire(id)
  end
  locks.forget(id)
  world.vehicleGone(id)
end

function M.onVehicleResetted(id)
  cars.nativeReset(id)
end

function M.onVehicleCycleSwitchPerformedByUser(dir, player, vehId)
  if (player or 0) ~= 0 then return end
  local spectatingOK, spectating = game.call("spectating")
  if not spectatingOK or spectating ~= true then return end
  local ok, ids = game.call("watchable")
  local id = spectate.cycleTarget(ok and ids or {}, spectate.watched(), vehId, dir)
  local target = id and getObjectByID(id)
  if target and be and be.enterVehicle then be:enterVehicle(0, target) end
  local cmds = rawget(_G, "commands")
  if cmds and cmds.isFreeCamera and cmds.isFreeCamera() and cmds.setGameCamera then cmds.setGameCamera() end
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
  cars.vehicleModes(data, id, placement)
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
