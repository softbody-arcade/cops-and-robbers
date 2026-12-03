dofile("tests/client_stubs.lua")

local function attach(env, active, spectating)
  env.manager.game.attach({
    active = function() return active end,
    spectating = function() return spectating end,
  })
end

local function syncCommand(command)
  return command:find("cnrLightSync", 1, true) ~= nil
end

test("the light sync order is own car, the passed cars, then traffic", function()
  local env = bootClient()
  local manager = env.manager
  local participating = true
  manager.game.attach({
    active = function() return participating end,
    spectating = function() return not participating end,
  })
  manager.traffic.start(1, false, 0)
  local traffic = manager.traffic.objects()
  assertEq(#traffic, 1)
  local extra = manager.cars.spawn("pickup", {}, "disposable")

  local order = {}
  local function record(label)
    return function(_, command)
      if syncCommand(command) then order[#order + 1] = label end
    end
  end
  env.veh.queueLuaCommand = record("own")
  extra.queueLuaCommand = record("extra")
  traffic[1].queueLuaCommand = record("traffic")

  assertEq(type(manager.lights), "table", "manager exposes light steps")
  manager.game.setClock(5)
  manager.lights.syncStep({ { obj = extra } })
  assertEq(table.concat(order, ","), "own,extra,traffic")

  participating, order = false, {}
  manager.game.setClock(10)
  manager.lights.syncStep({ { obj = extra } })
  assertEq(table.concat(order, ","), "extra,traffic")
end)

test("lights reset clears the sync timestamps", function()
  local env = bootClient()
  local manager = env.manager
  attach(env, true, false)
  assertEq(type(manager.lights), "table", "manager exposes light steps")
  manager.game.setClock(60)
  manager.lights.syncStep({})
  local first = env.veh.commands[#env.veh.commands]
  assert(first:find("cnrLightSync = 1", 1, true))

  attach(env, true, false)
  local before = #env.veh.commands
  manager.game.setClock(4)
  manager.lights.syncStep({})
  assertEq(#env.veh.commands, before)
  manager.game.setClock(5)
  manager.lights.syncStep({})
  assertEq(#env.veh.commands, before + 1)
  assertEq(env.veh.commands[before + 1], first)
end)

test("light sync skips a captured AI car after in-place replacement", function()
  local env = bootClient()
  attach(env, true, false)
  local ai = require("copsAndRobbers/ai")
  ai.setup({ model = "pickup", ai = { { id = -1, role = "cop" } } })
  local snapshot = ai.objects()
  local car = assert(snapshot[1]).obj
  env.manager.game.setClock(5)
  env.manager.lights.syncStep(snapshot)
  assert(syncCommand(car.commands[#car.commands]))
  env.engineHook("onBeforeVehicleReplaced", car.id)
  local before = #car.commands
  env.manager.game.setClock(10)
  env.manager.lights.syncStep(snapshot)
  assertEq(#car.commands, before)
end)

test("lights forgets the round on leave and clears the headlight timestamp on attach", function()
  local env = bootClient()
  local manager = env.manager
  attach(env, true, false)
  local function checkHeadlights(at)
    manager.game.setClock(at)
    manager.lights.headlightStep()
  end
  local function lastCommand()
    return env.veh.commands[#env.veh.commands] or ""
  end

  env.sky.state.time = 0.5
  manager.lights.startRound()
  checkHeadlights(60)
  assert(lastCommand():find("electrics.setLightsState(1)", 1, true))
  local before = #env.veh.commands

  env.serverLeave()
  env.sky.state.time = 0
  checkHeadlights(61)
  assertEq(#env.veh.commands, before)

  attach(env, true, false)
  env.sky.state.time = 0
  manager.lights.startRound()
  checkHeadlights(1)
  assertEq(#env.veh.commands, before)
  env.sky.state.time = 0.5
  checkHeadlights(2)
  assertEq(#env.veh.commands, before + 1)
  assert(lastCommand():find("electrics.setLightsState(1)", 1, true))
  env.sky.state.time = 0
  checkHeadlights(3)
  assertEq(lastCommand(), "electrics.setLightsState(0)")
  checkHeadlights(4)
  assertEq(#env.veh.commands, before + 2)
end)

test("the game defers collecting AI cars until light sync is due", function()
  local env = bootClient()
  local ai = require("copsAndRobbers/ai")
  local step = env.manager.lights.syncStep
  local called = false
  env.manager.lights.syncStep = function(extraCars)
    assertEq(extraCars, ai.objects)
    called = true
    return step(extraCars)
  end
  env.tick(0.1)
  assertEq(called, true)

  attach(env, true, false)
  local reads = 0
  local function cars()
    reads = reads + 1
    return {}
  end
  env.manager.game.setClock(4)
  step(cars)
  assertEq(reads, 0)
  env.manager.game.setClock(5)
  step(cars)
  step(cars)
  assertEq(reads, 1)
end)

local function roundHeadlights(enabled)
  local env = bootClient()
  attach(env, true, false)
  local lights = require("arcade/lights")
  local prefs = require("arcade/prefs")
  prefs.set("headlights", enabled)
  lights.startRound()
  local clock = 0
  return function(on, dark, placed)
    prefs.set("headlights", on)
    env.sky.state.time = dark and 0.5 or 0
    if placed then lights.placed() end
    clock = clock + 1
    env.manager.game.setClock(clock)
    local before = #env.veh.commands
    lights.headlightStep()
    if #env.veh.commands == before then return nil end
    assertEq(#env.veh.commands, before + 1)
    local state = env.veh.commands[before + 1]:match("electrics%.setLightsState%((%d)%)")
    assert(state == "1" or state == "0", "expected a headlight command")
    return state == "1" and "on" or "off"
  end
end

test("placing a car in the dark switches the lights on once", function()
  local step = roundHeadlights(true)
  assertEq(step(true, true, true), "on")
  assertEq(step(true, true, false), nil)
  assertEq(step(true, true, false), nil)
end)

test("sunset turns on, sunrise turns off, once each", function()
  local step = roundHeadlights(true)
  assertEq(step(true, false, true), nil)
  assertEq(step(true, true, false), "on")
  assertEq(step(true, false, false), "off")
  assertEq(step(true, false, false), nil)
end)

test("switching on in prep applies now, switching off leaves the lights", function()
  local step = roundHeadlights(false)
  assertEq(step(false, true, true), nil)
  assertEq(step(true, true, false), "on")
  assertEq(step(false, true, false), nil)
  assertEq(step(false, false, false), nil)
end)

test("the switch off never sends anything", function()
  local step = roundHeadlights(false)
  for _, dark in ipairs({ true, false, true }) do assertEq(step(false, dark, true), nil) end
end)

test("a fresh state with no placement lights in the dark and leaves the day alone", function()
  assertEq(roundHeadlights(true)(true, true, false), "on")
  assertEq(roundHeadlights(true)(true, false, false), nil)
end)
