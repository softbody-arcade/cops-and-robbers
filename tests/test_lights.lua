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
