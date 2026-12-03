local base = assert(os.getenv("ARCADE_BASE")) .. "/probes/playtest"
package.path = base .. "/client/lua/ge/extensions/?.lua;client/lua/ge/extensions/?.lua;server/CopsAndRobbers/?.lua;" .. package.path
package.preload["arcadePlaytest/suites/cnr_lib"] = assert(loadfile("probes/playtest/suites/cnr_lib.lua"))
local engine = require("arcadePlaytest/runner")
local json = dofile(base .. "/conductor/json.lua")
dofile("tests/client_stubs.lua")

local function run(fault, affected, onFoot)
  local env = bootClient()
  jsonEncode = json.encode
  env.extensionFiles.cnrCopSightProbe = function() return dofile("probes/playtest/optional/cnrCopSightProbe.lua") end
  be.getPlayerVehicle = function() return env.veh end
  be.getObjectByID = function(_, id) return env.objects[id] end
  be.getGroundModel = function() return {data = {staticFrictionCoefficient = 1, slidingFrictionCoefficient = 1}} end
  local feed = require("copsAndRobbers/hudfeed")
  feed.connect(true)
  feed.lobby({online = 1, active = fault == "active round", practice = fault == "practice round" and "host" or nil})
  getMissionFilename = function() return "/levels/west_coast_usa/info.json" end
  local seat = env.veh
  local initialPosition, initialRotation = vec3(7, 12, 3), {x = 0, y = 0, z = 1, w = 0}
  if onFoot then
    local walker = env.addObject(41, initialPosition)
    walker.model = "unicycle"
    seat = walker
    be.getPlayerVehicle = function() return seat end
    core_vehicles.spawnNewVehicle = function(model, opts)
      assert(model == "covet" and opts.autoEnterVehicle)
      walker:delete()
      seat = env.veh
      return seat
    end
    local delete = env.veh.delete
    env.veh.delete = function(car)
      delete(car)
      if seat == car then
        seat = env.addObject(43, vec3(50, 20, 1))
        seat.model = "unicycle"
      end
    end
    gameplay_walk = {
      getPosRot = function() return initialPosition, initialRotation end,
      setWalkingMode = function(enabled, pos, rot, force, player)
        assert(enabled and force and (player or 0) == 0)
        assert(pos:distance(initialPosition) == 0 and rot.x == 0 and rot.y == 0 and rot.z == 1 and rot.w == 0)
        seat = env.addObject(42, pos)
        seat.model, seat.rotation = "unicycle", rot
        return true, 42
      end,
    }
  end
  local electrical = {values = {lights_state = 1}}
  local published = {}
  local currentStep, failure, toast, pending, replies = "", nil, nil, {}, {}
  local function affectedStep()
    return currentStep:find(affected, 1, true) == 1 and not currentStep:find("baseline", 1, true)
  end
  function electrical.setLightsState(value)
    if fault == "discard restore" and affectedStep() and value == 2 then return end
    electrical.values.lights_state = value
  end
  env.veh.queueLuaCommand = function(_, cmd) pending[#pending + 1] = cmd end
  local vehicle = setmetatable({electrics = electrical, obj = {
    getID = function() return env.veh.id end,
    queueGameEngineLua = function(_, reply) replies[#replies + 1] = reply end,
  }}, {__index = _G})
  local function dispatch()
    for _, reply in ipairs(replies) do assert(load(reply))() end
    replies = {}
    local commands = pending
    pending = {}
    for _, cmd in ipairs(commands) do assert(load(cmd, nil, "t", vehicle))() end
  end

  local extensionLookup = extensions.load
  local missingLookup = false
  extensions.load = function(name)
    if name == "cnrNightRegressionAbsentProbe" then missingLookup = true end
    return extensionLookup(name)
  end
  local hudCache = {}
  be.queueJS = function(_, js)
    local status = env.lastTrigger("ArcadePlaytestStatus")
    local question = status and status.question or ""
    local message = fault == "hidden toast" and affectedStep() and "" or toast
    local key = js .. question .. (message or "")
    if not hudCache[key] then
      local path = os.tmpname()
      local f = assert(io.open(path, "w"))
      f:write("const prompt = ", json.encode(question), ", toast = ", json.encode(message or ""), "\n")
      f:write([[
const nodes = {
  ".playtest .question p": prompt,
  ".messages-app .message-row .text-cell": toast
}
global.document = {querySelectorAll: selector => nodes[selector] ? [{innerText: nodes[selector], getClientRects: () => [1]}] : []}
global.getComputedStyle = () => ({visibility: "visible"})
global.window = {bngApi: {engineLua: text => console.log(text)}};
]])
      f:write(js)
      f:close()
      local pipe = assert(io.popen("node " .. string.format("%q", path)))
      local reply = pipe:read("*a")
      local ok = pipe:close()
      os.remove(path)
      assert(ok and reply ~= "", "CEF script did not return a DOM observation")
      hudCache[key] = reply
    end
    replies[#replies + 1] = hudCache[key]
  end
  local visibleCalls = {}
  local sight = require("copsAndRobbers/sight")
  local visible = sight.visible
  sight.visible = function(...)
    visibleCalls[currentStep] = (visibleCalls[currentStep] or 0) + 1
    return visible(...)
  end
  if fault == "swap light ranges" then
    local visibility = require("copsAndRobbers/visibility")
    local range = visibility.range
    visibility.range = function(m, g, f, d, lamp, street, fog, rain)
      return range(m, g, f, d, street > 0, lamp and 1 or 0, fog, rain)
    end
  end
  local passes = {}
  local listeners = {}
  local mountedUpdates = 0
  local panel = dofile("server/CopsAndRobbers/arcade/panel.lua").new({
    send = function(_, event, data)
      mountedUpdates = mountedUpdates + 1
      if listeners[event] then listeners[event](data) end
    end,
  }, {perPlayer = function() return {} end})
  local function panelState() return {phase = "idle", settings = {}} end
  panel:push(panelState, 1)
  local panelRequests = 0
  local runner = engine.new({
    line = function(line)
      if line:match("^FAIL ") then failure = failure or line end
      local name = line:match("^PASS ([^:]+)")
      if name then passes[name] = true end
    end,
    status = function(data)
      currentStep = data.step or ""
      guihooks.trigger("ArcadePlaytestStatus", data)
      if data.question then published[data.question] = true end
    end,
    toast = function(text) toast = text end,
    listen = function(e, fn) listeners[e] = fn end,
    remove = function(e) listeners[e] = nil end,
    send = function(event, data)
      if event == "cnr_panel" then
        panelRequests = panelRequests + 1
        if data.action == "open" then panel:push(panelState, 1) end
        if data.action == "close" then panel:close(1) end
      end
    end,
  })
  arcadePlaytest = {answer = function(...) runner:answer(...) end}
  local suite = dofile("probes/playtest/suites/cnr_night_regression.lua")(engine.helpers)
  runner:start("cnr_night_regression", suite)
  for _ = 1, 2000 do
    dispatch()
    runner:update(0.1)
    if fault == "interrupt" and currentStep == affected then runner:stop() end
    if not runner.running then break end
  end
  dispatch()
  assert(not runner.running, "fixture did not finish")
  local before = mountedUpdates
  panel:push(function() return {phase = "prep"} end)
  assert(mountedUpdates == before + 1, "mounted panel must still receive server updates after fixture cleanup")
  assert(panelRequests == 0, "fixture must leave the panel subscription alone")
  if fault == "interrupt" then assert(runner.stopReason == "stop" and not failure, "expected a clean early stop") end
  if onFoot then
    assert(not env.objects[41] and not env.objects[env.veh.id], "remove the temporary Covet after the original walker disappears")
    assert(seat:getJBeamFilename() == "unicycle" and seat:getPosition():distance(initialPosition) == 0
      and seat.rotation and seat.rotation.z == 1 and seat.rotation.w == 0, "restore walking at the original pose")
  else
    assert(electrical.values.lights_state == 1, "restore the user's original low beams on every exit")
  end
  assert(not cnrNightRegressionLamp and not cnrNightRegressionHud and not cnrCopSightProbe, "release fixture callbacks and owned probe")
  if not fault then
    assert(not failure, failure)
    assert(missingLookup, "run the engine extension lookup with an absent probe")
    local numericPrompt, missingPrompt = false, false
    for question in pairs(published) do
      if question:find("Dark, lamps off: 120 m.", 1, true) then numericPrompt = true end
      if question:find("Dark, lamps off: unavailable.", 1, true) then missingPrompt = true end
    end
    assert(numericPrompt and missingPrompt, "both range prompts must reach the outer runner status publisher")
    for _, name in ipairs(suite.required.you) do assert(passes[name], name) end
    assert(passes["original vehicle lamps restored"], "confirm fixture teardown by readback")
    for _, name in ipairs({"completion", "sampling timeout"}) do
      assert(visibleCalls[name .. " / sample night ranges"] == 4, "both probe configurations must see the same four sight calculations")
    end
  end
  return failure
end

local function replaySamplingDeadline(removeDeadline)
  local env = bootClient()
  be.getPlayerVehicle = function() return env.veh end
  be.getObjectByID = function(_, id) return env.objects[id] end
  getMissionFilename = function() return "/levels/gridmap_v2/info.json" end
  local manual = require("arcadePlaytest/suites/cnr_lib")(engine.helpers, {"night"})
  local save, sample
  for _, step in ipairs(manual) do
    if step.name == "#12 night sight / save headlights before practice" then save = step end
    if step.name == "#12 night sight / sample night ranges" then sample = step end
  end
  assert(save and sample and sample.active({}), "expected the production manual sampling path")
  if removeDeadline then sample.timeout = nil end

  local values, writes = {lights_state = 2}, 0
  local vehicle = setmetatable({electrics = {values = values, setLightsState = function(value)
    values.lights_state = value
    writes = writes + 1
  end}, obj = {queueGameEngineLua = function(_, reply) assert(load(reply))() end}}, {__index = _G})
  env.veh.queueLuaCommand = function(_, cmd) assert(load(cmd, nil, "t", vehicle))() end

  local lines = {}
  local runner = engine.new({status = function() end, toast = function() end,
    line = function(line) lines[#lines + 1] = line end})
  local hold = {name = "hold after sampling", poll = function() return false end}
  runner:start("production sampling deadline", {save, sample, hold, cleanup = manual.cleanup})
  runner:update(0)
  runner:update(0)
  assert(runner.index == 2 and runner.counts.fail == 0)
  env.veh:queueLuaCommand("electrics.setLightsState(1)")
  runner:update(299.999)
  assert(runner.counts.skip == 0 and values.lights_state == 1 and writes == 1, "no skip or restoration before 300 seconds")
  runner:update(300 - 299.999)
  local skippedAtDeadline = lines[#lines] == "SKIP " .. sample.name .. ": no answer" and runner.counts.skip == 1
  local restoredAtDeadline = values.lights_state == 2 and writes == 2
  assert(runner.running and runner.counts.fail == 0, "deadline observation must precede runner cleanup")
  runner:stop()
  assert(skippedAtDeadline and restoredAtDeadline, "expected the production sampling skip and lamp restoration at 300 seconds")
end

replaySamplingDeadline(false)
local ok, failure = pcall(replaySamplingDeadline, true)
assert(not ok and tostring(failure):find("expected the production sampling skip and lamp restoration at 300 seconds", 1, true),
  "removing the production deadline must fail its timing check")

run(nil, "", true)
run("interrupt", "completion baseline", true)
for _, state in ipairs({"active round", "practice round"}) do
  assert(run(state, ""):find("stop the round before running the fixture", 1, true))
end
run(nil, "")
for _, mode in ipairs({"completion", "stop", "sampling timeout"}) do
  local failure = run("discard restore", mode)
  local check = ({completion = "completed night round restored", stop = "stop cleanup retained",
    ["sampling timeout"] = "sampling timeout restored high beams before the range prompt"})[mode]
  assert(failure and failure:find(check, 1, true), tostring(failure))
end
assert(run("swap light ranges", "completion"):find("unexpected fallback question", 1, true))
assert(run("hidden toast", "sampling timeout"):find("sampling timeout fallback HUD", 1, true))
print("night regression suite, walking and panel cleanup, 300-second deadline and six negative controls passed with the shared runner")
