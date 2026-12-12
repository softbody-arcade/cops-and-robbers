dofile("tests/client_stubs.lua")

local function countReports(env)
  local count = 0
  for _, message in ipairs(env.sent) do
    if message.ev == "cnr_clientFault" then count = count + 1 end
  end
  return count
end

local function setup(env)
  env.fire("cnr_roundSetup", { role = "cop", runnerId = 2,
    model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
end

for _, entry in ipairs({
  { "network", "cnr_countdown", function(env) env.fire("cnr_countdown", { seconds = 1 }) end,
    function(env, fail) env.manager.conditions.startClock = fail end },
  { "frame", "frame", function(env) env.M.onUpdate(0.1, 0.1) end,
    function(env, fail) env.manager.conditions.update = fail end },
  { "engine service", "vehicleReports", function(env)
      env.engineHook("onVehicleResetted", env.veh.id)
      env.manager.onUpdate(0, 0)
    end,
    function(env, fail)
      env.tick(3)
      spawn.safeTeleport = fail
    end },
}) do
  test("manager quarantines a failed " .. entry[1] .. " entry point", function()
    local env = bootClient({ engineFakes = true })
    setup(env)
    local calls, diagnostics = 0, {}
    _G.log = function(level, tag, msg)
      if level == "E" and tag == "arcade" then diagnostics[#diagnostics + 1] = msg end
    end
    entry[4](env, function()
      calls = calls + 1
      error("round fault fixture", 0)
    end)
    assert(pcall(entry[3], env))
    entry[3](env)
    env.M.onUpdate(0.1, 0.1)
    assertEq(calls, 1)
    assertEq(countReports(env), 1)
    local report = assert(env.lastSent("cnr_clientFault"))
    assertEq(report.operation, entry[2])
    assertEq(report._cnr.session, env.manager.net.scope().session)
    assertEq(env.manager.cars.pending(), false)
    assertEq(env.manager.cars.frozen(), false)
    assertEq(#diagnostics, 1)
    assert(diagnostics[1]:find("round fault fixture", 1, true))
  end)
end

test("late traffic and partially spawned AI are cleaned after an engine frame fault", function()
  local env = bootClient({ engineFakes = true })
  env.fire("cnr_roundSetup", { role = "cop", runnerId = 2,
    model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep",
    practice = true, sky = { weather = "rain", time = "night" } })
  env.deferTraffic = true
  env.fire("cnr_trafficStart", { count = 1 })
  assertEq(env.pendingTraffic, 1)
  env.tick(1.1)
  local marker = env.manager.world.createObject("SimObject", "faultFixture", function() end)
  assert(marker)
  env.manager.apps.setRoute({ pos = vec3(10, 0, 0) })
  local hidden = {}
  env.mpVehicles["2-0"] = hidden
  env.manager.tags.set({ keys = { ["2-0"] = true } })
  env.tick(0.2)
  env.manager.world.setVehicle(env.veh, "test lightbar", "light_on()", "light_off()")
  local car = env.veh
  local spawnVehicle = core_vehicles.spawnNewVehicle
  local attempts = 0
  core_vehicles.spawnNewVehicle = function(model, opts)
    attempts = attempts + 1
    if attempts == 2 then error("second AI spawn fixture", 0) end
    return spawnVehicle(model, opts)
  end
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc",
    ai = { { id = -1, role = "runner", name = "Runner" }, { id = -2, role = "cop", name = "Cop" } } })
  env.tick(0.2)
  assertEq(attempts, 2)
  assertEq(countReports(env), 1)
  assertEq(env.manager.cars.frozen(), false)
  assertEq(env.manager.locks.held(), false)
  assertEq(env.route, nil)
  assertEq(scenetree.findObject("faultFixture"), nil)
  assertEq(hidden.hideNametag, nil)
  assertEq(env.manager.conditions.weather(), nil)
  assertEq(env.hud().center, nil)
  assert(table.concat(car.commands, "\n"):find("light_off()", 1, true))
  local ai = assert(env.spawned[1]).veh
  assertEq(env.objects[ai.id], nil)
  env.finishTraffic()
  assert(next(env.gameTraffic))
  env.engineHook("onVehicleSpawned", ai.id)
  env.tick(1)
  assertEq(next(env.gameTraffic), nil)
  assertEq(attempts, 2)
  assertEq(countReports(env), 1)
end)

test("a parked tow rig survives restore retries, stale notifications and the spectator snapshot", function()
  local env = bootClient({ engineFakes = true })
  local tow, trailer = env.veh, env.cars(1)[1]
  trailer.model = "cargotrailer"
  local towNode, trailerNode, tag = 22, 11, "saved_hitch"
  local vehicles = core_vehicles
  vehicles.attachedCouplers = { { tow.id, trailer.id, towNode, trailerNode } }
  vehicles.vehsCouplerTags[tow.id] = { [towNode] = tag }
  vehicles.couplerTagsOptions[tag] = "autoCouple"
  for _, car in ipairs({ tow, trailer }) do
    vehicles.vehsCouplerOffset[car.id] = { [towNode] = vec3(), [trailerNode] = vec3() }
    car.getDirectionVectorUp = function() return vec3(0, 0, 1) end
  end
  env.fire("cnr_spectate", { runnerId = 2, runnerName = "Bob", phase = "running" })
  assertEq(env.objects[tow.id], nil)
  assertEq(env.objects[trailer.id], nil)
  vehicles.attachedCouplers = {}
  local reused = env.addObject(trailer.id, vec3(80, 10, 0))
  env.ownCars[trailer.id] = nil
  env.engineHook("onVehicleSpawned", trailer.id)
  local spawnVehicle = vehicles.spawnNewVehicle
  local trailerAttempts = 0
  vehicles.spawnNewVehicle = function(model, options)
    if model == "cargotrailer" then
      trailerAttempts = trailerAttempts + 1
      if trailerAttempts == 1 then return nil end
    end
    local car = spawnVehicle(model, options)
    env.ownCars[car.id] = true
    if model == "pickup" then
      vehicles.vehsCouplerCache[car.id] = { [towNode] = { couplerTag = tag } }
    else
      vehicles.vehsCouplerCache[car.id] = { [trailerNode] = { tag = tag } }
    end
    car.getNodePosition = function() return vec3() end
    car.setClusterPosRelRot = function(self, _, x, y, z) self.pos = vec3(x, y, z) end
    return car
  end
  local update = env.manager.conditions.update
  env.manager.conditions.update = function() error("parked rig frame fixture", 0) end
  env.M.onUpdate(0.1, 0.1)
  assertEq(countReports(env), 1)
  env.manager.conditions.update = update
  assertEq(env.freeCamera, true)
  assertEq(env.manager.locks.held(), false)
  env.tick(0.1)
  local function ready(vid, restoredVid)
    local request = assert(env.lastSent("cnr_restorePersonal"))
    assertEq(request.vid, vid)
    assertEq(request.restoredVid, restoredVid)
    env.fire("cnr_restorePersonalReady", {
      slot = request.slot, vid = vid, parkedSession = request.parkedSession, restoredVid = restoredVid,
    })
  end
  ready(tow.id)
  env.tick(0.7)
  assertEq(#env.spawned, 1)
  ready(tow.id, env.spawned[1].veh.id)
  env.tick(0.1)
  ready(trailer.id)
  env.tick(0.7)
  assertEq(#env.spawned, 1)
  assertEq(trailerAttempts, 1)
  ready(trailer.id)
  env.tick(0.7)
  assertEq(#env.spawned, 2)
  assertEq(trailerAttempts, 2)
  env.tick(0.7)
  ready(trailer.id, env.spawned[2].veh.id)

  local request = assert(env.lastWire("cnr_sessionResync"))
  env.fire("cnr_sessionSnapshot", {
    phase = "lobby", request = request.request, operations = {},
    view = { version = CNR_VERSION, role = "spectator", recovered = true,
      round = { runnerId = 2, runnerName = "Bob", phase = "running" }, roundCars = { keys = { "2-0" } } },
  })
  assert(copsAndRobbers ~= env.M, "the failed instance was replaced")
  local restoredTow, restoredTrailer = env.spawned[1].veh, env.spawned[2].veh
  assertEq(env.spawned[1].opt.pos.x, tow.pos.x)
  assertEq(env.spawned[2].opt.safeSpawn, false)
  assertEq(env.spawned[2].opt.pos.x, trailer.pos.x)
  env.addObject(501, vec3(20, 0, 0))
  env.mpVehicles["2-0"] = { gameVehicleID = 501, isSpawned = true }
  env.engineHook("onVehicleSpawned", trailer.id)
  env.engineHook("onVehicleDestroyed", trailer.id)
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, restoredTow.id)
  assertEq(env.freeCamera, true)
  env.tick(2)
  local attach = string.format("obj:attachExternalCoupler(c.cid, %d, %d", restoredTrailer.id, trailerNode)
  assert(table.concat(restoredTow.commands, "\n"):find(attach, 1, true))
  assertEq(env.manager.spectate.parked(), false)
  assertEq(#env.spawned, 2)
  assertEq(env.objects[restoredTow.id], restoredTow)
  assertEq(env.objects[restoredTrailer.id], restoredTrailer)
  assertEq(env.objects[trailer.id], reused)
  assertEq(env.hud().spectate.name, "free camera")
  assertEq(countReports(env), 1)
end)

for _, callback in ipairs({
  { hook = "onBeforeVehicleReplaced", operation = "vehicleReplaced" },
  { hook = "onVehicleDestroyed", operation = "vehicleDestroyed" },
}) do
  test("the manager contains a raw world error in " .. callback.hook, function()
    local env = bootClient({ engineFakes = true })
    setup(env)
    local calls = 0
    env.manager.world.vehicleGone = function()
      calls = calls + 1
      error("vehicle lifecycle fixture", 0)
    end
    env.engineHook(callback.hook, 777)
    assertEq(countReports(env), 1)
    assertEq(env.lastSent("cnr_clientFault").operation, callback.operation)
    assertEq(env.manager.locks.held(), false)
    env.engineHook(callback.hook, 778)
    assertEq(calls, 2, "independent cleanup still runs while quarantined")
    assertEq(countReports(env), 1)
  end)
end

test("the manager contains a native seat-switch error during spectator Tab", function()
  local env = bootClient({ engineFakes = true })
  env.fire("cnr_spectate", { runnerId = 2, phase = "running" })
  env.addObject(501)
  env.mpVehicles["2-0"] = { gameVehicleID = 501, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  local calls = 0
  be.enterVehicle = function()
    calls = calls + 1
    error("seat switch fixture", 0)
  end
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 0)
  assertEq(countReports(env), 1)
  assertEq(env.lastSent("cnr_clientFault").operation, "vehicleCycleSwitch")
  assertEq(env.manager.locks.held(), false)
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 0)
  assertEq(calls, 1)
end)

local function frameFault(env)
  env.manager.conditions.update = function() error("frame failure fixture", 0) end
  env.M.onUpdate(0.1, 0.1)
  assertEq(countReports(env), 1)
end

test("round vehicle cleanup retries an engine no-op and a thrown deletion", function()
  local env = bootClient({ engineFakes = true })
  setup(env)
  local car, attempts = env.veh, 0
  local delete = car.delete
  car.delete = function(self)
    attempts = attempts + 1
    if attempts == 2 then error("transient deletion fixture", 0) end
    if attempts == 3 then delete(self) end
  end
  frameFault(env)
  assertEq(attempts, 1)
  assertEq(env.objects[car.id], car)
  assertEq(env.manager.cars.frozen(), false)
  assert(table.concat(car.commands, "\n"):find("controller.setFreeze(0)", 1, true))
  env.tick(2)
  assertEq(attempts, 3)
  assertEq(env.objects[car.id], nil)
  env.tick(2)
  assertEq(attempts, 3)
end)

for _, identity in ipairs({ "handle", "spawn cache", "mission" }) do
  test("fault cleanup never thaws or deletes a round ID with changed " .. identity, function()
    local env = bootClient({ engineFakes = true })
    local car = env.veh
    core_vehicles.vehsCouplerCache[car.id] = {}
    setup(env)
    if identity == "handle" then
      car = env.addObject(car.id)
    elseif identity == "spawn cache" then
      core_vehicles.vehsCouplerCache[car.id] = {}
    else
      scenetree.MissionGroup = {}
    end
    local before = #car.commands
    frameFault(env)
    env.tick(0.6)
    assertEq(env.objects[car.id], car)
    assertEq(#car.commands, before)
  end)
end

test("a deferred round delete never reaches a replacement at the same ID", function()
  local env = bootClient({ engineFakes = true })
  setup(env)
  local original = env.veh
  local attempts = 0
  original.delete = function() attempts = attempts + 1 end
  frameFault(env)
  local newer = env.addObject(original.id)
  env.engineHook("onVehicleSpawned", original.id)
  env.tick(2)
  assertEq(attempts, 1)
  assertEq(env.objects[newer.id], newer)
  assertEq(#newer.commands, 0)
end)

test("late bystander cars with a reused server ID keep separate restore receipts", function()
  local env = bootClient({ engineFakes = true })
  local ids, unregistered = { [env.veh.id] = 8 }, {}
  MPVehicleGE.getVehicleByGameID = function(id)
    if unregistered[id] then return end
    return { serverVehicleString = "1-" .. tostring(ids[id] or id) }
  end
  env.fire("cnr_parkBystanderCars", { on = true })
  assertEq(env.objects[env.veh.id], nil)
  local late = env.cars(1)[1]
  late.model, ids[late.id] = "cargotrailer", 8
  env.tick(1.2)
  assertEq(env.objects[late.id], nil)

  local spawnVehicle = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function(model, opts)
    local car = spawnVehicle(model, opts)
    env.ownCars[car.id] = true
    if #env.spawned == 1 then unregistered[car.id] = true end
    return car
  end
  frameFault(env)
  env.tick(0.1)
  local function receipt(slot, restoredVid)
    local request = assert(env.lastSent("cnr_restorePersonal"))
    env.fire("cnr_restorePersonalReady", {
      slot = slot, vid = 8, parkedSession = request.parkedSession, restoredVid = restoredVid,
    })
  end
  assertEq(env.lastSent("cnr_restorePersonal").slot, 1)
  receipt(1)
  env.tick(0.7)
  assertEq(#env.spawned, 1)
  receipt(1)
  local first = env.spawned[1].veh.id
  unregistered[first] = nil
  env.tick(0.6)
  assertEq(env.lastSent("cnr_restorePersonal").slot, 1)
  assertEq(env.lastSent("cnr_restorePersonal").restoredVid, first)
  receipt(1, first)
  env.tick(0.1)
  assertEq(env.lastSent("cnr_restorePersonal").slot, 2)
  assertEq(env.lastSent("cnr_restorePersonal").vid, 8)
  env.spawned[1].veh:delete()
  receipt(1)
  env.tick(0.7)
  assertEq(#env.spawned, 1)
  assertEq(env.lastSent("cnr_restorePersonal").slot, 2, "the completed first slot cannot stall the second")
  receipt(2)
  env.tick(0.7)
  assertEq(#env.spawned, 2)
  receipt(2, env.spawned[2].veh.id)
  env.tick(1)
  assertEq(#env.spawned, 2)
  assertEq(env.spawned[1].model, "pickup")
  assertEq(env.spawned[2].model, "cargotrailer")
end)

test("a delayed recovered-round deletion notice ignores the same handle with a new spawn cache", function()
  local env = bootClient({ engineFakes = true })
  local car = env.veh
  core_vehicles.vehsCouplerCache[car.id] = {}
  setup(env)
  frameFault(env)
  assertEq(env.objects[car.id], nil)
  env.objects[car.id] = car
  core_vehicles.vehsCouplerCache[car.id] = {}
  local gone = 0
  env.manager.world.vehicleGone = function() gone = gone + 1 end
  env.engineHook("onVehicleDestroyed", car.id)
  assertEq(gone, 0)
  assertEq(env.objects[car.id], car)
end)
