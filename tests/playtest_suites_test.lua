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

function helpers.on(role, step)
  local wrapped = {}
  for k, v in pairs(step) do wrapped[k] = v end
  wrapped.role = role
  wrapped.enter = function(ctx)
    if ctx.role == role and step.enter then return step.enter(ctx) end
  end
  wrapped.poll = function(ctx)
    if ctx.role ~= role or not step.poll then return true end
    return step.poll(ctx)
  end
  if helperSteps[step] then helperSteps[wrapped] = true end
  return wrapped
end
function helpers.request(name, kind, role, opts, timeout)
  return helper(name, {timeout = timeout or 240, kind = kind, target = role, opts = opts, poll = function() return true end})
end
function helpers.waitFor(name, role, signal, timeout)
  assert(type(timeout) == "number" and timeout > 0, "waitFor needs a positive timeout")
  return helper(name, {timeout = timeout, poll = function(ctx) return ctx.signaled(role, signal) end})
end
function helpers.look(name, question)
  assert(nonempty(question), "look needs a question")
  return helper(name, {timeout = 15, question = question, look = true, poll = function() return true end})
end
function helpers.input(name, action)
  return helper(name, {action = action, enter = function() end})
end

local function decodeJson(text)
  local pos = 1
  local function skip() pos = text:find("[^%s]", pos) or #text + 1 end
  local value
  local function str()
    local close = assert(text:find('"', pos + 1, true), "unterminated string")
    local out = text:sub(pos + 1, close - 1)
    assert(not out:find("\\", 1, true), "escapes are not expected in declarations")
    pos = close + 1
    return out
  end
  function value()
    skip()
    local c = text:sub(pos, pos)
    if c == "{" then
      local obj = {}
      pos = pos + 1
      skip()
      if text:sub(pos, pos) == "}" then pos = pos + 1 return obj end
      while true do
        skip()
        assert(text:sub(pos, pos) == '"', "object key expected at " .. pos)
        local key = str()
        skip()
        assert(text:sub(pos, pos) == ":", "colon expected at " .. pos)
        pos = pos + 1
        assert(obj[key] == nil, "duplicate key " .. key)
        obj[key] = value()
        skip()
        local sep = text:sub(pos, pos)
        pos = pos + 1
        if sep == "}" then return obj end
        assert(sep == ",", "comma expected at " .. (pos - 1))
      end
    elseif c == '"' then
      return str()
    elseif text:sub(pos, pos + 3) == "true" then
      pos = pos + 4 return true
    elseif text:sub(pos, pos + 4) == "false" then
      pos = pos + 5 return false
    end
    error("unexpected JSON at " .. pos)
  end
  local result = value()
  skip()
  assert(pos > #text, "trailing JSON content")
  return result
end

local function loadModule(name, env)
  local path = "probes/playtest/suites/" .. name .. ".lua"
  local chunk
  if setfenv then
    chunk = setfenv(assert(loadfile(path)), env)
  else
    chunk = assert(loadfile(path, "t", env))
  end
  return chunk()
end

local function withRequire(env)
  local base = rawget(env, "require")
  local function resolve(name)
    local suite = type(name) == "string" and name:match("^arcadePlaytest/suites/([%w_]+)$")
    if suite then return loadModule(suite, env) end
    return (base or require)(name)
  end
  rawset(env, "require", resolve)
  if not rawget(env, "package") then rawset(env, "package", {loaded = {}}) end
  return env
end

local function loadSuite(name, env, ...)
  local factory = loadModule(name, withRequire(env))
  assert(type(factory) == "function", name .. " needs a factory")
  return factory(helpers, ...)
end

local areaSuites = {"cnr_weather", "cnr_reload", "cnr_rig", "cnr_throttle", "cnr_helicopter", "cnr_howtoplay", "cnr_sight", "cnr_night", "cnr_mapchange"}
local suiteNames = {"cnr_all", "cnr_71", "cnr_83_latejoin", "cnr_night_regression", "cnr_177_displays"}
for _, name in ipairs(areaSuites) do suiteNames[#suiteNames + 1] = name end

local listing = io.popen('ls probes/playtest/suites')
local onDisk = {}
for file in listing:lines() do
  local name = file:match("^(.+)%.lua$")
  if name and name ~= "cnr_lib" then onDisk[name] = true end
end
listing:close()
for _, name in ipairs(suiteNames) do
  assert(onDisk[name], name .. " is missing from the suites folder")
  onDisk[name] = nil
end
assert(not next(onDisk), "suite file not covered by the shape checks: " .. tostring(next(onDisk)))

local function validateClientDeclaration(spec, file)
  local own, extra = 0, 0
  for role, value in pairs(spec) do
    assert(role:match("^[a-z][a-z0-9_]*$"), file .. ": invalid role name " .. role)
    if type(value) == "string" then value = {kind = value} end
    assert(type(value) == "table", file .. ": role " .. role .. " must be a kind or an object")
    for key in pairs(value) do
      assert(key == "kind" or key == "late" or key == "start", file .. ": role " .. role .. " has unknown field " .. key)
    end
    assert(value.kind == "own" or value.kind == "extra", file .. ": role " .. role .. " has invalid kind")
    assert(value.late == nil or type(value.late) == "boolean", file .. ": role " .. role .. " has invalid late")
    assert(value.start == nil or (type(value.start) == "string" and value.start:match("^[%a_][%w_]*$")),
      file .. ": role " .. role .. " has invalid start")
    if value.kind == "own" then own = own + 1 else extra = extra + 1 end
  end
  assert(own == 1, file .. " needs exactly one own role")
  assert(extra <= 2, file .. " has more than two extra roles")
end

local declarations = io.popen('ls probes/playtest/suites')
local declared = 0
for file in declarations:lines() do
  local suite = file:match("^(.+)%.clients%.json$")
  if suite then
    declared = declared + 1
    local handle = assert(io.open("probes/playtest/suites/" .. file))
    local spec = decodeJson(handle:read("a"))
    handle:close()
    local lua = io.open("probes/playtest/suites/" .. suite .. ".lua")
    assert(lua, file .. " has no suite next to it")
    lua:close()
    validateClientDeclaration(spec, file)
  end
end
declarations:close()
assert(declared > 0, "no client declarations found")
for _, bad in ipairs({'{"a": "own", "b": "own"}', '{"A": "own"}', '{"a": {"kind": "own", "late": "yes"}}',
  '{"a": "own", "b": "extra", "c": "extra", "d": "extra"}', '{"a": {"kind": "guest"}}'}) do
  local ok = pcall(function()
    validateClientDeclaration(decodeJson(bad), "fixture")
  end)
  assert(not ok, "the declaration check must refuse " .. bad)
end

for _, name in ipairs(suiteNames) do
  local plain = {assert = true, error = true, ipairs = true, type = true, tostring = true}
  local function unexpected(_, key)
    if plain[key] then return _G[key] end
    error(name .. " accessed global " .. key .. " while loading")
  end
  local steps = loadSuite(name, setmetatable({}, {__index = unexpected, __newindex = unexpected}))
  assert(type(steps) == "table" and #steps > 0, name .. " needs steps")
  assert(type(steps.cleanup) == "function", name .. " needs cleanup")
  local seen = {}
  for _, step in ipairs(steps) do
    assert(nonempty(step.name) and not seen[step.name], name .. " needs unique step names")
    assert(nonempty(step.description), tostring(step.name) .. " needs a description")
    if name ~= "cnr_71" and (waitDurations[step] or 0) > 5 then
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

do
  local env = setmetatable({}, {__index = _G})
  env._G = env
  local car, seat, deleted, commands = {}, nil, false, {}
  car.getID = function() return 7 end
  car.getJBeamFilename = function() return "covet" end
  car.queueLuaCommand = function(_, cmd) commands[#commands + 1] = cmd end
  car.delete = function() deleted = true end
  env.be = {getPlayerVehicle = function() return seat end, getObjectByID = function(_, id) return id == 7 and car end}
  env.core_vehicles = {spawnNewVehicle = function(model, opts)
    assert(model == "covet" and opts.autoEnterVehicle)
    return car
  end}
  local suite = loadSuite("cnr_night_regression", env)
  local function named(name)
    for _, step in ipairs(suite) do if step.name == name then return step end end
    error(name)
  end
  local ctx = {state = {}, t = 0}
  local save = named("save original vehicle lamps")
  save.enter(ctx)
  assert(not save.poll(ctx), "wait for the fixture seat")
  seat = car
  local values = {lights_state = 1}
  local settersWork = false
  local vehicle = setmetatable({electrics = {values = values, setLightsState = function(value)
    if settersWork then values.lights_state = value end
  end}, obj = {getID = car.getID, queueGameEngineLua = function(_, reply) assert(load(reply, nil, "t", env))() end}}, {__index = _G})
  local function tick(step)
    local queue = commands
    commands = {}
    for _, cmd in ipairs(queue) do assert(load(cmd, nil, "t", vehicle))() end
    ctx.t = ctx.t + 0.25
    return step.poll(ctx)
  end
  assert(not tick(save) and tick(save), "save the original lamps only after a vehicle reply")
  local baseline = named("completion baseline")
  baseline.enter(ctx)
  assert(not tick(baseline) and not tick(baseline), "an ignored high-beam write cannot establish the baseline")
  settersWork = true
  suite.cleanup(ctx)
  assert(deleted and not env.cnrNightRegressionLamp, "release the fixture car and reader after an interrupted baseline")
end

local function names(steps)
  local list, set = {}, {}
  for _, step in ipairs(steps) do list[#list + 1] = step.name set[step.name] = true end
  return list, set
end
local allNames, allSet = names(loadSuite("cnr_all", setmetatable({}, {__index = _G})))
local union = {}
for _, name in ipairs(areaSuites) do
  local list = names(loadSuite(name, setmetatable({}, {__index = _G})))
  assert(list[1] == "preflight / connected and idle", name .. " must start with the preflight")
  local restore, mapChange = nil, nil
  for i, stepName in ipairs(list) do
    assert(allSet[stepName], name .. " step missing from cnr_all: " .. stepName)
    union[stepName] = true
    if stepName == "restore / restore host settings" then restore = i end
    if stepName:find("#73 map change", 1, true) and not mapChange then mapChange = i end
  end
  assert(restore, name .. " must restore the host settings")
  if name == "cnr_mapchange" then
    assert(mapChange > restore, "map change leaves the server, so it runs after the restore")
  else
    assert(restore == #list, name .. " must end with the restore")
  end
end
for _, stepName in ipairs(allNames) do assert(union[stepName], "cnr_all step not covered by an area suite: " .. stepName) end
local lastRestore, firstMap
for i, stepName in ipairs(allNames) do
  if stepName == "restore / restore host settings" then lastRestore = i end
  if stepName:find("#73 map change", 1, true) and not firstMap then firstMap = i end
end
assert(lastRestore < firstMap, "cnr_all runs the map change last, after the restore")
local libOk, libError = pcall(loadSuite, "cnr_lib", setmetatable({}, {__index = _G}))
assert(not libOk and tostring(libError):find("library", 1, true), "cnr_lib explains that it is a library")

do
  local server, pid = {}, 7
  helpers.fixtureSession = setmetatable({
    MPCoreNetwork = {isMPSession = function() return true end, getCurrentServer = function() return server end},
    MPConfig = {getPlayerServerID = function() return pid end},
  }, {__index = _G})
  function helpers.afterPreflight(state)
    state.reloadServer, state.reloadPid = server, pid
    return state
  end
end

local function settingsSent(steps, stepName, saved)
  for _, step in ipairs(steps) do
    if step.name == stepName then
      local sent
      local ctx = {state = helpers.afterPreflight({panel = {phase = "idle"}, saved = saved or setmetatable({}, {__index = function() return 1 end}), changed = {}, replies = {}}), t = 0,
        send = function(_, payload) sent = payload.values end,
        fail = function(_, why) error(why) end}
      step.enter(ctx)
      step.poll(ctx)
      return sent
    end
  end
  error("missing step " .. stepName)
end
local allSteps = loadSuite("cnr_all", setmetatable({}, {__index = helpers.fixtureSession}))
local throttleSettings = settingsSent(allSteps, "#12 throttle / #12 throttle settings")
assert(throttleSettings.runnerCountdownSeconds == 3 and throttleSettings.headStartSeconds == 7, "throttle uses the default round timings")
local nightSettings = settingsSent(allSteps, "#12 night sight / #12 night sight settings")
assert(nightSettings.helicopter == false, "night sight turns the helicopter off")

local sightSteps = loadSuite("cnr_all", setmetatable({}, {__index = _G}))
for _, group in ipairs({"#12 daylight sight", "#12 night sight"}) do
  local freeze, unfreeze
  for _, step in ipairs(sightSteps) do
    if step.name == group .. " / freeze AI" then freeze = true end
    if step.name == group .. " / unfreeze AI" then unfreeze = true end
  end
  assert(freeze and unfreeze, group .. " must freeze and unfreeze AI")
end

local settingsSteps = loadSuite("cnr_all", setmetatable({}, {__index = helpers.fixtureSession}))
local stormSettings = 0
for _, step in ipairs(settingsSteps) do
  if step.timeout and step.name:find("settings", 1, true) then
    local sent
    local saved = setmetatable({}, {__index = function() return 1 end})
    local ctx = {state = helpers.afterPreflight({panel = {phase = "idle"}, saved = saved, changed = {}, replies = {}}), t = 0,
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
}, {__index = helpers.fixtureSession})
local steps = loadSuite("cnr_all", game)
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
do
  local env = setmetatable({vec3 = game.vec3}, {__index = _G})
  env._G = env
  local position = game.vec3(0, -640, 1200)
  local vehicle = {getPosition = function() return position end, getID = function() return 7 end,
    getVelocity = function() return {length = function() return 0 end} end,
    queueLuaCommand = function() end, getRefNodeId = function() return 0 end,
    setClusterPosRelRot = function(_, _, x, y, z) position = game.vec3(x, y, z) end,
    applyClusterVelocityScaleAdd = function() end}
  local seated, assignedKey = vehicle, nil
  local vehicles = {}
  env.MPConfig = {getPlayerServerID = function() return 3 end}
  env.MPVehicleGE = {getVehicles = function() return vehicles end}
  local function panel() end
  env.copsAndRobbers = {panel = panel}
  env.require = function(name)
    if name == "copsAndRobbers/game" then return {ownVehicle = function() return seated end} end
    if name == "copsAndRobbers/traffic" then return {roundCar = function(pid)
      assert(pid == 3)
      return assignedKey
    end} end
    assert(name == "copsAndRobbers/apps")
    return {isOpen = function() return false end}
  end
  local units = "imperial"
  env.settings = {getValue = function() return units end, setValue = function(_, value) units = value end}
  env.core_environment = {getGravity = function() return -9.81 end}
  env.be = {queueJS = function() end, getObjectByID = function(_, id) if id == 7 then return vehicle end end}
  env.jsonEncode = function(value) return value end
  local response
  env.TriggerClientEvent = function(name, data) if name == "cnr_stationList" then response = data end end
  local reports = {{data = {pos = {x = 0, y = 0, z = 1200}}, at = 0}}
  local ctx = {role = "you", t = 10, state = {}, pass = function() end, listen = function() end,
    send = function() end, events = function() return reports end}
  local suite, byName = loadSuite("cnr_177_displays", env), {}
  for _, step in ipairs(suite) do byName[step.name] = step end
  byName["you listens"].enter(ctx)
  assert(units == "metric")
  local s = ctx.state
  local go, signals = 0, {}
  ctx.send = function(_, msg) if msg.text == "go" then go = go + 1 end end
  ctx.store = {get = function() return "Guest" end}
  ctx.signal = function(name) signals[ctx.role .. "/" .. name] = true end
  ctx.signaled = function(role, name) return signals[role .. "/" .. name] end
  s.panel = {can = {go = true}}
  local start = byName["start chase"]
  start.enter(ctx)
  start.poll(ctx)
  assert(go == 0, "random-car GO must wait even when the panel enables it immediately")
  local release = byName["release ready cars"]
  for _, role in ipairs({"you", "runner"}) do
    ctx.role = role
    local ready = byName[role .. " confirms round car"]
    s.setup, assignedKey, seated = nil, nil, nil
    assert(not ready.poll(ctx), "wait for round setup")
    s.setup = {role = role == "you" and "cop" or "runner"}
    seated = vehicle
    assert(not ready.poll(ctx), "an unrelated owned seat before assignment is insufficient")
    assignedKey = "3-1"
    vehicles[assignedKey] = {gameVehicleID = 7, isSpawned = false}
    assert(not ready.poll(ctx), "wait for the assigned car to spawn")
    vehicles[assignedKey].isSpawned = true
    seated = {getID = function() return 19 end}
    assert(not ready.poll(ctx), "another owned car cannot stand in for the assigned car")
    seated = nil
    assert(not ready.poll(ctx), "wait for the assigned seat")
    seated = vehicle
    assert(ready.poll(ctx), "signal readiness from the assigned seat")
    if role == "you" then
      assert(not release.poll(ctx) and go == 0, "GO must also wait for the guest")
    end
  end
  ctx.role = "you"
  seated = nil
  assert(not release.poll(ctx), "recheck the host's seat before GO")
  seated = vehicle
  assert(release.poll(ctx) and go == 1, "both assigned clients are ready")
  s.released, s.setup = true, {role = "cop"}
  seated = {getID = function() return 19 end}
  assert(not byName["you takes position"].poll(ctx) and not s.vehicle, "never capture or move an unrelated seat")
  seated = vehicle
  local placeCop = byName["you takes position"]
  assert(not placeCop.poll(ctx) and s.vehicle == vehicle, "capture the assigned car and move it into place")
  assert(placeCop.poll(ctx), "require a stationary cop at the placement point")
  local wirePoint = game.vec3(1.7, -2.4, 1200.8)
  local acquire = byName["acquire then lose sight"]
  assert(not acquire.poll(ctx), "ignore reports from before the runner settled")
  reports[#reports + 1] = {data = {live = true, pos = game.vec3(8, 0, 1200)}, at = -3}
  assert(not acquire.poll(ctx), "one report cannot prove the runner is stationary")
  reports[#reports + 1] = {data = {live = true, pos = wirePoint}, at = -2}
  assert(not acquire.poll(ctx), "wait while live positions are changing")
  reports[#reports + 1] = {data = {live = true, pos = wirePoint}, at = -1}
  assert(acquire.poll(ctx), "acquire the stationary live point with a nonzero center-of-gravity offset")
  assert(position:distance(wirePoint + game.vec3(0, -640, 0)) < 0.001, "place the cop south of the wire point")
  local lost = byName["record single lost sighting"]
  reports[#reports + 1] = {data = {pos = game.vec3(0, 0, 1200)}, at = 0}
  assert(not pcall(lost.poll, ctx), "reject a lost point at the reference node instead of the observed live point")
  reports[#reports].data.pos = wirePoint
  table.insert(reports, #reports, {data = {live = true, pos = wirePoint + game.vec3(40, 0, 0)}, at = -0.5})
  assert(not pcall(lost.poll, ctx), "reject an intervening live position even when the loss returns to the anchor")
  reports[#reports - 1].data.pos = wirePoint
  assert(lost.poll(ctx), "accept stationary reports through loss")
  local hud = byName["hidden movement keeps reading"]
  hud.enter(ctx)
  env.cnrDisplayReading(s.token, 1)
  assert(not hud.poll(ctx), "a reset age must not pass")
  env.cnrDisplayReading(s.token, 10)
  assert(hud.poll(ctx), "the age must come from the original packet")
  reports[#reports + 1] = reports[1]
  assert(not pcall(hud.poll, ctx), "an extra sight report invalidates the run")

  byName["isolate panel fixtures"].enter(ctx)
  local inside, outside = byName["station at 50 m"], byName["station at 50.4 m"]
  inside.enter(ctx)
  env.copsAndRobbers.panel({action = "stations"})
  local firstToken, firstMap = s.token, response.map
  env.cnrDisplayReading(firstToken, 1)
  assert(inside.poll(ctx))
  outside.enter(ctx)
  env.cnrDisplayReading(firstToken, 1)
  assert(not outside.poll(ctx), "old DOM replies cannot authorize the next check")
  env.cnrDisplayReading(s.token, 1)
  assert(not outside.poll(ctx), "a DOM verdict without a fresh station response cannot pass")
  local measured = position
  position = s.station - game.vec3(50, 0, 0)
  env.copsAndRobbers.panel({action = "stations"})
  assert(response.map == firstMap and not outside.poll(ctx), "refuse a request sampled at the old position")
  position = measured
  env.copsAndRobbers.panel({action = "stations"})
  assert(response.map ~= firstMap and outside.poll(ctx), "new position requires its own station response")
  suite.cleanup(ctx)
  assert(units == "imperial" and env.copsAndRobbers.panel == panel and not env.cnrDisplayReading)
end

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
local recordChecks = {}
local recordCtx = {state = {spawnedTruckId = 101, spawnedTrailerId = 102}, t = 0, pass = function() end, fail = function(_, why) error(why) end,
  check = function(name, ok) recordChecks[name] = ok end}
steps[indexOf("#12 spectating with a rig / record hitch and poses")].enter(recordCtx)
assert(recordCtx.state.truckPose.pos.x == 15 and recordCtx.state.trailerPose.pos.y == -13,
  "poses come from the verified spawned rig, not whatever the player drives now")
assert(recordChecks["rig stands at an angle"] == false, "a straight rig fails the angle check, so a straightening restore cannot pass unnoticed")
local savedTrailerDirection = trailer.getDirectionVector
trailer.getDirectionVector = function() return game.vec3(0.5, 0.866, 0) end
recordChecks = {}
steps[indexOf("#12 spectating with a rig / record hitch and poses")].enter(recordCtx)
assert(recordChecks["rig stands at an angle"] == true, "a rig bent by 30 degrees passes the angle check")
trailer.getDirectionVector = savedTrailerDirection
assert(steps[indexOf("#12 spectating with a rig / bend the hitched rig")].active({state = {autoHitched = true}}) == true,
  "after an automatic hitch the player still bends the rig")
assert(steps[indexOf("#12 spectating with a rig / bend the hitched rig")].active({state = {}}) == false,
  "the manual hitch prompt already asks for the angle")
local swapped = {getID = function() return 103 end, getJBeamFilename = function() return "dryvan" end,
  getPosition = function() return game.vec3(15, -13, 3) end, getDirectionVector = function() return direction end}
game.be.getObjectByID = function(_, id) return id == 101 and truck or id == 103 and swapped or id == 401 and otherTruck or id == 402 and otherTrailer end
game.core_trailerRespawn.getTrailerData = function() return {[101] = {trailerId = 103}, [401] = {trailerId = 402}} end
local recordFailure
local wrongRecord = {state = {spawnedTruckId = 101, spawnedTrailerId = 102}, t = 0, pass = function() end,
  fail = function(_, why) recordFailure = why end, check = function() end}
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

do
  local savedGame = {}
  for _, key in ipairs({"require", "be", "spawn", "castRayStatic", "quatFromDir", "getMissionFilename", "arcade", "core_vehicles", "core_trailerRespawn"}) do
    savedGame[key] = rawget(game, key)
  end
  local level = "/levels/west_coast_usa/info.json"
  game.getMissionFilename = function() return level end
  assert(type(steps.SPOTS) == "table" and steps.SPOTS.west_coast_usa, "spots table for West Coast USA")
  local spots = steps.SPOTS.west_coast_usa
  for _, key in ipairs({"lookBack", "side", "wall", "rainCovered", "rainOpen", "helicopter", "nightLit", "nightDark", "rig"}) do
    assert(spots[key], "missing spot " .. key)
  end
  local function flat(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
  assert(math.abs(flat(spots.lookBack.player, spots.lookBack.runner) - 260) < 1, "runner 260 m behind the player")
  assert(math.abs(flat(spots.wall.player, spots.wall.runner) - 130) < 1, "wall runner 130 m away")
  local lb, sd = spots.lookBack.player, spots.side.player
  assert(lb.x == sd.x and lb.y == sd.y and lb.z == sd.z, "side test keeps the player position")
  assert(math.abs(lb.dx * sd.dx + lb.dy * sd.dy) < 0.01, "side test turns the car 90 degrees")
  assert(spots.side.runner == spots.lookBack.runner or flat(spots.side.runner, spots.lookBack.runner) == 0, "same runner spot")

  local cars, teleports, up = {}, {}, nil
  local function fakeCar(id, x, y, z)
    local car = {pos = game.vec3(x, y, z), speed = 0, commands = {}}
    car.getID = function() return id end
    car.getPosition = function() return car.pos end
    car.getDirectionVector = function() return game.vec3(0, 1, 0) end
    car.getVelocity = function() return {length = function() return car.speed end} end
    car.queueLuaCommand = function(_, text) car.commands[#car.commands + 1] = text end
    car.setPositionRotation = function(_, x, y, z, rx, ry, rz, rw)
      car.pos = game.vec3(x, y, z)
      teleports[#teleports + 1] = {obj = car, pos = car.pos, rot = {x = rx, y = ry, z = rz, w = rw}, via = "set"}
    end
    cars[id] = car
    return car
  end
  local playerCar, runnerCar, copCar = fakeCar(1, 0, 0, 0), fakeCar(201, 500, 500, 10), fakeCar(202, 600, 600, 10)
  local aiList = {{obj = runnerCar, role = "runner", id = 1, reported = true}, {obj = copCar, role = "cop", id = 2, reported = true}}
  local fakeAi = {objects = function() return aiList end, penalty = function() end, releaseRunner = function() end, releaseCops = function() end}
  local lampBonus, streetOf = 50, function(center) return math.abs(center.x - spots.nightLit.x) < 1 and 1 or 0 end
  local indexBegun, indexDone, advances = false, false, 0
  local fakes = {
    ["copsAndRobbers/ai"] = fakeAi,
    ["copsAndRobbers/sightConditions"] = {sample = function() return 0, false, 0.001, 1 end},
    ["arcade/streetLights"] = {strength = function(center) return indexDone and streetOf(center) or 0 end,
      beginMissionIndex = function() indexBegun = true end,
      advance = function() if indexBegun then advances = advances + 1 if advances >= 3 then indexDone = true end end end},
    ["copsAndRobbers/visibility"] = {range = function(max, gaze, forward, day, lamps, street)
      assert(max == 400 and gaze == 1 and forward == 1 and day == 0, "night range inputs")
      return 100 + (lamps and lampBonus or 0) + 80 * street
    end},
  }
  local sentToServer = {}
  local fakeGame = {sendServer = function(event, payload) sentToServer[#sentToServer + 1] = {event = event, payload = payload} end}
  fakes["copsAndRobbers/game"] = fakeGame
  game.require = function(name) return fakes[name] or require(name) end
  local blocked = false
  game.castRayStatic = function(origin, direction, distance)
    if direction.z == -1 then return 3.5 end
    if blocked then return distance / 2 end
    return distance
  end
  game.quatFromDir = function(d, upVector) up = upVector return {x = d.x, y = d.y, z = d.z, w = 1} end
  game.spawn = {safeTeleport = function(obj, pos, rot) obj.pos = pos teleports[#teleports + 1] = {obj = obj, pos = pos, rot = rot, via = "safe"} end}
  local rotationStub = {__mul = function(_, rot) return rot end}
  game.quat = function()
    return setmetatable({inversed = function(self) return self end}, rotationStub)
  end
  playerCar.getRefNodeId = function() return 7 end
  playerCar.getClusterRotationSlow = function(_, node) assert(node == 7) return {} end
  playerCar.setClusterPosRelRot = function(_, node, x, y, z)
    assert(node == 7)
    playerCar.pos = game.vec3(x, y, z)
    teleports[#teleports + 1] = {via = "cluster"}
  end
  playerCar.applyClusterVelocityScaleAdd = function(_, node, scale, x, y, z)
    assert(node == 7 and scale == 0 and x == 0 and y == 0 and z == 0)
  end
  local entered
  game.be = {getPlayerVehicle = function() return playerCar end, getObjectByID = function(_, id) return cars[id] end,
    enterVehicle = function(_, index, car) entered = car end}
  local roofedPos
  game.arcade = {conditions = {roofedAt = function(pos) roofedPos = pos return math.abs(pos.x - spots.rainCovered.x) < 1 end}}

  local function newCtx()
    local c = {state = helpers.afterPreflight({panel = {phase = "running"}, sightRows = {}}), t = 0, checks = {}, notes = {}, started = 0}
    c.check = function(name, ok) c.checks[name] = ok end
    c.pass = function(name) c.checks[name] = true end
    c.note = function(text) c.notes[#c.notes + 1] = text end
    c.skips = {}
    c.skip = function(name, why) c.skips[name] = why end
    c.fail = function(_, why) error(why) end
    c.elapsed = function() return c.t - c.started end
    return c
  end
  local function step(name) return steps[indexOf(name)] end
  local function start(name, c)
    local s = step(name)
    c.started = c.t
    s.enter(c)
    return s
  end
  local function near(a, b) return math.abs(a - b) < 0.01 end

  local c = newCtx()
  assert(step("#12 daylight sight / stop on straight").active(c) == false, "no drive prompt on West Coast USA")
  assert(step("#12 daylight sight look-back / place at look-back spot").active(c) == true, "spot steps run on West Coast USA")
  for _, name in ipairs({"#12 daylight sight / stop on straight", "#12 daylight sight / freeze AI", "#12 daylight sight / look back",
      "#12 daylight sight / side street", "#73 rain roof / rain under cover", "#12 helicopter at dusk / drive downtown",
      "#12 night sight / sample night ranges", "#12 night sight / night ranges"}) do
    assert(step(name).active(c) == false, name .. " is replaced by fixed spots on West Coast USA")
  end
  for _, s in ipairs(steps) do
    if s.name:find("#12 night sight", 1, true) and s.ask then assert(not s.active(c), "night sight asks nothing: " .. s.name) end
  end
  level = "/levels/gridmap_v2/info.json"
  for _, name in ipairs({"#12 daylight sight / stop on straight", "#12 daylight sight / freeze AI", "#12 daylight sight / look back",
      "#12 daylight sight / side street", "#73 rain roof / rain under cover", "#12 helicopter at dusk / drive downtown",
      "#12 night sight / sample night ranges", "#12 night sight / night ranges"}) do
    assert(step(name).active(c) == true, name .. " keeps its prompt on other levels")
  end
  for _, name in ipairs({"#12 daylight sight look-back / place at look-back spot", "#12 daylight sight wall / check wall sight",
      "#73 rain roof / place at covered spot", "#12 helicopter at dusk / place at helicopter spot", "#12 night sight dark / measure night ranges",
      "#12 night sight dark / stop round", "#12 night sight dark / unfreeze AI", "#12 night sight lit / stop round"}) do
    assert(step(name).active(c) == false, name .. " is skipped without spots")
  end
  local before = #teleports
  local gridCtx = newCtx()
  gridCtx.state.releaseSeen = true
  step("#12 daylight sight look-back / place at look-back spot").enter(gridCtx)
  assert(#teleports == before and step("#12 daylight sight look-back / place at look-back spot").poll(gridCtx) == true, "spot steps do nothing on another level")
  step("#12 daylight sight / freeze AI").enter(gridCtx)
  assert(#teleports == before + 1 and teleports[#teleports].obj == runnerCar, "the old freeze step still runs on another level")
  steps.cleanup(gridCtx)
  do
    game._G = game
    local globalLog = function() end
    game.log = globalLog
    local sight = {
      lookDirection = function(car) return car:getDirectionVector(), car:getDirectionVector() end,
      visible = function(observer, target) return true, observer:distance(target) end,
    }
    local visibility = {
      bearing = function() return 1 end,
      range = function(_, _, _, _, lamps, street) return 100 + (lamps and 50 or 0) + 80 * street end,
    }
    fakes["copsAndRobbers/sight"] = sight
    local originalVisibility = fakes["copsAndRobbers/visibility"]
    fakes["copsAndRobbers/visibility"] = visibility
    fakes["copsAndRobbers/sightConditions"].reset = function() end
    local originalVisible = sight.visible
    local function observe(lamps, street)
      local observer, target = copCar:getPosition(), playerCar:getPosition()
      local gaze, forward = sight.lookDirection(copCar)
      local delta = target - observer
      local range = visibility.range(400, visibility.bearing(gaze, delta), visibility.bearing(forward, delta), 0, lamps, street)
      sight.visible(observer, target, gaze, range)
    end
    local emitted, unloads = 0, 0
    local function loadProbe()
      return assert(loadfile("probes/playtest/optional/cnrCopSightProbe.lua", "t", setmetatable({
        log = function(_, tag, message)
          if tag == "cnrCopSightProbe" and message:match("^observation ") then emitted = emitted + 1 end
        end,
        jsonEncode = function() return "{}" end,
      }, {__index = game})))()
    end
    local preloaded = loadProbe()
    for _, scenario in ipairs({"available", "partial", "timed out", "owned", "silent", "trace failed", "old probe", "missing"}) do
      game.cnrCopSightProbe = preloaded
      if scenario == "missing" or scenario == "owned" then game.cnrCopSightProbe = nil end
      if scenario == "trace failed" then
        game.cnrCopSightProbe = loadProbe()
        game.cnrCopSightProbe.trace = function() error("probe incompatible") end
      end
      if scenario == "old probe" then game.cnrCopSightProbe = {trace = function() end} end
      game.extensions = {
        isExtensionLoaded = function() return game.cnrCopSightProbe ~= nil end,
        load = function()
          if scenario == "owned" then game.cnrCopSightProbe = loadProbe() end
        end,
        unload = function()
          unloads = unloads + 1
          game.cnrCopSightProbe.onExtensionUnloaded()
          game.cnrCopSightProbe = nil
        end,
      }
      local rc = newCtx()
      local toast
      rc.toast = function(message) toast = message end
      start("#12 night sight / record night sight lines", rc)
      assert(game.log == globalLog, "sight capture leaves the GE logger alone")
      local sample = start("#12 night sight / sample night ranges", rc)
      fakeGame.sendServer("cnr_sight", {aiId = 2, seen = true})
      if scenario == "available" or scenario == "partial" or scenario == "timed out" or scenario == "owned" then
        local count = emitted
        observe(false, 0)
        assert(emitted == count + 1, "the real probe emitted an observation through its extension logger")
        assert(rc.notes[#rc.notes] == "cnrCopSightProbe observation {}", "the suite receives the observation directly from the probe")
      end
      if scenario == "available" or scenario == "owned" then
        observe(false, 1)
        observe(true, 0)
      end
      if scenario == "timed out" then
        rc.t = sample.timeout
        sample.onTimeout(rc)
        observe(true, 0)
      end
      start("#12 night sight / show captured lines", rc)
      local question = step("#12 night sight / night ranges").question
      assert(rc.state.sightRows[1] == "cnr_sight cop 2: runner in sight" and #rc.state.sightRows == 1, "range rows do not replace transitions")
      if scenario == "available" or scenario == "owned" then
        for _, reading in ipairs({"100 m", "150 m", "180 m"}) do
          assert(question:find(reading, 1, true) and toast:find(reading, 1, true), "show the measured range in the prompt and toast: " .. reading)
        end
      else
        assert(question:find("unavailable", 1, true) and question:find("Skip", 1, true), "incomplete readings are reported honestly")
        if scenario == "partial" or scenario == "timed out" then
          assert(question:find("100 m", 1, true) and not question:find("150 m", 1, true), "show only readings taken during sampling")
        end
      end
      steps.cleanup(rc, true)
      assert(game.log == globalLog, "cleanup preserves the GE logger")
      if scenario == "available" or scenario == "partial" then
        local count, notes = emitted, #rc.notes
        rc.t = rc.t + 3
        observe(true, 0)
        assert(emitted == count + 1 and #rc.notes == notes, "cleanup detaches the suite from the preloaded probe")
      end
      if scenario == "timed out" or scenario == "silent" then preloaded.onExtensionUnloaded() end
    end
    assert(unloads == 1 and sight.visible == originalVisible, "cleanup unloads only the suite-owned probe and restores the original observer")
    game.cnrCopSightProbe, game.extensions, game.log = nil, nil, nil
    fakes["copsAndRobbers/visibility"] = originalVisibility
    sentToServer = {}
  end
  teleports = {}
  level = "/levels/west_coast_usa/info.json"

  c = newCtx()
  start("#12 daylight sight look-back / freeze all AI", c)
  assert(runnerCar.commands[1] == 'ai.setMode("disabled") controller.setFreeze(1)' and copCar.commands[1] == runnerCar.commands[1], "freeze all AI before placing")
  start("#12 daylight sight look-back / place at look-back spot", c)
  assert(#teleports == 2 and teleports[1].obj == playerCar and teleports[2].obj == runnerCar, "place the player and the runner")
  assert(teleports[1].via == "set", "the player's car is moved without a vehicle reset, which the game would undo during a round")
  assert(teleports[2].via == "safe", "AI cars keep the safe teleport")
  assert(near(playerCar.pos.x, lb.x) and near(playerCar.pos.y, lb.y) and near(playerCar.pos.z, lb.z), "player stands on the ground at the spot")
  local r = spots.lookBack.runner
  assert(near(runnerCar.pos.x, r.x) and near(runnerCar.pos.y, r.y) and near(runnerCar.pos.z, r.z), "runner stands at its spot")
  local norm = math.sqrt(lb.dx ^ 2 + lb.dy ^ 2)
  assert(near(teleports[1].rot.x, lb.dx / norm) and near(teleports[1].rot.y, lb.dy / norm) and up.z == 1, "rotation follows the heading")
  assert(c.state.placed[1] == 1 and c.state.placed[2] == 201, "placed cars are tracked")

  local settle = start("#12 daylight sight look-back / settle at look-back spot", c)
  assert(settle.timeout == 30, "settle times out after 30 s")
  playerCar.speed = 5
  c.t = 0
  assert(not settle.poll(c), "a moving car is not settled")
  playerCar.speed = 0
  c.t = 1
  assert(not settle.poll(c), "quiet period starts")
  c.t = 1.9
  assert(not settle.poll(c), "not quiet for a full second yet")
  playerCar.speed = 25000
  c.t = 2
  assert(not settle.poll(c), "garbage speed readings are ignored")
  playerCar.speed = 0
  c.t = 2.1
  assert(settle.poll(c), "settled after a second below 0.3 m/s")
  settle = start("#12 daylight sight look-back / settle at look-back spot", c)
  playerCar.speed = 25000
  c.t = 3
  assert(not settle.poll(c), "a garbage first reading never counts as moving or still")
  playerCar.speed, c.t = 0.31, 3.5
  assert(not settle.poll(c), "0.31 m/s is still moving")
  playerCar.speed, c.t = 0.29, 4
  assert(not settle.poll(c))
  c.t = 5
  assert(settle.poll(c), "0.29 m/s counts as still")
  do
    local held = playerCar.pos
    playerCar.pos = game.vec3(held.x + 900, held.y, held.z)
    local pc = newCtx()
    pc.state.placed, pc.state.placedTargets = c.state.placed, c.state.placedTargets
    local held_settle = start("#12 daylight sight look-back / settle at look-back spot", pc)
    playerCar.speed = 0
    pc.t = 6
    held_settle.poll(pc)
    pc.t = 7.1
    local ok, err = pcall(held_settle.poll, pc)
    assert(not ok and tostring(err):find("placement did not hold", 1, true), "a car the game sent back fails the leg instead of passing quietly")
    playerCar.pos = held
  end

  c.t = 10
  local stays = start("#12 daylight sight look-back / AI stays put", c)
  c.t = 12
  assert(not stays.poll(c), "watch the AI for three seconds")
  c.t = 13
  assert(stays.poll(c) and c.checks["AI stays put"] == true, "frozen AI stays put")
  stays = start("#12 daylight sight look-back / AI stays put", c)
  runnerCar.pos = game.vec3(runnerCar.pos.x + 2, runnerCar.pos.y, runnerCar.pos.z)
  c.t = 16
  assert(stays.poll(c) and c.checks["AI stays put"] == false, "an AI car that moves 2 m fails the check")

  local function sightLeg(label, rows, expected, before)
    local lc = newCtx()
    lc.state.sightRows = {before or "cnr_sight cop human: runner out of sight (54 m)"}
    start("#12 daylight sight " .. label .. " / mark " .. label .. " sight", lc)
    for _, row in ipairs(rows) do lc.state.sightRows[#lc.state.sightRows + 1] = row end
    start("#12 daylight sight " .. label .. " / check " .. label .. " sight", lc)
    return lc.checks[expected]
  end
  local IN, OUT = "cnr_sight cop human: runner in sight (46 m)", "cnr_sight cop human: runner out of sight (54 m)"
  assert(sightLeg("look-back", {}, "look-back sight") == false, "no sight at all fails the look back")
  assert(sightLeg("look-back", {IN}, "look-back sight") == true, "sight acquired while looking back")
  assert(sightLeg("look-back", {}, "look-back sight", IN) == false, "a runner already in sight while facing away fails the look back")
  assert(sightLeg("look-back", {OUT, IN}, "look-back sight", IN) == false, "a runner in sight while facing away fails even if it is seen again")
  assert(sightLeg("side", {IN, OUT}, "side sight") == true, "sight in then out at the side spot")
  assert(step("#12 daylight sight side / side sight").question:find("to your right", 1, true), "the runner stands to the right at the side spot (seen in game)")
  assert(sightLeg("side", {OUT}, "side sight", IN) == false, "sight carried over and then lost is not a new acquisition on the left")
  assert(sightLeg("side", {OUT, IN, OUT}, "side sight", IN) == true, "forward, left, forward after carried sight counts")
  assert(sightLeg("side", {OUT, IN}, "side sight") == false, "out then in is not acquire-then-lose")
  assert(sightLeg("side", {IN}, "side sight") == false, "sight that is never lost fails")
  assert(sightLeg("wall", {}, "wall sight") == true, "no sight behind the wall")
  do
    local wc = newCtx()
    wc.state.sightRows = {}
    start("#12 daylight sight wall / mark wall sight", wc)
    start("#12 daylight sight wall / check wall sight", wc)
    assert(wc.checks["wall sight"] == false, "a wall round without any human sight report cannot pass")
  end
  assert(sightLeg("wall", {IN}, "wall sight") == false, "sight through the wall fails")
  assert(sightLeg("wall", {}, "wall sight", IN) == false, "sight acquired while settling and never lost fails the wall")
  assert(sightLeg("wall", {OUT}, "wall sight", IN) == false, "sight at the mark that is lost while orbiting still fails the wall")
  do
    local rc = newCtx()
    local originalSend = fakeGame.sendServer
    local savedExtensions = game.extensions
    game.extensions = {isExtensionLoaded = function() return false end, load = function() end, unload = function() end}
    start("#12 daylight sight look-back / record sight lines", rc)
    assert(fakeGame.sendServer ~= originalSend, "recording taps the game's sight report to the server")
    fakeGame.sendServer("cnr_sight", {seen = true})
    fakeGame.sendServer("cnr_sight", {seen = true})
    fakeGame.sendServer("cnr_sight", {seen = true, aiId = -10, instance = 3})
    fakeGame.sendServer("cnr_sight", {seen = false})
    fakeGame.sendServer("cnr_panel", {action = "open"})
    local rows = rc.state.sightRows
    assert(#rows == 3, "one row per change, per observer")
    assert(rows[1] == "cnr_sight cop human: runner in sight", "human acquisition is recorded")
    assert(rows[2] == "cnr_sight cop -10: runner in sight", "AI cop acquisition is recorded with its id")
    assert(rows[3] == "cnr_sight cop human: runner out of sight", "human loss is recorded")
    assert(steps.lastSightState(rc, -10) == "in" and steps.lastSightState(rc, "human") == "out", "states read back from the recorded rows")
    assert(#sentToServer == 5 and sentToServer[5].event == "cnr_panel", "every report still reaches the server")
    steps.cleanup(rc)
    assert(fakeGame.sendServer == originalSend, "cleanup puts the original sendServer back")
    game.extensions = savedExtensions
  end
  local function before(groupName, first, second)
    return indexOf(groupName .. " / " .. first) < indexOf(groupName .. " / " .. second)
  end
  assert(before("#12 daylight sight", "record sight lines", "go"), "daylight recording starts before GO, so earlier sight is known")
  for _, leg in ipairs({"look-back", "side", "wall"}) do
    local g = "#12 daylight sight " .. leg
    assert(before(g, "practice prep", "go") and before(g, "record sight lines", "go") and before(g, "go", "place at " .. leg .. " spot")
      and before(g, "place at " .. leg .. " spot", "stop round"), "each daylight leg runs in its own round: prep, recording, GO, placement, stop")
  end
  assert(before("#12 night sight dark", "go", "place at dark spot, lamps off") and before("#12 night sight lit", "go", "place at lit spot, lamps off"),
    "the dark and the lit spot each get their own round")
  assert(before("#73 rain roof open", "go", "place at open spot"), "the open rain spot gets its own round")
  assert(before("#73 rain roof", "wait for release", "place at covered spot") and before("#73 rain roof open", "wait for release", "place at open spot"),
    "the rain placements wait for the actual release")
  assert(before("#12 night sight lit", "turn the cop toward you", "settle after the turn") and before("#12 night sight lit", "settle after the turn", "lit, lamps off: cop must see"),
    "the cop's final position is checked after the turn, before the lit check")
  assert(before("#12 night sight", "record night sight lines", "go") and before("#12 night sight dark", "record night sight lines", "go")
    and before("#12 night sight lit", "record night sight lines", "go"), "night recording starts before GO, so earlier sight is known")
  local lastState = steps.lastSightState
  assert(lastState({state = {sightRows = {"cnr_sight cop -10: runner in sight (125 m)"}}}, -10) == "in", "negative AI ids are read")
  assert(lastState({state = {sightRows = {"cnr_sight cop -10: runner in sight (125 m)", "cnr_sight cop -11: runner out of sight (9 m)"}}}, -10) == "in", "another cop's line does not count")
  assert(lastState({state = {sightRows = {"cnr_sight cop -1: runner in sight (125 m)"}}}, -10) == nil, "a prefix of another id does not count")
  assert(lastState({state = {sightRows = {"cnr_sight cop human: runner in sight (5 m)", "cnr_sight cop human: runner out of sight (5 m)"}}}, "human", 1) == "in", "state up to a row")
  c = newCtx()
  start("#12 daylight sight side / place at side spot", c)
  assert(near(playerCar.pos.x, sd.x) and near(teleports[#teleports - 1].rot.x, spots.side.player.dx / math.sqrt(spots.side.player.dx ^ 2 + spots.side.player.dy ^ 2)), "turn the player 90 degrees at the side spot")
  start("#12 daylight sight wall / place at wall spot", c)
  assert(near(playerCar.pos.x, spots.wall.player.x) and near(runnerCar.pos.x, spots.wall.runner.x), "place both at the wall spot")

  c = newCtx()
  start("#73 rain roof / place at covered spot", c)
  assert(near(playerCar.pos.x, spots.rainCovered.x) and near(playerCar.pos.z, spots.rainCovered.z), "place the player at the covered spot")
  start("#73 rain roof / check roof overhead", c)
  assert(c.checks["under a roof"] == true and roofedPos == playerCar.pos, "roofedAt is true at the covered spot")
  start("#73 rain roof open / place at open spot", c)
  start("#73 rain roof open / check open sky", c)
  assert(c.checks["open sky"] == true, "roofedAt is false at the open spot")
  assert(step("#73 rain roof / rain quiet under cover").question == "Is the rain quiet here?" and
    step("#73 rain roof open / rain back in the open").question == "Does the rain come back?", "rain questions")

  c = newCtx()
  local commandsBefore, copCommandsBefore = #runnerCar.commands, #copCar.commands
  start("#12 helicopter at dusk / place at helicopter spot", c)
  local h = spots.helicopter
  assert(near(playerCar.pos.x, h.x) and near(playerCar.pos.y, h.y), "player at the helicopter spot")
  local hn = math.sqrt(h.dx ^ 2 + h.dy ^ 2)
  assert(near(runnerCar.pos.x, h.x + h.dx / hn * 80) and near(runnerCar.pos.y, h.y + h.dy / hn * 80), "runner 80 m ahead")
  assert(#runnerCar.commands == commandsBefore and #copCar.commands == copCommandsBefore, "the helicopter runner is not frozen")
  assert(step("#12 helicopter at dusk / AI released").timeout == 15, "wait for the AI before placing")

  assert(steps.chooseNightDistance(100, 150, 180) == 125, "distance between the dark range and the smaller of the other two")
  assert(steps.chooseNightDistance(100, 200, 140) == 120, "lit range can be the smaller")
  assert(steps.chooseNightDistance(100, 100, 180) == nil, "no gap when lamps add nothing")
  assert(steps.chooseNightDistance(100, 150, 100) == nil, "edge equality has no gap")
  assert(steps.chooseNightDistance(100, 150, 90) == nil, "lit range below dark range has no gap")

  do
    local nc, events = newCtx(), {}
    local order = {"go", "AI released", "freeze AI", "place at dark spot, lamps off", "measure night ranges", "place the cop", "settle at dark spot"}
    for i = 2, #order do
      assert(before("#12 night sight dark", order[i - 1], order[i]), order[i] .. " follows " .. order[i - 1])
    end
    local savedExtensions, savedAdd, savedTrigger = game.extensions, game.AddEventHandler, game.TriggerServerEvent
    game.extensions = {isExtensionLoaded = function() return true end}
    game.AddEventHandler, game.TriggerServerEvent = true, true
    nc.listen = function(event, fn) events[event] = fn end
    nc.send = function() end
    start("preflight / connected and idle", nc)
    game.extensions, game.AddEventHandler, game.TriggerServerEvent = savedExtensions, savedAdd, savedTrigger
    local originalList, originalPlayer = aiList, game.be.getPlayerVehicle
    local extra = fakeCar(303, 60, 70, 80)
    copCar.pos = game.vec3(40, 50, 60)
    aiList = {{obj = copCar, role = "cop", reported = false}, {obj = extra, role = "cop", reported = false}}
    game.be.getPlayerVehicle = function() return nil end
    nc.state.panel = {phase = "ready", can = {go = true}}
    nc.send = function(_, payload)
      assert(payload.text == "go")
      local pre = nc.notes[#nc.notes] or ""
      assert(pre:find("before GO", 1, true) and pre:find("runner unavailable", 1, true)
        and pre:find("cop 202 at (40.0,50.0,60.0)", 1, true) and pre:find("cop 303 at (60.0,70.0,80.0)", 1, true),
        "record all available candidates before sending GO")
      aiList, game.be.getPlayerVehicle = {}, originalPlayer
      playerCar.pos = game.vec3(11, 22, 33)
      events.cnr_release({})
      local post = nc.notes[#nc.notes] or ""
      assert(post:find("on cnr_release", 1, true) and post:find("runner 1 at (11.0,22.0,33.0)", 1, true)
        and post:find("cop unavailable", 1, true), "release snapshots both roles immediately, even before AI readiness")
    end
    assert(start("#12 night sight dark / go", nc).poll(nc))
    local count = #nc.notes
    events.cnr_release({})
    assert(#nc.notes == count, "only sample the first release for this GO")
    nc.state.panel.phase = "running"
    local ready = start("#12 night sight dark / AI released", nc)
    assert(not ready.poll(nc), "observation does not bypass readiness")
    aiList = originalList
    assert(ready.poll(nc))
    playerCar.pos = game.vec3(12, 23, 34)
    local oldPenalty = fakeAi.penalty
    fakeAi.penalty = function()
      local row = nc.notes[#nc.notes] or ""
      assert(row:find("AI ready, before freeze", 1, true) and row:find("runner 1 at (12.0,23.0,34.0)", 1, true)
        and row:find("cop 202 at (40.0,50.0,60.0)", 1, true), "sample the ready vehicles before freezing the cop")
    end
    start("#12 night sight dark / freeze AI", nc)
    fakeAi.penalty = oldPenalty
    assert(nc.state.frozenAI[copCar.getID()] == "cop", "freeze follows the release and readiness samples")
  end
  local function nightCtx()
    local nc = newCtx()
    nc.state.frozenAI = {}
    playerCar.commands, copCar.commands = {}, {}
    return nc
  end
  local function saveLamps(group, ctx, initial, beforePractice)
    local stepName = group .. " / save headlights" .. (beforePractice and " before practice" or "")
    local reading = start(stepName, ctx)
    assert(not reading.poll(ctx), "wait for a fresh vehicle reading")
    local command = table.remove(playerCar.commands)
    local vehicleEnv = {
      electrics = {values = {lights_state = initial}},
      obj = {queueGameEngineLua = function(_, reply) assert(load(reply, nil, "t", game))() end},
    }
    assert(load(command, nil, "t", vehicleEnv))()
    assert(reading.poll(ctx), "the vehicle replied with its lamp setting")
  end

  do
    level = "/levels/gridmap_v2/info.json"
    local rc = nightCtx()
    rc.toast = function() end
    saveLamps("#12 night sight", rc, 2, true)
    playerCar:queueLuaCommand("electrics.setLightsState(1)")
    local sample = start("#12 night sight / sample night ranges", rc)
    rc.t = sample.timeout
    sample.onTimeout(rc)
    assert(rc.skips[sample.name] == "no answer", "sampling timeout remains a skip")
    start("#12 night sight / show captured lines", rc)
    assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(2)", "restore high beams before the comparison after sampling times out")
    local commands = #playerCar.commands
    steps.cleanup(rc, true)
    assert(#playerCar.commands == commands, "round cleanup does not repeat the successful timeout restore")
    level = "/levels/west_coast_usa/info.json"
  end
  c = nightCtx()
  saveLamps("#12 night sight dark", c, 2, true)
  local releasedReading = start("#12 night sight dark / save headlights", c)
  assert(releasedReading.poll(c) and #playerCar.commands == 0, "practice setup does not overwrite the original reading")
  assert(before("#12 night sight dark", "place at dark spot, lamps off", "measure night ranges"),
    "the runner is placed right after release, before the slow measurement, so the game keeps the move")
  playerCar.pos, copCar.pos = game.vec3(10, 20, 30), game.vec3(40, 50, 60)
  start("#12 night sight dark / place at dark spot, lamps off", c)
  assert(teleports[#teleports].via == "cluster", "dark-road placement must preserve runner physics across frames")
  local dk = spots.nightDark
  assert(near(playerCar.pos.x, dk.x) and near(playerCar.pos.y, dk.y), "runner placed at the dark spot first")
  start("#12 night sight dark / measure night ranges", c)
  assert(indexBegun and indexDone, "the streetlight index is completed before measuring, so a fresh round sees the lamp")
  assert(c.state.night and c.state.night.distance == 125 and c.state.night.copId == 2, "choose the cop distance")
  assert(step("#12 night sight dark / place the cop").active(c), "night steps run when a distance exists")
  start("#12 night sight dark / place the cop", c)
  assert(c.state.placedTargets[playerCar.getID()] and c.state.placedTargets[copCar.getID()], "settling checks both the runner and the cop")
  local copDistance = flat(copCar.pos, playerCar.pos)
  assert(near(playerCar.pos.x, dk.x) and math.abs(copDistance - 125) < 0.01, "cop 125 m from the runner")
  local dn = math.sqrt(dk.dx ^ 2 + dk.dy ^ 2)
  assert(near(copCar.pos.x, dk.x + dk.dx / dn * 125), "cop stands along the heading")
  assert(near(teleports[#teleports].rot.x, -dk.dx / dn) and near(teleports[#teleports].rot.y, -dk.dy / dn), "cop faces the runner")
  assert(playerCar.commands[1] == "electrics.setLightsState(0)", "lamps off in the dark")
  do
    local function snapshot(stage, runner, cop)
      for _, row in ipairs(c.notes) do
        if row:find(stage, 1, true) and row:find(runner, 1, true) and row:find(cop, 1, true) then return row end
      end
      error("missing positions of both cars at " .. stage)
    end
    local runnerStart, copStart = "runner 1 at (10.0,20.0,30.0)", "cop 202 at (40.0,50.0,60.0)"
    local runnerRoad, copRoad = "runner 1 at (-305.4,173.8,90.8)", "cop 202 at (-396.7,88.5,90.8)"
    snapshot("after freeze, before runner placement", runnerStart, copStart)
    snapshot("after runner placement", runnerRoad, copStart)
    snapshot("before cop placement", runnerRoad, copStart)
    snapshot("after cop placement", runnerRoad, copRoad)
    local settleCtx = newCtx()
    settleCtx.state.night, settleCtx.state.placed, settleCtx.state.placedTargets = c.state.night, c.state.placed, c.state.placedTargets
    settleCtx.note = c.note
    local darkSettle = start("#12 night sight dark / settle at dark spot", settleCtx)
    assert(not darkSettle.poll(settleCtx))
    local held = playerCar.pos
    playerCar.pos, settleCtx.t = game.vec3(held.x + 5.1, held.y, held.z), 1
    local ok, err = pcall(darkSettle.poll, settleCtx)
    assert(not ok and tostring(err):find("placement did not hold", 1, true), "5.1 m drift fails the dark leg")
    local row = snapshot("at settle", "runner 1 at (-300.3,173.8,90.8)", copRoad)
    assert(row:find("target (-305.4,173.8,90.8) off 5.1 m", 1, true)
      and row:find("target (-396.7,88.5,90.8) off 0.0 m", 1, true), "compare both cars before reporting the failure")
    playerCar.pos = held
    local tc = newCtx()
    tc.state.night, tc.state.placed, tc.state.placedTargets = c.state.night, c.state.placed, c.state.placedTargets
    tc.state.round = true
    local timeoutStep = start("#12 night sight dark / settle at dark spot", tc)
    cars[202], tc.t = nil, timeoutStep.timeout
    assert(not timeoutStep.poll(tc), "a missing cop cannot settle")
    local stopped
    tc.send = function(_, payload)
      if payload.text == "stop" then
        stopped = true
        local row = tc.notes[#tc.notes] or ""
        assert(row:find("at settle timeout", 1, true) and row:find(runnerRoad, 1, true)
          and row:find("cop 202 at missing", 1, true), "record both cars before timeout cleanup stops the round")
      end
    end
    timeoutStep.onTimeout(tc)
    assert(stopped and not tc.state.round and tc.state.failedStep == timeoutStep.name, "timeout still cleans up and fails the leg")
    cars[202] = copCar
  end
  c.state.sightRows = {}
  local off = start("#12 night sight dark / dark, lamps off: cop must not see", c)
  c.t = 4
  assert(not off.poll(c), "watch for five seconds")
  c.t = 5
  assert(off.poll(c) and c.checks["dark, lamps off: cop out of sight"] == true, "no sight in the dark without lamps")
  c.state.sightRows = {}
  off = start("#12 night sight dark / dark, lamps off: cop must not see", c)
  c.state.sightRows[1] = "cnr_sight cop 2: runner in sight (125 m)"
  c.t = 6
  assert(off.poll(c) and c.checks["dark, lamps off: cop out of sight"] == false, "sight in the dark fails the check")
  c.state.sightRows = {"cnr_sight cop 7: runner in sight (50 m)"}
  c.t = 10
  off = start("#12 night sight dark / dark, lamps off: cop must not see", c)
  c.t = 15
  assert(off.poll(c) and c.checks["dark, lamps off: cop out of sight"] == true, "another cop's sight line does not count")
  start("#12 night sight dark / lamps on in the dark", c)
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(1)", "lamps on")
  c.state.sightRows = {}
  local on = start("#12 night sight dark / dark, lamps on: cop must see", c)
  c.t = 16
  assert(not on.poll(c), "keep waiting for sight")
  c.state.sightRows[1] = "cnr_sight cop 2: runner in sight (125 m)"
  assert(on.poll(c) and c.checks["dark, lamps on: cop in sight"] == true, "lamps on reveal the runner")
  on = start("#12 night sight dark / dark, lamps on: cop must see", c)
  c.state.sightRows = {"cnr_sight cop 2: runner out of sight (125 m)"}
  c.t = 25
  assert(on.poll(c) and c.checks["dark, lamps on: cop in sight"] == false, "no sight within five seconds fails")
  start("#12 night sight dark / lamps off", c)
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(0)", "lamps off at the end of the dark round")
  c.state.panel.phase = "idle"
  assert(start("#12 night sight dark / back to idle after stop", c).poll(c), "complete the dark round")
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(2)", "restore the original high beams")
  saveLamps("#12 night sight lit", c, 1)
  assert(step("#12 night sight lit / pick the cop").active(c), "the lit round runs when a distance exists")
  start("#12 night sight lit / pick the cop", c)
  assert(c.state.night.copId == 2 and c.state.night.copVehicleId == 202, "the lit round picks the cop again")
  start("#12 night sight lit / place at lit spot, lamps off", c)
  local lit = spots.nightLit
  local ln = math.sqrt(lit.dx ^ 2 + lit.dy ^ 2)
  assert(near(playerCar.pos.x, lit.x) and math.abs(flat(copCar.pos, playerCar.pos) - 125) < 0.01, "cop 125 m from the runner at the lit spot")
  assert(near(teleports[#teleports].rot.x, lit.dx / ln) and near(teleports[#teleports].rot.y, lit.dy / ln), "the cop first faces away from the runner")
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(0)", "lamps off under the lamp")
  c.state.sightRows = {"cnr_sight cop 2: runner in sight (60 m)"}
  local waitOut = start("#12 night sight lit / wait until the cop lost sight", c)
  c.t = c.started + 1
  assert(not waitOut.poll(c), "wait while the cop still sees the runner from before the move")
  c.state.sightRows[2] = "cnr_sight cop 2: runner out of sight (125 m)"
  assert(waitOut.poll(c), "continue once the cop lost sight")
  start("#12 night sight lit / turn the cop toward you", c)
  assert(teleports[#teleports].obj == copCar and near(teleports[#teleports].rot.x, -lit.dx / ln) and near(teleports[#teleports].rot.y, -lit.dy / ln),
    "then the cop turns to face the runner")
  assert(math.abs(flat(copCar.pos, playerCar.pos) - 125) < 0.01, "turning keeps the cop at 125 m")
  local litStep = start("#12 night sight lit / lit, lamps off: cop must see", c)
  c.state.sightRows[3] = "cnr_sight cop 2: runner in sight (125 m)"
  assert(litStep.poll(c) and c.checks["lit, lamps off: cop in sight"] == true, "a streetlight reveals the runner")
  c.state.sightRows = {"cnr_sight cop 2: runner in sight (125 m)"}
  waitOut = start("#12 night sight lit / wait until the cop lost sight", c)
  c.t = c.started + 11
  assert(waitOut.poll(c), "stop waiting after ten seconds")
  c.checks["lit, lamps off: cop in sight"] = nil
  litStep = start("#12 night sight lit / lit, lamps off: cop must see", c)
  c.t = c.t + 1
  assert(litStep.poll(c) and c.checks["lit, lamps off: cop in sight"] == nil and c.skips["lit, lamps off: cop in sight"],
    "a cop that never lost sight makes the lit check a skip, not a pass")

  litStep.onTimeout(c)
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(1)", "timeout restores the original low beams")
  local count = #playerCar.commands
  steps.cleanup(c)
  assert(#playerCar.commands == count, "cleanup does not restore again")

  c = nightCtx()
  saveLamps("#12 night sight dark", c, 0)
  start("#12 night sight dark / place at dark spot, lamps off", c)
  start("#12 night sight dark / lamps on in the dark", c)
  steps.cleanup(c)
  assert(playerCar.commands[#playerCar.commands] == "electrics.setLightsState(0)", "stopping with low beams on restores the original off state")

  c = nightCtx()
  lampBonus = 0
  start("#12 night sight dark / measure night ranges", c)
  assert(c.state.night == nil and c.skips["night sight checks"] and c.skips["night sight checks"]:find("no gap", 1, true), "no gap: recorded as a skip")
  assert(step("#12 night sight dark / place the cop").active(c) == false, "night steps are skipped without a gap")
  lampBonus = 50
  c = nightCtx()
  blocked = true
  start("#12 night sight dark / measure night ranges", c)
  assert(c.state.night == nil and c.skips["night sight checks"] and c.skips["night sight checks"]:find("blocked", 1, true), "blocked line of sight: recorded as a skip")
  blocked = false

  c = newCtx()
  c.state.spawnedTruckId, c.state.spawnedTrailerId = 101, 102
  local truckCar, trailerCar = fakeCar(101, 0, 0, 0), fakeCar(102, 0, -13, 1)
  local placedTrailer, coupled = nil, false
  do
    local rigSpawns = {}
    local savedTruck, savedTrailer, savedPlayer = truckCar.pos, trailerCar.pos, playerCar.pos
    local savedSet = trailerCar.setPositionRotation
    trailerCar.setPositionRotation = function() end
    game.core_vehicles = {spawnNewVehicle = function(model, options)
      rigSpawns[#rigSpawns + 1] = {model = model, options = options}
      local car = model == "us_semi" and truckCar or trailerCar
      car.pos = options.pos
      return car
    end}
    local rc = newCtx()
    start("#12 spectating with a rig / spawn rig", rc)
    local rs = spots.rig
    local rn = math.sqrt(rs.dx ^ 2 + rs.dy ^ 2)
    assert(near(playerCar.pos.x, rs.x) and near(playerCar.pos.y, rs.y), "the player is first moved to the open rig spot")
    assert(rigSpawns[1].model == "us_semi" and near(rigSpawns[1].options.pos.x, rs.x + rs.dx / rn * 25)
      and near(rigSpawns[1].options.pos.y, rs.y + rs.dy / rn * 25), "the truck spawns 25 m ahead of the player in the same lane")
    truckCar.pos, trailerCar.pos, playerCar.pos = savedTruck, savedTrailer, savedPlayer
    trailerCar.setPositionRotation = savedSet
  end
  truckCar.getNodePosition = function(_, node) return game.vec3(0, -2, 1) end
  trailerCar.getNodePosition = function(_, node) return game.vec3(0, 3, 0) end
  trailerCar.setClusterPosRelRot = function(_, ...) placedTrailer = {...} end
  game.core_vehicles = {vehsCouplerCache = {[101] = {[5] = {couplerTag = "fifthwheel"}}, [102] = {[9] = {tag = "fifthwheel"}}}}
  game.core_trailerRespawn = {getTrailerData = function() return coupled and {[101] = {trailerId = 102}} or {} end}
  start("#12 spectating with a rig / hitch rig automatically", c)
  assert(placedTrailer and placedTrailer[1] == -1 and placedTrailer[2] == 0 and placedTrailer[3] == -5 and placedTrailer[4] == 1 and truckCar.commands[1] == "beamstate.activateAutoCoupling()",
    "place the trailer coupler at the truck hitch and couple")
  local hitchPoll = start("#12 spectating with a rig / rig hitched automatically", c)
  c.t = 4
  assert(not hitchPoll.poll(c) and not c.state.autoHitched, "keep waiting for the coupling")
  coupled = true
  assert(hitchPoll.poll(c) and c.state.autoHitched and entered == truckCar, "hitched: get into the truck")
  local manual = step("#12 spectating with a rig / hitch spawned rig")
  assert(manual.active(c) == false, "no manual hitch prompt after an automatic hitch")
  coupled = false
  c.t = 20
  c.state.autoHitched, entered = nil, nil
  start("#12 spectating with a rig / hitch rig automatically", c)
  hitchPoll = start("#12 spectating with a rig / rig hitched automatically", c)
  c.t = 29.9
  assert(not hitchPoll.poll(c), "wait the full ten seconds")
  c.t = 30.1
  assert(hitchPoll.poll(c) and not c.state.autoHitched and manual.active(c) == true, "no coupling falls back to the prompt")
  game.core_vehicles = {vehsCouplerCache = {}}
  c.state.autoHitchTried = nil
  start("#12 spectating with a rig / hitch rig automatically", c)
  assert(not c.state.autoHitchTried and #c.notes > 0, "missing coupler data is noted, not fatal")
  assert(hitchPoll.poll(c) and manual.active(c) == true, "missing coupler data falls back to the prompt")

  do
    local _, nightSet = names(loadSuite("cnr_night", setmetatable({}, {__index = _G})))
    local _, sightSet = names(loadSuite("cnr_sight", setmetatable({}, {__index = _G})))
    assert(nightSet["#12 night sight dark / measure night ranges"] and nightSet["#12 night sight lit / lit, lamps off: cop must see"],
      "cnr_night runs the dark and the lit round")
    for name in pairs(nightSet) do
      assert(not name:find("daylight", 1, true), "cnr_night has no daylight steps: " .. name)
      assert(sightSet[name], "every cnr_night step is also in cnr_sight: " .. name)
    end
  end
  for _, suite in ipairs({"cnr_sight", "cnr_weather", "cnr_helicopter", "cnr_all"}) do
    local _, set = names(loadSuite(suite, setmetatable({}, {__index = _G})))
    local wanted = {
      cnr_sight = {"#12 daylight sight look-back / place at look-back spot", "#12 daylight sight look-back / AI stays put", "#12 night sight dark / measure night ranges", "#12 night sight lit / lit, lamps off: cop must see"},
      cnr_weather = {"#73 rain roof / place at covered spot", "#73 rain roof open / rain back in the open"},
      cnr_helicopter = {"#12 helicopter at dusk / place at helicopter spot"},
      cnr_all = {"#12 daylight sight wall / check wall sight", "#73 rain roof open / check open sky", "#12 helicopter at dusk / place at helicopter spot",
        "#12 night sight dark / dark, lamps on: cop must see", "#12 spectating with a rig / rig hitched automatically"},
    }
    for _, name in ipairs(wanted[suite]) do assert(set[name], suite .. " is missing " .. name) end
  end

  game._G = nil
  for key, value in pairs(savedGame) do game[key] = value end
  game.getMissionFilename = nil
  for _, key in ipairs({"require", "be", "spawn", "castRayStatic", "quatFromDir", "getMissionFilename", "arcade", "core_vehicles", "core_trailerRespawn"}) do
    if savedGame[key] == nil then game[key] = nil end
  end
end

local checks, skips, commands = {}, {}, {}
local elapsed = 0
local ctx = {
  state = helpers.afterPreflight({panel = {phase = "running"}}), t = 0,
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

do
  for _, missing in ipairs({"server", "player", "unassigned player"}) do
    local env = setmetatable({}, {__index = game})
    local server, pid = {}, 7
    if missing == "server" then server = nil
    elseif missing == "player" then pid = nil
    else pid = -1 end
    env.MPCoreNetwork = {isMPSession = function() return true end, getCurrentServer = function() return server end}
    env.MPConfig = {getPlayerServerID = function() return pid end}
    env.AddEventHandler, env.TriggerServerEvent = true, true
    env.extensions = {isExtensionLoaded = function() return true end}
    local writes = 0
    local function write() writes = writes + 1 end
    env.copsAndRobbers = {ui = write}
    env.be = {getGroundModel = function()
      return {data = {staticFrictionCoefficient = 1, slidingFrictionCoefficient = 1}}
    end}
    local suite = loadSuite("cnr_reload", env)
    local ctx = {state = {panel = {phase = "idle", settings = {catchHoldSeconds = 12}}}, t = 0, send = write,
      listen = function() end, pass = function() end, fail = function() end, note = function() end, skip = function() end}
    local preflight = suite[1]
    preflight.enter(ctx)
    local result = preflight.poll(ctx)
    server, pid = {}, 7
    suite[2].enter(ctx)
    suite[2].poll(ctx)
    suite.cleanup(ctx)
    assert(writes == 0 and result == "abort", "preflight without original " .. missing ..
      " identity must reject the panel snapshot and send nothing before or after a replacement session")
  end
end

for _, withoutObservation in ipairs({false, "arcade", "copsAndRobbers"}) do
  local env = setmetatable({}, {__index = game})
  env._G = env
  local suite = loadSuite("cnr_reload", env)
  local function step(label)
    for _, item in ipairs(suite) do
      if item.name == "#73 reload / " .. label then return item end
    end
    error("missing reload step " .. label)
  end

  local events, passed, sent, packets, restored = {}, {}, {}, {}, {}
  local sitOutRestored
  local active = {arcade = true, copsAndRobbers = true}
  local sample, loads, hidden, deferSample, callbacks = {}, {}, true, false, {}
  local pid, server = 7, {}
  env.MPCoreNetwork = {isMPSession = function() return true end, getCurrentServer = function() return server end}
  env.MPConfig = {getPlayerServerID = function() return pid end}
  env.jsonEncode = function(value) return string.format("%q", value) end
  env.jsonDecode = function() return sample end
  env.require = function(name)
    if name == "copsAndRobbers/playerSettings" then return settingsModule end
    assert(name ~= "copsAndRobbers/hudfeed", "playtest must let server replies restore the HUD")
    return require(name)
  end
  env.jsonReadFile = function() return {hudHidden = hidden} end
  env.copsAndRobbers = {ui = function(msg)
    if msg.action == "setting" then hidden = msg.value end
    if msg.action == "color" then restored[#restored + 1] = msg.hex or false end
    if msg.action == "sitOut" then sitOutRestored = msg.on end
  end}
  env.be = {executeJS = function(_, js)
    assert(js:find(".hud-lobby", 1, true) and js:find("getComputedStyle", 1, true))
    local id = env.state.hudSampleId
    local snapshot = sample
    local function reply()
      local previous = sample
      sample = snapshot
      env.cnrReloadHudSample(tostring(env.state), id, "sample")
      sample = previous
    end
    callbacks[id] = reply
    if not deferSample then reply() end
  end}
  local arcadeEvents = {cnr_sky = true, cnr_lightningPositions = true, cnr_lightningClock = true}
  local eventTriggers = setmetatable({}, {__index = function(_, event)
    return {{source = arcadeEvents[event] and "arcade" or "copsAndRobbers"}}
  end})
  env.AddEventHandler = function(event) return eventTriggers[event] end
  local function emit(event, data)
    for _, fn in ipairs(events[event] or {}) do fn(data) end
  end
  env.extensions = {
    isExtensionLoaded = function(name) return active[name] == true end,
    unload = function(name)
      active.copsAndRobbers = false
      if name == "arcade" then active.arcade = false end
    end,
    load = function(name)
      loads[#loads + 1] = name
      active[name], active.copsAndRobbers = true, true
      emit("cnr_mode", {version = "test"})
    end,
  }
  local ctx = {
    state = {panel = {phase = "idle"}, reloadServer = server, reloadPid = pid, originalSitOut = true}, t = 0,
    listen = function(event, fn)
      events[event] = events[event] or {}
      table.insert(events[event], fn)
    end,
    send = function(event, packet)
      sent[#sent + 1] = event
      packets[#sent] = packet
    end,
    check = function(name, ok) assert(ok, name) end,
    pass = function(name, detail) passed[name] = detail end,
    fail = function(_, why) error(why) end,
    note = function() end,
  }
  env.state = ctx.state
  local function tick(item, reading)
    sample = reading
    ctx.t = ctx.t + 0.3
    return item.poll(ctx)
  end

  local save = step("save test colour")
  save.enter(ctx)
  assert(#sent == 1 and sent[1] == "cnr_hudReady" and not hidden, "read the baseline and show the HUD")
  emit("cnr_myColor", {})
  assert(not tick(save, {visible = true, colour = "#aaaaaa"}), "wait for the baseline colour")
  assert(not tick(save, {visible = true, status = "You're sitting out", colour = ""}), "start saving the test colour")
  assert(restored[1] == "#2fb36b" and ctx.state.reloadColorBackup.hex == nil, "preserve an absent colour")
  emit("cnr_myColor", {hex = restored[1]})
  assert(save.poll(ctx), "server confirmed the saved colour")

  env.extensions.unload("arcade")
  ctx.state.unloaded, ctx.state.panel.phase = "arcade", "running"
  local colour = restored[1]
  local visible = {visible = true, status = "Practice round: Host", online = "2 online", colour = colour}
  local blank = {visible = false}
  local function observe(name, check)
    local reload = step("reload " .. name)
    local started = ctx.t
    reload.enter(ctx)
    assert(reload.timeout > 0 and reload.timeout <= 20, "HUD refresh must have a bounded wait")
    local loadCount = #loads
    assert(not tick(reload, visible) and #loads == loadCount, "wait for the old HUD to disappear")
    local oldHudCallback = assert(callbacks[ctx.state.hudSampleId], "capture an old visible HUD callback")
    emit("cnr_rules", {carMode = "random"})
    assert(not tick(reload, blank) and loads[#loads] == name, "load exactly the requested extension")
    emit("cnr_myColor", {hex = "#aaaaaa"})
    emit("cnr_lobby", {online = 2, practice = "Host"})
    emit("cnr_stationList", {map = "west_coast_usa", stations = {}})
    assert(not tick(reload, visible), "fresh rules and the matching saved colour are required")
    emit("cnr_rules", {carMode = "random"})
    assert(not tick(reload, visible), "the replay must contain the saved colour")
    local stale = callbacks[ctx.state.hudSampleId] or oldHudCallback
    emit("cnr_myColor", {hex = colour})
    deferSample, sample = true, blank
    assert(not reload.poll(ctx) and not passed[check], name .. " must discard a DOM observation from before the last reply")
    stale()
    assert(not reload.poll(ctx) and not passed[check], name .. " must discard a delayed older DOM callback")
    if withoutObservation == name then
      local deadline = started + reload.timeout
      while ctx.t < deadline do
        assert(not reload.poll(ctx) and not passed[check], "missing callbacks must leave the reload pending")
        ctx.t = ctx.t + 0.25
      end
      reload.onTimeout(ctx)
      assert(ctx.state.failedStep == reload.name and not env.cnrReloadHudSample and restored[#restored] == false,
        name .. " must clean up at the deadline when no DOM callback arrives")
      return
    end
    deferSample = false
    assert(not tick(reload, blank) and not passed[check], "server replies alone must not pass")
    assert(not tick(reload, {visible = true, status = visible.status, online = visible.online, colour = ""}),
      "an uncoloured DOM must not pass")
    deferSample = true
    assert(not tick(reload, visible), "wait for the displayed lobby callback")
    local older = assert(callbacks[ctx.state.hudSampleId])
    assert(not tick(reload, blank), "wait while multiple observations are in flight")
    callbacks[ctx.state.hudSampleId]()
    older()
    assert(not reload.poll(ctx) and not passed[check], "an obsolete visible callback cannot override a newer blank HUD")

    assert(not tick(reload, visible), "capture the HUD before the colour is cleared")
    local beforeClear = assert(callbacks[ctx.state.hudSampleId])
    emit("cnr_myColor", {})
    beforeClear()
    assert(not reload.poll(ctx) and not passed[check], name .. " must respect the superseding colour clear")
    emit("cnr_myColor", {hex = colour})

    local threeOnline = {visible = true, status = visible.status, online = "3 online", colour = colour}
    assert(not tick(reload, threeOnline), "capture the new count before the lobby update")
    local beforeLobby = assert(callbacks[ctx.state.hudSampleId])
    emit("cnr_lobby", {online = 3, practice = "Host"})
    beforeLobby()
    assert(not reload.poll(ctx) and not passed[check], name .. " needs an observation after the count changes")
    emit("cnr_lobby", {online = 2, practice = "Host"})
    assert(not tick(reload, visible), "wait for a new visible observation")
    local delayed = assert(callbacks[ctx.state.hudSampleId])
    ctx.t = ctx.t + 0.26
    assert(not reload.poll(ctx), "request another sample after 250 ms")
    ctx.t = ctx.t + 0.09
    delayed()
    assert(reload.poll(ctx) and passed[check], name .. " must accept an observation delayed by 350 ms")
    deferSample = false
    return true
  end
  if observe("arcade", "HUD state after reload") and observe("copsAndRobbers", "HUD state after direct game reload") then
    assert(#sent == 1 and #loads == 2, "reloads rely on the normal extension handshake")

    local restore = step("restore saved colour")
    restore.enter(ctx)
    assert(restored[2] == false and not restore.poll(ctx), "request removal of the temporary colour")
    emit("cnr_myColor", {})
    assert(restore.poll(ctx) and not ctx.state.reloadColorBackup, "wait for the original colour to be confirmed")

    ctx.state.reloadColorBackup = {hex = "#101010"}
    ctx.state.unloaded = "copsAndRobbers"
    env.extensions.unload("copsAndRobbers")
    ctx.state.round, ctx.state.sittingOut, ctx.state.panelOpen = true, true, true
    ctx.state.saved, ctx.state.changed = {weather = "clear"}, {weather = true}
    suite.cleanup(ctx)
    assert(loads[3] == "copsAndRobbers" and restored[3] == "#101010" and hidden and not env.cnrReloadHudSample,
      "interruption reloads the direct target and restores the original colour and visibility")
    assert(sitOutRestored and packets[2].text == "stop" and packets[3].values.weather == "clear" and packets[4].action == "close",
      "interruption preserves the original sit-out state, stops the practice and restores the original host settings")
  end
end

do
  local env = setmetatable({}, {__index = game})
  local original, replacement = {}, {}
  env.MPCoreNetwork = {isMPSession = function() return true end, getCurrentServer = function() return replacement end}
  env.MPConfig = {getPlayerServerID = function() return 7 end}
  local serverWrites, localSettings, notes = {}, {}, {}
  local function write(event) serverWrites[#serverWrites + 1] = event end
  env.extensions = {
    isExtensionLoaded = function() return true end,
    load = function() write("cnr_hudReady") end,
  }
  env.copsAndRobbers = {ui = function(msg)
    if msg.action == "setting" then localSettings[msg.key] = msg.value else write(msg.action) end
  end}
  local suite = loadSuite("cnr_reload", env)
  local ctx = {
    state = {reloadServer = original, reloadPid = 7, round = true, sittingOut = true, panelOpen = true,
      originalSitOut = true, reloadColorBackup = {hex = "#101010"}, originalFlashes = false,
      prefChanged = true, reloadRoute = "never", reloadHidden = {value = true},
      saved = {weather = "clear"}, changed = {weather = true}},
    send = write, fail = function(_, detail) notes[#notes + 1] = detail end,
    note = function(detail) notes[#notes + 1] = detail end,
  }
  suite.cleanup(ctx)
  assert(#serverWrites == 0, "interrupted cleanup must send nothing to a replacement session using the same player ID")
  local recovery = table.concat(notes, "\n")
  assert(recovery:find("#101010", 1, true) and recovery:find("weather=clear", 1, true)
    and recovery:find("sit-out", 1, true), "retain original server values for manual recovery")
  assert(localSettings.hudHidden == true and localSettings.route == "never" and localSettings.lightning == false,
    "replacement-session cleanup still restores local preferences")
  env.extensions.isExtensionLoaded = function() return false end
  env.copsAndRobbers = false
  local persisted = {hudHidden = false, siren = true}
  local playerSettings = dofile("client/lua/ge/extensions/copsAndRobbers/playerSettings.lua")
  env.require = function(name)
    assert(name == "copsAndRobbers/playerSettings")
    return playerSettings
  end
  env.jsonReadFile = function(path)
    assert(path == playerSettings.FILE)
    return persisted
  end
  env.jsonWriteFile = function(path, prefs)
    assert(path == playerSettings.FILE)
    persisted = prefs
  end
  ctx.state.unloaded, ctx.state.reloadHidden = "copsAndRobbers", {value = true}
  suite.cleanup(ctx)
  assert(#serverWrites == 0, "replacement-session cleanup must not load an extension that sends a HUD handshake")
  assert(persisted.hudHidden and persisted.siren, "restore local preferences on disk while the extension is unloaded")
  assert(ctx.state.reloadColorBackup.hex == "#101010" and ctx.state.changed.weather and ctx.state.originalSitOut,
    "retain the original server state for manual recovery")
end

do
  for _, case in ipairs({{row = {name = "Host", sitOut = true}, expected = true},
      {row = {name = "Host"}, expected = false}, {row = {name = "Someone else"}}}) do
    for _, finish in ipairs({"complete", "interrupt", "practice timeout", "preflight timeout"}) do
      local env = setmetatable({}, {__index = game})
      local server, listeners, sitOutWrites = {}, {}, {}
      env.MPCoreNetwork = {isMPSession = function() return true end, getCurrentServer = function() return server end}
      env.MPConfig = {getNickname = function() return "Host" end, getPlayerServerID = function() return 7 end}
      env.AddEventHandler, env.TriggerServerEvent = true, true
      env.extensions = {isExtensionLoaded = function() return true end}
      env.be = {getGroundModel = function()
        return {data = {staticFrictionCoefficient = 1, slidingFrictionCoefficient = 1}}
      end}
      env.copsAndRobbers = {prefs = {lightning = true}, ui = function(msg)
        if msg.action == "sitOut" then sitOutWrites[#sitOutWrites + 1] = msg.on end
      end}
      local suite = loadSuite("cnr_all", env)
      local function step(name)
        for _, item in ipairs(suite) do if item.name == name then return item end end
        error(name)
      end
      local ctx = {state = {}, t = 0, send = function() end, pass = function() end, note = function() end,
        fail = function(_, detail) error(detail) end, listen = function(event, fn) listeners[event] = fn end}
      local preflight = step("preflight / connected and idle")
      preflight.enter(ctx)
      if finish == "preflight timeout" then
        preflight.onTimeout(ctx)
      else
        local panel = {phase = "idle", settings = {}, players = {case.row}}
        listeners.cnr_panelState(panel)
        assert(preflight.poll(ctx), "preflight sees the idle host panel")
        local practice = step("#73 rain roof / practice prep")
        practice.enter(ctx)
        practice.poll(ctx)
        assert(#sitOutWrites == 1 and sitOutWrites[1] == false, "earlier weather practice changes sit-out before reload")
        if finish == "complete" then
          ctx.state.panel.phase = "idle"
          assert(step("#73 rain roof / back to idle after end").poll(ctx), "finish the earlier weather practice")
          step("restore / restore local settings").enter(ctx)
        elseif finish == "practice timeout" then
          practice.onTimeout(ctx)
        end
      end
      suite.cleanup(ctx)
      if finish == "preflight timeout" then
        assert(#sitOutWrites == 0, "a preflight timeout must not invent a sit-out restoration")
      elseif case.expected == nil then
        assert(#sitOutWrites == 1, "an unknown original sit-out state must not be restored as false")
      else
        assert(#sitOutWrites == 2 and sitOutWrites[2] == case.expected,
          "restore the original sit-out state captured before weather practice exactly once")
      end
    end
  end
end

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
local roundCar, playerId = nil, 7
local roundCarError
local trafficStub = {roundCar = function(pid)
  assert(pid == tostring(playerId), "own server id")
  if roundCarError then error(roundCarError) end
  return roundCar
end}
local ljEnv = setmetatable({MPConfig = {getNickname = function() return "Runner" end, getPlayerServerID = function() return playerId end},
  worldReadyState = 2, core_gamestate = {loading = function() return false end},
  require = function(name) if name == "copsAndRobbers/traffic" then return trafficStub end return require(name) end},
  {__index = _G})
local lj = loadSuite("cnr_83_latejoin", ljEnv)
assert(lj.required and lj.required.you and lj.required.you[1] == "spectates the running round", "the late joiner's check is required")
assert(lj.required.runner and lj.required.runner[1] == "round goes on undisturbed", "the round check is required")
local function ljIndex(name)
  for i, step in ipairs(lj) do if step.name == name then return i end end
  error("missing step " .. name)
end
assert(lj[1].role == "you" and lj[1].enter, "the late joiner's first step installs its listeners in one action")

local function runPart(role, opts)
  local results, listeners, signals, sends = {}, {}, {}, {}
  local c = {role = role, state = {}, t = 100}
  c.listen = function(event, fn) listeners[event] = fn end
  c.pass = function(name, detail) results[#results + 1] = {kind = "pass", name = name, detail = detail} end
  c.fail = function(name, detail) results[#results + 1] = {kind = "fail", name = name, detail = detail} end
  c.note = function() end
  c.send = function(event, data)
    sends[#sends + 1] = {event = event, data = data, t = c.t}
    if opts.onSend then opts.onSend(listeners, c, event, data) end
  end
  c.signal = function(name) signals[name] = c.t end
  c.signaled = function(who, name) return opts.signaled and opts.signaled(who, name, c) end
  for _, step in ipairs(lj) do
    local started = c.t
    c.elapsed = function() return c.t - started end
    c.step = step.name
    if step.enter then step.enter(c) end
    if opts.entered then opts.entered(listeners, c, step.name) end
    if step.look and step.role == role then c.lookAt = c.t end
    local done, limit = false, step.timeout or 120
    while not done do
      if opts.tick then opts.tick(listeners, c, step.name) end
      done = not step.poll or step.poll(c)
      if done == "abort" then return results, signals, c, sends end
      if not done then
        c.t = c.t + 0.5
        if c.t - started > limit then
          if step.onTimeout then step.onTimeout(c) end
          done = true
        end
      end
    end
  end
  return results, signals, c, sends
end
local function verdict(results, name)
  for _, row in ipairs(results) do if row.name == name then return row.kind, row.detail end end
end
local function joiner(script)
  local fired = {}
  return {tick = function(listeners, c)
    for _, item in ipairs(script) do
      if not fired[item] and c.t >= 100 + item.at then
        fired[item] = true
        if item.clearOwnership then roundCar, roundCarError = nil, nil end
        listeners[item.event](item.data)
      end
    end
  end}
end
local MODE = {event = "cnr_mode", data = {startGrid = true}}
local function at(seconds, item) return {at = seconds, event = item.event, data = item.data} end
local function spectate(phase) return {event = "cnr_spectate", data = {phase = phase}} end
local function cars(keys) return {event = "cnr_roundCars", data = {keys = keys}} end

roundCar, playerId = nil, 7
local results, signals = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), at(1, cars({"1-12", "2-13"}))}))
assert(verdict(results, "spectates the running round") == "pass", "a spectate in the running phase without a round car of yours passes")
assert(signals.observed, "the late joiner signals observed after its check")

results = runPart("you", joiner({
  at(1, MODE), at(1, spectate("running")), at(1, cars({})), at(2, cars({"7-14"})), at(3, cars({})),
}))
assert(verdict(results, "spectates the running round") == "pass", "the first clean car list passes the initial check")
assert(verdict(results, "no round car after loading") == "fail", "a late car list fails even if another list clears it")

local function checkMap(update, setupFailedAt)
  local opts = joiner({at(1, MODE), at(1, spectate("running")), at(1, cars({}))})
  local tick = opts.tick
  opts.tick = function(listeners, c)
    if update then update(c.t - 100) end
    tick(listeners, c)
  end
  opts.signaled = function(who, name, c)
    return setupFailedAt and who == "runner" and name == "setup-failed" and c.t >= setupFailedAt
  end
  local rows, flags, context = runPart("you", opts)
  ljEnv.worldReadyState, ljEnv.core_gamestate = 2, {loading = function() return false end}
  return rows, flags.observed, context.lookAt
end

local mapResults, observedAt, lookAt = checkMap()
local mapKind, mapDetail = verdict(mapResults, "map loaded")
assert(mapKind == "pass" and mapDetail == "5 s after the join", "a ready map passes after the five-second hold")
assert(lookAt == 106 and observedAt >= lookAt, "LOOK follows the hold and observed follows LOOK")

assert(verdict(mapResults, "no round car after loading") == "pass", "a clean spectator passes the recheck")

mapResults = checkMap(function(t)
  if t >= 2 then roundCar = "7-14" end
end)
roundCar = nil
assert(verdict(mapResults, "no round car after loading") == "fail", "an ownership read detects a late car without a list")

mapResults = checkMap(function(t)
  if t >= 2 then roundCarError = "traffic read failed after loading" end
end)
roundCarError = nil
local carKind, carDetail = verdict(mapResults, "no round car after loading")
assert(carKind == "fail" and carDetail:find("traffic read failed after loading", 1, true),
  "a failed ownership read after loading fails the recheck")

do
  local opts = joiner({at(1, MODE), at(1, spectate("running")), at(1, cars({}))})
  local tick, lateList = opts.tick, false
  opts.tick = function(listeners, c, stepName)
    tick(listeners, c)
    if stepName == "you / spectator view" and not lateList then
      lateList = true
      listeners.cnr_roundCars({keys = {"7-14"}})
    end
  end
  local rows, flags = runPart("you", opts)
  assert(lateList, "the test delivered a car list during the screenshot")
  assert(verdict(rows, "no round car after loading") == "fail", "a car list arriving during the screenshot fails the recheck")
  assert(flags.observed, "the joiner still signals observed after a failed recheck")
end

mapResults, observedAt, lookAt = checkMap(function(t)
  ljEnv.worldReadyState = t < 12 and 1 or 2
  ljEnv.core_gamestate.loading = function() return t < 10 end
end)
assert(verdict(mapResults, "map loaded") == "pass" and lookAt == 117 and observedAt >= lookAt,
  "LOOK and observed wait until both loading conditions have held for five seconds")

mapResults, observedAt, lookAt = checkMap(function(t)
  ljEnv.core_gamestate.loading = function() return t < 8 end
end)
assert(verdict(mapResults, "map loaded") == "pass" and lookAt == 113 and observedAt >= lookAt,
  "world readiness alone cannot release LOOK while a loading screen is active")

mapResults, observedAt, lookAt = checkMap(function(t)
  ljEnv.core_gamestate.loading = function() return t >= 4 and t < 5 end
end)
assert(verdict(mapResults, "map loaded") == "pass" and lookAt == 110 and observedAt >= lookAt,
  "a loading-screen flicker restarts the five-second hold")

mapResults, observedAt = checkMap(function(t)
  ljEnv.core_gamestate = t < 10 and {loading = function() error("gamestate unavailable") end} or nil
end)
assert(verdict(mapResults, "map loaded") == "fail" and observedAt and observedAt >= 341 and observedAt <= 342,
  "a map that never becomes ready fails at 240 seconds and still signals observed")

mapResults, observedAt = checkMap(function()
  ljEnv.worldReadyState = nil
end, 103)
assert(not verdict(mapResults, "map loaded") and observedAt == 103,
  "runner setup failure ends the map wait immediately, without a map verdict")

assert(not verdict(mapResults, "no round car after loading"), "the recheck is silent when setup failed")

results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), at(4, cars({"1-12", "7-14"}))}))
assert(verdict(results, "spectates the running round") == "fail", "a delayed round car list that includes your car fails")

results = runPart("you", joiner({at(1, MODE), at(1, cars({"1-12"})), at(2, spectate("running")), at(3, cars({"7-14"}))}))
assert(verdict(results, "spectates the running round") == "fail", "an early round car list cannot hide the joiner's car on a later list")

local clearedCars = at(2, cars({}))
clearedCars.clearOwnership = true
roundCar = "7-14"
results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), clearedCars}))
local spectateKind, spectateDetail = verdict(results, "spectates the running round")
assert(spectateKind == "fail" and spectateDetail:find("owned a round car when", 1, true),
  "owning a car at spectate fails even if a later list clears it")

roundCarError = "traffic read failed"
results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), clearedCars}))
spectateKind, spectateDetail = verdict(results, "spectates the running round")
assert(spectateKind == "fail" and spectateDetail:find("traffic read failed", 1, true),
  "a failed ownership read at spectate fails even if a later read succeeds")

results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), at(17, cars({"1-12", "2-13"}))}))
assert(verdict(results, "spectates the running round") == "pass", "a car list arriving 16 s after spectate still passes")

results = runPart("you", joiner({at(1, MODE), at(1, spectate("running"))}))
assert(verdict(results, "spectates the running round") == "fail", "no round car list fails")

roundCar = "7-1"
results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), at(1, cars({}))}))
assert(verdict(results, "spectates the running round") == "fail", "owning a round car fails the check")
roundCar = nil

playerId = nil
results = runPart("you", joiner({at(1, MODE), at(1, spectate("running")), at(1, cars({}))}))
assert(verdict(results, "spectates the running round") == "fail", "an unknown own player ID fails")
playerId = 7

results = runPart("you", joiner({at(1, MODE), at(1, spectate("prep")), at(1, cars({}))}))
assert(verdict(results, "spectates the running round") == "fail", "a spectate outside the running phase fails the check")

results = runPart("you", joiner({at(65, MODE), at(65, spectate("running")), at(65, cars({}))}))
assert(verdict(results, "spectates the running round") == "pass", "a slow level load does not use up the spectate window")

results = runPart("you", joiner({at(2, MODE), at(63.5, spectate("running")), at(63.5, cars({}))}))
assert(verdict(results, "spectates the running round") == "fail", "a spectate more than 60 s after the join fails")

results = runPart("you", joiner({at(1, MODE)}))
assert(verdict(results, "spectates the running round") == "fail", "no spectate event fails the check")

results = runPart("you", joiner({}))
assert(verdict(results, "spectates the running round") == "fail", "no join confirmation fails the check")

local early = runPart("you", {signaled = function(who, name) return who == "runner" and name == "setup-failed" end})
local kind, detail = verdict(early, "spectates the running round")
assert(kind == "fail" and detail:find("set up", 1, true), "a failed setup ends the late joiner's check")

local SAVED = {catchHoldSeconds = 7, roundTimeLimitSeconds = 1800, runnerCountdownSeconds = 3, headStartSeconds = 7, carMode = "random"}
local function panel(opts)
  opts = opts or {}
  local state = {phase = "idle", settings = SAVED, players = {{name = "Runner"}, {name = "Cop"}}, can = {go = false}}
  local waitingSince, observedAt
  local copLeaves = opts.copLeaves
  local function push(listeners) listeners.cnr_panelState(state) end
  return {
    onSend = function(listeners, c, event, data)
      assert(event == "cnr_panel", "panel events only")
      if data.action == "open" then
        if copLeaves and observedAt then state.players = {{name = "Runner", role = "runner", state = "ready"}} end
        if opts.copMissing and observedAt then state.players[2].state = "missing" end
        if opts.refreshedPlayers and observedAt then state.players = opts.refreshedPlayers end
        push(listeners)
      elseif data.action == "settings" then
        listeners.cnr_panelReply({id = data.id, ok = not (opts.refuse and data.id == "latejoin-settings"), text = "ok"})
      elseif data.action == "command" and data.text == "start Runner" then
        state.phase = "prep"
        state.can = {go = true}
        state.players = {{name = "Runner", role = "runner", state = "ready"}, {name = "Cop", role = "cop", state = "ready"}}
        push(listeners)
      elseif data.action == "command" and data.text == "go" then
        state.phase = "running"
        push(listeners)
      elseif data.action == "command" and data.text == "stop" then
        assert(observedAt and observedAt > waitingSince, "stop must follow a poll without the observed signal")
        state.phase = "idle"
        push(listeners)
      end
    end,
    signaled = function(who, name, c)
      if who == "you" and name == "observed" and c.step == "runner / wait until you observed" then
        waitingSince = waitingSince or c.t
        if c.t == waitingSince then return false end
        observedAt = observedAt or c.t
        return true
      end
    end,
  }
end
local function commands(sends)
  local list = {}
  for _, row in ipairs(sends) do
    if row.data.action == "command" then list[#list + 1] = row.data.text end
    if row.data.action == "settings" then list[#list + 1] = "settings " .. row.data.id end
    if row.data.action == "close" then list[#list + 1] = "close" end
  end
  return table.concat(list, ",")
end
local joinRequest = lj[ljIndex("runner / join you")]
assert(joinRequest.role == "runner" and joinRequest.kind == "join" and joinRequest.target == "you" and joinRequest.timeout == 360,
  "the runner requests a join for you with a 360 s timeout")
local runnerResults, runnerSignals, runnerCtx, runnerSends = runPart("runner", panel())
assert(verdict(runnerResults, "round goes on undisturbed") == "pass", "the runner passes the round check with itself and a cop in a running round")
assert(commands(runnerSends) == "settings latejoin-settings,start Runner,go,stop,settings latejoin-restore,close",
  "the runner sets up, starts, ends the round after the late joiner observed it, restores and closes: " .. commands(runnerSends))
local restore
for _, row in ipairs(runnerSends) do if row.data.id == "latejoin-restore" then restore = row.data.values end end
assert(restore.catchHoldSeconds == 7 and restore.roundTimeLimitSeconds == 1800 and restore.runnerCountdownSeconds == 3
  and restore.headStartSeconds == 7, "the runner restores the original settings")
assert(not runnerSignals["setup-failed"], "a good setup does not signal failure")

runnerResults = runPart("runner", panel({copMissing = true}))
assert(verdict(runnerResults, "round goes on undisturbed") == "pass", "a cop missing vehicle parts still counts in the round")

runnerResults = runPart("runner", panel({copLeaves = true}))
assert(verdict(runnerResults, "round goes on undisturbed") == "fail", "a round that lost its cop fails the round check")

runnerResults = runPart("runner", panel({refreshedPlayers = {
  {name = "Runner", role = "runner"}, {name = "Cop", role = "cop"}, {name = "Joiner", role = "cop"},
}}))
kind, detail = verdict(runnerResults, "round goes on undisturbed")
assert(kind == "fail" and detail:find("Joiner", 1, true), "adding the joiner as a cop fails and names the joiner")

runnerResults = runPart("runner", panel({refreshedPlayers = {
  {name = "Runner", role = "runner"}, {name = "Joiner", role = "cop"},
}}))
kind, detail = verdict(runnerResults, "round goes on undisturbed")
assert(kind == "fail" and detail:find("Joiner", 1, true) and detail:find("Cop", 1, true),
  "replacing the original cop with the joiner fails and names both players")

runnerResults, runnerSignals, runnerCtx, runnerSends = runPart("runner", panel({refuse = true}))
assert(runnerSignals["setup-failed"], "a refused setting signals the failed setup to the other clients")
kind, detail = verdict(runnerResults, "round goes on undisturbed")
assert(kind == "fail" and detail:find("setup failed", 1, true), "a failed setup fails the round check")
assert(not commands(runnerSends):find("start Runner", 1, true), "a failed setup starts no round")

local copResults = runPart("cop", {signaled = function(who, name) return who == "runner" and name == "setup-failed" end})
assert(#copResults == 0, "the cop part ends quietly once the runner reports a failed setup")

for _, role in ipairs({"you", "cop"}) do
  local sent = 0
  lj.cleanup({role = role, state = {round = true, panelOpen = true, changed = {catchHoldSeconds = true}, saved = SAVED},
    send = function() sent = sent + 1 end, fail = function(_, why) error(why) end})
  assert(sent == 0, "cleanup in the " .. role .. " part sends nothing")
end
local cleanupSends = {}
lj.cleanup({role = "runner", state = {round = true, panelOpen = true, changed = {catchHoldSeconds = true}, saved = SAVED},
  send = function(_, data) cleanupSends[#cleanupSends + 1] = {data = data} end, fail = function(_, why) error(why) end})
assert(commands(cleanupSends) == "stop,settings latejoin-cleanup,close", "an interrupted runner stops the round, restores and closes the panel")
if os.getenv("ARCADE_BASE") then
  dofile("tests/night_regression_runner.lua")
  local ok = os.execute("node tests/playtest_hud_sampler_test.mjs")
  assert(ok == true or ok == 0, "offline DOM sampler test failed")
end
print("playtest suite shapes and regressions passed")
