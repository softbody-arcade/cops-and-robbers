dofile("tests/client_trace.lua")

local function locksService(env)
  return assert(env.manager.locks, "manager must publish arcade.locks")
end

local function patchCount(veh, text)
  local count = 0
  for _, cmd in ipairs(veh.commands) do
    if cmd:find(text, 1, true) then count = count + 1 end
  end
  return count
end

test("a reset button calls the game's requestReset hook", function()
  local env = bootClient()
  local kinds = {}
  env.manager.game.attach({ requestReset = function(kind) kinds[#kinds + 1] = kind end })
  locksService(env).lock(true)
  env.pressReset("place")
  env.pressReset("road")
  assertEq(table.concat(kinds, ","), "place,road")
end)

test("without hooks a reset button changes nothing", function()
  local env = bootClient()
  local calls = 0
  resetGameplay = function() calls = calls + 1 end
  spawn.teleportToLastRoad = resetGameplay
  local locks = locksService(env)
  locks.lock(true)
  env.manager.game.detach()
  log = function() error("a detached reset should stay quiet") end
  env.pressReset("place")
  env.pressReset("road")
  assertEq(calls, 0)
end)

test("a throwing requestReset hook refuses the reset and logs", function()
  local env = bootClient()
  local calls, messages = 0, {}
  resetGameplay = function() calls = calls + 1 end
  log = function(level, tag, message) messages[#messages + 1] = { level, tag, message } end
  env.manager.game.attach({ requestReset = function() error("requested failure", 0) end })
  locksService(env).lock(true)
  env.pressReset("place")
  assertEq(calls, 0)
  assertEq(#messages, 1)
  assertEq(table.concat(messages[1], ":"), "E:arcade:requestReset hook failed: requested failure")
end)

test("patchStep is due every two seconds while spectating but patches only while active", function()
  local env = bootClient()
  local active, spectating = false, false
  env.manager.game.attach({ active = function() return active end, spectating = function() return spectating end })
  local locks, setClock = locksService(env), env.manager.game.setClock
  assertEq(locks.patchStep(), false)
  spectating = true
  assertEq(locks.patchStep(), true)
  setClock(1.99)
  assertEq(locks.patchStep(), false)
  setClock(2)
  assertEq(locks.patchStep(), true)
  assertEq(#env.veh.commands, 0)
  active, spectating = true, false
  setClock(4)
  assertEq(locks.patchStep(), true)
  assertEq(patchCount(env.veh, "if not cnrOrig"), 1)
end)

for _, event in ipairs({ "onBeforeVehicleReplaced", "onVehicleDestroyed" }) do
  local name = event == "onBeforeVehicleReplaced" and "unpatch skips a replaced car"
    or "a destroyed car is forgotten whatever gap 4's verdict"
  test(name, function()
    local env = bootClient()
    local locks = locksService(env)
    env.manager.game.attach({ active = function() return true end })
    assertEq(locks.patchStep(), true)
    assertEq(patchCount(env.veh, "if not cnrOrig"), 1)
    env.engineHook(event, env.veh.id)
    local replacement = env.addObject(env.veh.id, vec3(0, 0, 0))
    locks.leave()
    assertEq(#replacement.commands, 0)
    assertEq(locks.held(), false)
  end)
end

test("locks leave releases groups, globals and patches", function()
  local env = bootClient({ engineFakes = true })
  local locks = locksService(env)
  local reset, road, poi = resetGameplay, spawn.teleportToLastRoad, freeroam_bigMapMode.teleportToPoi
  local edit, replace, remove = core_vehicle_partmgmt.setNewParts, core_vehicles.replaceVehicle, core_vehicles.removeCurrent
  env.manager.game.attach({ active = function() return true end })
  locks.lock(true)
  locks.setResetKey()
  locks.setPartsMenu(false)
  locks.setLightbarKeys(true)
  locks.lockEditing("all")
  locks.lockSpawns(true)
  local other = env.cars(1)[1]
  assertEq(locks.patchStep(), true)
  env.player = other
  env.manager.game.setClock(2)
  assertEq(locks.patchStep(), true)
  assertEq(patchCount(other, "if not cnrOrig"), 1)
  assertEq(locks.held(), true)
  locks.leave()
  for _, group in ipairs({ "cnr_locked", "cnr_resetKey", "cnr_parts", "cnr_lightbar" }) do
    assertEq(env.actionFilter[group], false, group)
  end
  assertEq(resetGameplay, reset)
  assertEq(spawn.teleportToLastRoad, road)
  assertEq(freeroam_bigMapMode.teleportToPoi, poi)
  assertEq(core_vehicle_partmgmt.setNewParts, edit)
  assertEq(core_vehicles.replaceVehicle, replace)
  assertEq(core_vehicles.removeCurrent, remove)
  assertEq(patchCount(env.veh, "if cnrOrig then"), 1)
  assertEq(patchCount(other, "if cnrOrig then"), 1)
  assertEq(locks.held(), false)
end)

test("locks leave restores reset hooks that were originally absent", function()
  local env = bootClient()
  local locks = locksService(env)
  resetGameplay, spawn.teleportToLastRoad = nil, nil
  locks.lock(true)
  locks.lock(true)
  locks.leave()
  assertEq(resetGameplay, nil)
  assertEq(spawn.teleportToLastRoad, nil)
end)

test("locks unlockAll unpatches the seated car and forgets the others", function()
  local env = bootClient()
  local locks = locksService(env)
  env.manager.game.attach({ active = function() return true end })
  locks.lock(true)
  assertEq(locks.patchStep(), true)
  local other = env.cars(1)[1]
  env.player = other
  env.manager.game.setClock(2)
  assertEq(locks.patchStep(), true)
  locks.unlockAll()
  locks.leave()
  assertEq(patchCount(env.veh, "if cnrOrig then"), 0)
  assertEq(patchCount(other, "if cnrOrig then"), 1)
  assertEq(locks.held(), false)
end)

test("locks reset also clears its timestamps", function()
  local env = bootClient()
  local locks = locksService(env)
  env.manager.game.attach({ active = function() return true end })
  env.manager.game.setClock(10)
  assertEq(locks.patchStep(), true)
  locks.reset()
  assertEq(patchCount(env.veh, "if cnrOrig then"), 1)
  assertEq(locks.patchStep(), true)
end)

for _, operation in ipairs({ "leave", "reset" }) do
  test("locks " .. operation .. " is idle when nothing is held", function()
    clientTraceRun({ effects = "full", steps = function(env, lines)
      local before = #lines
      locksService(env)[operation]()
      assertEq(#lines, before)
    end })
  end)
end

test("locks leave is idle after the game's normal cleanup", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running" })
    env.tick(1)
    assertEq(locksService(env).held(), true)
    env.fire("cnr_roundEnd", { reason = "called", runnerId = 1 })
    local before = #lines
    locksService(env).leave()
    assertEq(#lines, before)
  end })
end)

test("resetIsBound is published", function()
  local inputs = locksService(bootClient())
  assertEq(inputs.resetIsBound(), true)
  core_input_bindings.bindings[1].contents.bindings[1].unused = true
  assertEq(inputs.resetIsBound(), false)
end)

test("the recovery patch calls arcade", function()
  local patch = require("arcade/locks").VEHICLE_PATCH
  assert(patch:find('arcade.requestReset("place")', 1, true), "no place reset call")
  assert(patch:find('arcade.requestReset("road")', 1, true), "no road reset call")
  assertEq(patch:find("copsAndRobbers", 1, true), nil)
end)

test("server leave releases locks without looking up action templates again", function()
  local env = bootClient({ engineFakes = true })
  local reset, road, poi = resetGameplay, spawn.teleportToLastRoad, freeroam_bigMapMode.teleportToPoi
  local edit = core_vehicle_partmgmt.setNewParts
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running" })
  env.tick(1)
  assertEq(env.actionFilter.cnr_locked, true)
  assertEq(patchCount(env.veh, "if not cnrOrig"), 1)
  local lookups = 0
  core_input_actionFilter.getActionTemplates = function()
    lookups = lookups + 1
    error("action templates unavailable")
  end
  env.serverLeave()
  assertEq(env.actionFilter.cnr_locked, false)
  assertEq(env.actionFilter.cnr_parts, false)
  assertEq(env.actionFilter.cnr_lightbar, false)
  assertEq(resetGameplay, reset)
  assertEq(spawn.teleportToLastRoad, road)
  assertEq(freeroam_bigMapMode.teleportToPoi, poi)
  assertEq(core_vehicle_partmgmt.setNewParts, edit)
  assertEq(patchCount(env.veh, "if cnrOrig then"), 1)
  assertEq(lookups, 0)
end)

test("a failed action-group release cannot block hooks, edits, other groups or unpatch", function()
  local env = bootClient()
  local locks = locksService(env)
  local reset, edit = resetGameplay, core_vehicle_partmgmt.setNewParts
  env.manager.game.attach({ active = function() return true end })
  locks.lock(true)
  locks.setPartsMenu(false)
  locks.setLightbarKeys(true)
  locks.lockEditing("all")
  assertEq(locks.patchStep(), true)
  local addAction = core_input_actionFilter.addAction
  core_input_actionFilter.addAction = function(player, group, blocked)
    if group == "cnr_locked" then error("group unavailable") end
    addAction(player, group, blocked)
  end
  locks.unlockAll()
  assertEq(resetGameplay, reset)
  assertEq(core_vehicle_partmgmt.setNewParts, edit)
  assertEq(env.actionFilter.cnr_parts, false)
  assertEq(env.actionFilter.cnr_lightbar, false)
  assertEq(patchCount(env.veh, "if cnrOrig then"), 1)
  assertEq(locks.held(), true)
  core_input_actionFilter.addAction = addAction
  locks.leave()
  assertEq(env.actionFilter.cnr_locked, false)
  assertEq(patchCount(env.veh, "if cnrOrig then"), 1)
  assertEq(locks.held(), false)
end)

test("unlock keeps replacement handlers installed during the round", function()
  local env = bootClient({ engineFakes = true })
  local locks = locksService(env)
  resetGameplay, spawn.teleportToLastRoad, freeroam_bigMapMode.teleportToPoi = nil, nil, nil
  locks.lock(true)
  assertEq(type(resetGameplay), "function")
  assertEq(type(spawn.teleportToLastRoad), "function")
  assertEq(type(freeroam_bigMapMode.teleportToPoi), "function")
  local reset, road, poi = function() end, function() end, function() end
  resetGameplay, spawn.teleportToLastRoad, freeroam_bigMapMode.teleportToPoi = reset, road, poi
  locks.unlockAll()
  assertEq(resetGameplay, reset)
  assertEq(spawn.teleportToLastRoad, road)
  assertEq(freeroam_bigMapMode.teleportToPoi, poi)
  assertEq(locks.held(), false)
end)

test("a later reset wrapper forwards to the original after unlock", function()
  local env = bootClient()
  local resets, requests = 0, 0
  resetGameplay = function(...)
    resets = resets + 1
    return ...
  end
  env.manager.game.attach({ requestReset = function() requests = requests + 1 end })
  local locks = locksService(env)
  locks.lock(true)
  local previous = resetGameplay
  local function later(...) return previous(...) end
  resetGameplay = later
  resetGameplay()
  assertEq(requests, 1)
  assertEq(resets, 0)
  locks.unlockAll()
  assertEq(resetGameplay, later)
  local first, second = resetGameplay("place", 17)
  assertEq(resets, 1)
  assertEq(requests, 1)
  assertEq(first, "place")
  assertEq(second, 17)
end)

test("re-enforcing the edit lock retires the captured blocker on unlock", function()
  local env = bootClient()
  local locks = locksService(env)
  locks.lockEditing("all")
  local previous = core_vehicle_partmgmt.setNewParts
  local function later(...) return previous(...) end
  core_vehicle_partmgmt.setNewParts = later
  locks.enforceEditLock()
  core_vehicle_partmgmt.setNewParts({})
  assertEq(#env.edits, 0)
  locks.leave()
  assertEq(core_vehicle_partmgmt.setNewParts, later)
  core_vehicle_partmgmt.setNewParts({})
  assertEq(table.concat(env.edits, ","), "setNewParts")
end)

test("manager reload retries a failed filter release until the group is unblocked", function()
  local env = bootClient()
  locksService(env).lock(true)
  local addAction = core_input_actionFilter.addAction
  local attempts = 0
  core_input_actionFilter.addAction = function(player, group, blocked)
    if group == "cnr_locked" and not blocked then
      attempts = attempts + 1
      error("filter unavailable")
    end
    addAction(player, group, blocked)
  end
  env.unload("arcade")
  assert(attempts > 0)
  assertEq(env.actionFilter.cnr_locked, true)
  local before = attempts
  extensions.load("arcade")
  assertEq(arcade.locks.held(), true)
  assert(attempts > before, "the fresh manager must retry the release")
  env.unload("arcade")
  assertEq(env.actionFilter.cnr_locked, true)
  extensions.load("arcade")
  assertEq(arcade.locks.held(), true)
  arcade.locks.setPartsMenu(false)
  core_input_actionFilter.addAction = addAction
  env.tick(3)
  assertEq(env.actionFilter.cnr_locked, false)
  assertEq(env.actionFilter.cnr_parts, true)
  arcade.locks.setPartsMenu(true)
  assertEq(arcade.locks.held(), false)
end)

for _, case in ipairs({
  { role = "runner", lightbar = "electrics.set_lightbar_signal(0)" },
  { role = "cop", lightbar = "electrics.set_lightbar_signal(1)" },
}) do
  test(case.role .. " sends patch and light-bar command to the vehicle returned by patchStep", function()
    local env = bootClient()
    local locks = locksService(env)
    env.fire("cnr_roundSetup", { role = case.role, runnerId = 2, model = "pickup", phase = "running" })
    env.tick(1)
    local seated, other = getPlayerVehicle(0), env.cars(1)[1]
    env.player = seated
    local patchStep = locks.patchStep
    locks.patchStep = function()
      local due, vehicle = patchStep()
      if due then
        assertEq(vehicle, seated)
        env.player = other
      end
      return due, vehicle
    end
    local patches, lightbars = patchCount(seated, "if not cnrOrig"), patchCount(seated, case.lightbar)
    env.tick(2)
    assertEq(patchCount(seated, "if not cnrOrig"), patches + 1)
    assertEq(patchCount(seated, case.lightbar), lightbars + 1)
    assertEq(patchCount(other, "if not cnrOrig"), 0)
    assertEq(patchCount(other, case.lightbar), 0)
  end)
end
