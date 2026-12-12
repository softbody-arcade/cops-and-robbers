dofile("tests/client_trace.lua")

local SETUP = { role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", runnerPos = { x = 0, y = 0, z = 0 } }

local function copy(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

local function startCop(env)
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
end

local MODES_FILE = "/settings/cnr_vehicle_modes.json"

local function hasCommand(env, text, from)
  for i = from or 1, #env.veh.commands do
    if env.veh.commands[i]:find(text, 1, true) then return true end
  end
  return false
end

local function noteModes(env, data)
  local cars = env.manager.cars
  arcade.vehicleModes(data, cars.roundCar(), cars.roundPlacement())
end

test("your traction control and drive mode are noted during a round, not right after a new car", function()
  local env = bootClient()
  startCop(env)
  local mark = #env.veh.commands + 1
  env.tick(1)
  assertEq(hasCommand(env, "arcade.vehicleModes", mark), false)
  env.tick(4)
  assertEq(hasCommand(env, "arcade.vehicleModes", mark), true)
end)

test("noted modes are saved and put back on the next car", function()
  local env = bootClient()
  startCop(env)
  noteModes(env, { controller = { escConfigKey = "off", driveModesActiveMode = "sport" }, powertrain = { rearDiffMode = "locked" } })
  assertEq(env.written[MODES_FILE].byModel.pickup.controller.escConfigKey, "off")
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local mark = #env.veh.commands + 1
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  assertEq(hasCommand(env, "setState", mark), true)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, '"sport"', mark), true)
  assertEq(hasCommand(env, '"locked"', mark), true)
end)

test("doors, bonnet and boot are never carried over to the next car", function()
  local env = bootClient()
  startCop(env)
  noteModes(env, { controller = { escMode = "off", doorFL_coupler_groupState = "detached", hood_latch_groupState = "broken" } })
  local saved = env.written[MODES_FILE].byModel.pickup.controller
  assertEq(saved.escMode, "off"); assertEq(saved.doorFL_coupler_groupState, nil); assertEq(saved.hood_latch_groupState, nil)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local mark = #env.veh.commands + 1
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "groupState", mark), false)
end)

test("only driver settings are carried over, never physical state", function()
  local env = bootClient()
  startCop(env)
  noteModes(env, {
    controller = {
      escConfigKey = "off", driveModesActiveMode = "sport", controlModes_modeIndex = 2, grb_bhv = "arcade", grb_mde = "S",
      axleLiftMode = "up", liftAxleControl_mode = "auto", compressionBrakeCoef = 0.5, compressionBrakeLevelIndex = 2,
      retarder_settingIndex = 1, pumpBrake_hillAssistCoef = 0.3, twoStep_enabled = true, twoStep_rpm = 4000,
      antilag_mode = "on", autoLevel_front_targetLength = 0.2, lightbar_modeIndex = 1,
      frzn = true, grb_idx = 4, postCrashBrake_state = "braking", postCrashBrake_crashCounter = 3, transbrakeActive = true,
      jato_fuel = 10, jato_fuelCoef = 1, nitrousPurgeTimeRemaining = 2, hydraulicSuspension_FL_currentPosition = 0.4,
      tirePressureControlActivePressureChange = -1, tirePressureControlFLPressure = 20, doorFL_coupler_groupState = "detached",
    },
    powertrain = { rearDiffMode = "locked", rangeboxMode = "low", pump_accumulatorOilVolume = 3 },
  })
  local saved = env.written[MODES_FILE].byModel.pickup
  for _, k in ipairs({ "escConfigKey", "driveModesActiveMode", "controlModes_modeIndex", "grb_bhv", "grb_mde", "axleLiftMode",
    "liftAxleControl_mode", "compressionBrakeCoef", "compressionBrakeLevelIndex", "retarder_settingIndex", "pumpBrake_hillAssistCoef",
    "twoStep_enabled", "twoStep_rpm", "antilag_mode", "autoLevel_front_targetLength", "lightbar_modeIndex" }) do
    assertEq(saved.controller[k] ~= nil, true, k)
  end
  for _, k in ipairs({ "frzn", "grb_idx", "postCrashBrake_state", "postCrashBrake_crashCounter", "transbrakeActive", "jato_fuel",
    "jato_fuelCoef", "nitrousPurgeTimeRemaining", "hydraulicSuspension_FL_currentPosition", "tirePressureControlActivePressureChange",
    "tirePressureControlFLPressure", "doorFL_coupler_groupState" }) do
    assertEq(saved.controller[k], nil, k)
  end
  assertEq(saved.powertrain.rearDiffMode, "locked"); assertEq(saved.powertrain.rangeboxMode, "low")
  assertEq(saved.powertrain.pump_accumulatorOilVolume, nil)
end)

test("a frozen state in the saved file never freezes the next car", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escConfigKey = "off", frzn = true } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "frzn", mark), false)
end)

test("door states already in the saved file are not put back", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escMode = "off", doorRL_coupler_groupState = "detached" } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "groupState", mark), false)
end)

test("saved modes from an earlier session are used", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escMode = "off" } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
end)

test("a player reports the round car once BeamMP assigns its late server ID", function()
  local env = bootClient()
  local setup = copy(SETUP)
  local ready = false
  MPVehicleGE.getVehicleByGameID = function(id)
    if ready then return { serverVehicleString = "1-" .. id } end
  end
  env.fire("cnr_roundSetup", setup)
  env.tick(8)
  assertEq(env.lastSent("cnr_myVehicle"), nil)
  local roundCar = env.veh
  env.veh = env.addObject(301, vec3(0, 0, 0))
  ready = true
  env.tick(0.25)
  local report = env.lastSent("cnr_myVehicle")
  assertEq(report and report.vid, roundCar:getID())
  assertEq(env.teleported, 1)
  env.tick(1)
  assertEq(env.teleported, 1)
end)

test("prep freezes the local round car and GO releases it while BeamMP registration is pending", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.role = "runner"
  MPVehicleGE.getVehicleByGameID = function() return nil end
  env.fire("cnr_roundSetup", setup)
  MPVehicleGE.isOwn = function() return false end
  env.tick(1)
  local function freezes(value)
    local count = 0
    for _, command in ipairs(env.veh.commands) do
      if command == "controller.setFreeze(" .. value .. ")" then count = count + 1 end
    end
    return count
  end
  assertEq(freezes(1) > 0, true)
  local initial = freezes(1)
  env.tick(7)
  assertEq(freezes(1) > initial, true)
  initial = freezes(1)
  env.fire("cnr_runnerGo", { headStartSeconds = 5 })
  env.tick(1)
  assertEq(freezes(0), 1); assertEq(freezes(1), initial)
  MPVehicleGE.getVehicleByGameID = function() return { serverVehicleString = "1-3" } end
  env.tick(1)
  assertEq(env.lastSent("cnr_myVehicle").vid, 3)
  assertEq(freezes(1), initial)
end)

test("a destroyed round car is replaced by the next round car", function()
  local env = bootClient()
  startCop(env)
  env.veh:delete()
  env.engineHook("onVehicleDestroyed", 100)
  local replacement = env.addObject(140, vec3(3, 4, 0))
  local spare = env.addObject(141, vec3(5, 8, 0))
  env.ownCars = {[140] = true, [141] = true}
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], spare)
  env.fire("cnr_roundCars", {keys = {"1-7"}})
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], spare)
  env.mpVehicles["1-7"] = {gameVehicleID = 140}
  MPVehicleGE.isOwn = function(id) return env.ownCars[id] end
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], nil)
end)

local function toolsFor(env)
  return assert(env.manager.cars, "manager provides the cars service")
end

local function place(env, opts)
  return toolsFor(env).placeRound("pickup", {}, nil, nil, nil, env.veh, opts)
end

test("initial-grid placement teleports a replaced car and spawns a new one at its pose", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local pos, rot = vec3(10, 20, 30), quatFromDir(vec3(0, 1, 0), vec3(0, 0, 1))
  assertEq(cars.placeRound("pickup", {}, pos, rot, true, env.veh), env.veh.id)
  assertEq(#env.replaced, 1)
  assertEq(env.replaced[1].opt.pos, nil)
  assertEq(env.replaced[1].opt.rot, rot)
  assertEq(env.veh.pos, pos)
  assertEq(env.teleported, 1)
  local id = cars.placeRound("pickup", {}, pos, rot, true, nil)
  assertEq(#env.spawned, 1)
  assertEq(env.spawned[1].veh.id, id)
  assertEq(env.spawned[1].opt.pos, pos)
  assertEq(env.spawned[1].opt.rot, rot)
  env.manager.game.setClock(0.5)
  cars.placementStep()
  assertEq(env.teleported, 1)
end)

test("a round car is unfrozen and kept on leave", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local id = place(env)
  cars.freeze(true)
  cars.leave()
  assertEq(env.objects[id], env.veh)
  assertEq(env.veh.commands[#env.veh.commands], "controller.setFreeze(0)")
  assertEq(cars.roundCar(), nil)
  assertEq(cars.pending(), false)
  assertEq(cars.frozen(), false)
end)

test("cars leave undoes what it holds", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local roundId = place(env)
  local extra = cars.spawn("pickup", {}, "disposable")
  cars.scheduleCleanup()
  cars.leave()
  assertEq(cars.cleanupPending(), false)
  assertEq(env.objects[roundId], env.veh)
  assertEq(env.objects[extra.id], nil)
  assertEq(cars.roundCar(), nil)
  assertEq(cars.pending(), false)
end)

test("round end unfreezes and forgets the round car", function()
  local env = bootClient()
  local cars = toolsFor(env)
  place(env)
  cars.freeze(true)
  cars.cancelPlacement()
  cars.endRound()
  assertEq(env.veh.commands[#env.veh.commands], "controller.setFreeze(0)")
  assertEq(cars.roundCar(), nil)
  assertEq(cars.pending(), false)
end)

test("a practice round car is not retired with a cleanup", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  local id = place(env, { practice = true })
  env.engineHook("onVehicleDestroyed", id)
  assertEq(cars.roundCar(), nil)
  assertEq(cars.cleanupPending(), false)
end)

test("queue reaches a car that is no longer a round car", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local id = place(env)
  cars.endRound()
  cars.queue(id, "by id")
  cars.queue(env.veh, "by object")
  assertEq(env.veh.commands[1], "by id")
  assertEq(env.veh.commands[2], "by object")
  env.veh:delete()
  cars.queue(id, "gone")
  cars.queue(env.veh, "gone")
  assertEq(#env.veh.commands, 2)
end)

test("a teleport accounts for its own callback and corrects the next native reset", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  local pos, rot = vec3(10, 20, 30), quatFromDir(vec3(0, 1, 0), vec3(0, 0, 1))
  place(env)
  cars.cancelPlacement()
  cars.teleport(env.veh, pos, rot)
  env.veh.pos = vec3(500, 500, 0)
  cars.ownCarStep()
  env.engineHook("onVehicleResetted", env.veh.id)
  env.engineHook("onSetClusterPosRelRot", env.veh.id, 0)
  assertEq(env.teleported, 1)
  env.engineHook("onVehicleResetted", env.veh.id)
  env.manager.onUpdate(0, 0)
  assertEq(env.teleported, 2)
  assertEq(env.veh.pos, pos)
end)

test("a clustered placement completion does not provoke a correction during preparation", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  local pos, rot = vec3(10, 20, 30), quatFromDir(vec3(0, 1, 0), vec3(0, 0, 1))
  assertEq(cars.placeRound("pickup", {}, pos, rot, false, env.veh), env.veh.id)
  env.manager.game.setClock(1)
  cars.placementStep()
  assertEq(cars.pending(), false)
  assertEq(env.teleported, 1)
  env.engineHook("onVehicleResetted", env.veh.id)
  env.engineHook("onSetClusterPosRelRot", env.veh.id, 0)
  env.manager.onUpdate(0, 0)
  assertEq(env.teleported, 1, "the native placement echo needs no second teleport")
end)

test("arcade.vehicleModes changes nothing without hooks", function()
  local env = bootClient()
  place(env)
  env.manager.game.detach()
  noteModes(env, { controller = { escMode = "off" } })
  assertEq(env.written[MODES_FILE], nil)
end)

test("vehicle modes are captured and restored per model", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  place(env)
  noteModes(env, { controller = { escMode = "off" } })
  cars.placeRound("fullsize", {}, nil, nil, nil, env.veh)
  noteModes(env, { controller = { escMode = "sport" } })
  place(env)
  env.manager.game.setClock(0.5)
  cars.placementStep()
  assertEq(env.written[MODES_FILE].byModel.fullsize.controller.escMode, "sport")
  assertEq(env.written[MODES_FILE].byModel.pickup.controller.escMode, "off")
  assertEq(hasCommand(env, '"off"'), true)
  assertEq(hasCommand(env, '"sport"'), false)
end)

local function assertEvent(event, kind, id, vid)
  assertEq(event.kind, kind)
  assertEq(event.id, id)
  assertEq(event.vid, vid)
end

test("placement reports placed and registered in one call when the server id is already known", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local id = place(env)
  assertEq(cars.pending(), true)
  assertEq(cars.placing(), true)
  assertEq(#cars.placementStep(), 0)
  env.manager.game.setClock(0.5)
  local events = cars.placementStep()
  assertEq(#events, 2)
  assertEvent(events[1], "placed", id)
  assertEvent(events[2], "registered", id, id)
  assertEq(cars.pending(), false)
end)

test("placement reports registered on a later call when the server id arrives late", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local id = place(env)
  local lookup = MPVehicleGE.getVehicleByGameID
  MPVehicleGE.getVehicleByGameID = function() end
  env.manager.game.setClock(0.5)
  local events = cars.placementStep()
  assertEq(#events, 1)
  assertEvent(events[1], "placed", id)
  assertEq(cars.pending(), true)
  assertEq(cars.placing(), false)
  MPVehicleGE.getVehicleByGameID = lookup
  events = cars.placementStep()
  assertEq(#events, 1)
  assertEvent(events[1], "registered", id, id)
end)

test("placement reports missing when the car disappears", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local id = place(env)
  env.veh:delete()
  env.manager.game.setClock(0.5)
  local events = cars.placementStep()
  assertEq(#events, 1)
  assertEvent(events[1], "missing", id)
  assertEq(cars.roundCar(), nil)
  assertEq(cars.pending(), false)
end)

test("a changed own round-car key clears the retired record", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  local id = place(env)
  env.mpVehicles["1-1"] = { gameVehicleID = id }
  env.fire("cnr_roundCars", { keys = { "1-1" } })
  env.engineHook("onVehicleDestroyed", id)
  assertEq(cars.adoptReplacement(), nil)
  env.fire("cnr_roundCars", { keys = { "1-2" } })
  env.fire("cnr_roundCars", { keys = { "1-1" } })
  assertEq(cars.adoptReplacement(), id)
end)

test("cars reset also clears its timestamps", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  env.manager.game.setClock(10)
  place(env)
  cars.teleport(env.veh, env.veh.pos, {})
  cars.cancelPlacement()
  cars.freeze(true)
  cars.ownCarStep()
  cars.modesStep()
  place(env)
  env.manager.game.setClock(10.5)
  cars.placementStep()
  cars.reset()
  env.manager.game.setClock(3)
  place(env)
  cars.cancelPlacement()
  cars.freeze(true)
  local before = #env.veh.commands
  cars.ownCarStep()
  cars.modesStep()
  assertEq(#env.veh.commands, before + 2)
  env.engineHook("onVehicleResetted", env.veh.id)
  env.manager.onUpdate(0, 0)
  assertEq(env.teleported, 2)
end)

test("cars leave and reset are idle when nothing is held", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local cars = toolsFor(env)
    local before = #lines
    cars.leave()
    cars.reset()
    assertEq(#lines, before)
  end })
end)

test("cars leave is idle after the game's normal cleanup", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    startCop(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    local before = #lines
    toolsFor(env).leave()
    assertEq(#lines, before)
  end })
end)

test("the modes request names the vehicle's own id and its placement", function()
  local env = bootClient()
  startCop(env)
  local mark = #env.veh.commands + 1
  env.tick(4)
  local placement = env.manager.cars.roundPlacement()
  assertEq(type(placement), "number")
  assertEq(hasCommand(env, "arcade.vehicleModes(' .. serialize(s) .. ', ' .. obj:getId() .. ', " .. placement .. ") end')", mark), true)
end)

test("a modes reply counts only for the car and placement it was requested from", function()
  local env = bootClient()
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  assertEq(cars.roundPlacement(), nil)
  place(env)
  local id, first = cars.roundCar(), cars.roundPlacement()
  assertEq(type(first), "number")
  cars.placeRound("fullsize", {}, nil, nil, nil, env.veh)
  local second = cars.roundPlacement()
  assertEq(cars.roundCar(), id)
  assert(second ~= first, "every placement gets its own number")
  arcade.vehicleModes({ controller = { escMode = "off" } }, id, first)
  arcade.vehicleModes({ controller = { escMode = "off" } }, id + 1, second)
  arcade.vehicleModes({ controller = { escMode = "off" } }, tostring(id), second)
  arcade.vehicleModes({ controller = { escMode = "off" } })
  assertEq(env.written[MODES_FILE], nil)
  arcade.vehicleModes({ controller = { escMode = "sport" } }, id, second)
  assertEq(env.written[MODES_FILE].byModel.fullsize.controller.escMode, "sport")
  assertEq(env.written[MODES_FILE].byModel.pickup, nil)
  cars.endRound()
  assertEq(cars.roundPlacement(), nil)
  place(env)
  assert(cars.roundPlacement() ~= second, "a new round's car gets a new placement number")
  arcade.vehicleModes({ controller = { escMode = "comfort" } }, id, second)
  assertEq(env.written[MODES_FILE].byModel.pickup, nil)
end)

test("an in-place replacement accepts only modes requested after replacement", function()
  local env = bootClient()
  startCop(env)
  local cars = env.manager.cars
  local id = cars.roundCar()
  local function capture()
    local mark = #env.veh.commands + 1
    env.tick(4)
    for i = mark, #env.veh.commands do
      local token = env.veh.commands[i]:match("arcade%.vehicleModes.-obj:getId%(%) %.%. ', (%d+)%)")
      if token then return tonumber(token) end
    end
    error("no mode capture requested")
  end
  local old = capture()
  env.engineHook("onBeforeVehicleReplaced", id)
  env.veh.model = "etk800"
  env.engineHook("onVehicleSpawned", id)
  arcade.vehicleModes({ controller = { escMode = "sport" } }, id, old)
  assertEq(env.written[MODES_FILE], nil, "old capture wrote to the modes file")
  arcade.vehicleModes({ controller = { escMode = "comfort" } }, id, capture())
  assertEq(env.written[MODES_FILE].byModel.etk800.controller.escMode, "comfort")
end)

test("a modes reply from before a manager reload does not count for the next car", function()
  local env = bootClient()
  startCop(env)
  local id, before = arcade.cars.roundCar(), arcade.cars.roundPlacement()
  assertEq(type(before), "number")
  env.unload("arcade")
  extensions.load("arcade")
  local setup = copy(SETUP)
  setup.model, setup.config = "fullsize", "vehicles/fullsize/base.pc"
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  local after = arcade.cars.roundPlacement()
  assertEq(arcade.cars.roundCar(), id)
  assertEq(type(after), "number")
  assert(after ~= before, "a reloaded manager does not reuse placement " .. tostring(before))
  arcade.vehicleModes({ controller = { escMode = "off" } }, id, before)
  assertEq(env.written[MODES_FILE], nil)
  arcade.vehicleModes({ controller = { escMode = "sport" } }, id, after)
  assertEq(env.written[MODES_FILE].byModel.fullsize.controller.escMode, "sport")
  assertEq(env.written[MODES_FILE].byModel.pickup, nil)
end)

test("a newly started client does not reuse a placement number either", function()
  local env = bootClient()
  startCop(env)
  local id, before = arcade.cars.roundCar(), arcade.cars.roundPlacement()
  env = bootClient()
  startCop(env)
  assertEq(arcade.cars.roundCar(), id)
  assert(arcade.cars.roundPlacement() ~= before, "a new manager does not reuse placement " .. tostring(before))
  arcade.vehicleModes({ controller = { escMode = "off" } }, id, before)
  assertEq(env.written[MODES_FILE], nil)
end)

test("modes are requested only from the registered round car", function()
  local env = bootClient()
  startCop(env)
  env.tick(4)
  local cars = env.manager.cars
  assertEq(hasCommand(env, "arcade.vehicleModes"), true)
  cars.retire(cars.roundCar(), true)
  assertEq(cars.roundCar(), nil)
  local mark = #env.veh.commands + 1
  env.tick(8)
  assertEq(hasCommand(env, "arcade.vehicleModes", mark), false)
end)

test("vehicle modes can be kept in another file and switched back", function()
  local other = "/settings/other_modes.json"
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escMode = "off" } } } } } })
  local cars = toolsFor(env)
  env.manager.game.attach({ active = function() return true end })
  assertEq(cars.load(other), other)
  place(env)
  env.manager.game.setClock(0.5)
  cars.placementStep()
  assertEq(hasCommand(env, '"off"'), false)
  noteModes(env, { controller = { escMode = "sport" } })
  assertEq(env.written[other].byModel.pickup.controller.escMode, "sport")
  assertEq(env.written[MODES_FILE], nil)
  assertEq(cars.load(), MODES_FILE)
  local mark = #env.veh.commands + 1
  place(env)
  env.manager.game.setClock(1)
  cars.placementStep()
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, '"sport"', mark), false)
  noteModes(env, { controller = { escMode = "comfort" } })
  assertEq(env.written[MODES_FILE].byModel.pickup.controller.escMode, "comfort")
  assertEq(env.written[other].byModel.pickup.controller.escMode, "sport")
end)

test("arcade.cars and arcade/cars are different modules", function()
  local server = require("arcade.cars")
  local client = require("arcade/cars")
  assert(server ~= client)
  assertEq(debug.getinfo(server.new, "S").source, "@server/CopsAndRobbers/arcade/cars.lua")
  assertEq(debug.getinfo(client.placeRound, "S").source, "@client/lua/ge/extensions/arcade/cars.lua")
end)

local function spawnPracticeCar()
  local ai = require("copsAndRobbers/ai")
  ai.setup({ model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } })
  return assert(ai.objects()[1]).obj
end

test("replacing an AI car in place retires it from driving and cleanup", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local car = spawnPracticeCar()
  ai.lightsOn(true)
  assert(#car.commands > 0)
  env.engineHook("onBeforeVehicleReplaced", car.id)
  car.model = "etk800"
  env.engineHook("onVehicleSpawned", car.id)
  local before = #car.commands
  ai.releaseCops(env.veh.id)
  ai.lightsOn(true)
  ai.tick(1)
  ai.remove()
  assertEq(#car.commands, before)
  assertEq(getObjectByID(car.id), car)
end)

test("AI cleanup rechecks disposable ownership after queueing the disable command", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local car = spawnPracticeCar()
  function car:queueLuaCommand(cmd)
    assertEq(cmd, 'ai.setMode("disabled")')
    env.engineHook("onBeforeVehicleReplaced", self.id)
    self.model = "etk800"
  end
  ai.remove()
  assertEq(car.model, "etk800")
  assertEq(getObjectByID(car.id), car)
end)

test("a replacement during an AI light command cancels the rest of that car's commands", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local car = spawnPracticeCar()
  local received = {}
  function car:queueLuaCommand(cmd)
    received[#received + 1] = cmd
    env.engineHook("onBeforeVehicleReplaced", self.id)
    env.engineHook("onVehicleDestroyed", self.id)
    self.model = "etk800"
  end
  ai.lightsOn(true)
  assertEq(table.concat(received, ","), "electrics.set_lightbar_signal(1)")
end)

test("a detached AI record cannot reclaim the same handle under a new disposable registration", function()
  local env = bootClient()
  local ai, cars = require("copsAndRobbers/ai"), env.manager.cars
  local car = spawnPracticeCar()
  local old = ai.detach()
  env.engineHook("onBeforeVehicleReplaced", car.id)
  core_vehicles.spawnNewVehicle = function() return car end
  cars.spawn("etk800", {}, "disposable")
  local commands = #car.commands
  ai.removeCars(old)
  assertEq(#car.commands, commands)
  assertEq(getObjectByID(car.id), car)
  assert(cars.isDisposable(car))
  cars.leave()
  assertEq(getObjectByID(car.id), nil)
end)

test("a reused ID is neither driven nor rebuilt as the old AI car", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local car = spawnPracticeCar()
  local replacement = env.addObject(car.id)
  ai.releaseCops(env.veh.id)
  ai.lightsOn(true)
  assertEq(#ai.tick(1), 0)
  ai.rebuild("pickup", {})
  assertEq(#replacement.commands, 0)
  assertEq(getObjectByID(car.id), replacement)
  assertEq(ai.nameOf(car.id), nil)
  assertEq(#ai.objects(), 0)
end)

test("AI removal keeps a newer disposable car that takes the ID during disable", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local car = spawnPracticeCar()
  local replacement
  function car:queueLuaCommand(cmd)
    assertEq(cmd, 'ai.setMode("disabled")')
    env.nextId = self.id - 1
    replacement = env.manager.cars.spawn("pickup", { autoEnterVehicle = false }, "disposable")
  end
  ai.remove()
  assert(replacement and replacement.id == car.id)
  assertEq(getObjectByID(car.id), replacement)
  assertEq(env.manager.cars.isDisposable(replacement), true)
end)

for _, delayed in ipairs({ false, true }) do
  test("AI practice cars are deleted by the manager's leave when the game's cleanup throws (delayed callback: " .. tostring(delayed) .. ")", function()
    local env = bootClient()
    local cars = toolsFor(env)
    local car = spawnPracticeCar()
    local deletions, callbacks = 0, 0
    local delete = car.delete
    car.delete = function(self)
      deletions = deletions + 1
      if deletions == 1 then error("injected game cleanup failure", 0) end
      delete(self)
      if not delayed then env.engineHook("onVehicleDestroyed", self.id) end
    end
    local hooks = require("arcade/game")
    local original = hooks.call
    hooks.call = function(name, ...)
      if name == "vehicleDestroyed" then callbacks = callbacks + 1 end
      return original(name, ...)
    end
    env.engineHook("onClientEndMission")
    assertEq(deletions, 2)
    assertEq(env.objects[car.id], nil)
    assertEq(cars.cleanupPending(), false)
    if delayed then env.engineHook("onVehicleDestroyed", car.id) end
    assertEq(callbacks, 0)
    local replacement = env.addObject(car.id)
    replacement:delete()
    env.engineHook("onVehicleDestroyed", replacement.id)
    assertEq(callbacks, 1)
  end)
end

test("a disposable record is dropped when its car is destroyed", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local car = cars.spawn("pickup", {}, "disposable")
  car:delete()
  env.engineHook("onVehicleDestroyed", car.id)
  local replacement = env.addObject(car.id)
  cars.leave()
  assertEq(env.objects[car.id], replacement)
end)

test("a disposable record is dropped when its car is replaced in place", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local car = cars.spawn("pickup", {}, "disposable")
  env.engineHook("onBeforeVehicleReplaced", car.id)
  car.model = "etk800"
  cars.leave()
  assertEq(env.objects[car.id], car)
end)

test("parking, extra-car removal and game-requested deletes reach the destroyed hook", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local spectate = env.manager.spectate
  local destroyed = {}
  env.manager.game.attach({ vehicleDestroyed = function(id) destroyed[#destroyed + 1] = id end })
  local extra = env.addObject(120)
  local disposable = cars.spawn("pickup", {}, "disposable")
  env.ownCars = { [extra.id] = true }
  for _, car in ipairs({env.veh, extra, disposable}) do
    local delete = car.delete
    car.delete = function(self)
      delete(self)
      env.engineHook("onVehicleDestroyed", self.id)
    end
  end
  spectate.removeExtras(env.veh.id)
  spectate.park()
  cars.delete(disposable.id)
  assertEq(table.concat(destroyed, ","), "120,100," .. disposable.id)
end)

test("failed disposable deletion keeps the car for retry and other cars are cleaned up", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local first = cars.spawn("pickup", {}, "disposable")
  local other = cars.spawn("pickup", {}, "disposable")
  local delete = first.delete
  first.delete = function() error("engine refused deletion", 0) end
  cars.leave()
  assertEq(env.objects[other.id], nil)
  assertEq(cars.isDisposable(first), true)
  first.delete = delete
  cars.reset()
  assertEq(env.objects[first.id], nil)
end)

test("a disposable car survives a failed ownership check for the next cleanup", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local car = cars.spawn("pickup", {}, "disposable")
  local lookup = getObjectByID
  getObjectByID = function(id)
    if id == car.id then error("temporary lookup failure") end
    return lookup(id)
  end
  cars.leave()
  getObjectByID = lookup
  assertEq(lookup(car.id), car)
  cars.reset()
  assertEq(lookup(car.id), nil, "reset should retry ownership and delete the car")
end)

test("a failed round thaw cannot block disposable car deletion", function()
  local env = bootClient()
  startCop(env)
  local cars = toolsFor(env)
  local other = cars.spawn("pickup", {}, "disposable")
  assertEq(cars.frozen(), true)
  local queue = env.veh.queueLuaCommand
  function env.veh:queueLuaCommand(command)
    if command == "controller.setFreeze(0)" then error("engine refused thaw", 0) end
    queue(self, command)
  end
  env.serverLeave()
  assertEq(env.objects[other.id], nil)
  assertEq(env.objects[env.veh.id], env.veh)
  env.veh.queueLuaCommand = queue
  local mark = #env.veh.commands + 1
  cars.reset()
  assertEq(hasCommand(env, "controller.setFreeze(0)", mark), true)
end)

test("server leave retries a game-requested deletion that leaves the car in place", function()
  local env = bootClient()
  local car = spawnPracticeCar()
  local delete = car.delete
  local calls = 0
  function car:delete()
    calls = calls + 1
    if calls == 2 then delete(self) end
  end
  env.serverLeave()
  assertEq(env.objects[car.id], nil)
  assertEq(calls, 2)
end)

test("a game-requested retry skips a different car at the disposable car's ID", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local car = cars.spawn("pickup", {}, "disposable")
  function car:delete() end
  cars.delete(car.id)
  local replacement = env.addObject(car.id)
  cars.delete(car.id)
  assertEq(env.objects[car.id], replacement)
end)

test("manager cleanup retries a deletion that leaves the disposable car in place", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local car = cars.spawn("pickup", {}, "disposable")
  local delete = car.delete
  function car:delete() end
  cars.leave()
  assertEq(cars.isDisposable(car), true)
  car.delete = delete
  cars.reset()
  assertEq(env.objects[car.id], nil)
end)

local function spawnAtId(env, cars, id, lifetime)
  local spawn = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function() return env.addObject(id) end
  local car = cars.spawn("pickup", {}, lifetime)
  core_vehicles.spawnNewVehicle = spawn
  return car
end

for _, scenario in ipairs({ { "game" }, { "manager" }, { "manager", "manager" } }) do
  test("delayed deletion callbacks leave a reused round car alone: " .. table.concat(scenario, ", "), function()
    local env = bootClient()
    local cars = toolsFor(env)
    local destroyed = 0
    env.manager.game.attach({ vehicleDestroyed = function() destroyed = destroyed + 1 end })
    local id = 201
    for _, source in ipairs(scenario) do
      spawnAtId(env, cars, id, "disposable")
      if source == "game" then cars.delete(id) else cars.leave() end
      assertEq(env.objects[id], nil)
    end
    local replacement = spawnAtId(env, cars, id, "round")
    for i = 1, #scenario do
      env.engineHook("onVehicleDestroyed", id)
      assertEq(cars.roundCar(), id, "delayed callback " .. i)
    end
    assertEq(destroyed, 0, "stale callbacks skipped the game")
    replacement:delete()
    env.engineHook("onVehicleDestroyed", id)
    assertEq(cars.roundCar(), nil)
    assertEq(destroyed, 1, "current destruction reached the game")
  end)
end

test("a destroy callback from before a manager reload preserves the new round car", function()
  local env = bootClient()
  local old = spawnAtId(env, env.manager.cars, 201, "disposable")
  env.unload("arcade")
  assertEq(getObjectByID(old.id), nil)
  extensions.load("arcade")
  local current = spawnAtId(env, arcade.cars, old.id, "round")
  env.engineHook("onVehicleDestroyed", old.id)
  assertEq(getObjectByID(old.id), current)
  assertEq(arcade.cars.roundCar(), current.id, "old destruction retired a live round car")
  current:delete()
  env.engineHook("onVehicleDestroyed", current.id)
  assertEq(arcade.cars.roundCar(), nil)
end)

test("a lost destroy callback from before a manager reload does not hide the new round car's destruction", function()
  local env = bootClient()
  local old = spawnAtId(env, env.manager.cars, 201, "disposable")
  env.unload("arcade")
  assertEq(getObjectByID(old.id), nil)
  extensions.load("arcade")
  local current = spawnAtId(env, arcade.cars, old.id, "round")
  current:delete()
  env.engineHook("onVehicleDestroyed", current.id)
  assertEq(arcade.cars.roundCar(), nil, "the round car's own destruction was taken for the lost callback")
end)

test("a delayed game-requested deletion reaches the game when the ID is unused", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local destroyed
  env.manager.game.attach({ vehicleDestroyed = function(id) destroyed = id end })
  local car = cars.spawn("pickup", {}, "disposable")
  cars.delete(car.id)
  assertEq(env.objects[car.id], nil)
  env.engineHook("onVehicleDestroyed", car.id)
  assertEq(destroyed, car.id)
end)

test("delayed callbacks at an unused ID keep their original deletion sources", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local destroyed = 0
  env.manager.game.attach({ vehicleDestroyed = function() destroyed = destroyed + 1 end })
  local first = cars.spawn("pickup", {}, "disposable")
  cars.delete(first.id)
  spawnAtId(env, cars, first.id, "disposable")
  cars.leave()
  assertEq(env.objects[first.id], nil)
  env.engineHook("onVehicleDestroyed", first.id)
  assertEq(destroyed, 1, "game-requested deletion reached the game")
  env.engineHook("onVehicleDestroyed", first.id)
  assertEq(destroyed, 1, "manager deletion skipped the game")
end)

test("a current synchronous game deletion reaches the game before an older delayed manager callback", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local destroyed = 0
  env.manager.game.attach({ vehicleDestroyed = function() destroyed = destroyed + 1 end })
  local first = cars.spawn("pickup", {}, "disposable")
  cars.leave()
  local second = spawnAtId(env, cars, first.id, "disposable")
  local delete = second.delete
  function second:delete()
    delete(self)
    env.engineHook("onVehicleDestroyed", self.id)
  end
  cars.delete(second.id)
  assertEq(destroyed, 1)
  env.engineHook("onVehicleDestroyed", first.id)
  assertEq(destroyed, 1)
end)

test("external destruction after a silent manager deletion failure reaches the game", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local destroyed
  env.manager.game.attach({ vehicleDestroyed = function(id) destroyed = id end })
  local car = cars.spawn("pickup", {}, "disposable")
  local delete = car.delete
  function car:delete() end
  cars.leave()
  assertEq(env.objects[car.id], car)
  delete(car)
  env.engineHook("onVehicleDestroyed", car.id)
  assertEq(destroyed, car.id)
end)

test("external destruction after a refused deletion reaches the game", function()
  local env = bootClient()
  local cars = toolsFor(env)
  local deleted
  env.manager.game.attach({ vehicleDestroyed = function(id) deleted = id end })
  local car = cars.spawn("pickup", {}, "disposable")
  local delete = car.delete
  car.delete = function() error("engine refused deletion", 0) end
  cars.leave()
  delete(car)
  env.engineHook("onVehicleDestroyed", car.id)
  assertEq(deleted, car.id)
end)
