local function nonempty(text)
  return type(text) == "string" and text:match("%S")
end

local helperSteps, waitDurations = {}, {}
local function helper(name, fields)
  assert(nonempty(name), "helper needs a step name")
  fields.name = name
  helperSteps[fields] = true
  return fields
end

local helpers = {}
function helpers.action(name, fn)
  assert(type(fn) == "function", "action needs a callback")
  return helper(name, {enter = fn})
end
function helpers.wait(name, seconds)
  assert(type(seconds) == "number" and seconds > 0, "wait needs a positive duration")
  local step = helper(name, {poll = function(ctx) return ctx.elapsed() >= seconds end})
  waitDurations[step] = seconds
  return step
end
function helpers.ask(name, question, timeout)
  assert(nonempty(question), "ask needs a question")
  assert(type(timeout) == "number" and timeout > 0, "ask needs a positive timeout")
  return helper(name, {question = question, timeout = timeout, ask = true,
    onTimeout = function(ctx) ctx.skip(name, "no answer") end})
end

local function loadSuite(name, env)
  local path = "probes/playtest/suites/" .. name .. ".lua"
  local chunk
  if setfenv then
    chunk = setfenv(assert(loadfile(path)), env)
  else
    chunk = assert(loadfile(path, "t", env))
  end
  local factory = chunk()
  assert(type(factory) == "function", name .. " needs a factory")
  return factory(helpers)
end

for _, name in ipairs({"cnr_step3", "cnr_71", "cnr_110_gaps"}) do
  local function unexpected(_, key)
    error(name .. " accessed global " .. key .. " while loading")
  end
  local steps = loadSuite(name, setmetatable({}, {__index = unexpected, __newindex = unexpected}))
  assert(type(steps) == "table" and #steps > 0, name .. " needs steps")
  assert(type(steps.cleanup) == "function", name .. " needs cleanup")
  local seen = {}
  for _, step in ipairs(steps) do
    assert(nonempty(step.name) and not seen[step.name], name .. " needs unique step names")
    assert(nonempty(step.description), tostring(step.name) .. " needs a description")
    if name == "cnr_step3" and (waitDurations[step] or 0) > 5 then
      error(step.name .. " has an unnecessary long fixed wait")
    end
    assert(not step.generic or not (step.ask or step.timeout and step.timeout > 20 or (waitDurations[step] or 0) > 20), step.name .. " needs a specific description")
    seen[step.name] = true
    assert(helperSteps[step] or (type(step.timeout) == "number" and step.timeout > 0), step.name .. " needs a positive timeout")
    for _, field in ipairs({"enter", "poll", "onTimeout"}) do
      assert(step[field] == nil or type(step[field]) == "function", step.name .. " has invalid " .. field)
    end
  end
end

local sightSteps = loadSuite("cnr_step3", setmetatable({}, {__index = _G}))
for _, group in ipairs({"#12 daylight sight", "#12 night sight"}) do
  local freeze, unfreeze
  for _, step in ipairs(sightSteps) do
    if step.name == group .. " / freeze AI" then freeze = true end
    if step.name == group .. " / unfreeze AI" then unfreeze = true end
  end
  assert(freeze and unfreeze, group .. " must freeze and unfreeze AI")
end

local settingsSteps = loadSuite("cnr_step3", setmetatable({}, {__index = _G}))
local stormSettings = 0
for _, step in ipairs(settingsSteps) do
  if step.timeout and step.name:find("settings", 1, true) then
    local sent
    local saved = setmetatable({}, {__index = function() return 1 end})
    local ctx = {state = {panel = {phase = "idle"}, saved = saved, changed = {}, replies = {}}, t = 0,
      send = function(_, payload) sent = payload.values end,
      fail = function(_, why) error(why) end}
    step.enter(ctx)
    step.poll(ctx)
    if sent and sent.weather == "thunderstorm" then
      stormSettings = stormSettings + 1
      if step.name:find("#73 map change", 1, true) then
        assert(sent.runnerCountdownSeconds == 0 and sent.headStartSeconds == 0, "map change must start promptly")
      end
      assert(sent.lightningMinSeconds == 2 and sent.lightningMaxSeconds == 2,
        step.name .. " must set a two-second lightning cadence")
    end
  end
end
assert(stormSettings == 3, "check all three thunderstorm settings steps")
local mapRunning
for _, step in ipairs(settingsSteps) do
  if step.name == "#73 map change / storm chase running" then mapRunning = step end
end
assert(mapRunning, "map change must wait for a running chase")

local emitterId = 1
local game = setmetatable({
  scenetree = {
    getAllObjects = function() return {"cnr_thunder_1"} end,
    findObject = function() return {getID = function() return emitterId end} end,
  },
  arcade = {conditions = {weather = function() return "thunderstorm" end}},
  copsAndRobbers = {ui = function() end},
}, {__index = _G})
local steps = loadSuite("cnr_step3", game)
local function indexOf(name)
  for i, step in ipairs(steps) do if step.name == name then return i end end
  error("missing step " .. name)
end
local mapRunStep = steps[indexOf("#73 map change / storm chase running")]
local mapCtx = {state = {panel = {phase = "headstart"}}, t = 0, fail = function(_, why) error(why) end}
assert(not mapRunStep.poll(mapCtx), "map change waits through headstart")
mapCtx.state.panel.phase = "running"
assert(mapRunStep.poll(mapCtx), "map change continues once the storm chase is running")

local rigSpawn = steps[indexOf("#12 spectating with a rig / spawn rig")]
local rigAsk = steps[indexOf("#12 spectating with a rig / hitch spawned rig")]
assert(rigSpawn.description and rigAsk.timeout == 300, "spawn and hitch steps must guide the player")
local missingPrompt = steps[indexOf("#12 spectating with a rig / replace missing car")]
local notedPrompt, skippedPrompt
local promptCtx = {state = {}, t = 0, note = function(text) notedPrompt = text end, skip = function(_, detail) skippedPrompt = detail end}
game.be = {getPlayerVehicle = function() return {} end}
missingPrompt.enter(promptCtx)
assert(missingPrompt.poll(promptCtx) and notedPrompt and not skippedPrompt, "a present car is noted, not skipped")
game.be.getPlayerVehicle = function() return nil end
missingPrompt.enter(promptCtx)
assert(not missingPrompt.poll(promptCtx), "wait for an answer when the car is missing")
local deleted = {}
game.be = {getObjectByID = function(_, id) return {getID = function() return id end, delete = function() deleted[id] = true end} end}
steps.cleanup({state = {spawnedTruckId = 51, spawnedTrailerId = 52, spareId = 53}, fail = function(_, why) error(why) end})
assert(deleted[51] and deleted[52] and deleted[53], "cleanup must delete all spawned rig vehicles")

local vector = {}
vector.__index = vector
function vector.__add(a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}, vector) end
function vector.__sub(a, b) return setmetatable({x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}, vector) end
function vector.__unm(a) return setmetatable({x = -a.x, y = -a.y, z = -a.z}, vector) end
function vector.__mul(a, b) return setmetatable({x = a.x * b, y = a.y * b, z = a.z * b}, vector) end
function vector:distance(b) return math.sqrt((self.x-b.x)^2 + (self.y-b.y)^2 + (self.z-b.z)^2) end
function vector:normalized() local n = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) return self * (1 / n) end
function vector:cross(b) return setmetatable({x = self.y * b.z - self.z * b.y, y = self.z * b.x - self.x * b.z, z = self.x * b.y - self.y * b.x}, vector) end
game.vec3 = function(x, y, z) return setmetatable({x = x, y = y, z = z}, vector) end
local rotDirections, placement, spawned = {}, nil, {}
game.quatFromDir = function(d) rotDirections[#rotDirections + 1] = d return {x = d.x, y = d.y, z = d.z, w = 1} end
local position, direction = game.vec3(0, 0, 2), game.vec3(0, 1, 0)
local player = {getPosition = function() return position end, getDirectionVector = function() return direction end}
local truck = {getID = function() return 101 end, getPosition = function() return game.vec3(15, 0, 2) end, getDirectionVector = function() return direction end}
local trailer = {getID = function() return 102 end, setPositionRotation = function(_, ...) placement = {...} end}
game.be = {getPlayerVehicle = function() return player end, getObjectByID = function(_, id) if id == 102 then return trailer end end}
game.core_vehicles = {spawnNewVehicle = function(model, options) spawned[#spawned + 1] = {model = model, options = options} return model == "us_semi" and truck or trailer end}
local rigCtx = {state = {}, fail = function(_, why) error(why) end}
rigSpawn.enter(rigCtx)
assert(spawned[1].model == "us_semi" and spawned[2].model == "dryvan", "spawn the requested rig")
assert(spawned[1].options.pos.x == 15 and spawned[1].options.autoEnterVehicle == false, "spawn the truck beside the player")
assert(placement[1] == 15 and placement[2] == -13 and placement[3] == 3 and rotDirections[3].y == -1, "place the trailer behind the truck with the measured rotation")
assert(rigCtx.state.spawnedTruckId == 101 and rigCtx.state.spawnedTrailerId == 102, "track spawned IDs")
game.core_trailerRespawn = {getTrailerData = function() return {[101] = {trailerId = 102}} end}
game.be.getPlayerVehicle = function() return truck end
rigCtx.pass = function() end
steps[indexOf("#12 spectating with a rig / check spawned hitch")].enter(rigCtx)
assert(not rigCtx.state.failedGroup, "accept the spawned coupled rig")
game.core_trailerRespawn.getTrailerData = function() return {} end
local failedReason
rigCtx.fail = function(_, why) failedReason = why end
steps[indexOf("#12 spectating with a rig / check spawned hitch")].enter(rigCtx)
assert(failedReason == "rig not hitched" and rigCtx.state.failedGroup == "#12 spectating with a rig", "reject an uncoupled rig and skip its group")

local rigDeletes = {}
truck.getJBeamFilename = function() return "us_semi" end
trailer.getJBeamFilename = function() return "dryvan" end
trailer.getPosition = function() return game.vec3(15, -13, 3) end
trailer.getDirectionVector = function() return direction end
truck.delete = function() rigDeletes[101] = true end
trailer.delete = function() rigDeletes[102] = true end
game.be.getPlayerVehicle = function() return truck end
game.be.getObjectCount = function() return 2 end
game.be.getObject = function(_, index) return index == 0 and truck or trailer end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 102}} end
rigCtx.state = {spawnedTruckId = 51, spawnedTrailerId = 52,
  truckPose = {model = "us_semi", pos = truck:getPosition(), heading = 0},
  trailerPose = {model = "dryvan", pos = trailer:getPosition(), heading = 0}}
local inspected = {}
rigCtx.check = function(name) inspected[#inspected + 1] = name end
rigCtx.pass = function(name) inspected[#inspected + 1] = name end
local rigPoses = {truckPose = {model = "us_semi", pos = truck:getPosition(), heading = 0},
  trailerPose = {model = "dryvan", pos = trailer:getPosition(), heading = 0}}
local function freshRigState()
  return {spawnedTruckId = 51, spawnedTrailerId = 52, truckPose = rigPoses.truckPose, trailerPose = rigPoses.trailerPose}
end
local coupledData = function() return {[101] = {trailerId = 102}} end
local uncoupledData = function() return {} end
local inspect = steps[indexOf("#12 spectating with a rig / inspect restored rig")]
rigCtx.fail = function(_, why) error("unexpected fail: " .. tostring(why)) end
game.core_trailerRespawn.getTrailerData = uncoupledData
rigCtx.t = 0
assert(not inspect.poll(rigCtx), "an uncoupled first frame keeps waiting instead of failing")
assert(rigCtx.state.spawnedTruckId == 51 and rigCtx.state.spawnedTrailerId == 52, "no IDs are taken from an unverified pair")
game.core_trailerRespawn.getTrailerData = coupledData
rigCtx.t = 0.2
assert(not inspect.poll(rigCtx), "wait for the re-hitch to settle before checking poses")
assert(rigCtx.state.spawnedTruckId == 101 and rigCtx.state.spawnedTrailerId == 102, "track the respawned rig IDs once the pair is verified")
game.core_trailerRespawn.getTrailerData = uncoupledData
rigCtx.t = 0.5
assert(not inspect.poll(rigCtx), "a lost hitch keeps waiting")
game.core_trailerRespawn.getTrailerData = coupledData
rigCtx.t = 1.1
assert(not inspect.poll(rigCtx), "a lost hitch restarts the settle second")
rigCtx.t = 1.6
assert(not inspect.poll(rigCtx), "still settling one second after the second hitch")
assert(#inspected == 0, "nothing is inspected before the rig has settled")
rigCtx.t = 2.2
assert(inspect.poll(rigCtx), "inspect once the restored trailer is hitched and settled")
assert(#inspected > 0, "the settled rig is inspected")
steps.cleanup(rigCtx)
assert(rigDeletes[101] and rigDeletes[102], "cleanup removes the respawned rig")

rigDeletes = {}
local staleCtx = {state = freshRigState(), t = 0, note = function() end, send = function() end, fail = function() end}
steps.cleanup(staleCtx)
assert(rigDeletes[101] and rigDeletes[102], "cleanup before inspection finds the respawned, hitched rig")

local stranger = {getID = function() return 301 end, getJBeamFilename = function() return "us_semi" end,
  getPosition = function() return game.vec3(truck:getPosition().x + 4, truck:getPosition().y, truck:getPosition().z) end,
  getDirectionVector = function() return direction end, delete = function() rigDeletes[301] = true end}
game.be.getObjectCount = function() return 3 end
game.be.getObject = function(_, index) return index == 0 and truck or index == 1 and trailer or stranger end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer or id == 301 and stranger end
rigDeletes = {}
local hiddenCtx = {state = freshRigState(), t = 0, note = function() end, send = function() end, fail = function() end}
steps.cleanup(hiddenCtx)
assert(rigDeletes[101] and rigDeletes[102] and not rigDeletes[301], "a nearby semi neither hides the rig nor gets deleted")
local remoteCtx = {state = freshRigState(), t = 0, check = function() end, pass = function() end, fail = function() end}
game.MPVehicleGE = {isOwn = function(id) return id ~= 101 end}
rigDeletes = {}
inspect.poll(remoteCtx)
assert(remoteCtx.state.spawnedTruckId == 51, "a pair with a remote truck is never tracked")
steps.cleanup(remoteCtx)
assert(not rigDeletes[101] and not rigDeletes[102] and not rigDeletes[301], "cleanup never deletes another player's vehicles")
game.MPVehicleGE = nil
local farTrailer = {getID = function() return 303 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return game.vec3(500, 500, 3) end, getDirectionVector = function() return direction end,
  delete = function() rigDeletes[303] = true end}
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer or id == 301 and stranger or id == 303 and farTrailer end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 303}} end
rigDeletes = {}
local wrongTrailerCtx = {state = freshRigState(), t = 0, check = function() end, pass = function() end, fail = function() end}
inspect.poll(wrongTrailerCtx)
assert(wrongTrailerCtx.state.spawnedTruckId == 51, "a truck pulling another trailer is not the restored rig")
steps.cleanup(wrongTrailerCtx)
assert(not rigDeletes[101] and not rigDeletes[303], "cleanup leaves a truck pulling another trailer alone")
rigDeletes = {}
game.core_trailerRespawn.getTrailerData = uncoupledData
local strangerCtx = {state = freshRigState(), t = 0, note = function() end, send = function() end, fail = function() end}
steps.cleanup(strangerCtx)
assert(not rigDeletes[101] and not rigDeletes[102], "cleanup never deletes an unhitched truck that only resembles the rig")
game.core_trailerRespawn.getTrailerData = coupledData

local swapTrailer = {getID = function() return 103 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return trailer:getPosition() end, getDirectionVector = function() return direction end}
game.be.getObjectCount = function() return 3 end
game.be.getObject = function(_, index) return index == 0 and truck or index == 1 and trailer or swapTrailer end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer or id == 103 and swapTrailer end
local swapCtx = {state = freshRigState(), t = 0, check = function() end, pass = function() end, fail = function() end}
assert(not inspect.poll(swapCtx), "first frame of the first hitch settles")
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 103}} end
swapCtx.t = 1.2
assert(not inspect.poll(swapCtx), "a different matching trailer restarts the settle second")
assert(swapCtx.state.spawnedTrailerId == 103, "track the trailer that is hitched now")
swapCtx.t = 2.3
assert(inspect.poll(swapCtx), "inspect once the new pair has settled")
game.core_trailerRespawn.getTrailerData = coupledData
game.be.getObjectCount = function() return 2 end
game.be.getObject = function(_, index) return index == 0 and truck or trailer end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer end

game.MPVehicleGE = {isOwn = function(id) return id ~= 102 end}
rigDeletes = {}
local remoteTrailerCtx = {state = freshRigState(), t = 0, check = function() end, pass = function() end, fail = function() end}
inspect.poll(remoteTrailerCtx)
assert(remoteTrailerCtx.state.spawnedTruckId == 51, "a pair with a remote trailer is never tracked")
steps.cleanup(remoteTrailerCtx)
assert(not rigDeletes[101] and not rigDeletes[102], "cleanup never deletes a rig pulling another player's trailer")
game.MPVehicleGE = nil

local cleanupFailures = {}
local savedTruckDelete = truck.delete
truck.delete = function() error("delete refused") end
rigDeletes = {}
local failingCtx = {state = freshRigState(), t = 0, note = function() end, send = function() end,
  fail = function(name, why) cleanupFailures[#cleanupFailures + 1] = name .. ": " .. tostring(why) end}
steps.cleanup(failingCtx)
truck.delete = savedTruckDelete
assert(#cleanupFailures == 1 and cleanupFailures[1]:find("delete refused", 1, true)
  and cleanupFailures[1]:find("vehicle 101", 1, true) and cleanupFailures[1]:find("by hand", 1, true),
  "a failed rig deletion names the vehicle to remove by hand")
assert(rigDeletes[102], "the trailer is still deleted when the truck fails")

local mineTruck = {getID = function() return 501 end, getJBeamFilename = function() return "us_semi" end,
  getPosition = function() return game.vec3(18.5, 0, 2) end, getDirectionVector = function() return direction end,
  delete = function() rigDeletes[501] = true end}
local mineTrailer = {getID = function() return 502 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return game.vec3(18.5, -13, 3) end, getDirectionVector = function() return direction end,
  delete = function() rigDeletes[502] = true end}
game.MPVehicleGE = {isOwn = function() return true end}
game.be.getObjectCount = function() return 4 end
game.be.getObject = function(_, index) return ({[0] = mineTruck, mineTrailer, truck, trailer})[index] end
game.be.getObjectByID = function(_, id) return ({[101] = truck, [102] = trailer, [501] = mineTruck, [502] = mineTrailer})[id] end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 102}, [501] = {trailerId = 502}} end
rigDeletes = {}
local ambiguousFailures = {}
local ambiguousCtx = {state = freshRigState(), t = 0, note = function() end, send = function() end, check = function() end, pass = function() end,
  fail = function(name, why) ambiguousFailures[#ambiguousFailures + 1] = name .. ": " .. tostring(why) end}
assert(not inspect.poll(ambiguousCtx) and ambiguousCtx.state.spawnedTruckId == 51, "two matching rigs are never tracked")
steps.cleanup(ambiguousCtx)
assert(not next(rigDeletes), "cleanup deletes nothing when two own rigs match the saved poses")
assert(#ambiguousFailures == 1 and ambiguousFailures[1]:find("by hand", 1, true), "an ambiguous rig is reported for removal by hand")
game.MPVehicleGE = nil
game.be.getObjectCount = function() return 2 end
game.be.getObject = function(_, index) return index == 0 and truck or trailer end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer end
game.core_trailerRespawn.getTrailerData = coupledData

local otherTruck = {getID = function() return 401 end, getJBeamFilename = function() return "us_semi" end,
  getPosition = function() return game.vec3(300, 0, 2) end, getDirectionVector = function() return direction end}
local otherTrailer = {getID = function() return 402 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return game.vec3(300, -13, 3) end, getDirectionVector = function() return direction end}
game.be.getPlayerVehicle = function() return otherTruck end
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 102 and trailer or id == 401 and otherTruck or id == 402 and otherTrailer end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 102}, [401] = {trailerId = 402}} end
local recordCtx = {state = {spawnedTruckId = 101, spawnedTrailerId = 102}, t = 0, pass = function() end, fail = function(_, why) error(why) end}
steps[indexOf("#12 spectating with a rig / record hitch and poses")].enter(recordCtx)
assert(recordCtx.state.truckPose.pos.x == 15 and recordCtx.state.trailerPose.pos.y == -13,
  "poses come from the verified spawned rig, not whatever the player drives now")
local swapped = {getID = function() return 103 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return game.vec3(15, -13, 3) end, getDirectionVector = function() return direction end}
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 103 and swapped or id == 401 and otherTruck or id == 402 and otherTrailer end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 103}, [401] = {trailerId = 402}} end
local recordFailure
local wrongRecord = {state = {spawnedTruckId = 101, spawnedTrailerId = 102}, t = 0, pass = function() end,
  fail = function(_, why) recordFailure = why end}
steps[indexOf("#12 spectating with a rig / record hitch and poses")].enter(wrongRecord)
assert(recordFailure and recordFailure:find("no longer hitched", 1, true), "a wrong trailer on the spawned truck is reported")
assert(not wrongRecord.state.truckPose and not wrongRecord.state.trailerPose, "no poses are recorded from a wrong pair")
game.be.getPlayerVehicle = function() return truck end
game.core_trailerRespawn.getTrailerData = coupledData

local aiCommands, teleported, released, penalties = {}, nil, {}, {}
local runner = {getID = function() return 201 end, queueLuaCommand = function(_, cmd) aiCommands[201] = cmd end}
local cop = {getID = function() return 202 end, queueLuaCommand = function(_, cmd) aiCommands[202] = cmd end}
local ai = {objects = function() return {{obj = runner, role = "runner", id = 1}, {obj = cop, role = "cop", id = 2}} end,
  penalty = function(id) penalties[id] = (penalties[id] or 0) + 1 end,
  releaseRunner = function() released.runner = true end, releaseCops = function(id) released.cop = id end}
local savedRequire, savedBe = game.require, game.be
game.require = function(name) if name == "copsAndRobbers/ai" then return ai end return require(name) end
player.getID = function() return 99 end
game.be = {getPlayerVehicle = function() return player end, getObjectByID = function(_, id) return id == 201 and runner or id == 202 and cop end}
game.castRayStatic = function(origin, direction, distance) assert(origin.z == 202 and direction.z == -1 and distance == 400) return 199 end
game.spawn = {safeTeleport = function(obj, pos, rot) teleported = {obj = obj, pos = pos, rot = rot} end}
local aiCtx = {state = {}, t = 0, fail = function(_, why) error(why) end}
local releasedPoll = steps[indexOf("#12 night sight / AI released")]
assert(releasedPoll.timeout == 15, "AI readiness has a 15-second timeout")
local readyEntries = {{obj = cop, role = "cop", id = 2, reported = false}}
local originalObjects = ai.objects
ai.objects = function() return readyEntries end
local readyCtx = {state = {releaseSeen = true, panel = {phase = "running"}}, t = 0, fail = function(_, why) error(why) end}
assert(not releasedPoll.poll(readyCtx), "wait for AI registration after release")
readyEntries[1].reported = true
assert(releasedPoll.poll(readyCtx), "continue when released cops are reported")
local dayPoll = steps[indexOf("#12 daylight sight / AI released")]
assert(dayPoll.timeout == 15 and not dayPoll.poll(readyCtx), "daylight waits for the runner")
readyEntries[#readyEntries + 1] = {obj = runner, role = "runner", id = 1, reported = false}
assert(not dayPoll.poll(readyCtx), "daylight waits for runner registration")
readyEntries[2].reported = true
assert(dayPoll.poll(readyCtx), "daylight continues when the runner is reported")
ai.objects = originalObjects
steps[indexOf("#12 daylight sight / freeze AI")].enter(aiCtx)
assert(teleported.obj == runner and teleported.pos.y == -260 and teleported.pos.z == 3.5 and teleported.rot.y == 1, "position the runner behind the player on the ground")
assert(aiCommands[201] == 'ai.setMode("disabled") controller.setFreeze(1)' and aiCommands[202] == aiCommands[201], "freeze runner and cops")
assert(penalties[1] == 1 and penalties[2] == 1, "use the game penalty mechanism to reassert freeze")
aiCtx.t = 1
steps[indexOf("#12 daylight sight / look back")].poll(aiCtx)
assert(penalties[1] == 2 and penalties[2] == 2, "reassert freeze during the sight prompt")
steps.cleanup(aiCtx)
assert(aiCommands[201] == "controller.setFreeze(0)" and aiCommands[202] == "controller.setFreeze(0)" and released.runner and released.cop == 99, "cleanup restores AI control")
aiCommands, released = {}, {}
steps[indexOf("#12 night sight / freeze AI")].enter(aiCtx)
assert(not aiCommands[201] and aiCommands[202], "night sight freezes only the cops")
steps[indexOf("#12 night sight / unfreeze AI")].enter(aiCtx)
assert(released.cop == 99 and not released.runner and not aiCtx.state.frozenAI, "night sight restores cops")
game.require, game.be, game.spawn = savedRequire, savedBe, nil

local checks, skips, commands = {}, {}, {}
local elapsed = 0
local ctx = {
  state = {panel = {phase = "running"}}, t = 0,
  elapsed = function() return elapsed end,
  send = function(_, payload) commands[#commands + 1] = payload.text end,
  check = function(name, ok) checks[name] = ok end,
  skip = function(name, why) assert(not skips[name], name) skips[name] = why end,
  fail = function(_, why) error(why) end,
}
local storm = steps[indexOf("#73 thunderstorm / flashes disabled for 20 s")]
assert(storm.timeout >= 20 and storm.timeout <= 22, "allow the full 20-second flashes-off window")
assert(steps[indexOf("#73 thunderstorm / lightning and thunder")].timeout == 30, "limit the lightning scan to 30 seconds")
storm.enter(ctx)
elapsed, ctx.t = 19, 19
assert(not storm.poll(ctx), "the flashes-off check must observe the full 20 seconds")
elapsed, ctx.t = 20, 20
assert(storm.poll(ctx) and checks["flashes disabled for 20 s"] == false, "an existing emitter must not count")
storm.enter(ctx)
emitterId, ctx.t = 2, 40
assert(storm.poll(ctx) and checks["flashes disabled for 20 s"], "reused emitter name with a new ID must count as new thunder")

local lightningDetail
local lightningCtx = {state = {panel = {phase = "running"}}, t = 0,
  check = function(_, ok, detail) assert(ok) lightningDetail = detail end,
  fail = function(_, why) error(why) end}
local lightning = steps[indexOf("#73 thunderstorm / lightning and thunder")]
game.scenetree.getAllObjects = function() return {"cnr_lightning_bolt_1_1", "cnr_lightning_bolt_1_2", "cnr_lightning_bolt_2_1", "cnr_thunder_1"} end
lightning.enter(lightningCtx)
assert(lightning.poll(lightningCtx), "lightning scan should finish once both effects appear")
assert(lightningDetail == "2 bolts (3 segments), 1 thunders", "report bolt serials and segment counts")
game.scenetree.getAllObjects = function() return {"cnr_thunder_1"} end

local roundListeners, failures = {}, {}
local roundCtx = {
  state = {}, t = 0,
  listen = function(event, fn) roundListeners[event] = fn end,
  send = function() end,
  fail = function(name, why) failures[name] = why end,
  skip = function(name, why) skips[name] = why end,
}
game.AddEventHandler, game.TriggerServerEvent = true, true
game.extensions = {isExtensionLoaded = function() return true end}
steps[indexOf("preflight / connected and idle")].enter(roundCtx)
roundCtx.state.round = true
local weatherStep = steps[indexOf("#73 rain / weather changes from rain")]
weatherStep.enter(roundCtx)
roundListeners.cnr_roundEnd({reason = "caught"})
assert(weatherStep.poll(roundCtx), "round end should finish the weather step immediately")
assert(failures[weatherStep.name] == "round ended: caught", "round end should report its reason")
assert(roundCtx.state.failedGroup == "#73 rain", "round end should skip the rest of the group")
local skipped = steps[indexOf("#73 rain / weather notice")]
skipped.enter(roundCtx)
assert(skips[skipped.name]:find("round ended: caught", 1, true), "skip should preserve the round-end reason")
skips[skipped.name] = nil

local lines = {}
local sayCtx = {state = {panel = {phase = "running"}}, t = 0, say = function(line) lines[#lines + 1] = line end}
game.arcade.conditions.weather = function() return "rain" end
weatherStep.enter(sayCtx)
weatherStep.poll(sayCtx)
sayCtx.t = 6
weatherStep.poll(sayCtx)
assert(#lines == 1, "unchanged progress should be reported only once")

game.arcade.conditions.weather = function() return "thunderstorm" end
local askStep = steps[indexOf("#73 rain roof / rain under cover")]
roundCtx.state.failedGroup, roundCtx.state.unexpectedRoundEnd, roundCtx.state.round = nil, nil, true
askStep.enter(roundCtx)
roundListeners.cnr_roundEnd({reason = "escaped"})
assert(askStep.poll(roundCtx), "an ask must finish on round end")
assert(failures[askStep.name] == "round ended: escaped", "an ask must report the reason")
for _, mode in ipairs({"end", "stop"}) do
  local finish = steps[indexOf(mode == "end" and "#73 rain roof / end round" or "#73 thunderstorm / stop round")]
  roundCtx.state.failedGroup, roundCtx.state.unexpectedRoundEnd, roundCtx.state.expectedRoundEnd, roundCtx.state.round = nil, nil, nil, true
  finish.enter(roundCtx)
  roundListeners.cnr_roundEnd({reason = "called"})
  assert(not roundCtx.state.unexpectedRoundEnd, "expected " .. mode .. " must not fail the round")
end

local blended
local weatherCtx = {state = {panel = {phase = "running"}}, t = 0,
  pass = function(_, detail) blended = detail end, fail = function(_, why) error(why) end}
game.arcade.conditions.weather = function() return "rain" end
game.arcade.conditions.weatherBlend = function() return "rain", "clear", 0.1 end
weatherStep.enter(weatherCtx)
assert(weatherStep.poll(weatherCtx) and blended == "rain -> clear", "pass when the rain blend starts")
game.arcade.conditions.weatherBlend = nil
game.arcade.conditions.weather = function() return "thunderstorm" end

local effectStep = steps[indexOf("#73 reload / storm effects ready")]
local objects, scans = {}, 0
local effectCtx = {state = {}, t = 0, fail = function(_, why) error(why) end}
game.scenetree.getAllObjects = function() scans = scans + 1 return objects end
game.scenetree.findObject = function(name) if name == "cnr_precipitation" then return {} end return {getID = function() return 42 end} end
effectStep.enter(effectCtx)
assert(not effectStep.poll(effectCtx), "wait for bolt and thunder")
objects = {"cnr_lightning_bolt_1_1", "cnr_thunder_1"}
effectCtx.t = 0.1
assert(not effectStep.poll(effectCtx) and scans == 1, "limit storm scans to four per second")
effectCtx.t = 0.25
assert(effectStep.poll(effectCtx), "continue when rain, bolt and thunder exist")

local prefStep = steps[indexOf("#73 reload / local preferences kept after reload")]
local reloadUnload = steps[indexOf("#73 reload / unload arcade")]
local originalRequire, originalGame = game.require, game.copsAndRobbers
local prefs = {lightning = false, hudHidden = true, route = "never"}
local savedPrefs = {lightning = false, hudHidden = true, route = "never"}
local settingsModule = {FILE = "prefs.json", load = function(raw) return raw end}
game.require = function(name) if name == "copsAndRobbers/playerSettings" then return settingsModule end return require(name) end
game.jsonReadFile = function(path) assert(path == "prefs.json") return {lightning = savedPrefs.lightning, hudHidden = savedPrefs.hudHidden, route = savedPrefs.route} end
game.copsAndRobbers = {onUpdate = function() return prefs end, ui = function(msg) savedPrefs.route = msg.value prefs.route = msg.value end}
game.extensions = {isExtensionLoaded = function() return true end, unload = function() end}
local prefResult
local prefCtx = {state = {panel = {phase = "running"}}, t = 0, check = function(name, ok) assert(name == "local preferences kept after reload") prefResult = ok end,
  fail = function(_, why) error(why) end, note = function() end}
reloadUnload.enter(prefCtx)
assert(prefCtx.state.reloadRoute == "never" and savedPrefs.route == "always", "test a non-default route preference")
prefStep.enter(prefCtx)
assert(prefResult == true, "compare loaded preferences with the saved file")
prefs = {lightning = false, hudHidden = false, route = "always"}
prefStep.enter(prefCtx)
assert(prefResult == false, "detect changed preferences, including keys absent from HUD settings")
prefCtx.state.unloaded = nil
steps.cleanup(prefCtx, true)
assert(savedPrefs.route == "never", "cleanup restores the route preference")
game.require, game.copsAndRobbers = originalRequire, originalGame

local skyAsk = indexOf("#73 prep sky / observe original sky")
local recordSky = indexOf("#73 prep sky / record sky")
assert(skyAsk < recordSky, "sample the original sky after the maintainer observes it")
local settled = false
for i = indexOf("#73 prep sky / practice prep") + 1, recordSky - 1 do
  if steps[i].name:find("wait", 1, true) then
    elapsed = 3.9
    assert(not steps[i].poll(ctx), "let the initial sky blend finish")
    elapsed = 4
    settled = steps[i].poll(ctx)
  end
end
assert(settled, "wait four seconds before sampling the original sky")

local rainAsk = steps[indexOf("#73 rain roof / rain under cover")]
ctx.state.round = true
rainAsk.onTimeout(ctx)
assert(skips[rainAsk.name] and #commands == 0, "an unanswered ask must leave the round running")
local change = indexOf("#73 rain / weather changes from rain")
steps[change].onTimeout(ctx)
assert(commands[1] == "stop", "a weather timeout must stop the round")
game.be = {getGroundModel = function() return {data = {staticFrictionCoefficient = 1, slidingFrictionCoefficient = 1}} end}
game.core_environment = {canChange = function() return true end}
game.scenetree.getAllObjects = function() return {} end
local rainPresent = true
game.scenetree.findObject = function(name) return rainPresent and name == "cnr_precipitation" and {} or nil end
ctx.state.static, ctx.state.sliding, ctx.state.panel.phase = 1, 1, "idle"
local waited = false
for i = change + 1, indexOf("#73 rain restoration / dry environment") do
  local step = steps[i]
  if step.enter then step.enter(ctx) end
  elapsed = 0
  if step.poll and not step.poll(ctx) then
    rainPresent = false
    assert(step.poll(ctx), step.name)
    waited = true
  end
  if step.name:find("#73 rain / ", 1, true) then
    assert(skips[step.name] == "skipped after " .. steps[change].name .. " failed", step.name)
  end
end
assert(waited and checks["grip after rain"] and checks["scene cleanup"] and checks["environment after rain"], "always verify rain cleanup after settling")
local grid = steps[indexOf("#73 map change / Gridmap loaded")]
local hasCar, mission = false, "/levels/gridmap_v2/info.json"
game.getMissionFilename = function() return mission end
game.be.getPlayerVehicle = function() return hasCar end
game.extensions = {isExtensionLoaded = function() return true end}
game.arcade.conditions.weather = function() return nil end
ctx.pass = function() end
assert(not grid.poll(ctx), "mission filename arrives before the world")
mission, game.scenetree.MissionGroup, hasCar = "levels/gridmap_v2/info.json", {}, true
assert(not grid.poll(ctx), "allow time for mission cleanup")
ctx.t = ctx.t + 2.9
assert(not grid.poll(ctx), "settle for three seconds")
ctx.t = ctx.t + 0.2
assert(grid.poll(ctx) and checks["round weather cleared"], "accept Gridmap paths without a leading slash")

local game71 = setmetatable({AddEventHandler = true, TriggerServerEvent = true,
  MPConfig = {getNickname = function() return "Driver" end}}, {__index = _G})
steps = loadSuite("cnr_71", game71)
local listeners, events = {}, {}
ctx = {state = {}, t = 1, listen = function(event, fn) listeners[event] = fn events[event] = {} end,
  events = function(event) return events[event] end, send = function() end, toast = function() end,
  pass = function() end, fail = function(_, why) assert(why == "first notice", why) end}
local function emit(event, data)
  local rows = events[event]
  rows[#rows + 1] = {at = ctx.t, data = data}
  if listeners[event] then listeners[event](data) end
end
local open = steps[indexOf("panel opens")]
open.enter(ctx)
emit("cnr_panelState", {phase = "idle", settings = {autoNextDelaySeconds = 15, carMode = "random"}})
assert(open.poll(ctx))
local start = steps[indexOf("check 1: round starts")]
start.enter(ctx)
emit("cnr_notice", {msg = "first notice", tone = "warn"})
emit("cnr_panelReply", {text = "later reply", tone = "info"})
assert(start.poll(ctx) == "abort", "honor first matching message across both events even in the same frame")

local function gapWorld(client)
  local fakeG = {CNR_110_CLIENT = client}
  local world = {G = fakeG, own = {[1] = true}, readings = {signal = 0, orig = false}, existing = {[10] = true, [42] = true},
    seat = nil, removed = {}, queued = {}, switching = false, spot = nil, free = false, ownMap = {}, vehicles = {},
    pid = 7, parkedFlag = false, pending = {}, started = 0, stopped = 0, handlerFirst = true}
  world.trafficModule = {
    roundCarOwners = function()
      local owners = {["5"] = world.runnerKey}
      if world.myKey then owners[tostring(world.pid)] = world.myKey end
      return owners
    end,
    removeOwn = function()
      if world.seat and not world.guardForeign then world.game.gameplay_traffic.removeTraffic(world.seat) end
      if world.guardForeign then
        for id in pairs(world.ownMap) do world.game.gameplay_traffic.removeTraffic(id) end
      end
    end,
    start = function()
      world.started = world.started + 1
      if world.startEarly then return end
      world.game.gameplay_traffic.deleteVehicles()
      world.game.gameplay_traffic.spawnTraffic(3, {})
      world.trafficRunning = true
    end,
    stop = function()
      world.stopped = world.stopped + 1
      if not world.trafficRunning or world.stopSkips then return end
      world.game.gameplay_traffic.deleteVehicles()
      world.trafficRunning = false
    end,
  }
  world.spectatorModule = {spot = function() return world.spot end, parked = function() return world.parkedFlag end}
  world.game = setmetatable({
    _G = fakeG,
    be = {
      getPlayerVehicle = function() local id = world.seat return id and {getID = function() return id end} or nil end,
      getObjectByID = function(_, id)
        if not world.existing[id] then return nil end
        return {getID = function() return id end, queueLuaCommand = function(_, cmd)
          world.queued[#world.queued + 1] = cmd
          local key = cmd:match('"(%w+)"')
          local reading = cmd:find("cnrOrig", 1, true) and "orig" or "signal"
          if world.async then
            world.pending[#world.pending + 1] = {id = id, key = key, reading = reading}
          else
            fakeG.cnr110Reply(id, key, world.readings[reading])
          end
        end}
      end,
    },
    gameplay_traffic = {removeTraffic = function(id) world.removed[#world.removed + 1] = id end,
      getTrafficData = function() return world.traffic or {} end,
      deleteVehicles = function() world.deletes = (world.deletes or 0) + 1 end,
      spawnTraffic = function() world.spawns = (world.spawns or 0) + 1 end},
    MPVehicleGE = {isOwn = function(id) return world.own[id] == true end,
      getOwnMap = function() return world.ownMap end, getVehicles = function() return world.vehicles end},
    MPConfig = {getNickname = function() return "Driver" end, getPlayerServerID = function() return world.pid end},
    commands = {isFreeCamera = function() return world.free end},
    settings = {getValue = function(key) return world.switching end, setValue = function(key, value) world.switching = value end},
    jsonDecode = function(value) return value end,
    require = function(name)
      if name == "copsAndRobbers/spectator" then return world.spectatorModule end
      if name == "copsAndRobbers/traffic" then return world.trafficModule end
      error("unexpected require " .. name)
    end,
  }, {__index = _G})
  function world.deliver(at)
    local list = world.pending
    world.pending = {}
    for _, p in ipairs(list) do fakeG.cnr110Reply(p.id, p.key, world.readings[p.reading]) end
  end
  return world
end

local function gapCtx()
  local ctx = {state = {}, t = 0, notes = {}, checks = {}, passes = {}, fails = {}, skips = {}, said = {}, sent = {}, listeners = {}, started = 0}
  ctx.note = function(text) ctx.notes[#ctx.notes + 1] = text end
  ctx.check = function(name, ok, detail) ctx.checks[#ctx.checks + 1] = {name = name, ok = ok, detail = detail} end
  ctx.pass = function(name, detail) ctx.passes[#ctx.passes + 1] = name end
  ctx.fail = function(name, why) ctx.fails[#ctx.fails + 1] = tostring(name) .. ": " .. tostring(why) end
  ctx.skip = function(name, why) ctx.skips[#ctx.skips + 1] = tostring(name) .. ": " .. tostring(why) end
  ctx.say = function(text) ctx.said[#ctx.said + 1] = text end
  ctx.send = function(channel, payload) ctx.sent[#ctx.sent + 1] = {channel = channel, payload = payload} end
  ctx.callbacks = {}
  ctx.listen = function(event, fn)
    if not ctx.callbacks[event] then
      ctx.callbacks[event] = {}
      ctx.listeners[event] = function(data) for _, callback in ipairs(ctx.callbacks[event]) do callback(data) end end
    end
    ctx.callbacks[event][#ctx.callbacks[event] + 1] = fn
  end
  ctx.elapsed = function() return ctx.t - ctx.started end
  return ctx
end

local function gapStep(steps, name)
  for _, step in ipairs(steps) do if step.name == name then return step end end
  error("missing gap step " .. name)
end

local function drive(step, ctx, onFrame, dt)
  ctx.started = ctx.t
  if step.enter then
    local ok, err = pcall(step.enter, ctx)
    if not ok then ctx.fail(step.name, err) return false end
  end
  local limit = step.timeout
  while true do
    if onFrame then onFrame(ctx) end
    local ok, value = true, true
    if step.poll then ok, value = pcall(step.poll, ctx) end
    if not ok then ctx.fail(step.name, value) return false end
    if value == "abort" then return false end
    if value == true then return true end
    if limit and ctx.elapsed() >= limit then
      if not step.ask then ctx.fail(step.name, "timed out after " .. limit .. " s") end
      if step.onTimeout then
        local good, err = pcall(step.onTimeout, ctx)
        if not good then ctx.fail(step.name, err) end
      end
      return false
    end
    ctx.t = ctx.t + (dt or 0.5)
  end
end

local function hasNote(ctx, text)
  for _, note in ipairs(ctx.notes) do if note:find(text, 1, true) then return true end end
  return false
end

local function noFails(ctx, what)
  assert(#ctx.fails == 0, what .. ": unexpected failures: " .. table.concat(ctx.fails, "; "))
end

local function byCheck(ctx)
  local result = {}
  for _, c in ipairs(ctx.checks) do result[c.name] = c end
  return result
end

local function copyTable(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copyTable(item) end
  return out
end

local function without(record, path)
  local out = copyTable(record)
  local keys = {}
  for key in path:gmatch("[^.]+") do keys[#keys + 1] = tonumber(key) or key end
  local node = out
  for i = 1, #keys - 1 do node = node[keys[i]] end
  assert(node[keys[#keys]] ~= nil, "the evidence record has no field " .. path)
  node[keys[#keys]] = nil
  return out
end

local function sentCommand(ctx, text)
  for _, sent in ipairs(ctx.sent) do
    if sent.channel == "cnr_panel" and sent.payload.action == "command" and sent.payload.text == text then return true end
  end
  return false
end

local function inconclusive(ctx, label, what)
  assert(hasNote(ctx, label .. " inconclusive"), what .. ": expected a NOTE with \"" .. label .. " inconclusive\"")
  assert(#ctx.passes == 0, what .. ": an inconclusive check never passes")
end

local function newRun(world, name)
  local suite = loadSuite("cnr_110_gaps", world.game)
  local ctx = gapCtx()
  gapStep(suite, "setup / client").enter(ctx)
  return suite, ctx
end

local function panelDriver(world, options)
  options = options or {}
  return function(c)
    for _, sent in ipairs(c.sent) do
      if not sent.done and sent.channel == "cnr_panel" and sent.payload.action == "command" then
        sent.done = true
        local text = sent.payload.text
        local panel = c.state.panel
        if text:find("^start") or text:find("^test") then
          if not options.neverPrep then panel.phase = "prep" end
          if options.placeSeat then world.seat = options.placeSeat end
        elseif text == "go" then
          panel.phase = "running"
        elseif text == "end" and not options.neverIdle or text == "stop" then
          panel.phase = "idle"
        end
      end
    end
  end
end

do
  local seenSides = {}
  for _, side in ipairs({"first", "second"}) do
    local world = gapWorld(side == "second" and "second" or nil)
    local suite = loadSuite("cnr_110_gaps", world.game)
    local strict = setmetatable({}, {__index = function(_, key) error("a skipped step used ctx." .. key) end})
    local skipped = 0
    for _, step in ipairs(suite) do
      assert(step.side == nil or step.side == "first" or step.side == "second", step.name .. " has a bad side")
      if step.side then seenSides[step.side] = true end
      if step.side and step.side ~= side then
        skipped = skipped + 1
        if step.enter then step.enter(strict) end
        assert(step.poll(strict) == true, step.name .. " must finish at once on the other client")
        if step.onTimeout then step.onTimeout(strict) end
      end
    end
    assert(skipped > 0, "the " .. side .. " client skips steps of the other client")
  end
  assert(seenSides.first and seenSides.second, "gaps: both clients have steps")
end

do
  local world = gapWorld(nil)
  world.existing[42] = true
  local suite, ctx = newRun(world)
  world.seat = 42
  ctx.state.gap.c1 = {car = 42, ran = true}
  assert(drive(gapStep(suite, "check 1 / baseline"), ctx), "a dark light bar gives the baseline")
  assert(ctx.state.gap.c1.baseline == 0, "the baseline is recorded")
  assert(drive(gapStep(suite, "check 1 / press the light-bar key"), ctx), "an unpressed light bar ends the step by itself")
  assert(not ctx.state.gap.c1.met, "an unlit light bar is not a met precondition")
  ctx.state.gap.c1.ended = true
  drive(gapStep(suite, "check 1 / observe"), ctx)
  assert(hasNote(ctx, "inconclusive"), "an unmet precondition is a NOTE with inconclusive")
  assert(#ctx.checks == 0 and #ctx.passes == 0, "an unmet precondition is never a result")
  noFails(ctx, "light bar never pressed")

  local lit = gapWorld(nil)
  lit.existing[42] = true
  lit.readings.signal = 1
  local litSuite, litCtx = newRun(lit)
  lit.seat = 42
  litCtx.state.gap.c1 = {car = 42, ran = true}
  drive(gapStep(litSuite, "check 1 / baseline"), litCtx)
  drive(gapStep(litSuite, "check 1 / press the light-bar key"), litCtx)
  assert(not litCtx.state.gap.c1.met, "a car that was already lit never counts as a keypress")
  litCtx.state.gap.c1.ended = true
  drive(gapStep(litSuite, "check 1 / observe"), litCtx)
  assert(hasNote(litCtx, "inconclusive") and #litCtx.checks == 0, "an already lit light bar is inconclusive")
  noFails(litCtx, "light bar already lit")

  local met = gapWorld(nil)
  met.existing[42] = true
  local metSuite, metCtx = newRun(met)
  met.seat = 42
  metCtx.state.gap.c1 = {car = 42, ran = true}
  drive(gapStep(metSuite, "check 1 / baseline"), metCtx)
  assert(metCtx.state.gap.c1.baseline == 0)
  assert(drive(gapStep(metSuite, "check 1 / press the light-bar key"), metCtx, function(c)
    if c.t >= 1 then met.readings.signal = 1 end
  end), "a keypress after a dark baseline meets the precondition")
  assert(metCtx.state.gap.c1.met, "the precondition is recorded")
  local metC = metCtx.state.gap.c1
  metC.endEntry, metC.roundEndSeq, metC.endAfterIdle, metC.endAt, metC.ended = "running", 1, false, metCtx.t, true
  metCtx.state.gap.reads.c1event = {id = 42, value = 1}
  assert(drive(gapStep(metSuite, "check 1 / observe"), metCtx), "the observation concludes")
  assert(#metCtx.checks == 1 and metCtx.checks[1].ok == false, "a light bar still lit after the round fails the check")
  assert(metCtx.checks[1].detail:find("42", 1, true), "the check names the car")
  noFails(metCtx, "light bar pressed")

  local late = gapWorld(nil)
  late.existing[42] = true
  local lateSuite, lateCtx = newRun(late)
  lateCtx.state.gap.c1 = {car = 42, met = true, atEnd = 0, endAt = 0}
  drive(gapStep(lateSuite, "check 1 / observe"), lateCtx)
  assert(hasNote(lateCtx, "inconclusive") and #lateCtx.checks == 0, "no confirmed round end is inconclusive")
  noFails(lateCtx, "no round end")
end

do
  local world = gapWorld("second")
  local suite, ctx = newRun(world)
  local original = world.game.gameplay_traffic.removeTraffic
  local originalOwn = world.trafficModule.removeOwn
  gapStep(suite, "check 3b / record removeTraffic targets").enter(ctx)
  assert(world.game.gameplay_traffic.removeTraffic ~= original, "removeTraffic is wrapped")
  assert(world.trafficModule.removeOwn ~= originalOwn, "traffic.removeOwn is wrapped")
  world.game.gameplay_traffic.removeTraffic(7)
  world.game.gameplay_traffic.removeTraffic(1)
  local calls = ctx.state.gap.removeCalls
  assert(#calls == 2 and calls[1].id == 7 and calls[1].own == false, "another player's car is recorded as not own")
  assert(calls[2].id == 1 and calls[2].own == true, "the player's own car is recorded as own")
  assert(world.removed[1] == 7 and world.removed[2] == 1, "the wrapped function still runs")
  assert(#ctx.state.gap.cleanups == 0, "a removal outside traffic.removeOwn is not part of any cleanup")
  world.seat, world.ownMap = 7, {[2] = {}}
  world.trafficModule.removeOwn()
  local cleanup = ctx.state.gap.cleanups[1]
  assert(cleanup and cleanup.seat.id == 7 and cleanup.own == 1 and #cleanup.calls == 1 and cleanup.calls[1].id == 7,
    "removeOwn records the seat, the own cars and its removals at the moment it runs")
  suite.cleanup(ctx)
  assert(world.game.gameplay_traffic.removeTraffic == original, "cleanup restores removeTraffic")
  assert(world.trafficModule.removeOwn == originalOwn, "cleanup restores removeOwn")
  assert(world.G.cnr110Reply == nil, "cleanup removes the reply global")

  local kept = gapWorld(nil)
  local sentinel = function() end
  kept.G.cnr110Reply = sentinel
  local keptSuite, keptCtx = newRun(kept)
  assert(kept.G.cnr110Reply ~= sentinel, "the suite installs its own reply hook")
  keptSuite.cleanup(keptCtx)
  assert(kept.G.cnr110Reply == sentinel, "cleanup puts back the reply global that was there before")
end

local C4_FULL = {first = 10, ran = true, patchSeen = true, switched = true, second = 11, endEntry = "running", ended = true,
  endSeat = 11, roundEndSeq = 1, endAfterIdle = false, endAt = 0}

local function c4State(world, fields, eventReading)
  local suite, ctx = newRun(world)
  local c = copyTable(C4_FULL)
  for key, value in pairs(fields) do c[key] = value end
  ctx.state.gap.c4 = c
  if eventReading ~= false then ctx.state.gap.reads.c4event = eventReading or {id = 10, value = 1} end
  return suite, ctx
end

do
  local world = gapWorld(nil)
  local suite, ctx = c4State(world, {})
  ctx.state.gap.c4.patchSeen = nil
  drive(gapStep(suite, "check 4 / observe"), ctx)
  assert(hasNote(ctx, "inconclusive") and #ctx.checks == 0, "no cnrOrig reading before the seat change is inconclusive")
  noFails(ctx, "no patch")

  local seatSuite, seat = c4State(world, {switched = false, second = false, endSeat = 10})
  drive(gapStep(seatSuite, "check 4 / observe"), seat)
  assert(hasNote(seat, "inconclusive") and #seat.checks == 0, "no seat change is inconclusive")

  local back, backCtx = c4State(world, {endSeat = 10})
  world.readings.orig, world.readings.signal = false, 0
  drive(gapStep(back, "check 4 / observe"), backCtx)
  assert(hasNote(backCtx, "inconclusive") and #backCtx.checks == 0 and #backCtx.passes == 0,
    "switching back to the first car before the round end is inconclusive, never a pass")
  noFails(backCtx, "switched back")

  local open, openCtx = c4State(world, {ended = false})
  drive(gapStep(open, "check 4 / observe"), openCtx)
  assert(hasNote(openCtx, "inconclusive") and #openCtx.checks == 0, "an unconfirmed round end is inconclusive")

  local done, doneCtx = c4State(world, {})
  world.readings.orig, world.readings.signal = true, 0
  assert(drive(gapStep(done, "check 4 / observe"), doneCtx), "check 4 concludes")
  local results = byCheck(doneCtx)
  assert(results["check 4 recovery patch after the round"].ok == false, "a patch left on the first car fails")
  assert(results["check 4 light bar after the round"].ok == true, "a dark light bar passes")
  noFails(doneCtx, "check 4 verdict")

  local noEvent, noEventCtx = c4State(world, {roundEndSeq = false, endSeat = false})
  drive(gapStep(noEvent, "check 4 / observe"), noEventCtx)
  assert(hasNote(noEventCtx, "inconclusive") and #noEventCtx.checks == 0, "no cnr_roundEnd before idle is inconclusive")

  local late, lateCtx = c4State(world, {endAfterIdle = true})
  world.readings.orig, world.readings.signal = false, 0
  drive(gapStep(late, "check 4 / observe"), lateCtx)
  assert(hasNote(lateCtx, "inconclusive") and #lateCtx.checks == 0, "an ambiguous order of idle and round end is inconclusive")

  world.existing[10] = nil
  local gone, goneCtx = c4State(world, {})
  drive(gapStep(gone, "check 4 / observe"), goneCtx)
  assert(hasNote(goneCtx, "inconclusive") and #goneCtx.checks == 0, "a deleted first car is inconclusive")
  noFails(goneCtx, "first car deleted")
  world.existing[10] = true
end

do
  local function run(options)
    local world = gapWorld(nil)
    world.existing[10], world.existing[11] = true, true
    world.own[10], world.own[11] = true, true
    local suite, ctx = newRun(world)
    ctx.state.gap.saved = {}
    ctx.state.panel = {phase = "running", can = {go = true}}
    ctx.state.gap.round = true
    ctx.state.gap.c4 = {first = 10, ran = true, patchSeen = true, switched = true, second = 11}
    world.seat = options.seatAtEnd or 11
    local sentEnd, frames = false, 0
    local step = gapStep(suite, "check 4 / end round")
    local function setPhase(c, phase)
      c.state.panel.phase = phase
      if c.listeners.cnr_panelState then c.listeners.cnr_panelState({phase = phase}) end
    end
    drive(step, ctx, function(c)
      frames = frames + 1
      for _, sent in ipairs(c.sent) do
        if not sent.done and sent.channel == "cnr_panel" and sent.payload.action == "command" and sent.payload.text == "end" then
          sent.done, sentEnd = true, frames
          if options.idleFirst then setPhase(c, "idle") end
          if c.listeners.cnr_roundEnd then c.listeners.cnr_roundEnd({}) end
          if options.switchAfterEnd then world.seat = options.switchAfterEnd end
          sentEnd = frames
        end
      end
      if sentEnd and frames >= sentEnd + (options.idleDelay or 1) and not options.neverIdle and c.state.panel.phase ~= "idle" then
        setPhase(c, "idle")
      end
    end)
    return suite, ctx, world
  end
  local suite, ctx, world = run({})
  assert(ctx.state.gap.c4.ended == true, "an idle panel after a running round is a confirmed end")
  assert(ctx.state.gap.c4.endSeat == 11 and ctx.state.gap.c4.roundEndSeq, "the seat at the round end event is recorded")
  noFails(ctx, "end step")

  local _, back = run({seatAtEnd = 10})
  assert(back.state.gap.c4.endSeat == 10, "a return to the first car before the end is recorded")

  local _, afterwards = run({seatAtEnd = 10, switchAfterEnd = 11, idleDelay = 3})
  assert(afterwards.state.gap.c4.endSeat == 10, "the seat evidence is frozen when cnr_roundEnd arrives, not updated until idle")
  noFails(afterwards, "frozen seat")

  local _, idleFirst = run({idleFirst = true})
  assert(idleFirst.state.gap.c4.endAfterIdle == true, "an idle state before the round end event is recorded as ambiguous")

  local _, stuck = run({neverIdle = true})
  assert(not stuck.state.gap.c4.ended, "an end step that times out has no confirmed end")
  assert(#stuck.fails == 1 and stuck.fails[1]:find("timed out", 1, true), "the runner fails a round that never ends")

  local frozen, frozenCtx, frozenWorld = run({seatAtEnd = 10, switchAfterEnd = 11, idleDelay = 3})
  frozenWorld.readings.orig, frozenWorld.readings.signal = false, 0
  drive(gapStep(frozen, "check 4 / observe"), frozenCtx)
  assert(hasNote(frozenCtx, "inconclusive") and #frozenCtx.checks == 0 and #frozenCtx.passes == 0,
    "cleanup that ran with the first car seated is inconclusive even when the player switched before idle")
  noFails(frozenCtx, "frozen seat verdict")
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local g = ctx.state.gap
  assert(drive(gapStep(suite, "check 3a / switch into a traffic car"), ctx, function(c)
    if c.t == 1 then world.switching = true; world.seat = 50; world.traffic = {[50] = {}} end
  end))
  assert(g.c3a.lobbyCar == 50, "a player in a traffic car meets the precondition")
  assert(world.switching == true, "the player's own switch stays on until cleanup")
  ctx.state.gap.round = true
  ctx.state.gap.changed.trafficPerPlayer = true
  ctx.state.gap.saved = {trafficPerPlayer = 0}
  ctx.state.panel = {phase = "running"}
  local original = world.game.gameplay_traffic.removeTraffic
  suite.cleanup(ctx)
  assert(world.switching == false, "cleanup restores trafficEnableSwitching to its saved value")
  noFails(ctx, "cleanup")
  local stopped, restored
  for _, sent in ipairs(ctx.sent) do
    if sent.payload.action == "command" and sent.payload.text == "stop" then stopped = true end
    if sent.payload.action == "settings" and sent.payload.values.trafficPerPlayer == 0 then restored = true end
  end
  assert(stopped and restored, "cleanup stops the round and restores the host settings")
  suite.cleanup(gapCtx())
  assert(world.game.gameplay_traffic.removeTraffic == original)

  local off = gapWorld(nil)
  local offSuite, offCtx = newRun(off)
  off.seat = 50
  off.traffic = {[50] = {}}
  assert(drive(gapStep(offSuite, "check 3a / switch into a traffic car"), offCtx), "the step ends by itself")
  assert(not offCtx.state.gap.c3a.lobbyCar, "a traffic car without the player's switching setting is no precondition")
  assert(off.switching == false, "the suite never turns lobby switching on")
  assert(hasNote(offCtx, "inconclusive"))
  noFails(offCtx, "switching never enabled")
end

local function practice(options)
  do
    local world = gapWorld(nil)
    world.existing[50], world.existing[60] = true, true
    world.seat = 50
    world.traffic = {[50] = {}}
    world.switching = true
    local registered = options.registered or options.placeSeat
    world.myKey = not options.registerLate and "7-0" or nil
    world.vehicles = {["7-0"] = {gameVehicleID = registered}}
    world.startEarly, world.stopSkips = options.startEarly, options.stopSkips
    if options.mutate then options.mutate(world) end
    local suite, ctx = newRun(world)
    local g = ctx.state.gap
    g.c3a.lobbyCar = 50
    ctx.state.panel = {phase = "idle", can = {go = true}}
    local base = panelDriver(world, {placeSeat = options.placeSeat})
    local runningFrames = 0
    local driver = function(c)
      local before = c.state.panel.phase
      base(c)
      if before == "running" and options.registerLate then world.myKey = "7-0" end
      if before == "running" and options.otherMidRound then
        runningFrames = runningFrames + 1
        world.vehicles["7-0"].gameVehicleID = (runningFrames == 2 or runningFrames == 3) and 60 or registered
      end
      if options.unregisterBeforeStop and sentCommand(c, "end") then world.myKey = nil end
      if before ~= "running" and c.state.panel.phase == "running" then
        if options.seatAfterGo then world.seat = options.seatAfterGo end
        if not options.noTraffic then world.trafficModule.start(3, false, c.t) end
      end
      if before ~= "idle" and c.state.panel.phase == "idle" and not options.noTraffic and not options.noStop then
        world.trafficModule.stop(c.t)
      end
    end
    gapStep(suite, "check 3a / record traffic start and stop").enter(ctx)
    assert(drive(gapStep(suite, "check 3a / practice with traffic"), ctx, driver), "the practice reaches preparation")
    assert(g.c3a.car == options.placeSeat, "the placed car is accepted even when it is the lobby car")
    assert(drive(gapStep(suite, "check 3a / go"), ctx, driver), "go")
    assert(g.c3a.running == (options.seatAfterGo or options.placeSeat) and g.c3a.runningAlive == true, "the car is sampled while traffic runs")
    drive(gapStep(suite, "check 3a / end round"), ctx, driver)
    assert(g.c3a.ended == true)
    return suite, ctx, world, g
  end
end

do
  local suite, ctx, world = practice({placeSeat = 50})
  assert(drive(gapStep(suite, "check 3a / observe"), ctx))
  local results = byCheck(ctx)
  assert(results["check 3a round car survives traffic"].ok == true, "a reused lobby car that survives passes")
  noFails(ctx, "3a pass")

  local lost, lostCtx, lostWorld = practice({placeSeat = 50})
  lostWorld.existing[50] = nil
  drive(gapStep(lost, "check 3a / observe"), lostCtx)
  assert(byCheck(lostCtx)["check 3a round car survives traffic"].ok == false, "a deleted round car fails")

  local other, otherCtx = practice({placeSeat = 60})
  drive(gapStep(other, "check 3a / observe"), otherCtx)
  assert(hasNote(otherCtx, "inconclusive") and #otherCtx.checks == 0, "a different round car is inconclusive")
  noFails(otherCtx, "3a other car")

  local back, backCtx = practice({placeSeat = 60, seatAfterGo = 50, registered = 60, noTraffic = true})
  drive(gapStep(back, "check 3a / observe"), backCtx)
  assert(hasNote(backCtx, "inconclusive") and #backCtx.checks == 0 and #backCtx.passes == 0,
    "a different placed car with the seat back in the lobby car, and no traffic, is inconclusive")
  noFails(backCtx, "3a placed another car")

  local silent, silentCtx = practice({placeSeat = 50, noTraffic = true})
  drive(gapStep(silent, "check 3a / observe"), silentCtx)
  assert(hasNote(silentCtx, "traffic start was not observed") and #silentCtx.checks == 0, "no traffic start is inconclusive")

  local unregistered, unregisteredCtx = practice({placeSeat = 50, registered = 60})
  drive(gapStep(unregistered, "check 3a / observe"), unregisteredCtx)
  assert(hasNote(unregisteredCtx, "registered") and #unregisteredCtx.checks == 0, "another registered round car is inconclusive")

  local unstopped, unstoppedCtx = practice({placeSeat = 50, noStop = true})
  drive(gapStep(unstopped, "check 3a / observe"), unstoppedCtx)
  assert(hasNote(unstoppedCtx, "traffic stop was not observed") and #unstoppedCtx.checks == 0, "no traffic stop is inconclusive")
  noFails(unstoppedCtx, "3a unstopped")
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  ctx.state.panel = {phase = "idle", can = {go = true}}
  world.seat = 60
  local driver = panelDriver(world)
  assert(drive(gapStep(suite, "round / start"), ctx, driver), "the normal round starts")
  assert(ctx.state.gap.normalRound and ctx.state.gap.normalFrom == 60)
  assert(#ctx.said == 1 and ctx.said[1]:find("before it rejoins", 1, true),
    "the host prompt tells the second client to start its console line before it rejoins")
  local ticks = 0
  local function panelPhase(c, phase)
    c.state.panel.phase = phase
    if c.listeners.cnr_panelState then c.listeners.cnr_panelState({phase = phase}) end
  end
  local newCar = gapStep(suite, "round / confirm the re-pick on the second client")
  assert(newCar.ask == true and nonempty(newCar.question), "the re-pick is confirmed by the human through an ask step")
  assert(drive(newCar, ctx, function(c)
    ticks = ticks + 1
    if ticks == 3 then world.seat = 61 end
    if ticks == 5 then panelPhase(c, "picking") end
    if ticks == 6 then panelPhase(c, "prep") end
    if ticks == 7 then panelPhase(c, "picking") end
    if ticks == 8 then panelPhase(c, "prep") end
    if ticks == 12 then
      assert(not sentCommand(c, "go"), "seat changes and New car presses never send GO by themselves")
      c.answer = "pass"
    end
  end), "the ask step ends when the human answers")
  assert(ticks == 12, "the ask step waits for the answer")
  assert(not sentCommand(ctx, "go"), "GO is not sent before the go step")
  ctx.answer = nil
  ctx.state.panel.phase = "prep"
  assert(drive(gapStep(suite, "round / go"), ctx, driver), "go on the normal route")
  assert(ctx.state.gap.normal.ran == true)
  assert(drive(gapStep(suite, "round / hold"), ctx, driver))
  assert(sentCommand(ctx, "go"), "GO is sent once the human confirmed the re-pick")
  assert(drive(gapStep(suite, "round / end round"), ctx, driver), "end on the normal route")
  assert(ctx.state.gap.normal.ended == true)
  noFails(ctx, "normal route")

  for _, answer in ipairs({"fail", "skip", "none"}) do
    local quiet = gapWorld(nil)
    local quietSuite, quietCtx = newRun(quiet)
    quietCtx.state.panel = {phase = "idle", can = {go = true}}
    local quietDriver = panelDriver(quiet)
    assert(drive(gapStep(quietSuite, "round / start"), quietCtx, quietDriver))
    local finished = drive(gapStep(quietSuite, "round / confirm the re-pick on the second client"), quietCtx, function(c)
      if answer ~= "none" then c.answer = answer end
    end, 100)
    if answer == "none" then
      assert(not finished and #quietCtx.skips == 1 and quietCtx.skips[1]:find("no answer", 1, true), "an unanswered ask is a SKIP")
    end
    quietCtx.answer = nil
    assert(drive(gapStep(quietSuite, "round / go"), quietCtx, quietDriver), "the go step ends by itself")
    assert(not sentCommand(quietCtx, "go"), "GO is never sent after the answer " .. answer)
    assert(not quietCtx.state.gap.normal.ran, "the round is not marked as run")
    assert(drive(gapStep(quietSuite, "round / hold"), quietCtx, quietDriver))
    assert(drive(gapStep(quietSuite, "round / end round"), quietCtx, quietDriver))
    assert(sentCommand(quietCtx, "stop"), "the unconfirmed round is stopped")
    noFails(quietCtx, "unconfirmed re-pick, answer " .. answer)
  end

  local silent = gapWorld(nil)
  local silentSuite, silentCtx = newRun(silent)
  silentCtx.state.panel = {phase = "idle", can = {go = true}}
  local silentDriver = panelDriver(silent, {neverPrep = true})
  assert(drive(gapStep(silentSuite, "round / start"), silentCtx, silentDriver), "the start step ends by itself")
  assert(hasNote(silentCtx, "inconclusive"))
  noFails(silentCtx, "round never prepared")
  assert(drive(gapStep(silentSuite, "round / confirm the re-pick on the second client"), silentCtx), "nothing to wait for")
  assert(drive(gapStep(silentSuite, "round / go"), silentCtx), "go skips")
  assert(drive(gapStep(silentSuite, "round / hold"), silentCtx), "hold skips")
  assert(drive(gapStep(silentSuite, "round / end round"), silentCtx, silentDriver), "end stops what never started")
  noFails(silentCtx, "round never prepared route")
end

local function watchRun(options)
  options = options or {}
  local world = gapWorld("second")
  world.existing[76], world.existing[77] = true, true
  world.vehicles = {["5-0"] = {gameVehicleID = 76}}
  world.runnerKey = "5-0"
  world.ownMap = options.ownMap or {}
  world.guardForeign = options.guardForeign
  if options.alreadySpectating then world.parkedFlag, world.seat = true, 76 end
  if options.mutate then options.mutate(world) end
  local suite, ctx = newRun(world)
  gapStep(suite, "check 3b / record removeTraffic targets").enter(ctx)
  local traffic = world.game.gameplay_traffic
  local function spectate(phase, runnerId)
    return function()
      local function game()
        world.trafficModule.removeOwn()
        local hadOwn = next(world.ownMap) ~= nil
        world.ownMap = {}
        world.parkedFlag = true
        if hadOwn and not options.noSpot then world.spot = {1, 2, 3} end
      end
      local function listener() ctx.listeners.cnr_spectate({phase = phase, runnerId = runnerId}) end
      if options.listenerFirst then listener() game() else game() listener() end
    end
  end
  local script = {}
  local function at(t, fn) script[#script + 1] = {t = t, fn = fn, done = false} end
  at(0.5, function() world.seat = 76 end)
  if not options.noSpectate then
    if options.entryOwnMap then at(1.5, function() world.ownMap = {[3] = {}} end) end
    at(2, spectate("prep", options.runnerId or 5))
    if options.spotAfterEntry then at(2.2, function() world.spot = {1, 2, 3} end) end
    if not options.single then
      for _, t in ipairs(options.callsBefore or {}) do at(t, function() traffic.removeTraffic(76) end) end
      if options.clearSeatBeforeRepick then at(2.9, function() world.seat = nil end) end
      if options.ownAtRepick then at(2.9, function() world.ownMap = {[1] = {}} end) end
      at(3, spectate(options.repickPhase or "prep", options.runnerId or 5))
      at(3.1, function() world.runnerKey = "5-1"; world.vehicles["5-1"] = {gameVehicleID = 77}; world.seat = 77 end)
      if options.foreignSecondRepick then
        at(3.9, function() world.guardForeign = false end)
        at(4, spectate("prep", options.runnerId or 5))
      end
      for _, t in ipairs(options.callsAt or {}) do at(t, function() traffic.removeTraffic(76) end) end
      for _, t in ipairs(options.callsAfter or {}) do at(t, function() traffic.removeTraffic(76) end) end
    end
  end
  if options.dropSeat then at(5, function() world.seat = 76 end) end
  at(8, function()
    if options.gameEndsFirst then world.runnerKey = nil end
    ctx.listeners.cnr_roundEnd({})
  end)
  if options.lateSeat then
    at(9.5, function() world.seat, world.free = nil, true end)
  else
    at(8.5, function() world.seat, world.free = nil, true end)
  end
  local watch = gapStep(suite, "check 2 / watch the round")
  local finished = drive(watch, ctx, function(c)
    for _, entry in ipairs(script) do
      if not entry.done and c.t >= entry.t then entry.done = true; entry.fn() end
    end
  end)
  assert(finished, "the watch ends once the round has ended")
  gapStep(suite, "check 2 / observe").enter(ctx)
  gapStep(suite, "check 3b / observe").enter(ctx)
  return ctx, world
end

do
  local ctx = watchRun({})
  local results = byCheck(ctx)
  assert(results["check 2 seat after the round"] and results["check 2 seat after the round"].ok == true, "free camera after the round passes")
  local r3 = results["check 3b removeTraffic targets"]
  assert(r3 and r3.ok == false, "removeTraffic on another player's car during the re-pick fails check 3b")
  assert(r3.detail:find("76", 1, true), "check 3b names the target")
  noFails(ctx, "watch")

  local first = watchRun({listenerFirst = true})
  local r3f = byCheck(first)["check 3b removeTraffic targets"]
  assert(r3f and r3f.ok == false and byCheck(first)["check 2 seat after the round"], "the verdicts do not depend on which handler runs first")

  local outside = watchRun({guardForeign = true, ownAtRepick = true, callsBefore = {1}, callsAfter = {7}})
  local r3o = byCheck(outside)["check 3b removeTraffic targets"]
  assert(r3o and r3o.ok == true, "calls outside the re-pick's own cleanup are not counted")

  local unrelated = watchRun({guardForeign = true, ownAtRepick = true, callsAt = {3.2}})
  local r3u = byCheck(unrelated)["check 3b removeTraffic targets"]
  assert(r3u and r3u.ok == true, "an unrelated removeTraffic call right after the re-pick is not counted")
  noFails(unrelated, "unrelated call")

  local none = watchRun({guardForeign = true})
  assert(not byCheck(none)["check 3b removeTraffic targets"], "a re-pick cleanup without any removeTraffic call gives no check 3b result")
  inconclusive(none, "check 3b", "zero removals")
  assert(hasNote(none, "no removeTraffic call"), "the NOTE says that nothing was removed")
  noFails(none, "zero removals")

  local ownOnly = watchRun({guardForeign = true, ownAtRepick = true})
  local r3own = byCheck(ownOnly)["check 3b removeTraffic targets"]
  assert(r3own and r3own.ok == true and r3own.detail:find("1 own=true", 1, true), "a non-empty, own-only removal list passes check 3b")
  noFails(ownOnly, "own-only removals")

  local second = watchRun({guardForeign = true, ownAtRepick = true, foreignSecondRepick = true})
  local r3second = byCheck(second)["check 3b removeTraffic targets"]
  assert(r3second and r3second.ok == false and r3second.detail:find("77 own=false", 1, true),
    "a foreign removal on the second confirmed re-pick fails check 3b even when the first re-pick was own-only")
  assert(r3second.detail:find("1 own=true", 1, true), "every confirmed re-pick is listed")
  noFails(second, "second re-pick")

  local noSeat = watchRun({clearSeatBeforeRepick = true, guardForeign = true})
  assert(hasNote(noSeat, "check 3b inconclusive") and not byCheck(noSeat)["check 3b removeTraffic targets"],
    "a seat cleared before the cleanup ran is inconclusive, never a pass")
  noFails(noSeat, "seat cleared")
end

do
  local late = watchRun({lateSeat = true})
  local check = byCheck(late)["check 2 seat after the round"]
  assert(check and check.ok == false, "the verdict uses the first seat after the round end, not one taken later")

  local endOnly = watchRun({noSpectate = true})
  assert(hasNote(endOnly, "inconclusive") and #endOnly.checks == 0, "a round end alone gives no check 2 or 3b result")
  noFails(endOnly, "round end only")

  local single = watchRun({single = true})
  assert(hasNote(single, "inconclusive") and #single.checks == 0, "an initial entry without a re-pick is inconclusive")

  local wrongPhase = watchRun({repickPhase = "running"})
  assert(hasNote(wrongPhase, "inconclusive") and #wrongPhase.checks == 0, "a later spectate in another phase is not a re-pick")

  local wrongRunner = watchRun({runnerId = 9})
  assert(hasNote(wrongRunner, "inconclusive") and #wrongRunner.checks == 0, "a spectate for another runner is not confirmed by the runner's car")

  local parked = watchRun({spotAfterEntry = true})
  assert(hasNote(parked, "inconclusive"), "a recorded parking spot is inconclusive")
  assert(not byCheck(parked)["check 2 seat after the round"], "no check 2 result when it is inconclusive")

  local owner = watchRun({ownMap = {[3] = {}}})
  assert(hasNote(owner, "inconclusive"), "own cars at spectator entry are inconclusive")
  assert(not byCheck(owner)["check 2 seat after the round"])

  local entryOwn = watchRun({entryOwnMap = true, noSpot = true})
  assert(hasNote(entryOwn, "check 2 inconclusive") and not byCheck(entryOwn)["check 2 seat after the round"],
    "an own car that the spectator entry parked is seen even though the map is empty afterwards")

  local missed = watchRun({alreadySpectating = true})
  assert(hasNote(missed, "check 2 inconclusive") and not byCheck(missed)["check 2 seat after the round"],
    "a suite that started after the spectator entry cannot vouch for the own-car map at entry")
  noFails(missed, "missed entry")

  local dropped = watchRun({dropSeat = true})
  assert(hasNote(dropped, "inconclusive"), "a seat outside the runner's current car before the end is inconclusive")
end

do
  local world = gapWorld("second")
  local suite, ctx = newRun(world)
  gapStep(suite, "check 3b / record removeTraffic targets").enter(ctx)
  local watch = gapStep(suite, "check 2 / watch the round")
  assert(drive(watch, ctx), "an unobserved round ends the watch by itself")
  assert(hasNote(ctx, "inconclusive"))
  noFails(ctx, "watch deadline")
end

do
  local world = gapWorld(nil)
  world.existing[42] = true
  world.async = true
  local suite, ctx = newRun(world)
  world.seat = 42
  ctx.state.gap.c1 = {car = 42, ran = true}
  assert(drive(gapStep(suite, "check 1 / baseline"), ctx, function(c) world.deliver() end), "the baseline completes")
  assert(ctx.state.gap.c1.baseline == 0)
  assert(drive(gapStep(suite, "check 1 / press the light-bar key"), ctx, function(c)
    if c.elapsed() >= 5 then world.readings.signal = 1 end
    world.deliver()
  end), "the press step ends by itself")
  assert(not ctx.state.gap.c1.met, "a first positive reading that arrives at the deadline does not meet the precondition")
  assert(ctx.state.gap.c1.unmet, "the late reading leaves the precondition unmet")
  noFails(ctx, "late reading")
end

do
  local function observe(c, eventReading, signal, mutate)
    local world = gapWorld(nil)
    world.existing[42] = true
    world.readings.signal = signal
    if mutate then mutate(world) end
    local suite, ctx = newRun(world)
    ctx.state.gap.c1 = c
    if eventReading then ctx.state.gap.reads.c1event = copyTable(eventReading) end
    drive(gapStep(suite, "check 1 / observe"), ctx, function() world.deliver() end)
    return ctx
  end
  local full = {car = 42, ran = true, baseline = 0, met = true, pressSignal = 1, endEntry = "running", roundEndSeq = 1,
    endAfterIdle = false, ended = true, endAt = 0}
  local lit = {id = 42, value = 1}

  local pass = observe(copyTable(full), lit, 0)
  assert(#pass.checks == 1 and pass.checks[1].ok == true, "lit at the round-end event and dark two seconds later passes check 1")
  assert(pass.checks[1].detail:find("42", 1, true))
  noFails(pass, "check 1 pass")

  local fail = observe(copyTable(full), lit, 1)
  assert(#fail.checks == 1 and fail.checks[1].ok == false, "a signal still lit two seconds after the round fails check 1")

  for _, field in ipairs({"car", "ran", "baseline", "met", "endEntry", "roundEndSeq", "endAfterIdle", "ended", "endAt"}) do
    local ctx = observe(without(full, field), lit, 0)
    assert(#ctx.checks == 0, "check 1 without " .. field .. " gives no result")
    inconclusive(ctx, "check 1", "check 1 without " .. field)
    noFails(ctx, "check 1 without " .. field)
  end

  local cases = {
    {"no reading at the round-end event", copyTable(full), nil, 0},
    {"a round-end reading from another car", copyTable(full), {id = 43, value = 1}, 0},
    {"a round-end reading without a signal value", copyTable(full), {id = 42}, 0},
    {"a round-end reading from a deleted car", copyTable(full), {id = 42, gone = true}, 0},
    {"a signal that was already 0 at the round-end event", copyTable(full), {id = 42, value = 0}, 0},
    {"a later reading without a signal value", copyTable(full), lit, nil},
    {"a car that is gone two seconds later", copyTable(full), lit, 0, function(world) world.existing[42] = nil end},
    {"a later reading that never arrives", copyTable(full), lit, 0, function(world) world.async = true; world.deliver = function() end end},
    {"an end step that started on an idle panel", without(full, "endEntry"), lit, 0, nil, "idle"},
    {"an idle panel before the round-end event", copyTable(full), lit, 0, nil, nil, true},
    {"a baseline that was not 0", copyTable(full), lit, 0, nil, nil, nil, 1},
  }
  for _, case in ipairs(cases) do
    local c = case[2]
    if case[6] then c.endEntry = case[6] end
    if case[7] then c.endAfterIdle = true end
    if case[8] then c.baseline = case[8] end
    local ctx = observe(c, case[3], case[4], case[5])
    assert(#ctx.checks == 0, "check 1 with " .. case[1] .. " gives no result")
    inconclusive(ctx, "check 1", "check 1 with " .. case[1])
    noFails(ctx, "check 1 with " .. case[1])
  end
end

do
  local world = gapWorld(nil)
  world.existing[42] = true
  world.async = true
  local suite, ctx = newRun(world)
  ctx.state.gap.c1 = {car = 42, ran = true, baseline = 0}
  world.readings.signal = 1
  local step = gapStep(suite, "check 1 / press the light-bar key")
  local started = ctx.t
  assert(drive(step, ctx, function(c)
    if c.t - started >= 5 then
      local now = c.t
      c.t = started + 4.9
      world.deliver()
      c.t = now
    end
  end, 0.3), "the press step ends")
  assert(ctx.state.gap.c1.met == true and ctx.state.gap.c1.pressSignal == 1,
    "a reply stamped inside the five seconds counts even when it is first polled after them")
  noFails(ctx, "reply across a frame boundary")

  local nilWorld = gapWorld(nil)
  nilWorld.existing[42] = true
  nilWorld.readings.signal = nil
  local nilSuite, nilCtx = newRun(nilWorld)
  nilCtx.state.gap.c1 = {car = 42, ran = true}
  assert(drive(gapStep(nilSuite, "check 1 / baseline"), nilCtx), "a car without a light-bar value ends the baseline by itself")
  assert(nilCtx.state.gap.c1.baseline == nil and nilCtx.state.gap.c1.unmet, "a missing light-bar value is never read as a baseline of 0")
  noFails(nilCtx, "no light-bar value")
  for _, cmd in ipairs(nilWorld.queued) do
    assert(not cmd:find("or 0", 1, true), "the vehicle query never substitutes 0 for a missing light-bar value")
  end
end

do
  local function observe(fields, eventReading, mutate)
    local world = gapWorld(nil)
    world.readings.orig, world.readings.signal = false, 0
    if mutate then mutate(world) end
    local suite, ctx = c4State(world, {}, eventReading)
    ctx.state.gap.c4 = fields
    drive(gapStep(suite, "check 4 / observe"), ctx)
    return ctx
  end
  local PATCH, LIGHT = "check 4 recovery patch after the round", "check 4 light bar after the round"

  local pass = byCheck(observe(copyTable(C4_FULL)))
  assert(pass[PATCH].ok == true and pass[LIGHT].ok == true, "a removed patch and a light bar that was lit at the round end and dark after it pass check 4")

  for _, field in ipairs({"first", "ran", "patchSeen", "switched", "endEntry", "ended", "endSeat", "roundEndSeq", "endAfterIdle"}) do
    local ctx = observe(without(C4_FULL, field))
    assert(#ctx.checks == 0, "check 4 without " .. field .. " gives no result")
    inconclusive(ctx, "check 4", "check 4 without " .. field)
    noFails(ctx, "check 4 without " .. field)
  end

  local idleEntry = copyTable(C4_FULL)
  idleEntry.endEntry = "idle"
  local idleCtx = observe(idleEntry)
  assert(#idleCtx.checks == 0, "an end step that started on an idle panel gives no check 4 result")
  inconclusive(idleCtx, "check 4", "idle entry")

  local lightCases = {
    {"no reading at the round-end event", false},
    {"a round-end reading from another car", {id = 12, value = 1}},
    {"a round-end reading without a signal value", {id = 10}},
    {"a light bar that was already off at the round-end event", {id = 10, value = 0}},
    {"a later reading without a signal value", nil, function(world) world.readings.signal = nil end},
  }
  for _, case in ipairs(lightCases) do
    local ctx = observe(copyTable(C4_FULL), case[2], case[3])
    local results = byCheck(ctx)
    assert(not results[LIGHT], "the light-bar line with " .. case[1] .. " gives no result")
    assert(hasNote(ctx, "check 4 light bar inconclusive"), "the light-bar line with " .. case[1] .. " is inconclusive")
    assert(results[PATCH] and results[PATCH].ok == true, "the patch line keeps its own evidence")
    noFails(ctx, "check 4 light with " .. case[1])
  end

  local lit = byCheck(observe(copyTable(C4_FULL), {id = 10, value = 0}, function(world) world.readings.signal = 1 end))
  assert(lit[LIGHT] and lit[LIGHT].ok == false, "a light bar that is on after the round fails")

  local noOrig = observe(copyTable(C4_FULL), nil, function(world) world.readings.orig = nil end)
  assert(not byCheck(noOrig)[PATCH] and hasNote(noOrig, "check 4 recovery patch inconclusive"),
    "a reply without a cnrOrig value is never read as a removed patch")
  noFails(noOrig, "no cnrOrig value")

  local unknownOwner = gapWorld(nil)
  unknownOwner.game.MPVehicleGE.isOwn = nil
  unknownOwner.readings.orig = true
  local ownerSuite, ownerCtx = newRun(unknownOwner)
  ownerCtx.state.gap.round = true
  ownerCtx.state.gap.c4 = {ran = true, running = 10}
  assert(drive(gapStep(ownerSuite, "check 4 / patch reading"), ownerCtx), "the patch step ends by itself")
  assert(not ownerCtx.state.gap.c4.patchSeen and ownerCtx.state.gap.c4.unmet, "a patch on a car of unknown ownership is no precondition")
  noFails(ownerCtx, "unknown owner")
end

do
  local world = gapWorld(nil)
  world.existing[10], world.existing[11] = true, true
  local suite, ctx = newRun(world)
  ctx.state.gap.saved = {}
  ctx.state.panel = {phase = "idle", can = {go = true}}
  local c = copyTable(C4_FULL)
  c.endEntry, c.ended, c.endSeat, c.roundEndSeq, c.endAfterIdle, c.endAt = nil, nil, nil, nil, nil, nil
  ctx.state.gap.c4 = c
  world.seat = 11
  assert(drive(gapStep(suite, "check 4 / end round"), ctx), "an end step on an idle panel ends at once")
  ctx.listeners.cnr_roundEnd({})
  world.readings.orig, world.readings.signal = false, 0
  drive(gapStep(suite, "check 4 / observe"), ctx)
  assert(#ctx.checks == 0, "a round-end event after an end step that started idle gives no check 4 result")
  inconclusive(ctx, "check 4", "idle entry with a late round-end event")
  noFails(ctx, "idle entry with a late round-end event")

  local quiet = gapWorld(nil)
  quiet.existing[10], quiet.existing[11] = true, true
  local quietSuite, quietCtx = newRun(quiet)
  quietCtx.state.gap.saved = {}
  quietCtx.state.panel = {phase = "running", can = {go = true}}
  quietCtx.state.gap.round = true
  quietCtx.state.gap.c4 = {first = 10, ran = true, patchSeen = true, switched = true, second = 11}
  quiet.seat = 11
  assert(drive(gapStep(quietSuite, "check 4 / end round"), quietCtx, function(c)
    if sentCommand(c, "end") then c.state.panel.phase = "idle" end
  end), "the end step ends on an idle panel that was only polled")
  quietCtx.listeners.cnr_roundEnd({})
  assert(quietCtx.state.gap.c4.endAfterIdle == true, "a round-end event after a polled idle panel is recorded as arriving after idle")
  quiet.readings.orig, quiet.readings.signal = false, 0
  drive(gapStep(quietSuite, "check 4 / observe"), quietCtx)
  assert(#quietCtx.checks == 0, "a round-end event after the panel went idle gives no check 4 result")
  inconclusive(quietCtx, "check 4", "round-end event after a polled idle panel")
  noFails(quietCtx, "round-end event after a polled idle panel")
end

do
  local suite, ctx, world, g = practice({placeSeat = 50})
  assert(world.deletes == 2 and world.spawns == 1, "the game's traffic calls still run through the recorder")
  local gt = world.game.gameplay_traffic
  local before = {gt.deleteVehicles, gt.spawnTraffic}
  world.trafficModule.start(3, false, 0)
  assert(gt.deleteVehicles == before[1] and gt.spawnTraffic == before[2], "the recorder leaves no wrapper on gameplay_traffic")
  local full = copyTable(g.c3a)
  local NAME = "check 3a round car survives traffic"
  local function observe(record, mutate)
    local w = gapWorld(nil)
    w.existing[50] = true
    if mutate then mutate(w) end
    local s, c = newRun(w)
    c.state.gap.c3a = record
    c.t = 1000
    drive(gapStep(s, "check 3a / observe"), c)
    return c
  end
  local pass = observe(copyTable(full))
  assert(byCheck(pass)[NAME] and byCheck(pass)[NAME].ok == true, "the recorded evidence passes check 3a on its own")
  local fields = {"lobbyCar", "car", "ran", "registeredAt", "ended",
    "trafficStart", "trafficStart.seat", "trafficStart.existed", "trafficStart.deleteVehicles", "trafficStart.spawnTraffic", "trafficStart.returned",
    "trafficStop", "trafficStop.at", "trafficStop.seat", "trafficStop.existed", "trafficStop.deleteVehicles", "trafficStop.returned"}
  for _, field in ipairs(fields) do
    local c = observe(without(full, field))
    assert(#c.checks == 0, "check 3a without " .. field .. " gives no result")
    inconclusive(c, "check 3a", "check 3a without " .. field)
    noFails(c, "check 3a without " .. field)
  end
  local other = copyTable(full)
  other.registeredOther = 60
  local otherCtx = observe(other)
  assert(#otherCtx.checks == 0, "a second registered round car gives no check 3a result")
  inconclusive(otherCtx, "check 3a", "another registered car")
  local gone = copyTable(full)
  gone.trafficStop.existed = false
  assert(byCheck(observe(gone))[NAME].ok == false, "a round car that was gone when traffic stopped fails")

  local early, earlyCtx = practice({placeSeat = 50, startEarly = true})
  drive(gapStep(early, "check 3a / observe"), earlyCtx)
  assert(#earlyCtx.checks == 0, "traffic.start that returned before spawning gives no check 3a result")
  inconclusive(earlyCtx, "check 3a", "traffic never started")
  noFails(earlyCtx, "traffic never started")

  local skipped, skippedCtx = practice({placeSeat = 50, stopSkips = true})
  drive(gapStep(skipped, "check 3a / observe"), skippedCtx)
  assert(#skippedCtx.checks == 0, "traffic.stop that skipped its deletion gives no check 3a result")
  inconclusive(skippedCtx, "check 3a", "stop skipped")
  noFails(skippedCtx, "stop skipped")

  local late, lateCtx = practice({placeSeat = 50, registerLate = true})
  drive(gapStep(late, "check 3a / observe"), lateCtx)
  assert(byCheck(lateCtx)[NAME] and byCheck(lateCtx)[NAME].ok == true,
    "a round car published after traffic opened still counts as the registered round car")
  noFails(lateCtx, "late registration")

  local cleared, clearedCtx = practice({placeSeat = 50, registerLate = true, unregisterBeforeStop = true})
  drive(gapStep(cleared, "check 3a / observe"), clearedCtx)
  assert(byCheck(clearedCtx)[NAME] and byCheck(clearedCtx)[NAME].ok == true,
    "a registration read while the round runs counts even when it is unreadable at traffic start and stop")
  noFails(clearedCtx, "registration read between the traffic operations")

  local swapped, swappedCtx = practice({placeSeat = 50, otherMidRound = true})
  drive(gapStep(swapped, "check 3a / observe"), swappedCtx)
  assert(#swappedCtx.checks == 0, "another car registered in the middle of the round gives no check 3a result")
  inconclusive(swappedCtx, "check 3a", "another car registered mid-round")
  noFails(swappedCtx, "another car registered mid-round")

  local unavailable = {
    {"gameplay_traffic.deleteVehicles", function(w) w.game.gameplay_traffic.deleteVehicles = nil
      w.trafficModule.start = function() w.game.gameplay_traffic.spawnTraffic(3, {}) end
      w.trafficModule.stop = function() end end},
    {"gameplay_traffic.spawnTraffic", function(w) w.game.gameplay_traffic.spawnTraffic = nil
      w.trafficModule.start = function() w.game.gameplay_traffic.deleteVehicles() end end},
    {"MPConfig.getPlayerServerID", function(w) w.game.MPConfig.getPlayerServerID = nil end},
    {"MPVehicleGE.getVehicles", function(w) w.game.MPVehicleGE.getVehicles = nil end},
    {"traffic.roundCarOwners", function(w) w.trafficModule.roundCarOwners = nil end},
  }
  for _, case in ipairs(unavailable) do
    local s, c = practice({placeSeat = 50, mutate = case[2]})
    drive(gapStep(s, "check 3a / observe"), c)
    assert(#c.checks == 0, "check 3a without " .. case[1] .. " gives no result")
    inconclusive(c, "check 3a", "check 3a without " .. case[1])
    noFails(c, "check 3a without " .. case[1])
  end

  local blind = gapWorld(nil)
  blind.game.gameplay_traffic.getTrafficData = nil
  blind.seat, blind.switching = 50, true
  local blindSuite, blindCtx = newRun(blind)
  assert(drive(gapStep(blindSuite, "check 3a / switch into a traffic car"), blindCtx), "the step ends by itself")
  assert(not blindCtx.state.gap.c3a.lobbyCar and hasNote(blindCtx, "inconclusive"), "without traffic data no car counts as a lobby traffic car")
  noFails(blindCtx, "no traffic data")
end

do
  local SEAT, TARGETS = "check 2 seat after the round", "check 3b removeTraffic targets"
  local base = {guardForeign = true, ownAtRepick = true, noSpot = true}
  local function with(extra)
    local options = copyTable(base)
    for key, value in pairs(extra) do options[key] = value end
    return options
  end
  local ctx = watchRun(base)
  local results = byCheck(ctx)
  assert(results[SEAT] and results[SEAT].ok == true and results[TARGETS] and results[TARGETS].ok == true,
    "the full two-client evidence passes checks 2 and 3b")
  noFails(ctx, "full evidence")
  local full = copyTable(ctx.state.gap.watch)

  local function observe(record)
    local world = gapWorld("second")
    local suite, c = newRun(world)
    c.state.gap.watch = record
    gapStep(suite, "check 2 / observe").enter(c)
    gapStep(suite, "check 3b / observe").enter(c)
    return c
  end
  local again = byCheck(observe(copyTable(full)))
  assert(again[SEAT].ok == true and again[TARGETS].ok == true, "the recorded evidence passes on its own")

  local seatFields = {"start", "start.parked", "events", "events.1.cleanup", "events.1.cleanup.own", "events.1.cleanup.parked",
    "events.2.at", "events.2.phase", "events.2.runnerId", "events.2.cleanup", "events.2.cleanup.seat", "events.2.cleanup.seat.id",
    "events.2.cleanup.seat.own", "events.2.cleanup.seat.free", "events.2.cleanup.seat.round", "events.2.cleanup.seat.owner",
    "runnerId", "endAt", "beforeEnd", "beforeEnd.t", "beforeEnd.id", "beforeEnd.own", "beforeEnd.free", "beforeEnd.round",
    "beforeEnd.owner", "beforeEnd.spot", "after", "after.free"}
  for _, field in ipairs(seatFields) do
    local c = observe(without(full, field))
    assert(not byCheck(c)[SEAT], "check 2 without " .. field .. " gives no result")
    assert(hasNote(c, "check 2 inconclusive"), "check 2 without " .. field .. " is inconclusive")
    noFails(c, "check 2 without " .. field)
  end
  local targetFields = {"events", "events.2.phase", "events.2.runnerId", "events.2.cleanup", "events.2.cleanup.seat",
    "events.2.cleanup.seat.id", "events.2.cleanup.seat.own", "events.2.cleanup.seat.free", "events.2.cleanup.seat.round",
    "events.2.cleanup.seat.owner", "events.2.cleanup.returned", "events.2.cleanup.calls", "events.2.cleanup.calls.1",
    "events.2.cleanup.calls.1.own", "events.2.cleanup.calls.1.done"}
  for _, field in ipairs(targetFields) do
    local c = observe(without(full, field))
    assert(not byCheck(c)[TARGETS], "check 3b without " .. field .. " gives no result")
    assert(hasNote(c, "check 3b inconclusive"), "check 3b without " .. field .. " is inconclusive")
    noFails(c, "check 3b without " .. field)
  end

  local stale = copyTable(full)
  stale.beforeEnd.t = stale.endAt - 5
  assert(not byCheck(observe(stale))[SEAT], "a seat sample from long before the round end is not evidence for it")
  local afterEnd = copyTable(full)
  afterEnd.events[2].at = afterEnd.endAt + 1
  assert(not byCheck(observe(afterEnd))[SEAT], "a re-pick received after the round end is no precondition for check 2")
  local seatless = copyTable(full)
  seatless.after = {t = seatless.after.t}
  assert(not byCheck(observe(seatless))[SEAT], "no seat and no free camera after the round is not a returned seat")
  local unknownOwn = copyTable(full)
  unknownOwn.after = {t = unknownOwn.after.t, id = 77, free = false}
  assert(not byCheck(observe(unknownOwn))[SEAT], "a seat of unknown ownership after the round is neither a pass nor a fail")
  local inForeign = copyTable(full)
  inForeign.after = {t = inForeign.after.t, id = 77, own = false, free = false}
  assert(byCheck(observe(inForeign))[SEAT].ok == false, "a seat in another player's car after the round fails check 2")
  local parkedAtStart = copyTable(full)
  parkedAtStart.start.parked = true
  assert(not byCheck(observe(parkedAtStart))[SEAT], "a client that already spectated at the start has no observed entry")
  local foreignAtStart = copyTable(full)
  foreignAtStart.start.id, foreignAtStart.start.own = 76, false
  assert(not byCheck(observe(foreignAtStart))[SEAT], "a client that started in another player's car has no observed entry")
  local foreignUnknown = copyTable(full)
  foreignUnknown.events[2].cleanup.calls[2] = {id = 76, own = false, at = 3}
  foreignUnknown.events[2].cleanup.calls[1].own = nil
  assert(byCheck(observe(foreignUnknown))[TARGETS].ok == false, "a known foreign removal fails check 3b even next to an unknown one")

  local unavailable = {
    {"MPVehicleGE.getOwnMap", function(w) w.game.MPVehicleGE.getOwnMap = nil end, true, false},
    {"an own-car map (getOwnMap returned nil)", function(w) w.game.MPVehicleGE.getOwnMap = function() return nil end end, true, false},
    {"MPVehicleGE.isOwn", function(w) w.game.MPVehicleGE.isOwn = nil end, true, true},
    {"MPVehicleGE.getVehicles", function(w) w.game.MPVehicleGE.getVehicles = nil end, true, true},
    {"traffic.roundCarOwners", function(w) w.trafficModule.roundCarOwners = nil end, true, true},
    {"commands.isFreeCamera", function(w) w.game.commands.isFreeCamera = nil end, true, true},
    {"spectator.spot", function(w) w.spectatorModule.spot = nil end, true, false},
    {"spectator.parked", function(w) w.spectatorModule.parked = nil end, true, false},
  }
  for _, case in ipairs(unavailable) do
    local c = watchRun(with({mutate = case[2]}))
    local r = byCheck(c)
    if case[3] then
      assert(not r[SEAT], "check 2 without " .. case[1] .. " gives no result")
      assert(hasNote(c, "check 2 inconclusive"), "check 2 without " .. case[1] .. " is inconclusive")
    end
    if case[4] then
      assert(not r[TARGETS], "check 3b without " .. case[1] .. " gives no result")
      assert(hasNote(c, "check 3b inconclusive"), "check 3b without " .. case[1] .. " is inconclusive")
    end
    noFails(c, "two-client run without " .. case[1])
  end

  local order = watchRun(with({gameEndsFirst = true}))
  assert(byCheck(order)[SEAT] and byCheck(order)[SEAT].ok == true,
    "the seat evidence from before the round end survives the game clearing round-car ownership first")
  noFails(order, "game handler first")

  local thrown = gapWorld("second")
  local thrownSuite, thrownCtx = newRun(thrown)
  gapStep(thrownSuite, "check 3b / record removeTraffic targets").enter(thrownCtx)
  local originalRemove = thrown.removed
  thrown.game.MPVehicleGE.getOwnMap = function() error("own map unavailable") end
  thrown.seat = 7
  assert(pcall(thrown.trafficModule.removeOwn), "a failing reader inside the recorder never breaks the game's cleanup")
  assert(#originalRemove == 1 and originalRemove[1] == 7, "the game's cleanup still ran")
  assert(thrownCtx.state.gap.cleanups[1].own == nil and thrownCtx.state.gap.cleanups[1].returned == true,
    "an unreadable own-car map stays unknown")
  thrownSuite.cleanup(thrownCtx)
end

print("playtest suite shapes and regressions passed")
