local net = require("arcade/net")
local carModes = require("arcade/carModes")
local carUtil = require("arcade/carUtil")
local clock = require("arcade/clock")
local game = require("arcade/game")
local lights = require("arcade/lights")
local traffic = require("arcade/traffic")

local M = {}
local SETUP_DELAY = 0.5
local RECOVERY_RETRY_SECONDS = 0.5
local FREEZE_REASSERT = 0.5
local POSE_JUMP = 30
local MODES_INTERVAL = 3
local MODES_SETTLE = 2.5
local PLACEMENTS = "arcadeCarPlacements"
local PENDING_DISPOSABLES = "arcade/pendingDisposableCars"
local PENDING_DESTROYS = "arcade/pendingCarDestroyNotices"
local round, placement, retired, lastPose, roundModel
local frozen = false
local lastFreezeAssert, modesHoldUntil, lastModesCapture = 0, 0, 0
local registrations, retirements = {}, {}
local resetMoves, resetFrame = {}, {}
local frame = 0
local placingRound
local modesState = carModes.new()
local modesFile = carModes.FILE
local disposable = package.loaded[PENDING_DISPOSABLES] or {}
package.loaded[PENDING_DISPOSABLES] = nil
local deleting = {}
local pendingDeletions = package.loaded[PENDING_DESTROYS] or {}
package.loaded[PENDING_DESTROYS] = nil
local nextCleanup
local recovering, recoveryDelay = {}, 0

local function active()
  local ok, value = game.call("active")
  return ok and value == true
end

function M.load(file)
  modesFile = file or carModes.FILE
  local ok, saved = pcall(jsonReadFile, modesFile)
  modesState = carModes.new(ok and saved or nil)
  return modesFile
end

function M.roundCar()
  return round and round.id
end

function M.roundPlacement()
  return round and round.placement
end

local function spawnCache(id)
  return core_vehicles and core_vehicles.vehsCouplerCache and core_vehicles.vehsCouplerCache[id]
end

local function ownershipOf(veh, id)
  return { vehicle = veh, mission = scenetree and scenetree.MissionGroup, spawnCache = spawnCache(id) }
end

local function forgetRecovery(id)
  for owned in pairs(recovering) do
    if owned.id == id then recovering[owned] = nil end
  end
end

local function newRound(id, practice)
  forgetRecovery(id)
  local serial = (tonumber(package.loaded[PLACEMENTS]) or 0) + 1
  package.loaded[PLACEMENTS] = serial
  round = ownershipOf(getObjectByID(id), id)
  round.id, round.lifetime, round.practice, round.placement = id, "round", practice, serial
end

local function roundVehicle()
  local id = M.roundCar()
  return id and getObjectByID(id)
end

local function vehicleData(veh)
  local source = core_vehicle_manager and core_vehicle_manager.getVehicleData
  local data = source and source(veh:getID())
  local cfg = type(data) == "table" and data.config
  if type(cfg) ~= "table" then return end
  local parts = cfg.parts
  if MPHelpers and MPHelpers.simplifyVehConfig then
    parts = MPHelpers.simplifyVehConfig(deepcopy(cfg)).parts
  elseif cfg.partsTree and core_vehicle_partmgmt and core_vehicle_partmgmt.partsTreeToPartsMap then
    parts = core_vehicle_partmgmt.partsTreeToPartsMap(cfg.partsTree)
  end
  return { jbm = veh:getJBeamFilename(), vcf = { parts = deepcopy(parts), partConfigFilename = cfg.partConfigFilename } }
end

local function binding(veh)
  local id = veh:getID()
  if not MPVehicleGE or not MPVehicleGE.isOwn(id) then return end
  local record = registrations[carUtil.serverVid(veh)]
  if not record or not net.matches(record.scope) then return end
  if record.slot then
    local ok, owner = game.call("vehicleReportOwner", record.slot, record.controller)
    if not ok or owner ~= veh then return end
  else
    if not round or round.vehicle ~= veh or round.replacing
      or (record.controller and record.controller ~= round.placement and not round.adopted) then return end
  end
  if record.vehicle and record.vehicle ~= veh then return end
  record.vehicle, record.localId = veh, id
  return record
end

function M.vehicleRegistrations(packet, scope)
  local updated = {}
  local vehicles = type(packet) == "table" and packet.vehicles
  for _, data in ipairs(type(vehicles) == "table" and vehicles or {}) do
    local previous = registrations[data.vid]
    if previous and previous.instance == data.instance and net.matches(previous.scope) then
      updated[data.vid] = previous
    else
      updated[data.vid] = { vid = data.vid, instance = data.instance, slot = data.slot, controller = data.controller,
        scope = scope }
    end
  end
  registrations = updated
end

local function observation(kind, veh, data)
  local record = binding(veh)
  if not record then return end
  return { record = record, scope = net.scope(), data = { kind = kind, vid = record.vid, instance = record.instance,
    slot = record.slot, data = data } }
end

local function sendObservation(observed)
  if observed and registrations[observed.record.vid] == observed.record then
    return net.observeVehicle(observed.data, observed.scope)
  end
end

function M.teleport(veh, pos, rot, reason)
  if not placingRound and not placement then
    resetMoves[veh:getID()] = { vehicle = veh, lifetime = round, frame = frame,
      repair = reason == "repair" and net.vehicleResetPhase() and observation("reset", veh) or nil }
  end
  lastPose = { pos = pos, rot = rot }
  spawn.safeTeleport(veh, pos, rot)
end

function M.clearPose()
  lastPose = nil
end

function M.queue(car, cmd, ownership)
  if type(car) == "number" then
    car = getObjectByID(car)
  elseif car and getObjectByID(car:getID()) ~= car then
    return
  end
  if car and (not ownership or M.isDisposable(car, ownership)) then car:queueLuaCommand(cmd) end
end

function M.enter(veh)
  if veh and getPlayerVehicle(0) ~= veh then be:enterVehicle(0, veh) end
  return veh
end


function M.spawn(name, opt, lifetime)
  local veh = core_vehicles.spawnNewVehicle(name, opt)
  if veh then
    if lifetime == "disposable" then
      local id = veh:getID()
      forgetRecovery(id)
      local ownership = ownershipOf(veh, id)
      disposable[id] = ownership
      return veh, ownership
    elseif lifetime == "round" then
      newRound(veh:getID())
      roundModel, retired, placement = name, nil, nil
    end
  end
  return veh
end

local function deleteVehicle(id, vehicle, byManager, recoveredRound)
  local previous = deleting[id]
  local ownership = disposable[id]
  local deletion = { vehicle = vehicle, byManager = byManager, ownership = ownership, recoveredRound = recoveredRound }
  deleting[id] = deletion
  local ok, err = pcall(function() vehicle:delete() end)
  deleting[id] = previous
  local removed = getObjectByID(id) ~= vehicle
  if removed then
    if disposable[id] == ownership then disposable[id] = nil end
    if not deletion.handled then
      local pending = pendingDeletions[id] or {}
      pending[#pending + 1] = deletion
      pendingDeletions[id] = pending
    end
  end
  return ok, err, removed
end

function M.delete(id, expected, ownership)
  local veh = getObjectByID(id)
  local current = disposable[id]
  if ownership and ownership ~= current then return end
  if expected and (veh ~= expected or not current or current.vehicle ~= expected) then return end
  if current and veh ~= current.vehicle then
    disposable[id] = nil
  elseif veh then
    local ok, err = deleteVehicle(id, veh, false)
    if not ok then error(err, 0) end
  end
end

function M.isDisposable(veh, ownership)
  local current = disposable[veh:getID()]
  return current ~= nil and current.vehicle == veh and (not ownership or current == ownership)
end

function M.vehicleReplaced(id)
  forgetRecovery(id)
  if round and round.id == id then
    if not placingRound and not placement and not round.replacing and round.vehicle then
      round.replacement = observation("edit", round.vehicle)
    end
    round.replacing = true
  end
  resetMoves[id] = nil
  disposable[id] = nil
end

function M.vehicleSpawned(id)
  if round and round.id == id and round.replacing then
    local veh = getObjectByID(id)
    if veh then
      local replacement = round.replacement
      newRound(id, round.practice)
      round.replacement = replacement
      roundModel = veh:getJBeamFilename()
      if placement then placement.model = roundModel end
    end
  elseif round and round.id == id and not round.spawnCache and round.vehicle == getObjectByID(id)
    and round.mission == (scenetree and scenetree.MissionGroup) then
    round.spawnCache = spawnCache(id)
  end
  if round and round.id == id and not placingRound and not placement and not round.replacing then
    local veh = getObjectByID(id)
    if round.replacement then
      local replacement = round.replacement
      round.replacement = nil
      if veh and registrations[replacement.record.vid] == replacement.record then
        local data = vehicleData(veh)
        net.send("cnr_myVehicle", { vid = replacement.record.vid, instance = replacement.record.instance,
          data = data }, replacement.scope, round.placement)
        resetMoves[id] = { vehicle = veh, lifetime = round, frame = frame }
      end
    elseif veh then
      local data = vehicleData(veh)
      if data and type(data.vcf.parts) == "table" then sendObservation(observation("edit", veh, data)) end
    end
  end
  local ownership = disposable[id]
  if not ownership then return end
  local cache = spawnCache(id)
  if ownership.spawnCache and ownership.spawnCache ~= cache then
    disposable[id] = nil
  else
    ownership.spawnCache = cache
  end
end

function M.forget(id)
  local deletion = deleting[id]
  if deletion and not deletion.handled then
    deletion.handled = true
  else
    local pending = pendingDeletions[id]
    deletion = pending and table.remove(pending, 1)
    if pending and #pending == 0 then pendingDeletions[id] = nil end
  end
  if deletion then
    local current = getObjectByID(id)
    local recovered = deletion.recoveredRound
    if recovered then
      if round and round.id == id and round ~= recovered then return false, true end
      if current and (recovered.spawnCache ~= spawnCache(id)
        or recovered.mission ~= (scenetree and scenetree.MissionGroup)) then return false, true end
    end
    if (disposable[id] and disposable[id] ~= deletion.ownership)
      or (current and current ~= deletion.vehicle) then return false, true end
    return deletion.byManager, false
  end
  for _, record in pairs(registrations) do
    if record.localId == id and net.matches(record.scope) then
      retirements[record] = net.scope()
    end
  end
  resetMoves[id] = nil
  disposable[id] = nil
  return false
end

function M.scheduleCleanup()
  nextCleanup = clock.now() + 1
end

function M.cancelCleanup()
  nextCleanup = nil
end

function M.cleanupPending()
  return nextCleanup ~= nil
end

function M.placeRound(name, opt, pos, rot, initialGrid, current, opts)
  local veh
  if current then
    rot = rot or carUtil.uprightRotation(current)
    opt.rot = rot
    placingRound = true
    veh = core_vehicles.replaceVehicle(name, opt)
    if initialGrid and veh and pos then M.teleport(veh, pos, rot) end
    placingRound = nil
  else
    if initialGrid then opt.pos, opt.rot = pos, rot end
    veh = core_vehicles.spawnNewVehicle(name, opt)
  end
  roundModel = name
  if not veh then return nil end
  M.cancelCleanup()
  local id = veh:getID()
  newRound(id, opts and opts.practice)
  resetMoves[id] = nil
  retired = nil
  if initialGrid then pos, rot = nil, nil end
  placement = { at = clock.now() + SETUP_DELAY, pos = pos, rot = rot, id = id, model = name,
    scope = opts and opts.scope, lifetime = round }
  return id
end

function M.pending()
  return placement ~= nil
end

function M.placing()
  return placement ~= nil and placement.at ~= nil
end

function M.cancelPlacement()
  placement = nil
end

local function ownKey()
  return MPConfig and traffic.roundCar(MPConfig.getPlayerServerID())
end

function M.retire(id, practice)
  if practice == nil then practice = round and round.practice end
  round, placement = nil, nil
  M.cancelCleanup()
  if active() and not practice then
    if id then retired = { id = id, key = ownKey() } end
    M.scheduleCleanup()
  end
end

function M.roundCarsChanged()
  if retired and ownKey() ~= retired.key then retired = nil end
end

function M.adoptReplacement(practice)
  local key = ownKey()
  local entry = key and MPVehicleGE.getVehicles()[key]
  local id = entry and not entry.isDeleted and entry.isSpawned ~= false and tonumber(entry.gameVehicleID)
  round = nil
  if retired and retired.id == id and retired.key == key then return nil end
  if id and getObjectByID(id) and MPVehicleGE.isOwn(id) then
    newRound(id, practice)
    round.adopted = true
    return id
  end
end

function M.cleanupStep(practice)
  if not nextCleanup or clock.now() < nextCleanup then return end
  M.scheduleCleanup()
  local spectate = require("arcade/spectate")
  local _, spectating = game.call("spectating")
  if spectate.bystanderParking() or spectating == true then
    spectate.park()
  elseif active() then
    local id = M.roundCar()
    if not id or not getObjectByID(id) then
      if practice then
        M.cancelCleanup()
        return
      end
      id = M.adoptReplacement()
    end
    if id then spectate.removeExtras(id) end
  end
end

function M.placementStep()
  local p, now = placement, clock.now()
  local events = {}
  if not p then return events end
  if p.lifetime ~= round or (p.scope and not net.pending(p.scope, "car")) then
    placement = nil
    return events
  end
  if p.at and now < p.at then return events end
  local veh = getObjectByID(p.id)
  if not veh or veh ~= p.lifetime.vehicle then
    M.retire(p.id)
    return { { kind = "missing", id = p.id } }
  end
  if p.at then
    p.at = nil
    if p.pos then M.teleport(veh, p.pos, p.rot) end
    local restore = carModes.restoreCommand(carModes.forModel(modesState, p.model))
    if restore then M.queue(veh, restore) end
    modesHoldUntil = now + MODES_SETTLE
    lights.placed()
    events[1] = { kind = "placed", id = p.id }
  end
  local vid = carUtil.serverVid(veh)
  if vid then
    placement = nil
    events[#events + 1] = { kind = "registered", id = p.id, vid = vid, scope = p.scope, controller = round.placement }
  end
  return events
end

local function sendFreeze(on)
  local veh = roundVehicle()
  if veh then veh:queueLuaCommand("controller.setFreeze(" .. (on and 1 or 0) .. ")") end
end

function M.freeze(on, apply)
  frozen = on
  if apply ~= false then sendFreeze(on) end
end

function M.frozen()
  return frozen
end

function M.endRound()
  if frozen then sendFreeze(false) end
  frozen = false
  round, placement, lastPose, retired, roundModel = nil, nil, nil, nil, nil
  placingRound, registrations, retirements = nil, {}, {}
  resetMoves, resetFrame, frame = {}, {}, 0
end

function M.ownCarStep()
  if not active() or M.placing() then return end
  local veh = roundVehicle()
  if not veh then return end
  local pos, now = veh:getPosition(), clock.now()
  if not lastPose or pos:distance(lastPose.pos) <= POSE_JUMP then
    lastPose = { pos = pos, rot = carUtil.uprightRotation(veh) }
  end
  if frozen and now - lastFreezeAssert >= FREEZE_REASSERT then
    lastFreezeAssert = now
    veh:queueLuaCommand("controller.setFreeze(1)")
  end
end

local function finishNativeReset(reset)
  if getObjectByID(reset.id) ~= reset.vehicle then return end
  local move = resetMoves[reset.id]
  -- An in-flight repair or newer movement supersedes this correction.
  local pendingMove = move and move.vehicle == reset.vehicle and move.lifetime == reset.lifetime
    and (move.repair or move ~= reset.move)
  if move == reset.move and not pendingMove then resetMoves[reset.id] = nil end
  sendObservation(reset.report)
  if not pendingMove and reset.pose and reset.lifetime == round and carUtil.ownVehicle() == reset.vehicle then
    M.teleport(reset.vehicle, reset.pose.pos, reset.pose.rot, "correction")
  end
end

function M.vehicleReportStep()
  local callbacks = resetFrame
  resetFrame = {}
  for _, reset in ipairs(callbacks) do
    if not reset.moved then finishNativeReset(reset) end
  end
  frame = frame + 1
  for id, move in pairs(resetMoves) do
    -- Safe teleport queues its callback for the next engine frame.
    if frame > move.frame + 1 then resetMoves[id] = nil end
  end
  for vid, record in pairs(registrations) do
    if not net.matches(record.scope) then
      registrations[vid] = nil
    elseif not record.vehicle then
      local pid = MPConfig and MPConfig.getPlayerServerID()
      local entry = pid and MPVehicleGE and MPVehicleGE.getVehicles()[pid .. "-" .. vid]
      local id = entry and tonumber(entry.gameVehicleID)
      local veh = id and getObjectByID(id)
      if veh then binding(veh) end
    end
  end
  for record, scope in pairs(retirements) do
    if registrations[record.vid] ~= record or not net.matches(scope) then
      retirements[record] = nil
    elseif getObjectByID(record.localId) ~= record.vehicle or not MPVehicleGE.isOwn(record.localId) then
      sendObservation({ record = record, scope = scope, data = { kind = "retired", vid = record.vid,
        instance = record.instance, slot = record.slot } })
      retirements[record] = nil
    end
  end
end

function M.nativeReset(id)
  local veh = getObjectByID(id)
  if not veh or placingRound or (round and round.id == id and (placement or round.replacing)) then return end
  local move = resetMoves[id]
  if move and (move.vehicle ~= veh or move.lifetime ~= round) then move = nil end
  local report = net.vehicleResetPhase() and observation("reset", veh)
  local pose = active() and carUtil.ownVehicle() == veh and lastPose
  local reset = { id = id, vehicle = veh, lifetime = round, report = report, pose = pose, move = move }
  if move or report then
    resetFrame[#resetFrame + 1] = reset
  else
    finishNativeReset(reset)
  end
end

function M.clusterMoved(id)
  -- A movement reset is followed by the cluster callback in the same engine frame.
  -- Unpaired callbacks are independent native resets, even after an incomplete teleport.
  for _, reset in ipairs(resetFrame) do
    if reset.id == id and not reset.moved and getObjectByID(id) == reset.vehicle then
      reset.moved = true
      local move = reset.move
      if move and resetMoves[id] == move then
        resetMoves[id] = nil
        sendObservation(move.repair)
      end
      return
    end
  end
end

function M.modesStep()
  local now = clock.now()
  if not active() or placement or now < modesHoldUntil or now - lastModesCapture < MODES_INTERVAL then return end
  lastModesCapture = now
  local veh = carUtil.ownVehicle()
  if veh and round and not round.replacing and veh:getID() == round.id then veh:queueLuaCommand(carModes.capture(round.placement)) end
end

function M.vehicleModes(data, id, placement)
  if not active() or not roundModel or not round or round.replacing or id ~= round.id or placement ~= round.placement then return end
  if carModes.remember(modesState, roundModel, data) then
    pcall(jsonWriteFile, modesFile, { byModel = modesState.byModel, last = modesState.last }, true)
  end
end

local function stillOwned(id, ownership)
  local strict = ownership.lifetime == "round"
  return ((not strict and not ownership.mission) or (scenetree and scenetree.MissionGroup) == ownership.mission)
    and ((not strict and not ownership.spawnCache) or ownership.spawnCache == spawnCache(id))
    and getObjectByID(id) == ownership.vehicle
end

function M.leave(retainRecovery)
  if not retainRecovery then recovering, recoveryDelay = {}, 0 end
  M.cancelCleanup()
  local thawed, thawError = pcall(M.endRound)
  for id, ownership in pairs(disposable) do
    local checked, owned = pcall(stillOwned, id, ownership)
    if not checked then
      log("E", "arcade", "could not verify disposable car " .. id)
    elseif not owned then
      disposable[id] = nil
    else
      local ok, _, removed = deleteVehicle(id, ownership.vehicle, true)
      if not ok and not removed then
        log("E", "arcade", "could not delete disposable car " .. id)
      end
    end
  end
  if not thawed then error(thawError, 0) end
end

local function releaseRound(owned)
  if not stillOwned(owned.id, owned) then return true end
  if owned.thaw then
    local ok = pcall(owned.vehicle.queueLuaCommand, owned.vehicle, "controller.setFreeze(0)")
    owned.thaw = not ok
    if not recovering[owned] or not stillOwned(owned.id, owned) then return true end
  end
  local _, _, removed = deleteVehicle(owned.id, owned.vehicle, true, owned)
  return removed
end

function M.recoveryStep(dt)
  if not next(recovering) then return end
  recoveryDelay = recoveryDelay - math.max(dt or 0, 0)
  if recoveryDelay > 0 then return end
  recoveryDelay = RECOVERY_RETRY_SECONDS
  for owned in pairs(recovering) do
    local ok, removed = pcall(releaseRound, owned)
    if ok and removed then
      recovering[owned] = nil
    elseif not owned.warned then
      owned.warned = true
      log("E", "arcade", "could not remove owned round vehicle " .. owned.id)
    end
  end
end

function M.recoverRound()
  local owned, thaw = round, frozen
  frozen = false
  round, placement, lastPose, retired, roundModel = nil, nil, nil, nil, nil
  local ok, err = pcall(M.leave, true)
  if owned and owned.vehicle and not owned.replacing then
    owned.thaw, recovering[owned], recoveryDelay = thaw, true, 0
    M.recoveryStep(0)
  end
  if not ok then error(err, 0) end
end

function M.preservePendingDisposables()
  local pending = {}
  for id, ownership in pairs(disposable) do
    if ownership.mission and ownership.spawnCache then
      pending[id] = { vehicle = ownership.vehicle, mission = ownership.mission, spawnCache = ownership.spawnCache }
    end
  end
  if next(pending) then package.loaded[PENDING_DISPOSABLES] = pending end
  disposable = {}
  if next(pendingDeletions) then package.loaded[PENDING_DESTROYS] = pendingDeletions end
end

function M.reset()
  lastFreezeAssert, modesHoldUntil, lastModesCapture = 0, 0, 0
  M.leave()
end

return M
