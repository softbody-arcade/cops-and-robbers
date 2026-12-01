local base = assert(os.getenv("ARCADE_BASE")) .. "/probes/playtest"
package.path = base .. "/client/lua/ge/extensions/?.lua;client/lua/ge/extensions/?.lua;" .. package.path
package.preload["arcadePlaytest/suites/cnr_lib"] = assert(loadfile("probes/playtest/suites/cnr_lib.lua"))
local engine = require("arcadePlaytest/runner")
local json = dofile(base .. "/conductor/json.lua")
dofile("tests/client_stubs.lua")

local function run(fault, affected)
  local env = bootClient()
  jsonEncode = json.encode
  env.extensionFiles.cnrCopSightProbe = function() return dofile("probes/playtest/optional/cnrCopSightProbe.lua") end
  be.getPlayerVehicle = function() return env.veh end
  be.getObjectByID = function(_, id) return env.objects[id] end
  be.getGroundModel = function() return {data = {staticFrictionCoefficient = 1, slidingFrictionCoefficient = 1}} end
  getMissionFilename = function() return "/levels/west_coast_usa/info.json" end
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
    send = function(_, data)
      if data.action == "open" then listeners.cnr_panelState({phase = "idle", settings = {}}) end
    end,
  })
  arcadePlaytest = {answer = function(...) runner:answer(...) end}
  local suite = dofile("probes/playtest/suites/cnr_night_regression.lua")(engine.helpers)
  runner:start("cnr_night_regression", suite)
  for _ = 1, 2000 do
    dispatch()
    runner:update(0.1)
    if not runner.running then break end
  end
  dispatch()
  assert(not runner.running and electrical.values.lights_state == 1, "restore the user's original low beams on every exit")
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

run(nil, "")
for _, mode in ipairs({"completion", "stop", "sampling timeout"}) do
  local failure = run("discard restore", mode)
  local check = ({completion = "completed night round restored", stop = "stop cleanup retained",
    ["sampling timeout"] = "sampling timeout restored high beams before the range prompt"})[mode]
  assert(failure and failure:find(check, 1, true), tostring(failure))
end
assert(run("swap light ranges", "completion"):find("unexpected fallback question", 1, true))
assert(run("hidden toast", "sampling timeout"):find("sampling timeout fallback HUD", 1, true))
print("night regression suite and five negative controls passed with the shared runner")
