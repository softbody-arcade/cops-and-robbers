dofile("tests/client_stubs.lua")

local GAME = "copsAndRobbers"
local CLEANUP_ERROR = "injected safety-net cleanup failure"

local function failCleanup()
  error(CLEANUP_ERROR, 0)
end

local function snapshotFunctions()
  local entries = {
    { _G, "resetGameplay" }, { spawn, "teleportToLastRoad" },
    { freeroam_bigMapMode, "teleportToPoi" }, { _G, "activeVehiclesIterator" },
  }
  for _, group in ipairs({
    { core_vehicle_partmgmt, "setNewParts", "setConfig", "setConfigOfVehicle", "setConfigPaints", "setConfigVars",
      "setPartsConfig", "setPartsTreeConfig", "resetConfig", "reset", "loadLocal" },
    { core_vehicle_colors, "setVehicleColor", "setVehiclePaint" },
    { core_vehicles, "replaceVehicle", "spawnNewVehicle", "cloneCurrent", "spawnDefault", "removeCurrent" },
  }) do
    for i = 2, #group do entries[#entries + 1] = { group[1], group[i] } end
  end
  for _, entry in ipairs(entries) do entry[3] = entry[1][entry[2]] end
  return entries
end

local function boot(hook)
  local fixture = { failures = {}, injected = 0, destroyed = {} }
  local function throw()
    fixture.injected = fixture.injected + 1
    failCleanup()
  end
  local env = bootClient({ engineFakes = true, beforeLoad = function(env)
    local addHandler = AddEventHandler
    _G.AddEventHandler = function(name, fn, source)
      if name == "cnr_roundEnd" then fixture.roundEnd = fn end
      return addHandler(name, fn, source)
    end
    _G.activeVehiclesIterator = function() return next, env.objects end
    ui_apps_minimap_vehicles.drawOtherVehicles = function()
      fixture.drawn = {}
      for id in activeVehiclesIterator() do fixture.drawn[id] = true end
    end
    fixture.draw = ui_apps_minimap_vehicles.drawOtherVehicles
    fixture.functions = snapshotFunctions()
    fixture.spawn = core_vehicles.spawnNewVehicle
    fixture.savedTime = env.sky.state.time
    fixture.savedGrip = env.sky.models.ASPHALT.cdata.staticFrictionCoefficient
    local function recordDestroyed(id)
      fixture.destroyed[#fixture.destroyed + 1] = id
    end
    local function wrapAttach(manager)
      local attach = manager.game.attach
      manager.game.attach = function(hooks)
        if hook then hooks[hook] = throw end
        local destroyed = hooks.vehicleDestroyed
        hooks.vehicleDestroyed = function(id)
          recordDestroyed(id)
          return destroyed(id)
        end
        return attach(hooks)
      end
    end
    env.extensionFiles.arcade = function()
      local manager = assert(loadfile("client/lua/ge/extensions/arcade.lua"))()
      if manager.game then wrapAttach(manager) end
      return manager
    end
    env.extensionFiles[GAME] = function()
      local game = assert(loadfile("client/lua/ge/extensions/copsAndRobbers.lua"))()
      if not arcade.game then
        local exports = { missionEnd = "onClientEndMission", serverLeave = "onBeamMPServerLeave" }
        if hook then game[assert(exports[hook])] = throw end
        local destroyed = game.onVehicleDestroyed
        game.onVehicleDestroyed = function(id)
          recordDestroyed(id)
          return destroyed(id)
        end
      end
      return game
    end
    _G.log = function(level, _, message)
      if level == "E" and message:find(CLEANUP_ERROR, 1, true) then
        fixture.logged = (fixture.logged or 0) + 1
      end
    end
  end })
  fixture.env = env
  function fixture.arm()
    local sight = require("copsAndRobbers/groundSight")
    local configure = sight.configure
    sight.configure = throw
    return function() sight.configure = configure end
  end
  function fixture.check(actual, expected, label)
    if actual ~= expected then
      fixture.failures[#fixture.failures + 1] =
        ("%s (expected %s, got %s)"):format(label, tostring(expected), tostring(actual))
    end
  end
  function fixture.finish()
    assert(#fixture.failures == 0, table.concat(fixture.failures, "; "))
  end
  return fixture
end

local function cleanup(fixture, fn)
  local ok, err = pcall(fn)
  if not ok then assertEq(err, CLEANUP_ERROR, "unexpected cleanup exception") end
  assertEq(fixture.injected, 1, "cleanup must reach the injected exception")
  assertEq((fixture.logged or 0) + (ok and 0 or 1), 1, "observed cleanup exception")
  fixture.check(ok, true, "cleanup exception contained by the lifecycle")
end

local function commandsMatching(car, fragment)
  local count = 0
  for _, command in ipairs(car.commands) do
    if command:find(fragment, 1, true) then count = count + 1 end
  end
  return count
end

local function remoteCar(env, id, key)
  local car = env.addObject(id, vec3(1000, 1000, 10))
  local data, writes = { gameVehicleID = car.id, isSpawned = true }, 0
  local entry = setmetatable({}, {
    __index = data,
    __newindex = function(_, key, value)
      if key == "hideNametag" then writes = writes + 1 end
      data[key] = value
    end,
  })
  env.mpVehicles[key] = entry
  return car, entry, function() return writes end
end

local function appCount(env)
  return #env.layouts.disk[env.layouts.name].apps
end

local function rememberLocks(fixture)
  local env = fixture.env
  fixture.groups = {}
  for name in pairs(env.actionGroups) do fixture.groups[#fixture.groups + 1] = name end
  table.sort(fixture.groups)
  assertEq(env.actionFilter.cnr_locked, true, "driving group blocked before cleanup")
  assertEq(env.actionFilter.cnr_parts, true, "parts group blocked before cleanup")
  assert(resetGameplay ~= fixture.functions[1][3], "reset override installed before cleanup")
  local wrapped = 0
  for _, entry in ipairs(fixture.functions) do
    if entry[1][entry[2]] ~= entry[3] then wrapped = wrapped + 1 end
  end
  assert(wrapped > 3, "engine edit wrappers installed before cleanup")
end

local function checkLocks(fixture)
  for _, name in ipairs(fixture.groups) do
    fixture.check(fixture.env.actionFilter[name], false, name .. " released")
  end
  for _, entry in ipairs(fixture.functions) do
    fixture.check(entry[1][entry[2]] == entry[3], true, entry[2] .. " restored")
  end
end

local function copRound(hook)
  local fixture = boot(hook)
  local env = fixture.env
  local remote, tag, tagWrites = remoteCar(env, 300, "2-0")
  local _, trafficTag, trafficWrites = remoteCar(env, 301, "2-1")
  fixture.tag, fixture.trafficTag = tag, trafficTag
  fixture.tagWrites = function() return tagWrites() + trafficWrites() end
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_roundSetup", {
    role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "running",
    sky = { time = "night", weather = "rain", driving = true }, heli = { phase = "tracking", seconds = 100, seed = 7 },
  })
  env.fire("cnr_roundCars", { keys = { "1-100", "2-0" } })
  env.fire("cnr_runnerShown", { shown = false })
  env.fire("cnr_lastSeen", { pos = { x = 120, y = 30, z = 0 } })
  env.fire("cnr_trafficStart", { count = 2 })
  env.tick(3, 0.25)
  env.fire("cnr_penalty", { seconds = 30 })
  local spare = env.cars(1)[1]
  gameplay_parking.getParkedCarsData = function() return { [spare.id] = true } end
  env.player = spare
  env.tick(2, 0.25)
  env.player = env.veh
  assertEq(env.objects[spare.id], spare, "second patched car present before cleanup")

  assert(next(env.gameTraffic), "traffic present before cleanup")
  fixture.traffic = {}
  for id in pairs(env.gameTraffic) do
    assert(env.objects[id], "traffic object present before cleanup")
    fixture.traffic[#fixture.traffic + 1] = id
  end
  table.sort(fixture.traffic)
  assertEq(tag.hideNametag, true, "runner tag hidden before cleanup")
  assertEq(trafficTag.hideNametag, true, "remote traffic tag hidden before cleanup")
  assert(ui_apps_minimap_vehicles.drawOtherVehicles ~= fixture.draw, "minimap wrapped before cleanup")
  env.drawMinimap()
  assertEq(fixture.drawn[remote.id], nil, "runner absent from the minimap before cleanup")
  fixture.remote = remote
  assert(env.route, "route drawn before cleanup")
  assert(appCount(env) > 0, "apps auto-placed before cleanup")
  assert(env.sky.objects.cnr_heli_light, "helicopter searchlight present before cleanup")
  fixture.heliObjects = {}
  for name in pairs(env.sky.objects) do
    if name:match("^cnr_heli_") then fixture.heliObjects[#fixture.heliObjects + 1] = name end
  end
  table.sort(fixture.heliObjects)
  assert(env.sky.state.time ~= fixture.savedTime, "round sky applied before cleanup")
  assert(env.sky.objects.cnr_precipitation, "rain present before cleanup")
  assert(env.sky.models.ASPHALT.cdata.staticFrictionCoefficient < fixture.savedGrip, "wet grip applied before cleanup")
  assert(commandsMatching(env.veh, "controller.setFreeze(1)") > 0, "round car frozen before cleanup")
  fixture.thaws = commandsMatching(env.veh, "controller.setFreeze(0)")
  fixture.patched = { env.veh, spare }
  for _, car in ipairs(fixture.patched) do
    assert(commandsMatching(car, "if not cnrOrig") > 0, "recovery patch installed before cleanup")
    assert(commandsMatching(car, "electrics.set_lightbar_signal(1)") > 0, "cop light bar enabled before cleanup")
    assertEq(commandsMatching(car, "electrics.set_lightbar_signal(0)"), 0, "light bar still on before cleanup")
    assertEq(commandsMatching(car, "if cnrOrig then"), 0, "patch still installed before cleanup")
  end
  rememberLocks(fixture)
  return fixture
end

local function checkConditions(fixture)
  local sky, check = fixture.env.sky, fixture.check
  check(sky.state.time, fixture.savedTime, "sky time restored")
  check(sky.models.ASPHALT.cdata.staticFrictionCoefficient, fixture.savedGrip, "dry grip restored")
  check(sky.objects.cnr_precipitation, nil, "rain removed")
  check(sky.locked, false, "sky clock unlocked")
end

local function checkCopCleanup(fixture, reset)
  local env, check = fixture.env, fixture.check
  for _, name in ipairs(fixture.heliObjects) do check(env.sky.objects[name], nil, name .. " removed") end
  check(next(env.gameTraffic), nil, "traffic table empty")
  for _, id in ipairs(fixture.traffic) do check(env.objects[id], nil, "traffic car " .. id .. " deleted") end
  check(fixture.tag.hideNametag, nil, "runner tag visible")
  check(fixture.trafficTag.hideNametag, nil, "remote traffic tag visible")
  if reset then
    check(ui_apps_minimap_vehicles.drawOtherVehicles, fixture.draw, "minimap unwrapped")
  end
  env.drawMinimap()
  check(fixture.drawn[fixture.remote.id], true, "runner visible on the minimap")
  checkLocks(fixture)
  check(env.route, nil, "route cleared")
  check(appCount(env), 0, "auto-placed apps removed")
  check(env.objects[env.veh.id], env.veh, "round car retained")
  check(commandsMatching(env.veh, "controller.setFreeze(0)"), fixture.thaws + 1, "round car unfrozen")
  for _, car in ipairs(fixture.patched) do
    check(commandsMatching(car, "if cnrOrig then"), 1, "recovery unpatch for car " .. car.id)
    check(commandsMatching(car, "electrics.set_lightbar_signal(0)"), 1, "light bar undo for car " .. car.id)
  end
end

test("unloading arcade with a throwing game cleanup leaves nothing", function()
  local fixture = copRound()
  fixture.arm()
  cleanup(fixture, function() fixture.env.unload("arcade") end)
  checkCopCleanup(fixture, true)
  checkConditions(fixture)
  fixture.finish()
end)

test("the same while spectating with a parked car", function()
  local fixture = boot()
  local env = fixture.env
  assertEq(env.objects[env.veh.id], env.veh, "personal car present before spectating")
  env.fire("cnr_spectate", { runnerId = 2, phase = "running" })
  assertEq(env.objects[env.veh.id], nil, "personal car parked before cleanup")
  rememberLocks(fixture)
  local restore = fixture.arm()
  local unload = extensions.unload
  extensions.unload = function(name)
    unload(name)
    if name == GAME then
      fixture.check(#env.spawned, 0, "nothing restored during game unload")
      checkLocks(fixture)
      restore()
      fixture.roundEnd({ reason = "cancelled", runnerId = 2 })
      fixture.check(#env.spawned, 0, "retained round-end callback has no parked car to restore")
    end
  end
  cleanup(fixture, function() env.unload("arcade") end)
  fixture.check(env.objects[env.veh.id], nil, "parked car stays off the map")
  fixture.finish()
end)

test("the same while watching AI practice", function()
  local fixture = boot()
  local env = fixture.env
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_spectate", { runnerId = -10, practice = true, phase = "running" })
  env.fire("cnr_setupAI", {
    model = "pickup", config = "vehicles/pickup/base.pc", runnerId = -10, aiOnly = true,
    copSpawnMin = 50, copSpawnMax = 150,
    ai = {
      { id = -10, role = "runner", index = 1, name = "AI runner" },
      { id = -11, role = "cop", index = 2, name = "AI cop 1" },
      { id = -12, role = "cop", index = 3, name = "AI cop 2" },
    },
  })
  assertEq(#env.spawned, 3, "AI practice cars spawned")
  assert(core_vehicles.spawnNewVehicle ~= fixture.spawn, "AI spawn lock installed")
  rememberLocks(fixture)
  local deleted = 0
  for _, spawned in ipairs(env.spawned) do
    local car = spawned.veh
    assertEq(env.objects[car.id], car, "AI car present before cleanup")
    local delete = car.delete
    function car:delete()
      delete(self)
      deleted = deleted + 1
      env.engineHook("onVehicleDestroyed", self.id)
    end
  end
  env.engineHook("onVehicleDestroyed", 999)
  assertEq(table.concat(fixture.destroyed, ","), "999", "game's destroyed hook observable before cleanup")
  fixture.arm()
  cleanup(fixture, function() env.unload("arcade") end)
  fixture.check(deleted, 3, "AI deletion notifications emitted")
  for _, spawned in ipairs(env.spawned) do
    fixture.check(env.objects[spawned.veh.id], nil, "AI car " .. spawned.veh.id .. " deleted")
  end
  fixture.check(table.concat(fixture.destroyed, ","), "999", "AI deletions bypassed game's destroyed hook")
  checkLocks(fixture)
  fixture.finish()
end)

local function checkNextMap(fixture)
  local env, check = fixture.env, fixture.check
  env.sky.endMission({})
  _G.getCurrentLevelIdentifier = function() return "east_coast_usa" end
  local newDraw = function() end
  _G.ui_apps_minimap_vehicles = { drawOtherVehicles = newDraw }
  local writes, spawns, deletes, triggers = fixture.tagWrites(), #env.trafficSpawns, env.trafficDeletes, #env.triggers
  local trafficChanges = 0
  for _, key in ipairs({ "removeTraffic", "setTrafficVars" }) do
    local change = gameplay_traffic[key]
    gameplay_traffic[key] = function(...)
      trafficChanges = trafficChanges + 1
      return change(...)
    end
  end
  local creates = 0
  local create = createObject
  _G.createObject = function(...)
    creates = creates + 1
    return create(...)
  end
  env.tick(10, 0.25)
  check(fixture.tagWrites(), writes, "no tag writes on the next map")
  check(#env.trafficSpawns, spawns, "no traffic spawn on the next map")
  check(env.trafficDeletes, deletes, "no traffic deletion on the next map")
  check(trafficChanges, 0, "no traffic reconfiguration on the next map")
  check(ui_apps_minimap_vehicles.drawOtherVehicles == newDraw, true, "no minimap wrap on the next map")
  check(creates, 0, "no scene objects created on the next map")
  check(appCount(env), 0, "no apps auto-placed on the next map")
  local roundHud = 0
  for i = triggers + 1, #env.triggers do
    local trigger = env.triggers[i]
    if trigger.name == "CnRHud" and trigger.data.mode == "round" then roundHud = roundHud + 1 end
  end
  check(roundHud, 0, "no round HUD on the next map")
end

test("mission end with a throwing cleanup runs leave and the next map stays clean", function()
  local failures = {}
  for _, case in ipairs({ "groundSight.configure", "missionEnd" }) do
    local fixture = copRound(case == "missionEnd" and case or nil)
    if case == "groundSight.configure" then fixture.arm() end
    cleanup(fixture, function() fixture.env.engineHook("onClientEndMission") end)
    checkCopCleanup(fixture, false)
    checkNextMap(fixture)
    if #fixture.failures > 0 then
      failures[#failures + 1] = case .. ": " .. table.concat(fixture.failures, "; ")
    end
  end
  assert(#failures == 0, table.concat(failures, " | "))
end)

test("server leave with a throwing serverLeave runs leave and the condition reset", function()
  local fixture = copRound("serverLeave")
  local env, check = fixture.env, fixture.check
  local game = require("arcade/game")
  local _, active = game.call("active")
  assertEq(active, true, "round active before leaving")
  cleanup(fixture, env.serverLeave)
  checkCopCleanup(fixture, false)
  checkConditions(fixture)
  _, active = game.call("active")
  check(active, false, "round inactive after leaving")
  local commandCounts = {}
  for _, car in ipairs(fixture.patched) do commandCounts[car] = #car.commands end
  env.tick(10, 0.25)
  for car, count in pairs(commandCounts) do
    check(#car.commands, count, "no new commands for car " .. car.id)
  end
  checkCopCleanup(fixture, false)
  checkConditions(fixture)
  fixture.finish()
end)

test("server leave with a throwing serverLeave drops parked cars and exits spectate", function()
  local fixture = boot("serverLeave")
  local env, check = fixture.env, fixture.check
  env.fire("cnr_spectate", { runnerId = 2, phase = "running" })
  assertEq(env.objects[env.veh.id], nil, "personal car parked before leaving")
  cleanup(fixture, env.serverLeave)
  local _, spectating = require("arcade/game").call("spectating")
  check(spectating, false, "spectate inactive after leaving")
  fixture.roundEnd({ reason = "cancelled", runnerId = 2 })
  env.tick(10, 0.25)
  check(env.objects[env.veh.id], nil, "parked car stays off the map")
  check(#env.spawned, 0, "parked car was never respawned")
  fixture.finish()
end)

test("a game that unloads itself with a throwing cleanup runs the reset level", function()
  local fixture = copRound()
  fixture.arm()
  cleanup(fixture, function() fixture.env.unload(GAME) end)
  checkCopCleanup(fixture, true)
  checkConditions(fixture)
  fixture.check(extensions.isExtensionLoaded("arcade"), true, "manager remains loaded")
  fixture.finish()
end)

local function startRunner(env)
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running" })
  env.fire("cnr_roundCars", { keys = { "1-100", "2-0" } })
end

test("re-attach after a long session runs every timer at its first eligible time", function()
  local fixture = boot()
  local env, check = fixture.env, fixture.check
  local _, tag, tagWrites = remoteCar(env, 300, "2-0")
  env.tick(9994, 1)
  startRunner(env)
  env.tick(5, 1)
  assertEq(tag.hideNametag, true, "cop tag hidden on old clock")
  local writes, syncs = tagWrites(), commandsMatching(env.veh, "cnrLightSync")
  env.tick(1, 1)
  assert(tagWrites() > writes, "tags tick near the end of the old session")
  assertEq(commandsMatching(env.veh, "cnrLightSync"), syncs + 1, "light sync near the end of the old session")
  assert(appCount(env) > 0, "apps placed on old clock")

  env.unload(GAME)
  assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, fixture.draw, "old minimap wrap removed")
  assertEq(appCount(env), 0, "old app placement removed")
  assertEq(arcade, env.manager, "manager stays loaded")
  extensions.load(GAME)
  assertEq(arcade, env.manager, "same manager after game reload")
  startRunner(env)
  syncs = commandsMatching(env.veh, "cnrLightSync")
  env.tick(0.5, 0.5)
  check(ui_apps_minimap_vehicles.drawOtherVehicles ~= fixture.draw, true, "minimap wraps in the first second")
  check(tag.hideNametag, true, "cop tag hidden again")
  env.tick(2, 0.5)
  check(appCount(env), 0, "apps wait until three seconds")
  env.tick(0.5, 0.5)
  check(appCount(env) > 0, true, "apps placed at three seconds")
  env.tick(1.5, 0.5)
  check(commandsMatching(env.veh, "cnrLightSync"), syncs, "light sync waits until five seconds")
  env.tick(0.5, 0.5)
  check(commandsMatching(env.veh, "cnrLightSync"), syncs + 1, "light sync runs at five seconds")
  fixture.finish()
end)
