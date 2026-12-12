local M = {}

local game = require("copsAndRobbers/game")
local places = require("copsAndRobbers/places")
local startGrid = require("copsAndRobbers/startGrid")
local roads = require("copsAndRobbers/roads")
local vehicles = require("copsAndRobbers/vehicles")
local ai = require("copsAndRobbers/ai")
local hudfeed = require("copsAndRobbers/hudfeed")
local groundSight = require("copsAndRobbers/groundSight")
local buildDiff = require("copsAndRobbers/build")
local nearby = require("copsAndRobbers/nearby")
local heli = require("copsAndRobbers/heli")
local heliSound = require("copsAndRobbers/heliSound")
local heliVan = require("copsAndRobbers/heliVan")
local ownLights = require("copsAndRobbers/ownLights")
local settingsGame = require("copsAndRobbers/settingsGame")

local CLIENT_VERSION = "2.21.0"
local CHANGE_CHECK_INTERVAL = 1
local BASELINE_DELAY = 1.5
local RESET_LOCK = 2
local HIDING_INTERVAL = 1
local BINDING_WARNING = "Bind a reset or recover button to reset during rounds"

local sendServer, ownVehicle = game.sendServer, game.ownVehicle

local clock = 0
local active = false
local spectating = false
local role
local resetAllowed = false
local serverResetAllowed = false
local resetLockUntil
local lastHint
local timerEnd, timerLabel
local roundModel, roundConfig, roundColor
local penaltyActive = false
local statusActive = false
local chaseStart
local infoParts
local lastSighting
local livePlace
local pendingAISetup, drivingPractice, aiRegistration, confirmedAI
local rebuildId, pendingRebuild
local runnerId
local runnerName
local runnerOut = false
local runnerShown = true
local hidingTarget
local hidingBuiltAt = -math.huge
local evolving = false
local sightMax = 0
local infoTag
local spotted, nearestParts
local buildBaselineAt, buildBaseline
local lastChangeKey, lastChanges, lastChangeCheck = "", {}, 0
local runnerObject
local prefs
local sirensAllowed = true
local heliOn = false
local routeDrawn = false

local owner, panelScope, boardScope, boardClosed
local endRound

local function manager()
  if owner == rawget(_G, "arcade") then return owner end
end

local function carsService()
  local m = manager()
  return m and m.cars
end

local function roundVehicle()
  local cars = carsService()
  local id = cars and cars.roundCar()
  return id and getObjectByID(id)
end

local function localRunnerId()
  local car = role == "runner" and roundVehicle()
  return car and car:getID() or nil
end

local function enterCar(veh)
  local cars = carsService()
  return cars and cars.enter(veh)
end

local function setFreeze(on)
  local cars = carsService()
  if cars then cars.freeze(on) end
end

local function startTimer(seconds, label)
  if seconds and seconds > 0 then
    timerEnd = clock + seconds
    timerLabel = label
  else
    timerEnd = nil
  end
end

local function locksService()
  local m = manager()
  return m and m.locks
end

local function trafficService()
  local m = manager()
  return m and m.traffic
end

local function spectateService()
  local m = manager()
  return m and m.spectate
end

local function placeVehicle(model, config, pos, rot, color, initialGrid, personal, scope)
  groundSight.replaced(role)
  local cars = carsService()
  if not cars then return end
  local opt = vehicles.options(config, color)
  local previousId = personal and personal:getID() or cars.roundCar()
  pendingRebuild = rebuildId
  if not cars.placeRound(model, opt, pos, rot, initialGrid, personal, { practice = drivingPractice, scope = scope }) then
    cars.retire(previousId, drivingPractice)
    pendingRebuild = nil
    hudfeed.event("Could not spawn your round car", clock, "warn")
  end
end

local function startStatus()
  statusActive = true
  chaseStart = clock
  infoParts, infoTag, lastSighting, livePlace = nil, nil, nil, nil
end

local function watchCenter()
  local spectate = spectateService()
  local pos, dir
  if spectate then pos, dir = spectate.spot() end
  if pos then return pos, dir end
  local cam = rawget(_G, "core_camera")
  local at = cam and cam.getPosition and cam.getPosition()
  local forward = cam and cam.getForward and cam.getForward()
  return at, forward and vec3(forward.x, forward.y, 0) or nil
end

local function onPlanStart(data, scope)
  local d = jsonDecode(data) or {}
  local spectate = spectateService()
  local pos, dir
  if spectate then pos, dir = spectate.spot() end
  if not pos then
    local own = spectate and spectate.personalCar()
    if own and not ai.nameOf(own:getID()) then
      pos, dir = own:getPosition(), own:getDirectionVector()
    else
      pos, dir = watchCenter()
    end
  end
  local slots = startGrid.plan(d, pos, dir)
  owner.net.reply("cnr_startGrid", { id = d.id, slots = slots }, scope)
end

local function onSetupAI(data, scope)
  if not owner.net.pending(scope, "ai") then return end
  local cars = carsService()
  if active and not (cars and cars.cleanupPending()) then
    pendingAISetup = { data = data, scope = scope }
    return
  end
  local d = jsonDecode(data) or {}
  local center, heading
  local locks = locksService()
  local watchingAI = spectating and d.aiOnly == true
  if spectating then
    center, heading = watchCenter()
    if d.aiOnly == true then
      if locks then locks.lock(true, true, true, true) end
      local spectate = spectateService()
      if spectate then spectate.leaveWatched(ai.nameOf) end
    end
  end
  if locks then locks.lockSpawns(false) end
  local ok, err = pcall(ai.setup, d, center, heading)
  if locks then locks.lockSpawns(watchingAI) end
  hidingBuiltAt = -math.huge
  if not ok then error(err, 0) end
  aiRegistration = scope
  if watchingAI or (active and drivingPractice) then
    sightMax = tonumber(d.sightMaxMeters) or sightMax
    groundSight.configure(sightMax, active and role == "cop", d.ai)
  end
  if runnerOut then ai.releaseRunner() end
  if statusActive then ai.releaseCops(localRunnerId()) end
end

local function onPickVehicle(data, scope)
  local d = jsonDecode(data) or {}
  local model, config = vehicles.pick(d.includeMods, d.excludedModels)
  if not model then
    hudfeed.event("No vehicles available to pick", clock, "warn")
    return
  end
  owner.net.reply("cnr_vehiclePicked", { model = model, config = config }, scope)
end

local function setupPosition(d)
  if d.startPose ~= nil then
    local pos, rot = startGrid.pose(d.startPose)
    if not d.startPose or d.startPose.offRoad then
      local msg = role == "runner" and "No road found nearby, you start where you are" or "No road found near the runner, you start where you are"
      hudfeed.event(msg, clock, "warn")
    end
    return pos, rot
  end
  if d.inPlace then return nil end
  local own = ownVehicle()
  if role == "runner" then
    local at = own and own:getPosition()
    if not at then return nil end
    local pos, rot = roads.nearestRoad(at, own:getDirectionVector())
    if not pos then hudfeed.event("No road found nearby, you start where you are", clock, "warn") end
    return pos, rot
  end
  if role ~= "cop" then return nil end
  local runner = d.runnerPos and vec3(d.runnerPos.x, d.runnerPos.y, d.runnerPos.z)
  local center = runner or (own and own:getPosition())
  local runnerCar = runner and runnerObject()
  local pos, rot
  if center then
    pos, rot = roads.findCopSpot(center, d.copSpawnMin or 50, d.copSpawnMax or 150, math.max(d.copIndex or 1, 1), runnerCar and runnerCar:getDirectionVector())
  end
  if not pos then hudfeed.event("No road found near the runner, you start where you are", clock, "warn") end
  return pos, rot
end

local function checkBinding(notice)
  local locks = locksService()
  if not locks then return end
  local bound = locks.resetIsBound()
  hudfeed.warning("binding", not bound and BINDING_WARNING or nil)
  if notice and not bound then hudfeed.event(BINDING_WARNING, clock, "warn") end
end

local function playerName(id)
  local players = MPVehicleGE and MPVehicleGE.getPlayers and MPVehicleGE.getPlayers() or {}
  local p = players[id] or players[tostring(id)]
  return type(p) == "table" and type(p.name) == "string" and p.name or nil
end

local function runnerNameOf(d)
  local id = tostring(d.runnerId)
  local name = d.runnerName
  if type(name) == "string" and name ~= "" and name ~= id then return name end
  name = playerName(d.runnerId)
  if name and name ~= "" and name ~= id then return name end
end

local conditions

local heliState, soundState, vanState, heliWorld

local function setHeliWorld(world)
  heliWorld = world
  heli.setWorld(world)
  heliSound.setWorld(world)
  heliVan.setWorld(world)
end

local function initHeli(world)
  setHeliWorld(world)
  heliState = heli.new()
  soundState = heliSound.new()
  vanState = heliVan.new()
end

local function checkHeliWorld()
  if not heliWorld then return end
  local m = manager()
  if not m or m.world ~= heliWorld then setHeliWorld(nil) end
end

local function setHeli(h)
  if not heliState then return end
  checkHeliWorld()
  heli.set(heliState, h, clock)
  if type(h) ~= "table" or type(h.phase) ~= "string" then
    hudfeed.heli(nil)
    return
  end
  local seconds = tonumber(h.seconds)
  hudfeed.heli({ phase = h.phase, reason = h.reason, endsAt = seconds and clock + seconds or nil })
  if prefs.model ~= false then heliVan.prepare(vanState) end
end

local function applySetupSky(p, phase)
  local running = phase == "countdown" or phase == "headstart" or phase == "running"
  conditions.apply(p, not running)
  if running then conditions.startClock(p and p.clockSeconds or 0) end
end

local function onRoundSetup(data, scope, view)
  local d = jsonDecode(data) or {}
  if view and view.round then
    local current = view.round
    d.phase, d.heli, d.sky = current.phase, current.heli, current.sky
    d.countdownRemaining, d.headStartRemaining, d.chaseElapsed =
      current.countdownRemaining, current.headStartRemaining, current.chaseElapsed
    d.runnerShown = current.runnerShown
  end
  local spectate = spectateService()
  spectating, pendingAISetup = false, nil
  if spectate then spectate.stopBystander() end
  drivingPractice = d.practice == true
  if spectate then spectate.drop() end
  hudfeed.clearRound()
  hudfeed.clearResult()
  setHeli(d.heli)
  routeDrawn = false
  active = true
  role = d.role
  owner.game.setRole(role)
  lastSighting, livePlace = nil, nil
  runnerId = d.runnerId
  runnerName = runnerNameOf(d)
  runnerShown = d.runnerShown ~= false
  hidingBuiltAt = -math.huge
  evolving = d.evolving == true
  rebuildId = tonumber(d.rebuild)
  buildBaseline, lastChangeKey, lastChanges = nil, nil, {}
  buildBaselineAt = (evolving and d.role == "runner" and d.phase == "prep") and (clock + BASELINE_DELAY) or nil
  sightMax = tonumber(d.sightMaxMeters) or 0
  statusActive = false
  groundSight.configure(sightMax, role == "cop")
  roundModel, roundColor = d.model, d.color
  roundConfig = d.role == "cop" and vehicles.copConfig(d.model, d.config) or d.config
  resetAllowed, serverResetAllowed, resetLockUntil = false, false, nil
  lastHint = nil
  local cars = carsService()
  if cars then cars.clearPose() end
  local locks = locksService()
  if locks then
    locks.lock(true, d.practice == true)
    locks.setResetKey()
    local mayChange = d.phase == "prep" and evolving and role == "runner"
    locks.setPartsMenu(mayChange)
    locks.setLightbarKeys(role == "runner")
    locks.lockEditing(mayChange and "paint" or "all")
  end
  checkBinding(true)

  if d.practice then ai.remove() aiRegistration = nil end
  local personal = roundVehicle() or (spectate and spectate.personalCar())
  local seated = getPlayerVehicle(0)
  if not personal and seated and seated:getJBeamFilename() == "unicycle" then personal = ownVehicle() end
  enterCar(personal)
  local pos, rot = setupPosition(d)
  placeVehicle(d.model, roundConfig, pos, rot, d.color, d.startPose ~= nil, personal, scope)

  local phase = d.phase or "running"
  applySetupSky(d.sky, phase)
  local skyLabel = conditions.prepLabel(d.sky)
  runnerOut = phase == "headstart" or phase == "running"
  local m = manager()
  if m then m.lights.startRound() end
  local traffic = trafficService()
  if traffic then traffic.setWeather(conditions.weather()) end
  local frozen = phase == "prep" or phase == "applying" or phase == "ready" or phase == "countdown" or (phase == "headstart" and role == "cop")
  if cars then cars.freeze(frozen, frozen and cars.pending()) end
  if phase == "applying" then hudfeed.applying(true) end
  if phase == "prep" or phase == "applying" or phase == "ready" then
    hudfeed.prep(role, game.carName(d.model), (evolving and phase == "prep") and "change" or "go", d.runnerName or playerName(d.runnerId), skyLabel)
    timerEnd = nil
  elseif phase == "countdown" then
    startTimer(tonumber(d.countdownRemaining), "Runner starts in")
  elseif phase == "headstart" and role == "runner" then
    timerEnd = nil
    hudfeed.headStart(clock + (tonumber(d.headStartRemaining) or 0))
  elseif phase == "headstart" then
    startTimer(tonumber(d.headStartRemaining), "Cops released in")
  else
    timerEnd = nil
    if phase == "running" then
      startStatus()
      chaseStart = clock - (tonumber(d.chaseElapsed) or 0)
    end
  end
end

local function onSpectate(data)
  local d = jsonDecode(data) or {}
  if active then endRound() end
  local spectate = spectateService()
  if spectating then
    if spectate then spectate.leaveWatched(ai.nameOf) end
    ai.remove()
  end
  hudfeed.clearRound()
  hudfeed.clearResult()
  setHeli(d.heli)
  spectating, statusActive, sightMax = true, false, 0
  owner.game.setRole("spectator")
  groundSight.configure(0)
  runnerId = d.runnerId
  runnerName = runnerNameOf(d)
  local locks = locksService()
  if locks and not (spectate and spectate.keepPersonal()) then
    locks.lock(true, true, true)
    locks.setPartsMenu(false)
    locks.lockEditing("all")
  end
  local traffic = trafficService()
  if not (spectate and spectate.keepPersonal()) then
    if traffic then traffic.removeOwn() end
    if spectate then spectate.park() end
    local cars = carsService()
    if cars then cars.scheduleCleanup() end
  end
  local phase = d.phase or "running"
  applySetupSky(d.sky, phase)
  runnerOut = phase == "headstart" or phase == "running"
  if traffic then traffic.setWeather(conditions.weather()) end
  timerEnd = nil
  if phase == "countdown" then
    startTimer(tonumber(d.countdownRemaining), "Runner starts in")
  elseif phase == "headstart" then
    startTimer(tonumber(d.headStartRemaining), "Cops released in")
  elseif phase == "running" then
    startStatus()
    chaseStart = clock - (tonumber(d.chaseElapsed) or 0)
  end
end

local function onSky(d)
  hudfeed.prepSky(conditions.prepLabel(d))
  local label = conditions.label(d, true)
  if label then hudfeed.event("New sky: " .. label, clock, "info") end
end

local function onCountdown(data)
  local d = jsonDecode(data) or {}
  conditions.startClock(0)
  hudfeed.prep(nil)
  local locks = locksService()
  if locks then
    locks.setPartsMenu(false)
    locks.lockEditing("all")
  end
  startTimer(tonumber(d.seconds), "Runner starts in")
end

local function onRunnerGo(data)
  local d = jsonDecode(data) or {}
  ai.releaseRunner()
  runnerOut = true
  heli.resetCover(heliState)
  local traffic = trafficService()
  if traffic then traffic.release() end
  if role == "runner" then
    timerEnd = nil
    setFreeze(false)
    hudfeed.flash("GO! RUN!", clock)
    hudfeed.headStart(clock + (tonumber(d.headStartSeconds) or 0))
  else
    startTimer(tonumber(d.headStartSeconds), "Cops released in")
  end
end

local function onPaint(data, scope)
  local d = jsonDecode(data) or {}
  local veh = enterCar(roundVehicle())
  if not veh or not roundModel then return end
  roundColor = d.color
  local config = roundConfig
  if evolving and role == "runner" and (buildBaseline or buildBaselineAt) then
    local now = vehicles.currentSetup()
    if now then config = { format = 2, model = roundModel, parts = now.parts, vars = now.vars } end
  end
  placeVehicle(roundModel, config, veh:getPosition(), game.uprightRotation(veh), d.color, false, veh, scope)
end

local function labelledChanges(setup)
  local list = {}
  local roots = buildDiff.group(buildDiff.diff(buildBaseline.parts, setup.parts), function(id) return vehicles.slotsOf(roundModel, id) end)
  for _, c in ipairs(roots) do
    list[#list + 1] = {
      label = vehicles.slotLabel(roundModel, c.slot, setup.parts) or buildDiff.label(c.slot, roundModel),
      from = vehicles.partName(roundModel, c.from), to = vehicles.partName(roundModel, c.to),
      extra = c.extra > 0 and c.extra or nil, parts = c.parts,
    }
  end
  for _, c in ipairs(buildDiff.varsDiff(buildBaseline.vars, setup.vars, setup.steps)) do
    local title = setup.titles and setup.titles[c.name]
    list[#list + 1] = { label = title or buildDiff.varLabel(c.name), from = buildDiff.formatValue(c.from), to = buildDiff.formatValue(c.to) }
  end
  return list
end

local function changeKey(list)
  local parts = {}
  for i, c in ipairs(list) do parts[i] = c.label .. "=" .. c.from .. ">" .. c.to end
  return table.concat(parts, "|")
end

local function updateBuild()
  local cars = carsService()
  if not buildBaselineAt or (cars and cars.pending()) or clock < buildBaselineAt then return end
  if not buildBaseline then
    buildBaseline = vehicles.currentSetup()
    lastChangeCheck = -math.huge
    return
  end
  if clock - lastChangeCheck < CHANGE_CHECK_INTERVAL then return end
  lastChangeCheck = clock
  local setup = vehicles.currentSetup()
  if not setup then return end
  lastChanges = labelledChanges(setup)
  local key = changeKey(lastChanges)
  if key ~= lastChangeKey then
    lastChangeKey = key
    sendServer("cnr_change", { changes = lastChanges })
  end
end

local function onRequestSetup(_, scope)
  local setup = vehicles.currentSetup()
  if not setup then return end
  if buildBaseline then lastChanges = labelledChanges(setup) end
  owner.net.reply("cnr_setup", { model = setup.model, parts = setup.parts, vars = setup.vars, changes = lastChanges }, scope)
end

local function onRebuild(data, scope)
  local d = jsonDecode(data) or {}
  if not active or type(d.config) ~= "table" then return end
  rebuildId = tonumber(d.rebuild)
  buildBaselineAt, buildBaseline = nil, nil
  local locks = locksService()
  if locks then
    locks.setPartsMenu(false)
    locks.lockEditing("all")
  end
  hudfeed.applying(true)
  roundConfig = role == "cop" and vehicles.copConfig(roundModel, d.config) or d.config
  local veh = enterCar(roundVehicle())
  placeVehicle(roundModel, roundConfig, veh and veh:getPosition(), veh and game.uprightRotation(veh), roundColor, false, veh, scope)
  ai.rebuild(roundModel, d.config)
  if aiRegistration then aiRegistration = scope end
  hidingBuiltAt = -math.huge
  local missing = {}
  for _, part in pairs(type(d.config.parts) == "table" and d.config.parts or {}) do
    if not vehicles.hasPart(roundModel, part) then missing[#missing + 1] = part end
  end
  table.sort(missing)
  if #missing > 0 then sendServer("cnr_missing", { parts = missing }) end
end

local function onPenalty(data)
  local d = jsonDecode(data) or {}
  if d.aiId then return ai.penalty(d.aiId) end
  penaltyActive = true
  setFreeze(true)
  startTimer(tonumber(d.seconds), "Crash penalty")
end

local function onPenaltyEnd(data)
  local d = jsonDecode(data or "{}") or {}
  if d.aiId then return ai.penaltyEnd(d.aiId, localRunnerId()) end
  penaltyActive = false
  lastHint = nil
  timerEnd = nil
  setFreeze(false)
  hudfeed.flash("PENALTY OVER", clock)
end

local function onLastSeen(data)
  local d = jsonDecode(data) or {}
  if not active or role ~= "cop" then return end
  local m = manager()
  local apps = m and m.apps
  local never, always = prefs.route == "never", prefs.route == "always"
  infoTag = d.live and "LIVE" or nil
  lastSighting, livePlace = nil, nil
  if never and routeDrawn then
    if apps then apps.clearRoute() end
    routeDrawn = false
  end
  local inSight = d.live and d.route == false
  if inSight and not always then
    if not never then
      if apps then apps.clearRoute() end
      routeDrawn = false
    end
    infoTag, infoParts = "IN SIGHT", nil
    return
  end
  if inSight then infoTag = "IN SIGHT" end
  infoParts = nil
  if not d.pos then return end
  local target = vec3(d.pos.x, d.pos.y, d.pos.z)
  if not never and apps and apps.setRoute(target) then routeDrawn = true end
  if d.live then
    if not inSight then livePlace = places.at(target) end
    infoParts = game.directionTo(target, "Runner")
  else
    lastSighting = { pos = target, at = clock, place = places.at(target) }
  end
end

local function runnerInfo()
  infoTag = spotted == true and "SPOTTED" or spotted == false and "HIDDEN" or nil
  return nearestParts
end

local function onNearestCop(data)
  local d = jsonDecode(data) or {}
  if d.dist then
    nearestParts = { before = "Nearest cop", meters = d.dist }
    infoParts = runnerInfo()
  end
end

local function onSpotted(data)
  local d = jsonDecode(data) or {}
  spotted = d.spotted == true
  infoParts = runnerInfo()
end

local function onVersion(version)
  local outdated = version and version ~= CLIENT_VERSION
  hudfeed.warning("version", outdated and string.format("Your copy is %s, the server runs %s: rejoin to update", CLIENT_VERSION, version) or nil)
end

local function onVersionDiagnostic(version)
  onVersion(version)
  hudfeed.connect(true)
end

local function onMode(data)
  local d = jsonDecode(data) or {}
  if d.startGrid then sendServer("cnr_startGridReady", {}) end
  hudfeed.sitOut(false)
  boardScope = nil
  guihooks.trigger("CnRPanel", {})
  guihooks.trigger("CnRBoard", {})
  onVersion(d.version)
  hudfeed.connect(true)
  local m = manager()
  local apps = m and m.apps
  if apps and not apps.helpSeen() then
    hudfeed.help(true)
    apps.open("howto")
  end
end

local function onNotice(data)
  local d = jsonDecode(data) or {}
  if d.about ~= nil and MPConfig and d.about == MPConfig.getPlayerServerID() then return end
  if d.msg then hudfeed.event(d.msg, clock, d.tone == "warn" and "warn" or "info") end
end

local function onRelease()
  ai.releaseCops(localRunnerId())
  hudfeed.headStart(nil)
  if role == "runner" and sightMax > 0 and spotted == nil then spotted = false end
  timerEnd = nil
  local cars = carsService()
  if cars and cars.frozen() then cars.freeze(false) end
  if role == "cop" then
    hudfeed.flash("GO!", clock)
  end
  startStatus()
  if role == "runner" then infoParts = runnerInfo() end
end

local function setResetAllowed(allowed)
  if allowed ~= resetAllowed then
    resetAllowed = allowed
    local locks = locksService()
    if locks then locks.setResetKey() end
  end
end

local function onState(data)
  local d = jsonDecode(data) or {}
  serverResetAllowed = d.resetAllowed and true or false
  resetLockUntil = nil
  setResetAllowed(serverResetAllowed)
  if d.resetHint then lastHint = d.resetHint end
  local p = tonumber(d.catchProgress) or 0
  hudfeed.catchSample(clock, p)
end

endRound = function(leaving, managerWillCleanUp)
  local wasActive, wasRole, wasSpectating = active, role, spectating
  local cars = carsService()
  active, spectating, role, runnerOut, statusActive = false, false, nil, false, false
  local spectate = spectateService()
  pendingAISetup, aiRegistration, confirmedAI = nil, nil, nil
  if cars then cars.cancelCleanup() end
  evolving, rebuildId, pendingRebuild = false, nil, nil
  buildBaselineAt, buildBaseline, lastChangeKey, lastChanges, lastChangeCheck = nil, nil, "", {}, 0
  resetLockUntil, resetAllowed, serverResetAllowed = nil, false, false
  if cars then cars.cancelPlacement() end
  sightMax = 0
  local aiCars = ai.detach()
  if spectate then spectate.stopBystander() end
  groundSight.configure(0)
  ai.removeCars(aiCars)
  local locks = locksService()
  if locks then locks.lockSpawns(false) end
  if spectate then
    if leaving then
      spectate.drop()
    else
      spectate.restore()
      spectate.seatAfterRound(wasSpectating)
    end
  end
  hudfeed.clearRound()
  if heliState then heli.clear(heliState) end
  if soundState then heliSound.clear(soundState) end
  local m = manager()
  if m and not managerWillCleanUp then m.conditions.clearLightning() end
  if vanState then heliVan.clear(vanState) end
  if m then m.lights.stop() end
  if m and not managerWillCleanUp then m.conditions.restore(leaving) end
  if m and m.traffic then m.traffic.stop() end
  if m and m.tags then m.tags.set(nil) end
  hidingTarget = nil
  runnerShown = true
  local own = ownVehicle()
  if m then
    if wasActive and wasRole == "cop" and own then
      m.world.clearVehicle(own, "lightbar", ownLights.LIGHTBAR_OFF)
    end
    if not managerWillCleanUp then m.world.forgetVehicles("lightbar") end
  end
  infoParts = nil
  infoTag = nil
  lastSighting, livePlace = nil, nil
  spotted, nearestParts = nil, nil
  runnerId = nil
  runnerName = nil
  if m and m.apps then m.apps.clearRoute() end
  routeDrawn = false
  penaltyActive = false
  timerEnd = nil
  roundModel, roundConfig, roundColor = nil, nil, nil
  if cars then cars.endRound() end
  if locks and not managerWillCleanUp then locks.unlockAll() end
  if m then m.game.setRole(nil) end
end

local function onRoundEnd(data)
  local d = jsonDecode(data) or {}
  local wasRunner = MPConfig and MPConfig.getPlayerServerID() == d.runnerId
  local wasActive = active or spectating
  local caughtCar
  if d.explode and wasRunner then
    caughtCar = ownVehicle()
  elseif d.explode and wasActive and (role == "cop" or spectating) and not ai.runnerObject() then
    caughtCar = runnerObject()
  end
  endRound()
  local cancelled = d.reason == "cancelled" or not hudfeed.isResultReason(d.reason)
  if cancelled and not wasActive then return end
  hudfeed.showResult(d, clock)
  local cars = carsService()
  if cars and caughtCar then cars.queue(caughtCar, "fire.explodeVehicle()") end
end

local function onTop(data)
  hudfeed.top((jsonDecode(data) or {}).rows)
end

local function onMyColor(data)
  local d = jsonDecode(data) or {}
  hudfeed.color(d.hex)
  if type(d.error) == "string" then hudfeed.event(d.error, clock, "warn") end
end

local function trafficLabel(n, runnerOnly)
  n = tonumber(n)
  if not n or n <= 0 then return nil end
  return string.format("Traffic: %d %s", n, runnerOnly == true and "for the runner" or "per player")
end

local function onBoardState(data, scope)
  local d = jsonDecode(data) or {}
  local function addCar(row)
    if type(row) == "table" and row.model then row.car = game.carName(row.model) end
  end
  for _, row in ipairs(type(d.runners) == "table" and d.runners or {}) do addCar(row) end
  addCar(d.mine)
  for _, row in ipairs(type(d.rounds) == "table" and d.rounds or {}) do
    addCar(row)
    if type(row) == "table" then
      row.skyLabel = conditions.label(row.sky)
      row.trafficLabel = trafficLabel(row.traffic, row.trafficRunnerOnly)
    end
  end
  local names = {}
  local function name(id)
    if type(id) == "string" and id ~= "" and id ~= "all" and not names[id] then names[id] = game.mapTitle(id) end
  end
  name(d.map)
  name(d.filter)
  for _, id in ipairs(type(d.maps) == "table" and d.maps or {}) do name(id) end
  for _, row in ipairs(type(d.rounds) == "table" and d.rounds or {}) do
    if type(row) == "table" then name(row.map) end
  end
  d.mapNames = names
  boardScope = scope
  owner.net.view("CnRBoard", d, scope)
end

local function onPanelState(data, scope)
  local d = jsonDecode(data) or {}
  if type(d.map) == "string" and d.map ~= "" then d.mapName = game.mapTitle(d.map) end
  if type(d.car) == "string" and d.car ~= "" then d.carName = game.carName(d.car) end
  d.sitOut = hudfeed.sittingOut() or nil
  local excluded = type(d.settings) == "table" and d.settings.excludedModels
  if type(excluded) == "table" then
    local names = {}
    for _, model in ipairs(excluded) do
      if type(model) == "string" and model ~= "" then names[model] = game.carName(model) end
    end
    d.excludedNames = names
  end
  panelScope = scope
  owner.net.view("CnRPanel", d, scope)
end

local function onStationList(data)
  local d = jsonDecode(data) or {}
  local list = type(d.stations) == "table" and d.stations or {}
  local points = {}
  for _, s in ipairs(list) do
    if type(s) == "table" and tonumber(s.x) and tonumber(s.y) then
      points[#points + 1] = { x = tonumber(s.x), y = tonumber(s.y), z = tonumber(s.z) or 0 }
    end
  end
  local own = ownVehicle()
  local near = own and nearby.nearest(points, own:getPosition(), 3) or {}
  local result = {}
  for i, n in ipairs(near) do result[i] = { meters = n.meters } end
  guihooks.trigger("CnRStations", {
    map = d.map, count = #list, nearest = result, canRemove = near[1] ~= nil and near[1].distanceSquared <= 50 * 50,
  })
end

local function onAutoNext()
  hudfeed.cancelNext()
end

local function onRequestStations(data, scope)
  local request = jsonDecode(data or "{}")
  local requestId = type(request) == "table" and request.requestId or nil
  if not freeroam_facilities then extensions.load("freeroam_facilities") end
  if not freeroam_gasStations then extensions.load("freeroam_gasStations") end
  local stations = {}
  if freeroam_facilities and freeroam_gasStations then
    for _, f in ipairs(freeroam_facilities.getFacilitiesByType("gasStation") or {}) do
      local ok, center, radius = pcall(freeroam_gasStations.gasStationCenterRadius, f)
      if ok and center and center.x == center.x then
        stations[#stations + 1] = { x = center.x, y = center.y, z = center.z, r = radius or 0 }
      end
    end
  end
  owner.net.reply("cnr_stations", { map = getCurrentLevelIdentifier(), stations = stations, requestId = requestId }, scope)
end

local function updatePendingPlacement(cars)
  if not cars then return end
  for _, event in ipairs(cars.placementStep()) do
    if event.kind == "registered" then
      local placedRebuild = pendingRebuild
      pendingRebuild = nil
      local spectate = spectateService()
      if spectate then spectate.removeExtras(event.id) end
      cars.scheduleCleanup()
      if pendingAISetup then
        local setup = pendingAISetup
        pendingAISetup = nil
        onSetupAI(setup.data, setup.scope)
      end
      owner.net.reply("cnr_myVehicle", { vid = event.vid, rebuild = placedRebuild }, event.scope, event.controller)
    elseif event.kind == "missing" then
      pendingRebuild = nil
      hudfeed.event("Your round car disappeared before placement", clock, "warn")
    end
  end
end

local function updateResetLock()
  if not resetLockUntil or clock < resetLockUntil then return end
  resetLockUntil = nil
  setResetAllowed(serverResetAllowed)
end

local function updateLightsAndPatch()
  local m = manager()
  if not m or not m.locks then return end
  local due, vehicle = m.locks.patchStep()
  if not due then return end
  if vehicle then
    local n = ownLights.lightbarSignal(role, statusActive, prefs.siren, sirensAllowed)
    if n == 0 then
      m.cars.queue(vehicle, ownLights.LIGHTBAR_OFF)
    elseif n then
      local command = n == 2 and ownLights.SIREN_ON or ownLights.LIGHTS_ONLY
      m.world.setVehicle(vehicle, "lightbar", command, ownLights.LIGHTBAR_OFF)
    end
  end
  local traffic = trafficService()
  ai.lightsOn(conditions.isNight() or conditions.isBadWeather(traffic and traffic.weather()))
  ai.holdInputs()
end

runnerObject = function(registeredOnly)
  local aiRunner = not registeredOnly and ai.runnerObject()
  if aiRunner then return aiRunner end
  if not runnerId or not MPVehicleGE or not MPVehicleGE.getVehicles then return nil end
  local prefix = tostring(runnerId) .. "-"
  local vehicles = MPVehicleGE.getVehicles() or {}
  local function usable(key)
    local v = type(key) == "string" and key:sub(1, #prefix) == prefix and vehicles[key]
    if type(v) ~= "table" or v.isSpawned == false or v.isDeleted or not v.gameVehicleID then return nil end
    return getObjectByID(v.gameVehicleID)
  end
  local traffic = trafficService()
  local round = traffic and traffic.roundCar(runnerId)
  if round or registeredOnly then return usable(round) end
  local players = MPVehicleGE.getPlayers and MPVehicleGE.getPlayers() or {}
  local runner = players[runnerId] or players[tostring(runnerId)]
  local key = type(runner) == "table" and runner.activeVehicleID
  if not key or (traffic and traffic.isTraffic(key)) then return nil end
  return usable(key)
end

local function sameSet(a, b)
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

local function copHidingSets()
  local keys, vids = {}, {}
  local runnerOwner = tostring(runnerId)
  local traffic = trafficService()
  for owner, key in pairs(traffic and traffic.roundCarOwners() or {}) do
    if owner ~= runnerOwner then
      keys[key] = true
      local v = MPVehicleGE and MPVehicleGE.getVehicles and (MPVehicleGE.getVehicles() or {})[key]
      if type(v) == "table" and v.gameVehicleID then vids[v.gameVehicleID] = true end
    end
  end
  for _, car in ipairs(ai.objects()) do vids[car.obj:getID()] = true end
  return keys, vids
end

local function updateHiding(obj)
  if not active then return end
  local m = manager()
  local tags = m and m.tags
  if not tags then return end
  local keys, vids
  if role == "runner" then
    if hidingTarget and clock - hidingBuiltAt < HIDING_INTERVAL then return tags.tick() end
    hidingBuiltAt = clock
    keys, vids = copHidingSets()
  elseif role == "cop" and not runnerShown then
    keys, vids = {}, {}
    local traffic = trafficService()
    local key = traffic and traffic.roundCar(runnerId)
    if key then keys[key] = true end
    if obj then vids[obj:getID()] = true end
  end
  if not keys then
    tags.set(nil)
  else
    local t = hidingTarget
    if not t or not sameSet(t.keys, keys) or not sameSet(t.vids, vids) then
      hidingTarget = { vids = vids, keys = keys }
    end
    tags.set(hidingTarget)
  end
  tags.tick()
end

local function humanSightTarget()
  if role == "runner" then return roundVehicle() end
  local traffic = trafficService()
  return runnerObject(true), traffic and traffic.roundCarInstance(runnerId)
end

local function closestRoad(p)
  if map and map.findClosestRoad then return map.findClosestRoad(p) end
end

local function roadData()
  if not map then return nil end
  local gp = map.getGraphpath and map.getGraphpath()
  local m = map.getMap and map.getMap()
  local graph, nodes = gp and gp.graph, m and m.nodes
  if graph == nil or nodes == nil then return nil end
  return { closest = closestRoad, links = graph, nodes = nodes }
end

local heliOptions = { roads = roadData }

function heliOptions.getCameraPosition()
  if heliOptions.camera == nil then
    heliOptions.camera = core_camera and core_camera.getPosition and core_camera.getPosition() or false
  end
  return heliOptions.camera or nil
end

local coverFailed = false

local function updateHeli(target)
  if not heliState then return end
  checkHeliWorld()
  if runnerOut and castRayStatic then
    local car = role == "runner" and ownVehicle() or ai.runnerObject()
    if car then
      local ok, c = pcall(heli.coverTick, heliState, clock, car, castRayStatic)
      if not ok then
        if not coverFailed then
          coverFailed = true
          log("E", "cnr_heli", "cover check failed: " .. tostring(c))
        end
      elseif c ~= nil then
        sendServer("cnr_cover", { covered = c })
      end
    end
  end
  if active or spectating then
    local opts = heliOptions
    opts.weatherFrom, opts.weather, opts.weatherProgress = conditions.weatherBlend()
    opts.beam, opts.roofedAt = prefs.beam ~= false, castRayStatic and conditions.roofedAt
    opts.camera = nil
    local wantsNight = heli.wantsNight(heliState)
    local night = (wantsNight or heliState.flight ~= nil) and conditions.isNight()
    heli.lightTick(heliState, target, wantsNight and night, clock, opts)
    local level = prefs.sound ~= false and heli.soundLevel(heliState, clock) or 0
    heliSound.tick(soundState, heliState.flight and heliState.flight.pos, level, clock, opts.getCameraPosition, castRayStatic)
    heliVan.tick(vanState, prefs.model ~= false and heli.flying(heliState, clock) or nil, clock, night, opts.getCameraPosition)
  else
    heli.lightTick(heliState, nil, false, clock)
    heliSound.tick(soundState, nil, 0, clock)
    heliVan.tick(vanState, nil, clock)
  end
end

local function onUpdate(dtReal, dtSim)
  local m = manager()
  if not m then return end
  local spectate = spectateService()
  if spectate then spectate.hitchStep(dtSim or dtReal or 0) end
  clock = clock + (dtReal or 0)
  m.game.setClock(clock)
  local change = conditions.update(dtReal or 0)
  local traffic = m and m.traffic
  if traffic and (active or spectating) then traffic.setWeather(conditions.weather()) end
  if change then
    hudfeed.event(change.notice, clock, "info")
  end
  local cars = m and m.cars
  updatePendingPlacement(cars)
  if cars then cars.cleanupStep(drivingPractice) end
  updateResetLock()
  if cars then cars.ownCarStep() end
  local aiScope = aiRegistration and owner.net.registration("cnr_aiVehicles", aiRegistration)
  local report = ai.tick(clock, aiScope and confirmedAI)
  if aiScope then
    confirmedAI = nil
    if #report > 0 then owner.net.report("cnr_aiVehicles", { ai = report }, aiScope) end
  end
  if traffic then traffic.step() end
  updateLightsAndPatch()
  if m then
    m.lights.headlightStep()
    m.lights.syncStep(ai.objects)
  end
  if spectate then spectate.watchStep() end
  local runnerObj = (active and role == "cop" or spectating) and runnerObject() or nil
  local target = role == "runner" and ownVehicle() or runnerObj
  if active or spectating then
    conditions.lightningStep()
  end
  groundSight.update(clock, statusActive, roundVehicle, humanSightTarget)
  updateHiding(runnerObj)
  updateHeli(target)
  updateBuild()
  if cars then cars.modesStep() end
  local locks = m and m.locks
  if locks and (active or spectating) then locks.enforceEditLock() end
  hudfeed.update(clock, {
    active = active, role = role, chaseStart = statusActive and chaseStart or nil,
    runnerName = runnerName,
    resetAllowed = resetAllowed, resetHint = lastHint, penalty = penaltyActive, infoParts = infoParts, lastSighting = lastSighting, livePlace = livePlace, infoTag = infoTag,
    timer = timerEnd and { label = timerLabel, endsAt = timerEnd } or nil,
    spectate = spectating and { name = spectate and spectate.watchedName() } or nil,
    heliOn = heliOn,
  })
end

local function roundCarIds()
  local vehicles = MPVehicleGE and MPVehicleGE.getVehicles and MPVehicleGE.getVehicles() or {}
  local traffic = trafficService()
  local spectate = spectateService()
  local ids = spectate and spectate.carIds(traffic and traffic.roundCarOwners() or {}, vehicles,
    function(id) return getObjectByID(id) ~= nil end) or {}
  for _, car in ipairs(ai.objects()) do ids[#ids + 1] = car.obj:getID() end
  table.sort(ids)
  return ids
end

local function requestReset(kind)
  if not active then return end
  local veh = ownVehicle()
  if not veh then return end
  if not resetAllowed then
    hudfeed.resetFlash(clock)
    local msg = penaltyActive and "No reset during a crash penalty" or (lastHint or "Reset not available")
    if not statusActive then hudfeed.event(msg, clock, "warn") end
    return
  end
  resetAllowed = false
  resetLockUntil = clock + RESET_LOCK
  local pos, rot = veh:getPosition(), game.uprightRotation(veh)
  if kind == "road" and role == "cop" then
    local roadPos, roadRot = roads.nearestRoad(pos)
    if roadPos then
      pos, rot = roadPos, roadRot
    else
      hudfeed.event("No road found nearby, repaired in place", clock, "info")
    end
  end
  local cars = carsService()
  if cars then cars.teleport(veh, pos, rot, "repair") end
end

local function protectedCleanup(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    local converted, message = pcall(tostring, err)
    if not converted or type(message) ~= "string" then message = "(error object could not be converted)" end
    log("E", "cnr", message)
  end
end

local function clearServerSession(leaving, managerWillCleanUp)
  protectedCleanup(endRound, leaving, managerWillCleanUp)
  protectedCleanup(groundSight.leaveMission)
  sirensAllowed, heliOn = true, false
  protectedCleanup(hudfeed.clearResult)
  protectedCleanup(hudfeed.leave, not leaving)
  panelScope, boardScope, boardClosed = nil, nil, nil
  protectedCleanup(hudfeed.connect, false)
  local m = manager()
  if leaving and m and m.apps then protectedCleanup(m.apps.leave) end
  protectedCleanup(guihooks.trigger, "CnRPanel", {})
  protectedCleanup(guihooks.trigger, "CnRBoard", {})
end

local function missionEnd()
  local m = manager()
  if m then protectedCleanup(m.conditions.drop) end
  protectedCleanup(clearServerSession, true)
  protectedCleanup(places.reset)
end

local function serverLeave()
  protectedCleanup(clearServerSession, true)
end

local function serverRestart()
  protectedCleanup(clearServerSession, false)
end

local function leaveAfterFailure()
  protectedCleanup(clearServerSession, true, true)
end

local registeredEvents = {}
local unloaded = false

local operationEvents = {
  cnr_pickVehicle = { kind = "pick", reply = "cnr_vehiclePicked", expiresOnPhase = true },
  cnr_planStart = { kind = "grid", reply = "cnr_startGrid", expiresOnPhase = true },
  cnr_requestSetup = { kind = "setup", reply = "cnr_setup", expiresOnPhase = true },
  cnr_roundSetup = { kind = "car", reply = "cnr_myVehicle", cancelPhase = "picking" },
  cnr_paint = { kind = "car", reply = "cnr_myVehicle", cancelPhase = "picking" },
  cnr_rebuild = { kind = "car", reply = "cnr_myVehicle", expiresOnPhase = true, replaces = "ai" },
  cnr_requestStations = { kind = "stations", reply = "cnr_stations" },
  cnr_setupAI = { kind = "ai", reply = "cnr_aiVehicles", continuous = true },
}

local function registerEvent(name, handler, updatesHud)
  owner.net.on(name, function(data, scope, view)
    if not manager() then return end
    return owner.game.run(name, function()
      if updatesHud then hudfeed.scope(view and owner.net.scope() or scope) end
      return handler(data, scope, view)
    end, scope)
  end, "copsAndRobbers", operationEvents[name])
  registeredEvents[#registeredEvents + 1] = name
end

local function vehicleDestroyed(id)
  ai.destroyed(id)
end

local function ui(msg, changed)
  local action = msg.action
  if action == "apply" then return M.applyChange(msg._cnr or hudfeed.viewScope()) end
  if action == "color" then return sendServer("cnr_color", { hex = type(msg.hex) == "string" and msg.hex or nil }, msg._cnr or hudfeed.viewScope() or false) end
  if action == "sitOut" then
    if type(msg.on) == "boolean" then sendServer("cnr_sitOut", { on = msg.on }, msg._cnr or hudfeed.viewScope() or false) end
    return
  end
  if action == "setting" then
    if changed then
      hudfeed.settings(prefs)
      if msg.key == "model" and prefs.model and heliState and heliState.phase then
        checkHeliWorld()
        heliVan.prepare(vanState)
      end
    end
  elseif action == "help" then
    hudfeed.help(msg.open == true)
  elseif action ~= "hello" and action ~= "toggleApp" then
    return
  end
  hudfeed.pushNow()
end

local function onRoundCars(previous)
  local traffic = trafficService()
  if not traffic then return end
  local pid = MPConfig and MPConfig.getPlayerServerID()
  local previousOwn, previousRunner = previous[tostring(pid)], previous[tostring(runnerId)]
  local own = traffic.roundCar(pid)
  if previousRunner ~= traffic.roundCar(runnerId) then
    groundSight.replaced("runner")
  elseif role == "cop" and previousOwn ~= own then
    groundSight.replaced("cop")
  end
  hidingBuiltAt = -math.huge
end

local function applyRules(r)
  hudfeed.rules(r)
  sirensAllowed = not (type(r) == "table" and r.sirensAllowed == false)
  heliOn = type(r) == "table" and r.helicopter == true
end

local function onQueued(data)
  local d = jsonDecode(data) or {}
  local mine = role == "runner" and evolving and (buildBaseline ~= nil or buildBaselineAt ~= nil)
  local changes = {}
  for i, c in ipairs(type(d.changes) == "table" and d.changes or {}) do
    local missing
    for _, id in ipairs(type(c.parts) == "table" and c.parts or {}) do
      if not vehicles.hasPart(roundModel, id) then missing = true end
    end
    changes[i] = { label = c.label, from = c.from, to = c.to, extra = c.extra, missing = missing }
  end
  hudfeed.queued(d.runner, changes, mine)
end

local function restoreRoundView(view)
  local round, phase = view.round, view.round.phase
  if view.role == "spectator" and not spectating then
    if active then endRound() end
    return onSpectate(jsonEncode(round))
  elseif view.role ~= "spectator" and not active then
    if spectating then endRound() end
    active, role = true, view.role
    owner.game.setRole(role)
    drivingPractice = round.practice == true
    sightMax = tonumber(round.sightMaxMeters) or 0
    groundSight.configure(sightMax, role == "cop")
    local m = manager()
    if m then m.lights.startRound() end
  end

  runnerOut = phase == "headstart" or phase == "running"
  runnerShown = round.runnerShown ~= false
  runnerId, runnerName = round.runnerId, runnerNameOf(round)
  if round.sky then applySetupSky(round.sky, phase) end
  setHeli(round.heli)
  timerEnd = nil
  hudfeed.headStart(nil)
  if phase == "countdown" then
    startTimer(round.countdownRemaining, "Runner starts in")
  elseif phase == "headstart" and role == "runner" then
    hudfeed.headStart(clock + (round.headStartRemaining or 0))
  elseif phase == "headstart" then
    startTimer(round.headStartRemaining, "Cops released in")
  elseif phase == "running" then
    if not statusActive then startStatus() end
    chaseStart = clock - (round.chaseElapsed or 0)
  end
  if not active then return end

  evolving, rebuildId = round.evolving == true, tonumber(round.rebuild)
  roundModel = round.model
  roundConfig = role == "cop" and vehicles.copConfig(round.model, round.config) or round.config
  -- Picking carries a round view only when a reroll still has a placed car.
  local preparing = phase == "picking" or phase == "prep" or phase == "applying" or phase == "ready"
  local mayChange = phase == "prep" and evolving and role == "runner"
  local locks = locksService()
  if locks then
    locks.lock(true, drivingPractice)
    locks.setPartsMenu(mayChange)
    locks.setLightbarKeys(role == "runner")
    locks.lockEditing(mayChange and "paint" or "all")
  end
  hudfeed.prep(preparing and role, game.carName(round.model), mayChange and "change" or "go",
    runnerName, conditions.prepLabel(round.sky))
  hudfeed.applying(phase == "applying")
  if round.queued then onQueued(jsonEncode(round.queued)) else hudfeed.queued(nil) end
  penaltyActive = (round.penaltyRemaining or 0) > 0
  setFreeze(penaltyActive or preparing or phase == "countdown" or (phase == "headstart" and role == "cop"))
  if penaltyActive then startTimer(round.penaltyRemaining, "Crash penalty") end
  if round.status then onState(jsonEncode(round.status)) end
end

local function applyLobby(lobby)
  if type(lobby) == "table" and lobby.recovering == true then
    local spectate = spectateService()
    if active or spectating or (spectate and spectate.bystanderParking()) then endRound() end
    hudfeed.cancelNext()
  end
  hudfeed.lobby(lobby)
end

local function applySnapshot(view, scope, announce)
  hudfeed.scope(scope)
  local wasRound = active or spectating
  if view.version then
    onVersion(view.version)
    hudfeed.connect(true)
    if announce then sendServer("cnr_startGridReady", {}) end
  end
  if aiRegistration and aiRegistration.session == scope.session then
    aiRegistration.attachment = scope.attachment
  end
  confirmedAI = type(view.ai) == "table" and view.ai or nil
  if view.rules then applyRules(view.rules) end
  hudfeed.color(view.color)
  if view.lobby then applyLobby(view.lobby) end
  if view.sitOut ~= nil then hudfeed.sitOut(view.sitOut) end
  if view.panel then onPanelState(jsonEncode(view.panel), scope) end
  if view.board then onBoardState(jsonEncode(view.board), scope) end

  if view.round then
    restoreRoundView(view)
  elseif wasRound and (active or spectating) then
    endRound()
  end
  if view.result and hudfeed.isResultReason(view.result.reason) then
    view.result.autoNextSeconds = view.autoNextSeconds
    hudfeed.showResult(view.result, clock, view.resultAge)
    if view.resultRows then hudfeed.top(view.resultRows) end
  end
  checkBinding()
end

local function refreshBoard(scope)
  if not boardClosed and boardScope and not owner.net.matches(boardScope, true) then
    sendServer("cnr_board", { action = "open" }, scope)
  end
end

local function attachGame(arcade)
  arcade.game.attach({
    active = function() return active end,
    spectating = function() return spectating end,
    onSky = onSky,
    trafficHeld = function() return not runnerOut end,
    onRoundCars = onRoundCars,
    notify = function(text, tone) hudfeed.event(text, clock, tone) end,
    requestReset = requestReset,
    ui = ui,
    settingsDisplay = function() return settingsGame end,
    missionEnd = missionEnd,
    serverLeave = serverLeave,
    serverRestart = serverRestart,
    leaveAfterFailure = leaveAfterFailure,
    vehicleDestroyed = vehicleDestroyed,
    vehicleReportOwner = function(slot, controller)
      for _, car in ipairs(ai.objects()) do
        if car.id == slot and car.instance == controller then return car.obj end
      end
    end,
    watchable = roundCarIds,
    carName = ai.nameOf,
    snapshot = applySnapshot,
    scopeChanged = refreshBoard,
  }, {
    hud = "CnRHud",
    failure = "Cops and Robbers recovered after a local error.",
  })
end

local function onExtensionLoaded()
  unloaded = false
  local arcade = rawget(_G, "arcade")
  owner = arcade
  conditions = arcade.conditions
  initHeli(arcade and arcade.world)
  arcade.prefs.declare({
    beam = {
      default = true, kind = "bool", order = 20,
      label = "Searchlight beam", desc = "The helicopter's beam in the air; off helps the frame rate",
    },
    sound = {
      default = true, kind = "bool", order = 30,
      label = "Helicopter sound", desc = "The police helicopter's rotor; heard from far off",
    },
    model = {
      default = true, kind = "bool", order = 40,
      label = "Helicopter model", desc = "The police helicopter's body and lights, seen from far off",
    },
    siren = {
      default = false, kind = "bool", order = 60,
      label = "Siren", desc = "As a cop, once cops are released",
      disabled = { when = { key = "sirensAllowed", is = false }, desc = "Turned off by the host" },
    },
    route = {
      default = "sight", choices = { always = true, sight = true, never = true },
      label = "Route to the runner", desc = "As a cop", kind = "choice", order = 70,
      options = {
        { value = "always", label = "Always" },
        { value = "sight", label = "Out of sight" },
        { value = "never", label = "Never" },
      },
    },
    sighting = {
      default = "place", choices = { place = true, distance = true },
      label = "Runner's position", desc = "As a cop", kind = "choice", order = 80,
      options = {
        { value = "place", label = "Place name" },
        { value = "distance", label = "Distance" },
      },
    },
  })
  prefs = arcade.prefs.values()
  hudfeed.settings(prefs)
  ai.setNotify(function(msg, tone) hudfeed.event(msg, clock, tone) end)
  hudfeed.onLobbyRefresh(checkBinding)
  attachGame(arcade)
  if not AddEventHandler then return end
  if not arcade.net then return end
  arcade.net.version(CLIENT_VERSION, function(version)
    arcade.game.run("versionDiagnostic", onVersionDiagnostic, nil, version)
  end)
  registerEvent("cnr_planStart", onPlanStart)
  registerEvent("cnr_pickVehicle", onPickVehicle)
  registerEvent("cnr_roundSetup", onRoundSetup, true)
  registerEvent("cnr_spectate", onSpectate, true)
  registerEvent("cnr_release", onRelease, true)
  registerEvent("cnr_heli", function(data) setHeli(jsonDecode(data)) end)
  registerEvent("cnr_countdown", onCountdown, true)
  registerEvent("cnr_runnerGo", onRunnerGo, true)
  registerEvent("cnr_paint", onPaint)
  registerEvent("cnr_penalty", onPenalty)
  registerEvent("cnr_setupAI", onSetupAI)
  registerEvent("cnr_runnerShown", function(data)
    runnerShown = (jsonDecode(data) or {}).shown ~= false
  end)
  registerEvent("cnr_notice", onNotice)
  registerEvent("cnr_top", onTop)
  registerEvent("cnr_autoNext", onAutoNext)
  registerEvent("cnr_mode", onMode, true)
  registerEvent("cnr_rules", function(data) applyRules(jsonDecode(data)) end)
  registerEvent("cnr_lobby", function(data, scope)
    applyLobby(jsonDecode(data))
    if not active and not spectating then hudfeed.scope(scope) end
    checkBinding()
  end)
  registerEvent("cnr_myColor", onMyColor)
  registerEvent("cnr_sitOut", function(data) hudfeed.sitOut((jsonDecode(data) or {}).on == true) end)
  registerEvent("cnr_lastSeen", onLastSeen)
  registerEvent("cnr_nearestCop", onNearestCop)
  registerEvent("cnr_spotted", onSpotted)
  registerEvent("cnr_requestSetup", onRequestSetup)
  registerEvent("cnr_rebuild", onRebuild, true)
  registerEvent("cnr_applied", function()
    hudfeed.applying(false)
    hudfeed.prepWaiting("go")
    hudfeed.queued(nil)
    buildBaselineAt, buildBaseline = nil, nil
    local locks = locksService()
    if locks then
      locks.setPartsMenu(false)
      locks.lockEditing("all")
    end
  end, true)
  registerEvent("cnr_queued", onQueued, true)
  registerEvent("cnr_penaltyEnd", onPenaltyEnd)
  registerEvent("cnr_state", onState)
  registerEvent("cnr_roundEnd", onRoundEnd, true)
  registerEvent("cnr_requestStations", onRequestStations)
  registerEvent("cnr_boardState", onBoardState)
  registerEvent("cnr_panelState", onPanelState)
  registerEvent("cnr_stationList", onStationList)
  registerEvent("cnr_panelReply", function(data) guihooks.trigger("CnRPanelReply", jsonDecode(data) or {}) end)
end

function M.applyChange(scope)
  return M.panel({ action = "apply", _cnr = scope or hudfeed.viewScope() })
end

function M.configs(opts)
  local m = manager()
  if not m then return end
  m.game.run("configs", function() guihooks.trigger("CnRConfigs", vehicles.configList(opts), opts) end)
end

local function newBuild(choice)
  choice = type(choice) == "table" and choice or {}
  local path = choice.config
  local b
  if choice.random then
    local list = vehicles.configList(choice)
    while #list > 0 and not b do
      local pick = table.remove(list, math.random(#list))
      path = pick.config
      b = vehicles.buildFrom(path)
    end
  else
    b = vehicles.buildFrom(path)
  end
  if not b then return guihooks.trigger("CnRPanelReply", { text = "That car can't start a build", tone = "warn" }) end
  M.panel({ action = "build", op = "new", _cnr = choice._cnr, model = b.model, name = b.name, parts = b.parts, vars = b.vars, from = choice.random and "random" or path })
end

function M.newBuild(choice)
  local m = manager()
  if m then m.game.run("newBuild", newBuild, nil, choice) end
end

local function sendViewAction(event, msg, viewScope)
  local m = manager()
  if not m or type(msg) ~= "table" then return false end
  local scope = msg._cnr or viewScope
  if msg.action == "open" or msg.action == "close" or msg.action == "snapshot" then
    scope = m.net.scope()
  end
  if scope and m.net.send(event, msg, scope) then return true end
  if scope then m.net.requestState() end
  if event == "cnr_panel" and msg.action == "settings" and msg.id then
    guihooks.trigger("CnRPanelReply", { id = msg.id, ok = false, text = "The round changed before the settings could be saved" })
  end
  return false
end

local function board(msg)
  if not sendViewAction("cnr_board", msg, boardScope) then return false end
  if msg.action == "open" then
    boardClosed = false
  elseif msg.action == "close" then
    boardClosed, boardScope = true, nil
  end
  return true
end

function M.board(msg)
  local m = manager()
  if not m then return false end
  local ok, sent = m.game.run("board", board, nil, msg)
  return ok and sent or false
end

function M.panel(msg)
  local m = manager()
  if not m then return false end
  local ok, sent = m.game.run("panel", sendViewAction, nil, "cnr_panel", msg, panelScope)
  return ok and sent or false
end

local function clearGameModules()
  for name in pairs(package.loaded) do
    if name:find("^copsAndRobbers/") then package.loaded[name] = nil end
  end
end

M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = function()
  if unloaded then return end
  unloaded = true
  if RemoveEventHandler then
    for _, name in ipairs(registeredEvents) do protectedCleanup(RemoveEventHandler, name, "copsAndRobbers") end
  end
  registeredEvents = {}
  local m = manager()
  if m and m.game.retiring() then
    protectedCleanup(clearGameModules)
    owner = nil
    return
  end
  if m and m.tags then protectedCleanup(m.tags.unload) end
  protectedCleanup(clearServerSession, true)
  protectedCleanup(clearGameModules)
  if m and m.game then
    pcall(m.game.unloaded)
  elseif conditions then
    protectedCleanup(conditions.retryRestore)
  end
  owner = nil
end
M.onUpdate = function(dtReal, dtSim)
  local m = manager()
  if m then return m.game.run("frame", onUpdate, nil, dtReal, dtSim) end
end

return M
