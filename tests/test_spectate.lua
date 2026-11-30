dofile("tests/client_trace.lua")

local function copy(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

local SPECTATE = { runnerId = 2, runnerName = "Bob", phase = "prep" }

local function spectate(env, over)
  local d = copy(SPECTATE)
  for k, v in pairs(over or {}) do d[k] = v end
  env.fire("cnr_spectate", d)
end

local function withCamera(fn)
  local saved = _G.commands
  local cam = { free = false, games = 0, freeCalls = 0 }
  _G.commands = {
    isFreeCamera = function() return cam.free end,
    setFreeCamera = function() cam.free = true; cam.freeCalls = cam.freeCalls + 1 end,
    setGameCamera = function() cam.free = false; cam.games = cam.games + 1 end,
  }
  local ok, err = pcall(fn, cam)
  _G.commands = saved
  if not ok then error(err, 0) end
end

local function roundCars(env)
  env.mpPlayers[2] = { name = "Bob" }
  env.mpPlayers[3] = { name = "Kim" }
  env.mpVehicles["2-0"] = { gameVehicleID = 201 }
  env.mpVehicles["3-0"] = { gameVehicleID = 202, ownerName = "Kim" }
  env.mpVehicles["2-5"] = { gameVehicleID = 250 }
  env.addObject(201, vec3(0, 0, 0)); env.addObject(202, vec3(50, 0, 0)); env.addObject(250, vec3(90, 0, 0))
  MPVehicleGE.getVehicleByGameID = function(id)
    if id == 100 then return {serverVehicleString = "1-0"} end
    for key, v in pairs(env.mpVehicles) do
      if v.gameVehicleID == id then return { serverVehicleString = key, ownerName = v.ownerName } end
    end
  end
  env.fire("cnr_roundCars", { keys = { "2-0", "3-0" } })
end

local function parkedTrailer(delayedSpawn, tag)
  tag = tag or "tow_hitch"
  local env = bootClient()
  env.veh.pos = vec3(14.6, 11, 5.2)
  function env.veh:getDirectionVector() return vec3(0.8, 0, 0.6) end
  function env.veh:getDirectionVectorUp() return vec3(-0.6, 0, 0.8) end
  local parked = env.addObject(90, vec3(13, 8.6, 2.2))
  parked.model = "cargotrailer"
  function parked:getDirectionVector() return vec3(0, 0.8, 0.6) end
  function parked:getDirectionVectorUp() return vec3(0, -0.6, 0.8) end
  env.addObject(150, vec3(8, -4, 0)).model = "cargotrailer"
  env.addObject(180, vec3(0, 4, 0))
  env.ownCars = { [90] = true, [150] = true }
  core_vehicles.attachedCouplers = { {90, 100, 11, 22}, {100, 180, 22, 11}, {100, 100, 22, 30} }
  core_vehicles.vehsCouplerTags = { [100] = { [22] = tag } }
  local ball, socket = vec3(0, 2, 0), vec3(0, -3, 0)
  core_vehicles.vehsCouplerOffset = { [90] = { [11] = socket }, [100] = { [22] = ball } }
  core_vehicles.couplerTagsOptions = { tow_hitch = "autoCouple", fifthwheel_v2 = true }
  local remove = env.veh.delete
  function env.veh:delete()
    core_vehicles.attachedCouplers, core_vehicles.vehsCouplerOffset = {}, {}
    remove(self)
  end
  core_vehicles.vehsCouplerCache = {}
  local placements = {}
  local spawnCar = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function(model, options)
    local car = spawnCar(model, options)
    local cache = {}
    if not delayedSpawn then core_vehicles.vehsCouplerCache[car.id] = cache end
    if #env.spawned == 1 then
      cache[22] = { cid = 22, couplerTag = tag }
      function car:getNodePosition(node) assertEq(node, 22); return vec3(-1.6, 0, -1.2) end
    elseif #env.spawned == 2 then
      cache[11] = { cid = 11, tag = tag }
      car.pos = car.pos + vec3(4, -5, 1)
      function car:getNodePosition(node) assertEq(node, 11); return vec3(0, 2.4, 1.8) end
    end
    function car:setClusterPosRelRot(cluster, x, y, z, rx, ry, rz, rw)
      assertEq(cluster, -1)
      assertEq(rx, 0); assertEq(ry, 0); assertEq(rz, 0); assertEq(rw, 1)
      self.pos = vec3(x, y, z)
      placements[#placements + 1] = self.id
    end
    return car
  end
  spectate(env)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  local warnings = {}
  _G.log = function(level, tag, message)
    if level == "W" and tag == "cnr_spectate" then warnings[#warnings + 1] = message end
  end
  return env, placements, warnings
end

test("sitting out restores the saved hitch once both new vehicles are owned", function()
  local env, placements = parkedTrailer()
  assertEq(#env.spawned, 3)
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function(id) return id == tow end
  env.tick(1)
  assertEq(#placements, 0)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 1); assertEq(placements[1], trailer)
  assertEq(env.objects[180] ~= nil, true)
end)

test("only the hitched vehicles bypass automatic ground and clearance placement", function()
  local env = parkedTrailer()
  assertEq(env.spawned[1].opt.safeSpawn, false)
  assertEq(env.spawned[2].opt.safeSpawn, false)
  assertEq(env.spawned[3].opt.safeSpawn ~= false, true)
end)

test("restoring an angled rig preserves each saved pose and closes the live hitch gap", function()
  for _, tag in ipairs({"tow_hitch", "fifthwheel_v2"}) do
    local env, placements = parkedTrailer(false, tag)
    local tow, trailer = env.spawned[1], env.spawned[2]
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    assertNear(tow.opt.rot.dir:distance(vec3(0.8, 0, 0.6)), 0, 1e-6)
    assertNear(tow.opt.rot.up:distance(vec3(-0.6, 0, 0.8)), 0, 1e-6)
    assertNear(trailer.opt.rot.dir:distance(vec3(0, 0.8, 0.6)), 0, 1e-6)
    assertNear(trailer.opt.rot.up:distance(vec3(0, -0.6, 0.8)), 0, 1e-6)
    assertNear(tow.veh.pos:distance(vec3(14.6, 11, 5.2)), 0, 1e-6)
    assertNear(trailer.veh.pos:distance(vec3(13, 8.6, 2.2)), 0, 1e-6)
    assertEq(#placements, 1); assertEq(placements[1], trailer.veh.id)
    assertNear(env.spawned[3].veh.pos:distance(vec3(8, -4, 0)), 0, 1e-6)
  end
end)

test("a restored trailer already within hitch lock distance stays in its footprint", function()
  local env, placements = parkedTrailer()
  local trailer = env.spawned[2].veh
  trailer.pos = vec3(13.001, 8.6, 2.2)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
  assertEq(trailer.pos.x, 13.001)
  assert(table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
end)

test("a restored config without the saved coupler cancels the request before placement", function()
  for _, i in ipairs({1, 2}) do
    local env, placements, warnings = parkedTrailer()
    local car = env.spawned[i].veh
    core_vehicles.vehsCouplerCache[car.id][i == 1 and 22 or 11] = nil
    MPVehicleGE.isOwn = function() return true end
    env.tick(12, 1)
    assertEq(#placements, 0); assertEq(#warnings, 1)
    assert(warnings[1]:find("coupler node", 1, true))
    assert(not table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
  end
end)

test("a different socket at the restored trailer's saved CID leaves the rig in place", function()
  local env, placements, warnings = parkedTrailer()
  local socket = core_vehicles.vehsCouplerCache[env.spawned[2].veh.id][11]
  socket.tag = "door_latch"
  MPVehicleGE.isOwn = function() return true end
  env.tick(12, 1)
  assertEq(#placements, 0)
  assertEq(#warnings, 1)
  assert(not table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
end)

test("a trailer which latched during spawn is left in place", function()
  local env, placements = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  core_vehicles.attachedCouplers = { {tow, trailer, 22, 11} }
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
end)

test("a delayed latch confirms the exact saved nodes without moving the trailer again", function()
  local env, placements, warnings = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function() return true end
  env.tick(2)
  assertEq(#placements, 1)
  core_vehicles.attachedCouplers = { {trailer, tow, 11, 22} }
  env.tick(11)
  assertEq(#placements, 1); assertEq(#warnings, 0)
end)

test("a missing latch or one on different nodes times out once", function()
  for _, wrongNodes in ipairs({false, true}) do
    local env, placements, warnings = parkedTrailer()
    local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    if wrongNodes then core_vehicles.attachedCouplers = { {tow, trailer, 22, 33} } end
    env.tick(20, 1)
    assertEq(#placements, 1); assertEq(#warnings, 1)
    assert(warnings[1]:find("timed out", 1, true))
  end
end)

test("restoring leaves an occupied hitch where it is", function()
  local env, placements, warnings = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function() return true end
  core_vehicles.attachedCouplers = { {trailer, tow, 33, 22} }
  env.tick(12, 1)
  assertEq(#placements, 0); assertEq(#warnings, 1)
end)

test("an expired hitch request never moves the trailer", function()
  local env, placements, warnings = parkedTrailer()
  env.tick(2)
  MPVehicleGE.isOwn = function() return true end
  env.M.onUpdate(12, 12)
  env.tick(1)
  assertEq(#placements, 0); assertEq(#warnings, 1)
end)

test("a trailer placement error ends the request without interrupting the update", function()
  local env, _, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local calls = 0
  env.spawned[2].veh.setClusterPosRelRot = function() calls = calls + 1; error("placement failed") end
  env.tick(12, 1)
  assertEq(calls, 1); assertEq(#warnings, 1)
  assert(warnings[1]:find("placement failed", 1, true))
end)

test("a pending hitch is forgotten on leave or when a restored vehicle disappears", function()
  for _, leave in ipairs({true, false}) do
    local env, placements = parkedTrailer()
    if leave then env.engineHook("onBeamMPServerLeave") else env.spawned[2].veh:delete() end
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    assertEq(#placements, 0)
  end
end)

test("replacing either end in place cancels the pending hitch before the reused ID can be used", function()
  for _, index in ipairs({1, 2}) do
    for _, placed in ipairs({false, true}) do
      local env, placements, warnings = parkedTrailer()
      MPVehicleGE.isOwn = function() return true end
      if placed then env.tick(0.3) end
      local id = env.spawned[index].veh.id
      env.engineHook("onBeforeVehicleReplaced", id)
      env.addObject(id, vec3(10, 20, 0)).model = "etk800"
      env.tick(12, 1)
      assertEq(#placements, placed and 1 or 0)
      local tow = env.objects[env.spawned[1].veh.id]
      for _, cmd in ipairs(tow.commands) do assert(not cmd:find("attachExternalCoupler", 1, true)) end
      assertEq(#warnings, 0)
    end
  end
end)

test("destroying a trailer cancels retries even if its ID returns before the next update", function()
  local env, placements, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local tow, trailer = env.spawned[1].veh, env.spawned[2].veh
  local attempts = 0
  function tow:queueLuaCommand(cmd)
    if cmd:find("attachExternalCoupler", 1, true) then attempts = attempts + 1 end
  end
  env.tick(1)
  assertEq(attempts, 1)
  env.engineHook("onVehicleDestroyed", trailer.id)
  trailer:delete()
  env.addObject(trailer.id, vec3(10, 20, 0))
  env.tick(12, 1)
  assertEq(#placements, 1); assertEq(attempts, 1); assertEq(#warnings, 0)
end)

test("a parts edit on either restored vehicle cancels the saved hitch", function()
  for _, index in ipairs({1, 2}) do
    for _, placed in ipairs({false, true}) do
      local env, placements, warnings = parkedTrailer()
      MPVehicleGE.isOwn = function() return true end
      if placed then env.tick(0.3) end
      local id = env.spawned[index].veh.id
      core_vehicles.vehsCouplerCache[id] = {}
      env.engineHook("onVehicleSpawned", id)
      env.tick(12, 1)
      assertEq(#placements, placed and 1 or 0)
      for _, cmd in ipairs(env.spawned[1].veh.commands) do assert(not cmd:find("attachExternalCoupler", 1, true)) end
      assertEq(#warnings, 0)
    end
  end
end)

test("deferred initial spawn callbacks still allow the saved hitch", function()
  local env, placements = parkedTrailer(true)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
  for i, spawnResult in ipairs(env.spawned) do
    local id = spawnResult.veh.id
    core_vehicles.vehsCouplerCache[id] = i == 1 and { [22] = { couplerTag = "tow_hitch" } } or { [11] = { tag = "tow_hitch" } }
    env.engineHook("onVehicleSpawned", id)
  end
  env.tick(1)
  assertEq(#placements, 1)
end)

test("replacing an unrelated vehicle keeps the pending hitch", function()
  local env, placements = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  env.engineHook("onBeforeVehicleReplaced", env.spawned[3].veh.id)
  env.tick(1)
  assertEq(#placements, 1)
end)

test("an unavailable vehicle command queue ends the hitch request once", function()
  local env, _, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local calls = 0
  env.spawned[1].veh.queueLuaCommand = function(_, command)
    if command:find("attachExternalCoupler", 1, true) then calls = calls + 1; error("queue failed") end
  end
  env.tick(12, 1)
  assertEq(calls, 1); assertEq(#warnings, 1)
  assert(warnings[1]:find("queue failed", 1, true))
end)

test("trailer restoration targets only its saved partner and stops on timeout, removal or leave", function()
  for _, stop in ipairs({"timeout", "remove", "leave"}) do
    local env, placements, warnings = parkedTrailer()
    local tow, trailer = env.spawned[1].veh, env.spawned[2].veh
    local attempts, latching = 0, false
    local vm = {
      beamstate = { couplerCache = { [22] = { cid = 22, couplerTag = "tow_hitch", couplerStrength = 801000 } } },
      obj = {
        getNodeLatch = function() return latching and 1 or 0 end,
        getNodeCoupler = function() return 0 end,
        attachExternalCoupler = function(_, node, target, targetNode, strength, radius, lockRadius, speed, targets)
          assertEq(node, 22); assertEq(target, trailer.id); assertEq(targetNode, 11); assertEq(strength, 801000)
          assertEq(radius, 0.2); assertEq(lockRadius, 0.025); assertEq(speed, 0.3); assertEq(targets, 0)
          assertEq(latching, false); attempts = attempts + 1; latching = true
        end,
      },
    }
    function tow:queueLuaCommand(command)
      if command:find("attachExternalCoupler", 1, true) then assert(load(command, nil, "t", vm))() end
    end
    MPVehicleGE.isOwn = function() return true end
    env.tick(1.5)
    assertEq(#placements, 1)
    assert(attempts > 0)
    if stop == "timeout" then env.tick(10, 1)
    elseif stop == "remove" then trailer:delete()
    else env.engineHook("onBeamMPServerLeave") end
    local finished = attempts
    latching = false
    env.tick(55, 1)
    assertEq(attempts, finished); assertEq(#placements, 1)
    assertEq(#warnings, stop == "timeout" and 1 or 0)
    if stop == "timeout" then assert(warnings[1]:find("timed out", 1, true)) end
  end
end)

test("cycling lands on round cars only, in both directions", function()
  withCamera(function(cam)
    local env = bootClient()
    roundCars(env)
    spectate(env)
    env.tick(0.1)
    assertEq(cam.free, true)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(env.player:getID(), 201)
    assertEq(cam.free, false)
    env.tick(0.1)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.tick(0.1)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(env.player:getID(), 201)
    env.tick(0.1)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", -1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.tick(0.1)
    local n = #env.entered
    env.player = env.objects[201]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 201)
    assertEq(#env.entered, n)
    env.tick(0.1)
    cam.free = true
    env.tick(0.1)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", -1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.player = nil
    env.tick(0.1)
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", -1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    n = #env.entered
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(#env.entered, n)
  end)
end)

local function addSpareCars(env)
  env.ownCars = { [120] = true, [121] = true, [124] = true, [125] = true }
  env.addObject(120, vec3(0, -4, 0)).model = "cargotrailer"
  env.addObject(121, vec3(9, 8, 0)).model = "fullsize"
  env.addObject(122, vec3(3, 0, 0))
  env.addObject(123, vec3(5, 0, 0))
  env.addObject(124, vec3(7, 0, 0)).vehicleGroup = "autoParking"
  env.addObject(125, vec3(9, 0, 0)).vehicleGroup = "autoTraffic"
  env.gameTraffic[122] = { isAi = true }
  core_vehicles.attachedCouplers = { {100, 120, 22, 11} }
end

test("practice bystanders park and restore their cars once, including late ownership", function()
  withCamera(function(cam)
    local env = bootClient()
    addSpareCars(env)
    core_vehicles.attachedCouplers = {}
    env.ownCars[121] = nil
    env.fire("cnr_parkBystanderCars", {on = true})
    assertEq(env.objects[100], nil); assertEq(env.objects[120], nil)
    assert(env.objects[121]); assert(cam.free)
    env.fire("cnr_parkBystanderCars", {on = true})
    env.ownCars[121] = true
    env.tick(2)
    assertEq(env.objects[121], nil)
    for _, id in ipairs({122, 123, 124, 125}) do assert(env.objects[id], "lost car " .. id) end
    env.fire("cnr_parkBystanderCars", {on = false})
    env.fire("cnr_parkBystanderCars", {on = false})
    env.tick(2)
    assertEq(#env.spawned, 3)
    assertEq(env.spawned[1].model, "pickup"); assertEq(env.spawned[1].opt.autoEnterVehicle, true)
    assertEq(env.spawned[2].model, "cargotrailer"); assertEq(env.spawned[3].model, "fullsize")
    assertEq(env.spawned[3].opt.pos.x, 9)
  end)
end)


local SETUP = { role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", runnerPos = { x = 0, y = 0, z = 0 } }

local function startCop(env)
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
end

local function aiOnlySetup()
  return { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = -10, aiOnly = true, copSpawnMin = 50, copSpawnMax = 150, ai = {
    { id = -10, role = "runner", index = 1, name = "AI runner" },
    { id = -11, role = "cop", index = 2, name = "AI cop 1" },
    { id = -12, role = "cop", index = 3, name = "AI cop 2" },
  } }
end

local function watchPractice(env, over)
  local d = { runnerId = -10, runnerName = "AI runner", practice = true }
  for k, v in pairs(over or {}) do d[k] = v end
  spectate(env, d)
  env.fire("cnr_setupAI", aiOnlySetup())
end

test("a sitting-out player's car is parked on spectate and comes back where it stood at the round end", function()
  withCamera(function(cam)
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.veh.pos = vec3(10, 20, 0)
    env.veh.model = "etk800"
    spectate(env)
    assertEq(env.objects[100], nil)
    assertEq(cam.free, true)
    env.tick(0.2)
    assertEq(env.hud().mode, "round"); assertEq(env.hud().spectate.name, "free camera")
    assertEq(#env.spawned, 0)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
    assertEq(#env.spawned, 1)
    local s = env.spawned[1]
    assertEq(s.model, "etk800"); assertEq(s.opt.pos.x, 10); assertEq(s.opt.pos.y, 20)
    assertEq(s.opt.config.parts.pickup_engine, "v8"); assertEq(s.opt.config.partsTree, nil); assertEq(s.opt.config.vars.gear1, 3.1)
    assertEq(s.opt.rot ~= nil, true); assertEq(s.opt.autoEnterVehicle ~= false, true)
    assertEq(cam.free, false)
  end)
end)

test("a cancelled round puts the parked car back too", function()
  withCamera(function()
    local env = bootClient()
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "pickup")
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1)
  end)
end)

test("the parked car is found while watching someone else's car", function()
  withCamera(function(cam)
    local env = bootClient()
    env.player = env.addObject(300, vec3(0, 0, 0))
    spectate(env)
    assertEq(env.objects[100], nil); assertEq(env.objects[300] ~= nil, true)
    assertEq(cam.free, false)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
    assertEq(#env.spawned, 1)
  end)
end)

test("a second spectate (New car) keeps the parked car", function()
  withCamera(function()
    local env = bootClient()
    env.veh.model = "etk800"
    spectate(env)
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "etk800")
  end)
end)

test("a mid-round joiner without a car gets nothing back", function()
  withCamera(function()
    local env = bootClient()
    env.objects[100] = nil
    spectate(env, { phase = "running", chaseElapsed = 30 })
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 40, runnerId = 2 })
    assertEq(#env.spawned, 0)
  end)
end)

test("a map change, leaving or unloading drops the parked car and leaves nothing behind", function()
  for _, leave in ipairs({ "onClientEndMission", "onBeamMPServerLeave", "onExtensionUnloaded" }) do
    withCamera(function()
      local env = bootClient()
      env.fire("cnr_mode", { version = CNR_VERSION })
      spectate(env, { phase = "running", chaseElapsed = 5, heli = { phase = "arriving", seconds = 60 },
        sky = { weather = "storm", driving = true, windDir = 0, windSeed = 7 } })
      env.tick(0.2)
      assertEq(env.actionFilter.cnr_locked, true); assertEq(env.sky.locked, true)
      if leave == "onExtensionUnloaded" then env.M.onExtensionUnloaded() else env.engineHook(leave) end
      assertEq(env.actionFilter.cnr_locked, false, leave)
      assertEq(env.sky.locked, false, leave)
      if leave ~= "onExtensionUnloaded" then
        env.fire("cnr_roundEnd", { reason = "cancelled" })
        assertEq(#env.spawned, 0, leave)
        env.fire("cnr_mode", { version = CNR_VERSION })
        env.tick(0.2)
        assertEq(env.hud().mode, "lobby", leave); assertEq(env.hud().spectate, nil, leave)
      end
    end)
  end
end)

test("a round player's cycling is left to the game", function()
  local env = bootClient()
  roundCars(env)
  startCop(env)
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
  assertEq(#env.entered, 0)
end)

test("spectating shows the countdowns, the chase clock, the helicopter and who is watched", function()
  withCamera(function(cam)
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.fire("cnr_rules", { roundTimeLimitSeconds = 600 })
    roundCars(env)
    spectate(env, { phase = "countdown", countdownRemaining = 2 })
    env.tick(0.2)
    local h = env.hud()
    assertEq(h.center.kind, "countdown"); assertEq(h.center.label, "RUNNER STARTS IN"); assertEq(h.center.number, 2)
    assertEq(h.spectate.time, nil); assertEq(h.driving, false); assertEq(h.prep, nil); assertEq(h.status, nil)
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    env.tick(0.2)
    assertEq(env.hud().center.label, "COPS RELEASED IN")
    env.fire("cnr_release", {})
    env.fire("cnr_heli", { phase = "arriving", seconds = 60 })
    env.tick(5.2)
    h = env.hud()
    assertEq(h.spectate.time, "0:05"); assertEq(h.spectate.limit, "10:00")
    assertEq(h.spectate.heli.text, "HELICOPTER IN")
    assertEq(h.center == nil or h.center.kind ~= "flash", true)
    assertEq(env.hud().spectate.name, "free camera")
    cam.free = false
    env.player = env.objects[201]
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "Bob")
    env.player = env.objects[202]
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "Kim")
    cam.free = true
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "free camera")
    assertEq(env.lastSent("cnr_sight"), nil)
  end)
end)

test("spectating leaves parking-system cars alone and restores only the personal car", function()
  withCamera(function()
    local env = bootClient()
    local entered = env.veh
    local ambient = env.addObject(140, vec3(20, 30, 0))
    env.addObject(150, vec3(30, 40, 0)).model = "etk800"
    env.ownCars = { [140] = true, [150] = true }
    local oldParking = gameplay_parking
    _G.gameplay_parking = { getParkedCarsData = function() return { [entered.id] = {}, [140] = {} } end }
    local ok, err = pcall(spectate, env)
    _G.gameplay_parking = oldParking
    assert(ok, err)
    assertEq(env.objects[entered.id], entered); assertEq(env.objects[140], ambient)
    assertEq(env.objects[150], nil)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "etk800")
    assertEq(env.spawned[1].opt.autoEnterVehicle, true)
  end)
end)

test("a walking player's walker is removed but only the real car comes back", function()
  withCamera(function()
    local env = bootClient()
    env.veh.model = "unicycle"
    local car = env.addObject(150, vec3(30, 40, 0))
    car.model = "etk800"
    env.ownCars = { [150] = true }
    spectate(env)
    assertEq(env.objects[100], nil); assertEq(env.objects[150], nil)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
    assertEq(#env.spawned, 1)
    assertEq(env.spawned[1].model, "etk800"); assertEq(env.spawned[1].opt.pos.x, 30)
    assertEq(env.spawned[1].opt.autoEnterVehicle ~= false, true)
    local walker = bootClient()
    walker.veh.model = "unicycle"
    spectate(walker)
    walker.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#walker.spawned, 0)
  end)
end)

test("a car that can't be put back says so once", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.addObject(150, vec3(30, 40, 0))
    env.ownCars = { [150] = true }
    local warnings = 0
    _G.log = function(level, tag) if level == "W" and tag == "cnr_spectate" then warnings = warnings + 1 end end
    core_vehicles.spawnNewVehicle = function() return false end
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    env.tick(0.2)
    local found = false
    for _, n in ipairs(env.hud().notices) do
      if n.text == "Your car could not be put back" and n.tone == "warn" then found = true end
    end
    assertEq(found, true); assertEq(warnings, 1)
  end)
end)

test("the parked car comes back even when the rest of the round end fails", function()
  withCamera(function()
    local env = bootClient()
    spectate(env)
    core_input_actionFilter.setGroup = function() error("boom") end
    pcall(env.fire, "cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1)
  end)
end)

test("Tab goes through the AI cars and the card names the one watched", function()
  withCamera(function()
    local env = bootClient()
    MPVehicleGE.isOwn = function() return true end
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.mpPlayers[1] = { name = "Reinder" }
    env.addObject(250, vec3(90, 0, 0))
    watchPractice(env)
    env.tick(0.2)
    local ids = { env.spawned[1].veh:getID(), env.spawned[2].veh:getID(), env.spawned[3].veh:getID() }
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(env.player:getID(), ids[1])
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI runner")
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
    assertEq(env.player:getID(), ids[2])
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI cop 1")
    local n = #env.entered
    env.player = env.objects[ids[3]]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, ids[3])
    assertEq(#env.entered, n)
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI cop 2")
    env.player = env.objects[250]
    env.engineHook("onVehicleCycleSwitchPerformedByUser", -1, 0, 250)
    assertEq(env.player:getID(), ids[2])
  end)
end)

test("pin: leaving a watched AI car switches to the free camera", function()
  withCamera(function(cam)
    local env = bootClient()
    env.addObject(250, vec3(90, 0, 0))
    watchPractice(env)
    env.player = env.spawned[2].veh
    cam.free = false
    spectate(env)
    assertEq(cam.free, true)
    for _, old in ipairs(env.spawned) do assertEq(env.objects[old.veh.id], nil, "old AI still uses a slot") end
    env.fire("cnr_setupAI", aiOnlySetup())
    env.player = env.objects[250]
    cam.free = false
    watchPractice(env)
    assertEq(cam.free, false)
  end)
  withCamera(function(cam)
    local env = bootClient()
    local d = copy(SETUP); d.role, d.runnerId, d.inPlace = "runner", 1, true
    env.fire("cnr_roundSetup", d)
    env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", index = 1, name = "AI cop 1" } } })
    env.tick(0.6)
    env.player = env.spawned[1].veh
    env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", index = 1, name = "AI cop 1" } } })
    assertEq(cam.free, false)
  end)
end)

test("all spectator parking waits for the whole rig and leaves owned practice AI on the map", function()
  for _, mode in ipairs({"sit out", "watch", "bystander"}) do
    local env = bootClient()
    local trailer = env.addObject(120, vec3(0, -4, 0))
    trailer.model = "cargotrailer"
    function trailer:getDirectionVectorUp() return vec3(0, 0, 1) end
    env.veh.getDirectionVectorUp = trailer.getDirectionVectorUp
    core_vehicles.attachedCouplers = { {100, 120, 22, 11} }
    core_vehicles.vehsCouplerTags = { [100] = { [22] = "tow_hitch" } }
    core_vehicles.couplerTagsOptions = { tow_hitch = "autoCouple" }
    core_vehicles.vehsCouplerOffset = { [100] = { [22] = vec3(0, -2, 0) }, [120] = { [11] = vec3(0, 2, 0) } }
    local getVehicle = MPVehicleGE.getVehicleByGameID
    MPVehicleGE.getVehicleByGameID = function(id)
      if id ~= 120 or env.ownCars then return getVehicle(id) end
    end
    if mode == "watch" then
      watchPractice(env)
    elseif mode == "sit out" then
      spectate(env)
    else
      env.fire("cnr_parkBystanderCars", {on = true})
    end
    assert(env.objects[100]); assert(env.objects[120])
    env.ownCars = {[120] = true}
    local aiCount = #env.spawned
    for _, car in ipairs(env.spawned) do env.ownCars[car.veh.id] = true end
    env.tick(2)
    for _, car in ipairs(env.spawned) do assert(env.objects[car.veh.id], "parked a practice AI car") end
    assertEq(env.objects[100], nil); assertEq(env.objects[120], nil)
    local towId, trailerId = env.nextId + 1, env.nextId + 2
    core_vehicles.vehsCouplerCache = {
      [towId] = { [22] = {cid = 22, couplerTag = "tow_hitch"} },
      [trailerId] = { [11] = {cid = 11, tag = "tow_hitch"} },
    }
    if mode == "bystander" then
      env.fire("cnr_parkBystanderCars", {on = false})
    else
      env.fire("cnr_roundEnd", {reason = "cancelled"})
    end
    assertEq(#env.spawned, aiCount + 2)
    local tow, restored = env.spawned[aiCount + 1], env.spawned[aiCount + 2]
    assertEq(tow.model, "pickup"); assertEq(restored.model, "cargotrailer")
    tow.veh.getNodePosition = function() return vec3(0, -2, 0) end
    restored.veh.getNodePosition = function() return vec3(0, 2, 0) end
    MPVehicleGE.isOwn = function(id) return id == towId or id == trailerId end
    env.tick(1)
    local commands = table.concat(tow.veh.commands, "\n")
    assert(commands:find("attachExternalCoupler(c.cid, " .. trailerId .. ", 11", 1, true))
  end
end)

local function service(env)
  return assert(env.manager.spectate, "manager must publish arcade.spectate")
end

local function cameraTest(name, fn)
  test(name, function()
    withCamera(function(cam) fn(bootClient(), cam) end)
  end)
end

local function yes() return true end
local function no() return false end
local function fail() error("injected failure", 0) end

test("cnr_parkBystanderCars is ignored while active, spectating, or with a missing or throwing hook", function()
  for _, hooks in ipairs({
    { active = yes, spectating = no },
    { active = no, spectating = yes },
    { spectating = no },
    { active = no },
    { active = fail, spectating = no },
    { active = no, spectating = fail },
    { active = function() end, spectating = no },
    { active = no, spectating = function() end },
    false,
  }) do
    withCamera(function(cam)
      local env = bootClient()
      local scheduled = 0
      if hooks then
        hooks.scheduleCleanup = function() scheduled = scheduled + 1 end
        env.manager.game.attach(hooks)
      else
        env.manager.game.detach()
      end
      env.fire("cnr_parkBystanderCars", { on = true })
      assertEq(env.objects[env.veh.id], env.veh)
      assertEq(cam.free, false)
      assertEq(scheduled, 0)
    end)
  end
end)

cameraTest("bystander parking on then off restores and warns through notify", function(env, cam)
  local calls = {}
  env.manager.game.attach({
    active = no, spectating = no,
    scheduleCleanup = function() calls[#calls + 1] = "scheduled" end,
    cancelCleanup = function() calls[#calls + 1] = "cancelled" end,
    notify = function(text, tone) calls[#calls + 1] = text .. " (" .. tone .. ")" end,
  })
  env.fire("cnr_parkBystanderCars", { on = true })
  env.fire("cnr_parkBystanderCars", { on = true })
  assertEq(env.objects[env.veh.id], nil)
  local spawnCar = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function() return nil end
  env.fire("cnr_parkBystanderCars", { on = false })
  env.fire("cnr_parkBystanderCars", { on = false })
  assertEq(table.concat(calls, ","), "scheduled,cancelled,Your car could not be put back (warn)")
  assertEq(cam.free, false)
  core_vehicles.spawnNewVehicle = spawnCar
  env.fire("cnr_parkBystanderCars", { on = true })
  env.fire("cnr_parkBystanderCars", { on = false })
  assertEq(#env.spawned, 0, "failed restoration consumed the parked record")
end)

cameraTest("cycling uses watchable and leaves the free camera on an empty list", function(env, cam)
  local car = env.addObject(201)
  local ids = {car.id}
  env.manager.game.attach({ spectating = yes, watchable = function() return ids end })
  cam.free = true
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
  assertEq(getPlayerVehicle(0), car)
  assertEq(cam.free, false)
  ids, cam.free = {}, true
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
  assertEq(#env.entered, 1)
  assertEq(cam.free, false)
end)

cameraTest("cycling ignores other local players", function(env, cam)
  local calls = 0
  env.manager.game.attach({ spectating = yes, watchable = function() calls = calls + 1; return {201} end })
  cam.free = true
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 1, 250)
  assertEq(#env.entered, 0)
  assertEq(calls, 0)
  assertEq(cam.free, true)
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
  assertEq(calls, 1, "same callback asks for cars for player zero")
end)

test("a missing or throwing watchable cycles through an empty list", function()
  for _, hook in ipairs({ false, fail }) do
    withCamera(function(cam)
      local env = bootClient()
      env.manager.game.attach({ spectating = yes, watchable = hook or nil })
      cam.free = true
      env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
      assertEq(#env.entered, 0)
      assertEq(cam.free, false)
    end)
  end
end)

test("a missing or throwing carName falls back to the owner's name", function()
  for _, hook in ipairs({ false, fail }) do
    withCamera(function()
      local env = bootClient()
      roundCars(env)
      env.manager.game.attach({ carName = hook or nil })
      env.player = env.objects[201]
      assertEq(service(env).watchedName(), "Bob")
      env.player = env.objects[202]
      assertEq(service(env).watchedName(), "Kim")
    end)
  end
end)

cameraTest("a dropped spectate notice is logged", function(env)
  local messages = {}
  _G.log = function(level, tag, message) messages[#messages + 1] = {level, tag, message} end
  env.manager.game.attach({ active = no, spectating = no })
  env.fire("cnr_parkBystanderCars", { on = true })
  core_vehicles.spawnNewVehicle = fail
  env.fire("cnr_parkBystanderCars", { on = false })
  assertEq(#messages, 2)
  assertEq(table.concat(messages[1], ":"), "W:cnr_spectate:a parked car could not be put back")
  assertEq(table.concat(messages[2], ":"), "E:arcade:notice dropped: Your car could not be put back")
end)

cameraTest("pin: round end clears the watched id", function(env)
  roundCars(env)
  spectate(env)
  env.player = env.objects[201]
  env.tick(0.1)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  roundCars(env)
  spectate(env)
  env.engineHook("onVehicleCycleSwitchPerformedByUser", 1, 0, 250)
  assertEq(getPlayerVehicle(0), env.objects[201])
end)

cameraTest("spectate leave drops parked cars without restoring them", function(env, cam)
  env.fire("cnr_parkBystanderCars", { on = true })
  local spectate = service(env)
  assertEq(spectate.parked(), true)
  assertEq(spectate.bystanderParking(), true)
  spectate.leave()
  assertEq(spectate.parked(), false)
  assertEq(spectate.spot(), nil)
  assertEq(spectate.bystanderParking(), false)
  assertEq(spectate.restore(), true)
  assertEq(#env.spawned, 0)
  assertEq(cam.free, true)
end)

test("spectate leave undoes what it holds", function()
  local env, placements = parkedTrailer()
  local spectate = service(env)
  MPVehicleGE.isOwn = yes
  spectate.leave()
  spectate.hitchStep(2)
  assertEq(#placements, 0, "leave dropped the pending hitch")
  assertEq(#env.spawned, 3)
end)

test("spectate reset also clears its timestamps", function()
  local env = parkedTrailer()
  local spectate = service(env)
  spectate.hitchStep(0.1)
  local function hitchWait()
    for i = 1, math.huge do
      local name, value = debug.getupvalue(spectate.hitchStep, i)
      assert(name, "missing hitch wait")
      if name == "hitchWait" then return value end
    end
  end
  assertEq(hitchWait(), 0.1)
  spectate.reset()
  assertEq(hitchWait(), 0)
  env.manager.game.attach({ spectating = yes })
  spectate.watchStep()
  assertEq(spectate.watched(), env.player.id)
  spectate.reset()
  assertEq(spectate.watched(), nil)
end)

for _, operation in ipairs({ "leave", "reset" }) do
  test("spectate " .. operation .. " is idle when nothing is held", function()
    clientTraceRun({ effects = "full", steps = function(env, lines)
      local before = #lines
      service(env)[operation]()
      assertEq(#lines, before)
    end })
  end)
end

test("spectate leave is idle after the game's normal cleanup", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local parking = service(env)
    spectate(env)
    assertEq(parking.parked(), true)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1)
    local before = #lines
    parking.leave()
    assertEq(#lines, before)
  end })
end)

test("the destroyed callback runs spectate, the game hook, locks, then world, in that order", function()
  local env = bootClient()
  local manager = env.manager
  local calls = {}
  local function record(name)
    return function(id)
      assertEq(id, 713)
      calls[#calls + 1] = name
    end
  end
  manager.game.attach({ vehicleDestroyed = record("game") })
  service(env).forgetVehicle = record("spectate")
  manager.locks.forget = record("locks")
  manager.world.vehicleGone = record("world")
  env.engineHook("onVehicleDestroyed", 713)
  assertEq(table.concat(calls, ","), "spectate,game,locks,world")
end)

test("spawned and replaced callbacks run their services without game hooks", function()
  local env = bootClient()
  local manager = env.manager
  local calls = {}
  local function record(name)
    return function(id)
      assertEq(id, 713)
      calls[#calls + 1] = name
    end
  end
  manager.game.attach({ vehicleSpawned = record("obsolete spawn"), vehicleReplaced = record("obsolete replacement") })
  local spectate = service(env)
  spectate.vehicleSpawned = record("spawned")
  spectate.forgetVehicle = record("forgotten")
  manager.locks.forget = record("locks")
  manager.world.vehicleGone = record("world")
  env.engineHook("onVehicleSpawned", 713)
  env.engineHook("onBeforeVehicleReplaced", 713)
  assertEq(table.concat(calls, ","), "spawned,forgotten,locks,world")
end)
