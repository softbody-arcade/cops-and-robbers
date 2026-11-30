local M = {}

local game = require("copsAndRobbers/game")
local startGrid = require("copsAndRobbers/startGrid")
local roads = require("copsAndRobbers/roads")
local vehicles = require("copsAndRobbers/vehicles")
local ai = require("copsAndRobbers/ai")
local hudfeed = require("copsAndRobbers/hudfeed")
local apps = require("copsAndRobbers/apps")
local groundSight = require("copsAndRobbers/groundSight")
local buildDiff = require("copsAndRobbers/build")
local modes = require("copsAndRobbers/modes")
local nearby = require("copsAndRobbers/nearby")
local heli = require("copsAndRobbers/heli")
local heliSound = require("copsAndRobbers/heliSound")
local heliVan = require("copsAndRobbers/heliVan")
local ownLights = require("copsAndRobbers/ownLights")
local spectator = require("copsAndRobbers/spectator")

local CLIENT_VERSION = "2.18.0"
local LIGHTS_OFF = "electrics.set_lightbar_signal(0)"
local SETUP_DELAY = 0.5
local FREEZE_REASSERT = 0.5
local POSE_JUMP = 30
local CHANGE_CHECK_INTERVAL = 1
local BASELINE_DELAY = 1.5
local MODES_INTERVAL = 3
local MODES_SETTLE = 2.5
local RESET_LOCK = 2
local HIDING_INTERVAL = 1
local HELP_FILE = "settings/cnr_help_seen.json"
local BINDING_WARNING = "Bind a reset or recover button to reset during rounds"

local sendServer, ownVehicle = game.sendServer, game.ownVehicle

local clock = 0
local active = false
local spectating = false
local watchedId
local role
local frozen = false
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
local infoSeenAt
local pendingPlacement
local personalCarId
local parkingBystander, nextCarCleanup, pendingAISetup, drivingPractice
local rebuildId
local suppressResetUntil = 0
local lastPose
local lastFreezeAssert = 0
local runnerId
local runnerOut = false
local runnerShown = true
local hidingTarget
local hidingBuiltAt = -math.huge
local evolving = false
local sightMax = 0
local retiredCar
local infoTag
local spotted, nearestParts
local buildBaselineAt, buildBaseline
local lastChangeKey, lastChanges, lastChangeCheck = "", {}, 0
local modesState = modes.new()
local modesHoldUntil, lastModesCapture = 0, 0
local runnerObject
local helpSeen = false
local prefs
local sirensAllowed = true
local heliOn = false
local routeDrawn = false
local lightsState, lightsPlaced, lastLightsCheck = nil, false, 0
local lastLightSync, lightSyncCount = 0, 0

local function roundVehicle()
  if pendingPlacement then return getObjectByID(pendingPlacement.gameId) end
  return personalCarId and getObjectByID(personalCarId)
end

local function localRunnerId()
  local car = role == "runner" and roundVehicle()
  return car and car:getID() or nil
end

local function enterCar(veh)
  if veh and getPlayerVehicle(0) ~= veh then be:enterVehicle(0, veh) end
  return veh
end

local function setFreeze(on)
  frozen = on
  local veh = roundVehicle()
  if veh then veh:queueLuaCommand("controller.setFreeze(" .. (on and 1 or 0) .. ")") end
end

local function startTimer(seconds, label)
  if seconds and seconds > 0 then
    timerEnd = clock + seconds
    timerLabel = label
  else
    timerEnd = nil
  end
end

local function teleport(veh, pos, rot)
  suppressResetUntil = clock + 2
  lastPose = { pos = pos, rot = rot }
  spawn.safeTeleport(veh, pos, rot)
end

local function manager()
  return rawget(_G, "arcade")
end

local function locksService()
  local m = manager()
  return m and m.locks
end

local function trafficService()
  local m = manager()
  return m and m.traffic
end

local function retireRoundCar(id)
  personalCarId, pendingPlacement, nextCarCleanup = nil, nil, nil
  if active and not drivingPractice then
    if id then
      local traffic = trafficService()
      retiredCar = { id = id, key = traffic and traffic.roundCar(MPConfig.getPlayerServerID()) }
    end
    nextCarCleanup = clock + 1
  end
end

local function placeVehicle(model, config, pos, rot, color, initialGrid, personal)
  groundSight.replaced(role)
  local opt = vehicles.options(config, color)
  local previousId = personal and personal:getID() or personalCarId
  local veh
  if personal then
    rot = rot or game.uprightRotation(personal)
    opt.rot = rot
    veh = core_vehicles.replaceVehicle(model, opt)
    if initialGrid and veh and pos then teleport(veh, pos, rot) end
  else
    if initialGrid then opt.pos, opt.rot = pos, rot end
    veh = core_vehicles.spawnNewVehicle(model, opt)
  end
  if not veh then
    retireRoundCar(previousId)
    hudfeed.event("Could not spawn your round car", clock, "warn")
    return
  end
  nextCarCleanup = nil
  personalCarId, retiredCar = veh:getID(), nil
  if initialGrid then pos, rot = nil, nil end
  pendingPlacement = { at = clock + SETUP_DELAY, pos = pos, rot = rot, gameId = personalCarId, rebuild = rebuildId }
end

local function startStatus()
  statusActive = true
  chaseStart = clock
  infoParts, infoTag, infoSeenAt = nil, nil, nil
end

local function watchCenter()
  local pos, dir = spectator.spot()
  if pos then return pos, dir end
  local cam = rawget(_G, "core_camera")
  local at = cam and cam.getPosition and cam.getPosition()
  local forward = cam and cam.getForward and cam.getForward()
  return at, forward and vec3(forward.x, forward.y, 0) or nil
end

local function onPlanStart(data)
  local d = jsonDecode(data) or {}
  local pos, dir = spectator.spot()
  if not pos then
    local own = spectator.personalCar()
    if own and not ai.nameOf(own:getID()) then
      pos, dir = own:getPosition(), own:getDirectionVector()
    else
      pos, dir = watchCenter()
    end
  end
  local slots = startGrid.plan(d, pos, dir)
  sendServer("cnr_startGrid", { id = d.id, slots = slots })
end

local function leaveWatchedAI()
  local watched = getPlayerVehicle(0)
  local cmds = rawget(_G, "commands")
  if watched and ai.nameOf(watched:getID()) and cmds and cmds.setFreeCamera then cmds.setFreeCamera() end
end

local function onSetupAI(data)
  if active and not nextCarCleanup then
    pendingAISetup = data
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
      leaveWatchedAI()
    end
  end
  if locks then locks.lockSpawns(false) end
  local ok, err = pcall(ai.setup, d, center, heading)
  if locks then locks.lockSpawns(watchingAI) end
  hidingBuiltAt = -math.huge
  if not ok then error(err, 0) end
  if watchingAI or (active and drivingPractice) then
    sightMax = tonumber(d.sightMaxMeters) or sightMax
    groundSight.configure(sightMax, active and role == "cop", d.ai)
  end
  if runnerOut then ai.releaseRunner() end
  if statusActive then ai.releaseCops(localRunnerId()) end
end

local function onPickVehicle(data)
  local d = jsonDecode(data) or {}
  local model, config = vehicles.pick(d.includeMods, d.excludedModels)
  if not model then
    hudfeed.event("No vehicles available to pick", clock, "warn")
    return
  end
  sendServer("cnr_vehiclePicked", { model = model, config = config })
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

local conditions

local heliState, soundState, vanState

local function initHeli(world)
  heli.setWorld(world)
  heliSound.setWorld(world)
  heliVan.setWorld(world)
  heliState = heli.new()
  soundState = heliSound.new()
  vanState = heliVan.new()
end

local function setHeli(h)
  if not heliState then return end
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

local function onRoundSetup(data)
  local d = jsonDecode(data) or {}
  spectating, parkingBystander, pendingAISetup = false, false, nil
  drivingPractice = d.practice == true
  spectator.drop()
  hudfeed.clearRound()
  hudfeed.clearResult()
  setHeli(d.heli)
  routeDrawn = false
  active = true
  role = d.role
  runnerId = d.runnerId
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
  lastPose = nil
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

  if d.practice then ai.remove() end
  local personal = personalCarId and getObjectByID(personalCarId) or spectator.personalCar()
  local seated = getPlayerVehicle(0)
  if not personal and seated and seated:getJBeamFilename() == "unicycle" then personal = ownVehicle() end
  enterCar(personal)
  local pos, rot = setupPosition(d)
  placeVehicle(d.model, roundConfig, pos, rot, d.color, d.startPose ~= nil, personal)

  local phase = d.phase or "running"
  applySetupSky(d.sky, phase)
  local skyLabel = conditions.prepLabel(d.sky)
  runnerOut = phase == "headstart" or phase == "running"
  lightsState = ownLights.new(prefs.headlights)
  lightsPlaced = false
  local traffic = trafficService()
  if traffic then traffic.setWeather(conditions.weather()) end
  frozen = phase == "prep" or phase == "applying" or phase == "ready" or phase == "countdown" or (phase == "headstart" and role == "cop")
  if frozen and pendingPlacement then setFreeze(true) end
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
  if active then return end
  if spectating then
    leaveWatchedAI()
    ai.remove()
  end
  hudfeed.clearRound()
  hudfeed.clearResult()
  setHeli(d.heli)
  spectating, statusActive, sightMax = true, false, 0
  groundSight.configure(0)
  runnerId = d.runnerId
  local locks = locksService()
  if locks then
    locks.lock(true, true, true)
    locks.setPartsMenu(false)
    locks.lockEditing("all")
  end
  local traffic = trafficService()
  if traffic then traffic.removeOwn() end
  spectator.park()
  nextCarCleanup = clock + 1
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

local function restoreParkedCars()
  if not spectator.restore() then
    hudfeed.event("Your car could not be put back", clock, "warn")
  end
end

local function onParkBystanderCars(data)
  if active or spectating then return end
  local d = jsonDecode(data) or {}
  if d.on == true and not parkingBystander then
    parkingBystander = true
    spectator.park()
    nextCarCleanup = clock + 1
  elseif d.on == false and parkingBystander then
    parkingBystander, nextCarCleanup = false, nil
    restoreParkedCars()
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

local function onPaint(data)
  local d = jsonDecode(data) or {}
  local veh = enterCar(roundVehicle())
  if not veh or not roundModel then return end
  roundColor = d.color
  local config = roundConfig
  if evolving and role == "runner" and (buildBaseline or buildBaselineAt) then
    local now = vehicles.currentSetup()
    if now then config = { format = 2, model = roundModel, parts = now.parts, vars = now.vars } end
  end
  placeVehicle(roundModel, config, veh:getPosition(), game.uprightRotation(veh), d.color, false, veh)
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
  if not buildBaselineAt or pendingPlacement or clock < buildBaselineAt then return end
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

local function onRequestSetup()
  local setup = vehicles.currentSetup()
  if not setup then return end
  if buildBaseline then lastChanges = labelledChanges(setup) end
  sendServer("cnr_setup", { model = setup.model, parts = setup.parts, vars = setup.vars, changes = lastChanges })
end

local function onRebuild(data)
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
  placeVehicle(roundModel, roundConfig, veh and veh:getPosition(), veh and game.uprightRotation(veh), roundColor, false, veh)
  ai.rebuild(roundModel, d.config)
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
  local never, always = prefs.route == "never", prefs.route == "always"
  infoTag = d.live and "LIVE" or nil
  infoSeenAt = nil
  if never and routeDrawn then
    game.clearRoute()
    routeDrawn = false
  end
  local inSight = d.live and d.route == false
  if inSight and not always then
    if not never then
      game.clearRoute()
      routeDrawn = false
    end
    infoTag, infoParts, infoSeenAt = "IN SIGHT", nil, nil
    return
  end
  if inSight then infoTag = "IN SIGHT" end
  if not d.pos then return end
  local target = vec3(d.pos.x, d.pos.y, d.pos.z)
  if not never and core_groundMarkers then
    pcall(core_groundMarkers.setPath, target)
    routeDrawn = true
  end
  local veh = ownVehicle()
  if veh then
    local here = veh:getPosition()
    local meters = math.floor(here:distance(target) + 0.5)
    infoParts = { before = d.live and "Runner" or "Runner seen", meters = meters, after = game.compass(here, target) }
    infoSeenAt = not d.live and clock or nil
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

local function onMode(data)
  local d = jsonDecode(data) or {}
  if d.startGrid then sendServer("cnr_startGridReady", {}) end
  hudfeed.sitOut(false)
  guihooks.trigger("CnRPanel", {})
  guihooks.trigger("CnRBoard", {})
  local outdated = d.version and d.version ~= CLIENT_VERSION
  hudfeed.warning("version", outdated and string.format("Your copy is %s, the server runs %s: rejoin to update", CLIENT_VERSION, d.version) or nil)
  hudfeed.connect(true)
  if not helpSeen then
    local ok, seen = pcall(jsonReadFile, HELP_FILE)
    helpSeen = ok and type(seen) == "table" and seen.seen == true
    if not helpSeen then
      hudfeed.help(true)
      apps.open("howto")
    end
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
  if frozen then setFreeze(false) end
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

local function endRound(leaving)
  local wasActive, wasRole, wasSpectating, wasFrozen = active, role, spectating, frozen
  local roundId = pendingPlacement and pendingPlacement.gameId or personalCarId
  active, spectating, role, runnerOut, statusActive = false, false, nil, false, false
  pendingAISetup, parkingBystander, nextCarCleanup = nil, false, nil
  evolving, rebuildId = false, nil
  buildBaselineAt, buildBaseline, lastChangeKey, lastChanges, lastChangeCheck = nil, nil, "", {}, 0
  resetLockUntil, resetAllowed, serverResetAllowed = nil, false, false
  pendingPlacement, personalCarId = nil, nil
  watchedId, sightMax, retiredCar = nil, 0, nil
  local aiCars = ai.detach()
  groundSight.configure(0)
  ai.removeCars(aiCars)
  local locks = locksService()
  if locks then locks.lockSpawns(false) end
  if leaving then
    spectator.drop()
  else
    local hadParked = spectator.spot() ~= nil
    restoreParkedCars()
    if wasSpectating and not hadParked then
      local seated = getPlayerVehicle(0)
      local cmds = rawget(_G, "commands")
      if seated and MPVehicleGE and not MPVehicleGE.isOwn(seated:getID()) and cmds and cmds.setFreeCamera then
        cmds.setFreeCamera()
      end
    end
  end
  hudfeed.clearRound()
  if heliState then heli.clear(heliState) end
  if soundState then heliSound.clear(soundState) end
  local m = manager()
  if m then m.conditions.clearLightning() end
  if vanState then heliVan.clear(vanState) end
  lightsState = nil
  if m then m.conditions.restore(leaving) end
  if m and m.traffic then m.traffic.stop() end
  if m and m.tags then m.tags.set(nil) end
  hidingTarget = nil
  runnerShown = true
  local own = ownVehicle()
  if wasActive and wasRole == "cop" and own then own:queueLuaCommand(LIGHTS_OFF) end
  infoParts = nil
  infoTag = nil
  infoSeenAt = nil
  spotted, nearestParts = nil, nil
  runnerId = nil
  game.clearRoute()
  routeDrawn = false
  penaltyActive = false
  timerEnd = nil
  roundModel, roundConfig, roundColor = nil, nil, nil
  if wasFrozen then
    frozen = false
    local veh = roundId and getObjectByID(roundId)
    if veh then veh:queueLuaCommand("controller.setFreeze(0)") end
  end
  lastPose = nil
  if locks then locks.unlockAll() end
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
  if caughtCar then caughtCar:queueLuaCommand("fire.explodeVehicle()") end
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

local function onBoardState(data)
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
  guihooks.trigger("CnRBoard", d)
end

local function onPanelState(data)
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
  guihooks.trigger("CnRPanel", d)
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
    map = d.map, count = #list, nearest = result, canRemove = result[1] ~= nil and result[1].meters <= 50,
  })
end

local function onAutoNext()
  hudfeed.cancelNext()
end

local function onRequestStations()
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
  sendServer("cnr_stations", { map = getCurrentLevelIdentifier(), stations = stations })
end

local function updatePendingPlacement()
  local p = pendingPlacement
  if not p or (p.at and clock < p.at) then return end
  local veh = getObjectByID(p.gameId)
  if not veh then
    retireRoundCar(p.gameId)
    hudfeed.event("Your round car disappeared before placement", clock, "warn")
    return
  end
  if p.at then
    p.at = nil
    if p.pos then teleport(veh, p.pos, p.rot) end
    local restore = modes.restoreCommand(modes.forModel(modesState, roundModel))
    if restore then veh:queueLuaCommand(restore) end
    modesHoldUntil = clock + MODES_SETTLE
    lightsPlaced = true
  end
  local vid = game.serverVid(veh)
  if vid then
    pendingPlacement = nil
    spectator.removeExtras(p.gameId, ai.objects())
    nextCarCleanup = clock + 1
    if pendingAISetup then
      local setup = pendingAISetup
      pendingAISetup = nil
      onSetupAI(setup)
    end
    sendServer("cnr_myVehicle", { vid = vid, rebuild = p.rebuild })
  end
end

local function updateResetLock()
  if not resetLockUntil or clock < resetLockUntil then return end
  resetLockUntil = nil
  setResetAllowed(serverResetAllowed)
end

local function updateOwnCar()
  if not active or (pendingPlacement and pendingPlacement.at) then return end
  local veh = roundVehicle()
  if not veh then return end
  local pos = veh:getPosition()
  if not lastPose or pos:distance(lastPose.pos) <= POSE_JUMP then
    lastPose = { pos = pos, rot = game.uprightRotation(veh) }
  end
  if frozen and clock - lastFreezeAssert >= FREEZE_REASSERT then
    lastFreezeAssert = clock
    veh:queueLuaCommand("controller.setFreeze(1)")
  end
end

local function updateModes()
  if not active or pendingPlacement or clock < modesHoldUntil or clock - lastModesCapture < MODES_INTERVAL then return end
  lastModesCapture = clock
  local veh = ownVehicle()
  if veh then veh:queueLuaCommand(modes.CAPTURE) end
end

local function updateLightsAndPatch()
  local locks = locksService()
  if not locks then return end
  local due, vehicle = locks.patchStep()
  if not due then return end
  if vehicle then
    local n = ownLights.lightbarSignal(role, statusActive, prefs.siren, sirensAllowed)
    if n == 0 then vehicle:queueLuaCommand(ownLights.LIGHTBAR_OFF)
    elseif n then vehicle:queueLuaCommand(n == 2 and ownLights.SIREN_ON or ownLights.LIGHTS_ONLY) end
  end
  local traffic = trafficService()
  ai.lightsOn(conditions.isNight() or conditions.isBadWeather(traffic and traffic.weather()))
  ai.holdInputs()
end

local function updateOwnLights()
  if not (active and lightsState) or pendingPlacement then return end
  if not lightsPlaced and clock - lastLightsCheck < 1 then return end
  lastLightsCheck = clock
  local veh = ownVehicle()
  if not veh then return end
  local traffic = trafficService()
  local dark = conditions.isNight() or conditions.isBadWeather(traffic and traffic.weather())
  local cmd = ownLights.step(lightsState, prefs.headlights, dark, lightsPlaced)
  lightsPlaced = false
  if cmd then veh:queueLuaCommand(cmd == "on" and ownLights.HEADLIGHTS_ON or ownLights.HEADLIGHTS_OFF) end
end

local function updateLightSync()
  if not (active or spectating) or clock - lastLightSync < ownLights.SYNC_INTERVAL then return end
  lastLightSync = clock
  lightSyncCount = lightSyncCount + 1
  local cmd = ownLights.syncCommand(lightSyncCount)
  local veh = active and ownVehicle()
  if veh then veh:queueLuaCommand(cmd) end
  for _, car in ipairs(ai.objects()) do car.obj:queueLuaCommand(cmd) end
  local traffic = trafficService()
  if traffic then
    for _, obj in ipairs(traffic.objects()) do obj:queueLuaCommand(cmd) end
  end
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
  return runnerObject(true)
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

local function replacementRoundId()
  local traffic = trafficService()
  local key = traffic and traffic.roundCar(MPConfig.getPlayerServerID())
  local entry = key and MPVehicleGE.getVehicles()[key]
  local id = entry and not entry.isDeleted and entry.isSpawned ~= false and tonumber(entry.gameVehicleID)
  if retiredCar and retiredCar.id == id and retiredCar.key == key then return nil end
  if id and getObjectByID(id) and MPVehicleGE.isOwn(id) then return id end
end

local function updateCarCleanup()
  if not nextCarCleanup or clock < nextCarCleanup then return end
  nextCarCleanup = clock + 1
  if parkingBystander or spectating then
    spectator.park(ai.objects())
  elseif active then
    if not personalCarId or not getObjectByID(personalCarId) then
      if drivingPractice then
        nextCarCleanup = nil
        return
      end
      personalCarId = replacementRoundId()
    end
    if personalCarId then spectator.removeExtras(personalCarId, ai.objects()) end
  end
end

local function onUpdate(dtReal, dtSim)
  if not conditions then return end
  spectator.updateHitches(dtSim or dtReal or 0)
  clock = clock + (dtReal or 0)
  local m = manager()
  if m and m.game then m.game.setClock(clock) end
  local change = conditions.update(dtReal or 0)
  local traffic = m and m.traffic
  if traffic and (active or spectating) then traffic.setWeather(conditions.weather()) end
  if change then
    hudfeed.event(change.notice, clock, "info")
  end
  updatePendingPlacement()
  updateCarCleanup()
  updateResetLock()
  updateOwnCar()
  local report = ai.tick(clock)
  if #report > 0 then sendServer("cnr_aiVehicles", { ai = report }) end
  if traffic then traffic.step() end
  updateLightsAndPatch()
  updateOwnLights()
  updateLightSync()
  if spectating then
    local watched = getPlayerVehicle(0)
    watchedId = watched and watched:getID() or nil
  end
  local runnerObj = (active and role == "cop" or spectating) and runnerObject() or nil
  local target = role == "runner" and ownVehicle() or runnerObj
  if active or spectating then
    conditions.lightningStep()
  end
  groundSight.update(clock, statusActive, roundVehicle, humanSightTarget)
  updateHiding(runnerObj)
  updateHeli(target)
  updateBuild()
  updateModes()
  local locks = m and m.locks
  if locks and (active or spectating) then locks.enforceEditLock() end
  hudfeed.update(clock, {
    active = active, role = role, chaseStart = statusActive and chaseStart or nil,
    resetAllowed = resetAllowed, resetHint = lastHint, penalty = penaltyActive, infoParts = infoParts, infoSeenAt = infoSeenAt, infoTag = infoTag,
    timer = timerEnd and { label = timerLabel, endsAt = timerEnd } or nil,
    spectate = spectating and { name = spectator.watchedName(ai.nameOf) } or nil,
    heliOn = heliOn,
  })
end

local function roundCarIds()
  local vehicles = MPVehicleGE and MPVehicleGE.getVehicles and MPVehicleGE.getVehicles() or {}
  local traffic = trafficService()
  local ids = spectator.carIds(traffic and traffic.roundCarOwners() or {}, vehicles, function(id) return getObjectByID(id) ~= nil end)
  for _, car in ipairs(ai.objects()) do ids[#ids + 1] = car.obj:getID() end
  table.sort(ids)
  return ids
end

local function onVehicleCycleSwitchPerformedByUser(dir, player, vehId)
  if not spectating or (player or 0) ~= 0 then return end
  local id = spectator.cycleTarget(roundCarIds(), watchedId, vehId, dir)
  local target = id and getObjectByID(id)
  if target and be and be.enterVehicle then be:enterVehicle(0, target) end
  local cmds = rawget(_G, "commands")
  if cmds and cmds.isFreeCamera and cmds.isFreeCamera() and cmds.setGameCamera then cmds.setGameCamera() end
end

local function onVehicleResetted(gameVid)
  if not active or clock < suppressResetUntil then return end
  local veh = ownVehicle()
  if not lastPose or not veh or veh:getID() ~= gameVid then return end
  teleport(veh, lastPose.pos, lastPose.rot)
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
  teleport(veh, pos, rot)
end

local function protectedCleanup(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    local converted, message = pcall(tostring, err)
    if not converted or type(message) ~= "string" then message = "(error object could not be converted)" end
    log("E", "cnr", message)
  end
end

local function leaveServer()
  protectedCleanup(endRound, true)
  protectedCleanup(groundSight.leaveMission)
  sirensAllowed, heliOn = true, false
  protectedCleanup(hudfeed.clearResult)
  protectedCleanup(hudfeed.leave)
  protectedCleanup(hudfeed.connect, false)
  protectedCleanup(apps.leave)
  protectedCleanup(guihooks.trigger, "CnRPanel", {})
  protectedCleanup(guihooks.trigger, "CnRBoard", {})
end

local function missionEnd()
  local m = manager()
  if m then protectedCleanup(m.conditions.drop) end
  protectedCleanup(leaveServer)
end

local function serverLeave()
  protectedCleanup(leaveServer)
end

local registeredEvents = {}
local unloaded = false

local function registerEvent(name, handler)
  AddEventHandler(name, handler, "copsAndRobbers")
  registeredEvents[#registeredEvents + 1] = name
end

local function vehicleModes(data)
  if not active or not roundModel then return end
  if modes.remember(modesState, roundModel, data) then
    pcall(jsonWriteFile, modes.FILE, { byModel = modesState.byModel, last = modesState.last }, true)
  end
end

local function vehicleDestroyed(id)
  spectator.forgetVehicle(id)
  ai.destroyed(id)
  if id == personalCarId then retireRoundCar(id) end
end

local function ui(msg, changed)
  local action = msg.action
  if action == "apply" then return M.applyChange() end
  if action == "color" then return sendServer("cnr_color", { hex = type(msg.hex) == "string" and msg.hex or nil }) end
  if action == "sitOut" then
    if type(msg.on) == "boolean" then sendServer("cnr_sitOut", { on = msg.on }) end
    return
  end
  if action == "setting" then
    if changed then
      hudfeed.settings(prefs)
      if msg.key == "model" and prefs.model and heliState and heliState.phase then heliVan.prepare(vanState) end
    end
  elseif action == "toggleApp" then
    apps.toggle(msg.name)
  elseif action == "help" then
    hudfeed.help(msg.open == true)
    if msg.open == true then
      apps.open("howto")
    else
      apps.close("howto")
      helpSeen = true
      pcall(jsonWriteFile, HELP_FILE, { seen = true }, true)
    end
  elseif action ~= "hello" then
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
  if retiredCar and own ~= retiredCar.key then retiredCar = nil end
  hidingBuiltAt = -math.huge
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
    vehicleModes = vehicleModes,
    missionEnd = missionEnd,
    serverLeave = serverLeave,
    vehicleSpawned = spectator.vehicleSpawned,
    vehicleReplaced = spectator.forgetVehicle,
    vehicleDestroyed = vehicleDestroyed,
    vehicleResetted = onVehicleResetted,
    vehicleCycled = onVehicleCycleSwitchPerformedByUser,
  })
end

local function onExtensionLoaded()
  unloaded = false
  local arcade = manager()
  conditions = arcade.conditions
  initHeli(arcade and arcade.world)
  local ok, saved = pcall(jsonReadFile, modes.FILE)
  modesState = modes.new(ok and saved or nil)
  arcade.prefs.declare({
    siren = { default = false },
    beam = { default = true },
    sound = { default = true },
    model = { default = true },
    route = { default = "sight", choices = { always = true, sight = true, never = true } },
  })
  prefs = arcade.prefs.values()
  hudfeed.settings(prefs)
  apps.refreshApps()
  apps.start(clock)
  ai.setNotify(function(msg, tone) hudfeed.event(msg, clock, tone) end)
  hudfeed.onLobbyRefresh(checkBinding)
  attachGame(arcade)
  if not AddEventHandler then return end
  registerEvent("cnr_planStart", onPlanStart)
  registerEvent("cnr_pickVehicle", onPickVehicle)
  registerEvent("cnr_roundSetup", onRoundSetup)
  registerEvent("cnr_spectate", onSpectate)
  registerEvent("cnr_parkBystanderCars", onParkBystanderCars)
  registerEvent("cnr_release", onRelease)
  registerEvent("cnr_heli", function(data) setHeli(jsonDecode(data)) end)
  registerEvent("cnr_countdown", onCountdown)
  registerEvent("cnr_runnerGo", onRunnerGo)
  registerEvent("cnr_paint", onPaint)
  registerEvent("cnr_penalty", onPenalty)
  registerEvent("cnr_setupAI", onSetupAI)
  registerEvent("cnr_runnerShown", function(data)
    runnerShown = (jsonDecode(data) or {}).shown ~= false
  end)
  registerEvent("cnr_notice", onNotice)
  registerEvent("cnr_top", onTop)
  registerEvent("cnr_autoNext", onAutoNext)
  registerEvent("cnr_mode", onMode)
  registerEvent("cnr_rules", function(data)
    local r = jsonDecode(data)
    hudfeed.rules(r)
    sirensAllowed = not (type(r) == "table" and r.sirensAllowed == false)
    heliOn = type(r) == "table" and r.helicopter == true
  end)
  registerEvent("cnr_lobby", function(data)
    hudfeed.lobby(jsonDecode(data))
    checkBinding()
  end)
  registerEvent("cnr_myColor", onMyColor)
  registerEvent("cnr_sitOut", function(data) hudfeed.sitOut((jsonDecode(data) or {}).on == true) end)
  registerEvent("cnr_lastSeen", onLastSeen)
  registerEvent("cnr_nearestCop", onNearestCop)
  registerEvent("cnr_spotted", onSpotted)
  registerEvent("cnr_requestSetup", onRequestSetup)
  registerEvent("cnr_rebuild", onRebuild)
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
  end)
  registerEvent("cnr_queued", function(data)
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
  end)
  registerEvent("cnr_penaltyEnd", onPenaltyEnd)
  registerEvent("cnr_state", onState)
  registerEvent("cnr_roundEnd", onRoundEnd)
  registerEvent("cnr_requestStations", onRequestStations)
  registerEvent("cnr_boardState", onBoardState)
  registerEvent("cnr_panelState", onPanelState)
  registerEvent("cnr_stationList", onStationList)
  registerEvent("cnr_panelReply", function(data) guihooks.trigger("CnRPanelReply", jsonDecode(data) or {}) end)
end

function M.applyChange()
  M.panel({ action = "apply" })
end

function M.configs(opts)
  guihooks.trigger("CnRConfigs", vehicles.configList(opts), opts)
end

function M.newBuild(choice)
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
  M.panel({ action = "build", op = "new", model = b.model, name = b.name, parts = b.parts, vars = b.vars, from = choice.random and "random" or path })
end

function M.board(msg)
  if TriggerServerEvent and type(msg) == "table" then TriggerServerEvent("cnr_board", jsonEncode(msg)) end
end

function M.panel(msg)
  if TriggerServerEvent and type(msg) == "table" then TriggerServerEvent("cnr_panel", jsonEncode(msg)) end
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
  if m and m.tags then protectedCleanup(m.tags.unload) end
  protectedCleanup(leaveServer)
  protectedCleanup(clearGameModules)
  local m = manager()
  if m and m.game then pcall(m.game.unloaded) end
end
M.onGameStateUpdate = function()
  apps.layoutChanged(clock)
end
M.onWorldReadyState = function(st)
  if st == 2 then apps.start(clock) end
end
M.onUpdate = onUpdate

return M
