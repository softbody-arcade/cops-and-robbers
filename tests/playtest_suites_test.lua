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

function helpers.request(name, kind, role, opts, timeout)
  assert(kind == "join" or kind == "leave" or kind == "rejoin", "request needs a known kind")
  assert(nonempty(role), "request needs a role")
  assert(opts == nil or type(opts) == "table", "request options must be a table")
  local idKey = {}
  return helper(name, {kind = kind, target = role, opts = opts, timeout = timeout or 240, enter = function(ctx)
    ctx.state[idKey] = ctx.request(kind, role, opts)
  end, poll = function(ctx)
    local reply = ctx.requestState(ctx.state[idKey])
    if reply and reply.state == "failed" then error(reply.error, 0) end
    if reply and reply.state == "done" then ctx.pass(name) return true end
  end})
end
function helpers.waitFor(name, role, signal, timeout)
  assert(nonempty(role) and nonempty(signal), "waitFor needs a role and a signal")
  assert(type(timeout) == "number" and timeout > 0, "waitFor needs a positive timeout")
  return helper(name, {timeout = timeout, poll = function(ctx)
    if ctx.signaled(role, signal) then ctx.pass(name) return true end
  end})
end
function helpers.input(name, action)
  assert(nonempty(action), "input needs an action")
  return helpers.action(name, function(ctx)
    if ctx.input then ctx.input(action) end
    ctx.pass(name)
  end)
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
function helpers.look(name, question)
  assert(nonempty(question), "look needs a question")
  return helper(name, {timeout = 15, question = question, look = true, poll = function() return true end})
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

-- Exercise the observer verdict with different game IDs and late deliveries.
-- The live suite separately reads the actual Vue HUD and BeamNG vehicle manager.
do
  local owned, cars, configs = {}, {}, {}
  local env = setmetatable({
    MPVehicleGE = {getOwnMap=function() return owned end, isOwn=function(id) return owned[id] == true end},
    core_vehicle_manager = {getVehicleData=function(id) return {config=configs[id]} end},
    be = {getObjectByID=function(_, id) return cars[id] end, queueJS=function() end},
    jsonEncode = function(value) return string.format("%q", value) end,
    deepcopy = function(cfg) return {model=cfg.model, parts={engine=cfg.parts.engine}, vars={}, paints={}} end,

  }, {__index=_G})
  env._G = env
  local function car(id, engine, isOwn)
    cars[id] = {getID=function() return id end, getJBeamFilename=function() return "pickup" end}
    owned[id], configs[id] = isOwn, {parts={engine=engine}}
  end
  local hidden = false
  env.arcade = {spectate={personalCar=function() return owned[5] and cars[5] end}, ui=function(msg)
    if msg.action == "hello" then return end
    assert(msg.action == "setting" and msg.key == "hudHidden")
    hidden = msg.value
  end}
  env.getPlayerVehicle = function() return cars[5] end
  env.MPVehicleGE.getVehicleByGameID = function(id) return owned[id] and {} or nil end
  env.core_vehicle_partmgmt = {buildConfigFromString=function() return {parts={engine="fixture"}}, true end}
  local spawned = 0
  env.core_vehicles = {spawnNewVehicle=function(model, options)
    assert(model == "covet" and options.autoEnterVehicle == false)
    spawned = spawned + 1
    car(12, "fixture", false)
    if options.config then configs[12] = options.config end
    return cars[12]
  end}
  car(5, "original", true)
  local steps = loadSuite("cnr_178_practice_crash", env)
  local original, parking, restored
  for _, step in ipairs(steps) do
    if step.name == "Record the original car" then original = step end
    if step.name == "Observe parking" then parking = step end
    if step.name == steps.required.you[1] then restored = step end
  end
  local listeners = {}
  local c = {role="you", state={}, t=1, note=function() end, signal=function() end, pass=function() end,
    listen=function(event, fn) listeners[event] = fn end}
  original.enter(c)
  local function hud(lobby, escaped, crash)
    env.cnr178Hud(c.state.hudToken, c.t, lobby, escaped, crash, true, true)
  end
  hud(true, false, false)
  assert(original.poll(c), "original must be observable before Practice starts")
  listeners.cnr_parkBystanderCars({on=true})
  assert(not parking.poll(c), "park command alone cannot prove the original disappeared")
  cars[5], owned[5] = nil, nil
  car(6, "original", true)
  assert(not parking.poll(c), "a matching owned car still present cannot later prove restoration")
  cars[6], owned[6] = nil, nil
  assert(parking.poll(c))
  listeners.cnr_parkBystanderCars({on=false})
  c.t = 7
  hud(true, false, false)
  car(9, "other", true)
  assert(not restored.poll(c), "another configuration cannot pass")
  car(9, "original", false)
  assert(not restored.poll(c), "a remote copy cannot pass")
  car(9, "original", true)
  hud(false, false, false)
  assert(not restored.poll(c), "matching car without the rendered lobby cannot pass")
  hud(true, false, false)
  assert(restored.poll(c), "matching configuration at a new game ID must pass")
  listeners.cnr_notice({msg="AI cop 1: crash penalty 10s"})
  assert(not pcall(restored.poll, c), "a late crash broadcast must fail")
  local issuerCheck
  for _,step in ipairs(steps) do
    if step.name == steps.required.issuer[1] then issuerCheck = step end
  end
  c.role = "issuer"
  c.state.releaseTick = 10
  c.state.crashes = {{msg="AI cop 1: crash penalty 10s",about=-10,practiceTick=11}}
  c.state.freezes = {{aiId=-10,seconds=10,practiceTick=11}}
  c.state.ends = {{reason="escaped",practiceTick=31}}
  c.state.crashVisible,c.state.escaped = true,true
  assert(not pcall(issuerCheck.poll,c), "a result five seconds after the crash must fail")
  c.state.ends[1].practiceTick = 11
  assert(issuerCheck.poll(c), "crash and expiry on the first released tick")
  steps.cleanup(c)
  assert(env.cnr178Hud == nil)
  c.role, c.state = "you", {}
  original.enter(c)
  car(5, "pending", false)
  assert(not original.poll(c) and spawned == 0, "wait for seated car registration")
  cars[5], cars[9], owned[9] = nil, nil, nil
  assert(not original.poll(c) and spawned == 1, "spawn once on a fresh observer")
  assert(not original.poll(c) and spawned == 1, "registration lag must not duplicate fixture")
  owned[12] = true
  hidden = true
  env.cnr178Hud(c.state.hudToken, c.t, false, false, false, true, true, true)
  assert(not original.poll(c) and hidden == false, "show the collapsed HUD through the settings action")
  env.cnr178Hud(c.state.hudToken, c.t, true, false, false, true, false, false)
  assert(not original.poll(c), "a missing announcements app cannot observe leaks")
  env.cnr178Hud(c.state.hudToken, c.t, false, false, false, true, true, false, true)
  assert(original.poll(c), "a sitting-out observer with a registered fixture must be accepted")
  local saved = configs[12]
  -- Reconfiguration keeps the object and ID but replaces the configuration.
  configs[12] = {parts={engine="player"}}
  cars[12].delete = function() error("deleted reconfigured player car") end
  car(18, "fixture", true)
  local afterStop, failure, logs = nil, nil, {}
  env.core_jobsystem = {create=function(fn) afterStop = fn end}
  env.log = function(level, tag, msg) logs[level] = msg end
  c.fail = function(_, detail) failure = detail end
  steps.cleanup(c) -- no park event delivered to this suite
  assert(afterStop and failure, "report outstanding cleanup and wait for a late restoration")
  local ticks = 0
  afterStop({sleep=function()
    ticks = ticks + 1
    if ticks == 125 then -- issuer may spend 120 seconds waiting for car-parked before stopping Practice
      car(17, "fixture", false)
      configs[17] = saved
      cars[17].delete = function() assert(owned[17]); cars[17] = nil end
    elseif ticks == 127 then
      owned[17] = true
    end
  end})
  assert(ticks == 127 and hidden, "wait for restoration and registration and restore HUD preference")
  assert(not cars[17] and cars[12] and cars[18], "remove only the marked restored fixture")

  c.state = {}
  original.enter(c)
  assert(not original.poll(c), "fresh fixture is still registering")
  assert(configs[12].cnr178Fixture == c.state.hudToken, "spawn with marker before readiness")
  configs[12] = {parts={engine="replacement"}}
  cars[12].delete = function() error("deleted unmarked replacement before original-ready") end
  failure, afterStop = nil, nil
  steps.cleanup(c)
  assert(afterStop and failure, "unresolved cleanup is recorded before the runner closes")
  afterStop({sleep=function() end})
  assert(logs.E and cars[12], "bounded cleanup logs unresolved fixture without deleting replacement")
end

local areaSuites = {"cnr_weather", "cnr_reload", "cnr_rig", "cnr_throttle", "cnr_helicopter", "cnr_howtoplay", "cnr_sight", "cnr_night", "cnr_traffic", "cnr_locks", "cnr_cars", "cnr_mapchange"}
do
  local installed, calls, refuseRestore
  local function dispatcher(event, id, ...)
    calls[#calls+1] = {event, id, ...}
    return "native return", nil, id
  end
  local dispatcherProxy = setmetatable({}, {
    __index = function() return installed end,
    __newindex = function(_, _, value)
      if not refuseRestore or value ~= dispatcher then installed = value end
    end,
  })
  local entry = {gameVehicleID=12}
  local car = {
    getID=function() return 12 end, getJBeamFilename=function() return "covet" end,
    reset=function() end, delete=function() end,
  }
  local function carByID(id) if id == 12 then return car end end
  local game = {call=function() end}
  local picker = {pick=function() return "covet", "vehicles/covet/DXi_M.pc" end}
  local function guiTrigger() return "forwarded" end
  local function setup(hasPriorVehicle, scoped)
    calls, installed, refuseRestore = {}, dispatcher, false
    local spawned = false
    local env = setmetatable({
      extensions=dispatcherProxy,
      MPNetworkHelpers={generatePacketBuffer=function(kind, key) return kind, key end},
      MPConfig={getPlayerServerID=function() return 7 end},
      jsonDecode=function(data) return data end,
      TriggerServerEvent=function() end,
      guihooks={trigger=guiTrigger},
      MPCoreNetwork={getCurrentServer=function() return {ip="127.0.0.1"} end},
      MPVehicleGE={
        getVehicleByGameID=function(id) if id == 12 then return entry end end,
        getServerVehicleID=function(id) if id == 12 then return "7-2" end end,
        getVehicles=function() return {["7-2"]=entry} end,
        getOwnMap=function() return (spawned or hasPriorVehicle) and {[12]=entry} or {} end,
        isOwn=function(id) return id == 12 end,
      },
      arcade={spectate={personalCar=function() return car end}, cars={
        teleport=function() end, roundCar=function() return 12 end, pending=function() return false end,
        frozen=function() return true end, roundPlacement=function() return 1 end,
      }},
      getMissionFilename=function() return "/levels/west_coast_usa/main.level.json" end,
      getPlayerVehicle=function() return car end,
      getObjectByID=carByID,
      core_vehicles={spawnNewVehicle=function() spawned = true; return car end},
      settings={getValue=function() return true end},
      require=function(name)
        if name == "arcade/game" then return game end
        assert(name == "copsAndRobbers/vehicles")
        return picker
      end,
    }, {__index=_G})
    env._G = env
    local scope
    if scoped then
      env.arcade.net = {observeVehicle=function() end, scope=function() return scope end}
      env.arcade.cars.vehicleRegistrations = function() end
    end
    local suite = loadSuite("cnr_75_vehicle_observation", env)
    local steps = {}
    local notes, passes, listeners = {}, {}, {}
    local panelOpens = 0
    local ctx = {role="you", isOwn=true, t=0, state={},
      note=function(line) notes[#notes+1] = line end,
      pass=function(name, detail) passes[name] = detail or true end,
      listen=function(event, fn) listeners[event] = fn end,
      send=function(event, payload)
        if event == "cnr_panel" and payload.action == "open" then panelOpens = panelOpens + 1 end
      end,
    }
    if scoped then
      env.copsAndRobbers = {panel=function(payload) return ctx.send("cnr_panel", payload) end}
    end
    for _, step in ipairs(suite) do steps[step.name] = step end
    local preflight = assert(steps["Private West Coast fixture"])
    preflight.enter(ctx)
    if scoped then
      assert(not preflight.poll(ctx) and panelOpens == 0, "observer waits for attachment")
      scope = {}
    end
    assert(not preflight.poll(ctx) and panelOpens == 1)
    assert(not preflight.poll(ctx) and panelOpens == 1)
    ctx.t = 1
    assert(not preflight.poll(ctx) and panelOpens == 2, "observer retries a missed panel open")
    ctx.t = 0
    local settings = {}
    for _, key in ipairs({"autoNextRound","carMode","trafficPerPlayer","helicopter","weather","weatherChanges",
        "runnerCountdownSeconds","headStartSeconds","catchHoldSeconds","roundTimeLimitSeconds",
        "resetWaitSeconds","stillMaxSpeedKmh"}) do settings[key] = false end
    local panel = {phase="idle", players={{}}, settings=settings}
    if scoped then
      assert(env.guihooks.trigger("CnRPanel", panel) == "forwarded")
      assert(not ctx.state.panel, "observer ignores the unscoped panel")
      panel._cnr = scope
      env.guihooks.trigger("CnRPanel", panel)
    else
      listeners.cnr_panelState(panel)
    end
    if hasPriorVehicle then
      local ok, err = pcall(preflight.poll, ctx)
      assert(not ok and tostring(err):find("unrelated owned vehicle", 1, true) and not spawned,
        "observer must reject a preexisting personal car before creating its fixture")
      return
    end
    assert(preflight.poll(ctx))
    local reply = {id="cnr75-random", ok=true}
    if scoped then env.guihooks.trigger("CnRPanelReply", reply) else listeners.cnr_panelReply(reply) end
    local placement = assert(steps["default practice placement"])
    placement.enter(ctx)
    assert(not placement.poll(ctx))
    listeners.cnr_roundSetup({practice=true, role="runner", model="covet", config="vehicles/covet/DXi_M.pc"})
    panel.phase = "prep"
    ctx.t = 1
    assert(not placement.poll(ctx), "a confirmed setup still needs to settle before the observation ends")
    if scoped then
      env.arcade.cars.vehicleRegistrations({vehicles={{vid=2, instance=17}}})
      for _ = 1, 2 do
        env.extensions.hook("onVehicleResetted", 12)
        env.MPNetworkHelpers.generatePacketBuffer("Or", "7-2")
      end
    end
    ctx.t = 4
    assert(placement.poll(ctx))
    return env, ctx, suite, steps, notes, passes
  end

  setup(true)
  local env, ctx, suite, steps, notes, passes = setup()
  local denied = steps["denied frozen reset button"]
  ctx.input = function(action)
    assert(action == "reset_physics")
    env.extensions.hook("trackVehReset")
    game.call("requestReset", "place")
  end
  denied.enter(ctx)
  local first, middle, last = env.extensions.hook("onVehicleResetted", 12, "unchanged")
  assert(first == "native return" and middle == nil and last == 12 and calls[#calls][3] == "unchanged",
    "the observer must preserve all arguments and return values of the original handler")
  env.extensions.hook("onVehicleResetted", 12)
  ctx.t = 8
  assert(denied.poll(ctx))
  local firstOrder, secondOrder
  for _, line in ipairs(notes) do
    if line:find("action=denied frozen reset button onVehicleResetted local=12 key=7-2", 1, true) then
      local order = tonumber(line:match("^#(%d+)"))
      if firstOrder then secondOrder = order else firstOrder = order end
    end
  end
  assert(firstOrder and secondOrder and firstOrder < secondOrder and passes[denied.name]:find("reset=2", 1, true),
    "duplicate callbacks for one action must both be recorded in monotonic order")
  suite.cleanup(ctx)
  assert(installed == dispatcher and passes["vehicle observer removed"], "cleanup did not restore the original dispatcher")

  env, ctx, suite, steps = setup()
  denied = steps["denied frozen reset button"]
  denied.enter(ctx)
  ctx.t = 8
  local ok, err = pcall(denied.poll, ctx)
  assert(not ok and tostring(err):find("native reset input did not invoke CNR", 1, true),
    "a silently skipped input must fail the action")
  suite.cleanup(ctx)

  env, ctx, suite, steps = setup()
  denied = steps["denied frozen reset button"]
  ctx.input = function()
    env.extensions.hook("trackVehReset")
    game.call("requestReset", "place")
  end
  denied.enter(ctx)
  local wrapper = installed
  installed = dispatcher
  ctx.t = 8
  ok, err = pcall(denied.poll, ctx)
  assert(not ok and tostring(err):find("observation hook unregistered", 1, true),
    "an unregistered observer must fail the action even if the input ran")
  installed = wrapper
  refuseRestore = true
  ok, err = pcall(suite.cleanup, ctx)
  assert(not ok and tostring(err):find("observation hook was not restored", 1, true),
    "leaving the dispatcher hooked must fail cleanup")
  refuseRestore = false
  suite.cleanup(ctx)
  for _, case in ipairs({
    {instance=17, packet=true},
    {instance=17, message="expected 1 native reset callbacks and packets"},
    {instance=16, packet=true, message="superseded registration"},
  }) do
    env, ctx, suite, steps, notes, passes = setup(false, true)
    ctx.state.resetAllowed = true
    env.arcade.cars.frozen = function() return false end
    ctx.input = function()
      env.extensions.hook("trackVehReset")
      game.call("requestReset", "place")
      env.arcade.cars.teleport(car)
    end
    local repair = steps["allowed repair"]
    repair.enter(ctx)
    env.extensions.hook("onVehicleResetted", 12)
    if case.packet then env.MPNetworkHelpers.generatePacketBuffer("Or", "7-2") end
    env.TriggerServerEvent("cnr_vehicleReport", {kind="reset", vid=2, instance=case.instance,
      _cnr={session=1, seq=1, attachment="observer"}})
    ctx.t = 8
    ok, err = pcall(repair.poll, ctx)
    if case.message then
      assert(not ok and tostring(err):find(case.message, 1, true))
    else
      assert(ok and err, "observer accepts a native repair and its current scoped reset report")
    end
    suite.cleanup(ctx)
    assert(env.guihooks.trigger == guiTrigger and passes["vehicle observer removed"],
      "scoped observer cleanup should restore GUI hooks and record completion")
  end
end

local suiteNames = {"cnr_all", "cnr_71", "cnr_74_settings", "cnr_74_settings_paging", "cnr_110_gaps", "cnr_147_takeover", "cnr_110_identity", "cnr_vehicle_modes", "cnr_83_latejoin", "cnr_night_regression", "cnr_177_displays", "cnr_204_presentation", "cnr_178_practice_crash", "cnr_chase_names", "cnr_playtest_smoke", "cnr_75_vehicle_observation", "cnr_75_scope"}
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
      assert(key == "kind" or key == "late" or key == "start" or key == "auth", file .. ": role " .. role .. " has unknown field " .. key)
    end
    assert(value.kind == "own" or value.kind == "extra", file .. ": role " .. role .. " has invalid kind")
    assert(value.late == nil or type(value.late) == "boolean", file .. ": role " .. role .. " has invalid late")
    assert(value.start == nil or (type(value.start) == "string" and value.start:match("^[%a_][%w_]*$")),
      file .. ": role " .. role .. " has invalid start")
    assert(value.auth == nil or value.auth == "guest" or value.kind == "own" and value.auth == "account",
      file .. ": role " .. role .. " has invalid auth")
    if value.kind == "own" then own = own + 1 else extra = extra + 1 end
  end
  assert(own == 1, file .. " needs exactly one own role")
  assert(extra <= 2, file .. " has more than two extra roles")
end

do
  local suite = loadSuite("cnr_chase_names", setmetatable({}, {__index = _G}))
  local byName = {}
  for _, step in ipairs(suite) do
    assert(not step.ask, "chase names must run unattended")
    byName[step.name] = step
  end
  assert(suite[1].name == "West Coast USA" and suite[1].fatal, "check the staged map first")
  for _, name in ipairs({"The engine", "The round", "LIVE", "Last seen", "The setting", "Width",
      "spectate next 1", "spectate next 2", "Spectator", "Other maps"}) do
    assert(byName[name], "missing chase names step: " .. name)
  end
end

do
  local file = assert(io.open("probes/playtest/suites/cnr_playtest_smoke.clients.json"))
  local roles = decodeJson(file:read("a"))
  file:close()
  assert(roles.you.kind == "own" and roles.you.auth == "guest" and roles.you.start == "synced")
  roles.you = nil
  assert(not next(roles), "smoke suite starts just the synced guest primary client")
  local server, session, loaded, payload, hudPushFailed, calls = {}, false, false, nil, false, 0
  local gui = {trigger = function() calls = calls + 1 end}
  local trigger = gui.trigger
  local env = setmetatable({
    worldReadyState = 1,
    MPCoreNetwork = {isMPSession = function() return session end, getCurrentServer = function() return server end},
    extensions = {isExtensionLoaded = function(name) return name == "copsAndRobbers" and loaded end},
    guihooks = gui,
    require = function(name)
      assert(name == "copsAndRobbers/hudfeed")
      return {pushNow = function()
        if hudPushFailed then error("HUD failure") end
        gui.trigger("CnRHud", payload)
      end}
    end,
  }, {__index = _G})
  local steps = loadSuite("cnr_playtest_smoke", env)
  local verdicts = {}
  local ctx = {role = "you", pass = function(name) verdicts[name] = true end}
  assert(not steps[1].poll(ctx), "smoke cannot pass before joining")
  session, server.ip, server.port = true, "127.0.0.1", 30814
  assert(not steps[1].poll(ctx), "smoke cannot pass before the world is ready")
  env.worldReadyState, server.ip = 2, "192.0.2.1"
  assert(not steps[1].poll(ctx), "smoke cannot pass on a nonlocal server")
  server.ip = "127.0.0.1"
  assert(steps[1].poll(ctx) and verdicts[steps[1].name], "smoke records the synced local session")
  assert(not steps[2].poll(ctx) and calls == 0, "smoke waits for the Cops and Robbers extension")
  loaded, payload = true, {visible = false, mode = "lobby", lobby = {online = 1}}
  assert(not steps[2].poll(ctx), "smoke waits for a connected lobby HUD")
  payload.visible = true
  assert(steps[2].poll(ctx) and verdicts[steps[2].name] and calls == 2 and gui.trigger == trigger,
    "smoke observes the connected lobby HUD for a guest without a saved color")
  hudPushFailed = true
  local ok = pcall(steps[2].poll, ctx)
  assert(not ok and gui.trigger == trigger, "smoke restores the hook if the HUD push fails")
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
  '{"a": "own", "b": "extra", "c": "extra", "d": "extra"}', '{"a": {"kind": "guest"}}', '{"a": "own", "b": {"kind": "extra", "auth": "account"}}'}) do
  local ok = pcall(function()
    validateClientDeclaration(decodeJson(bad), "fixture")
  end)
  assert(not ok, "the declaration check must refuse " .. bad)
end

for _, name in ipairs(suiteNames) do
  local plain = {assert = true, error = true, ipairs = true, type = true, tostring = true}
  if name == "cnr_110_gaps" then plain.rawget, plain._G = true, true end
  if name == "cnr_75_vehicle_observation" then plain.pairs, plain.table = true, true end
  local function unexpected(_, key)
    if plain[key] then return _G[key] end
    error(name .. " accessed global " .. key .. " while loading")
  end
  local steps = loadSuite(name, setmetatable({}, {__index = unexpected, __newindex = unexpected}))
  assert(type(steps) == "table" and #steps > 0, name .. " needs steps")
  assert(type(steps.cleanup) == "function", name .. " needs cleanup")
  local clientsFile = io.open("probes/playtest/suites/" .. name .. ".clients.json")
  local roles = {}
  if clientsFile then
    local text = clientsFile:read("*a")
    clientsFile:close()
    roles = decodeJson(text)
    assert(next(roles), name .. ".clients.json declares no roles")
  end
  if steps.required ~= nil then
    assert(clientsFile, name .. " has required checks but no clients file")
    local source = assert(io.open("probes/playtest/suites/" .. name .. ".lua")):read("*a")
    for role, checks in pairs(steps.required) do
      assert(roles[role], name .. " requires checks for undeclared role " .. tostring(role))
      assert(type(checks) == "table" and #checks > 0, name .. " needs required checks for " .. role)
      for _, check in ipairs(checks) do
        local generatedStep = false
        for _, step in ipairs(steps) do
          if step.name == check and step.role == role then generatedStep = true end
        end
        assert(nonempty(check) and (generatedStep or source:find('"' .. check .. '"', 1, true)), name .. " requires a check it never reports: " .. tostring(check))
      end
    end
  end
  local seen = {}
  for _, step in ipairs(steps) do
    if name == "cnr_74_settings" or name == "cnr_74_settings_paging" then
      assert(not step.look, name .. " must keep native screenshots outside the functional suite")
    end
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
  local cfg = {partsTree = {children = {
    left = {id = "covet_mirror_L", chosenPartName = "covet_mirror_L"},
    right = {id = "covet_mirror_R", chosenPartName = "covet_mirror_R"},
  }}}
  local car = {getID = function() return 7 end}
  local seated, rebuilds = car, 0
  local fixture = {
    MPConfig = {getPlayerServerID = function() return 3 end},
    MPVehicleGE = {getVehicles = function() return {["3-0"] = {gameVehicleID = 7}} end},
    arcade = {traffic = {roundCar = function(id) assert(id == 3); return "3-0" end}},
    be = {getObjectByID = function(_, id) assert(id == 7); return car end},
    deepcopy = function(tree)
      assert(tree == cfg.partsTree)
      return {children = {
        left = {id = "covet_mirror_L", chosenPartName = "covet_mirror_L"},
        right = {id = "covet_mirror_R", chosenPartName = "covet_mirror_R"},
      }}
    end,
    require = function(name)
      if name == "copsAndRobbers/game" then return {ownVehicle = function() return seated end} end
      assert(name == "copsAndRobbers/vehicles")
      return {currentSetup = function() return {parts = {covet_mirror_R = "covet_mirror_R"}} end}
    end,
    core_vehicle_partmgmt = {
      getConfigOfVehicle = function(id) assert(id == 7); return cfg end,
      getConfig = function() return cfg end,
      setPartsTreeConfig = function(tree, respawn, slot)
        assert(tree ~= cfg.partsTree and respawn and slot == tree.children.right)
        assert(slot.chosenPartName == "" and tree.children.left.chosenPartName == "covet_mirror_L")
        rebuilds = rebuilds + 1
      end,
    },
  }
  local suite = loadSuite("cnr_204_presentation", setmetatable(fixture, {__index = _G}))
  local byName, positions = {}, {}
  for i, step in ipairs(suite) do byName[step.name], positions[step.name] = step, i end
  assert(positions["Leaderboard expanded page"] < positions["start real evolving round"])
  assert(positions["Announcements runner briefing"] < positions["GO from host panel"])
  assert(positions["runner applied change clears"] < positions["GO from host panel"])
  assert(positions["you result rows and countdown"] < positions["cancel next round"])
  local name = "restart guest after closing help"
  local step = byName[name]
  assert(positions["Help opens on first join"] < positions["Close first-join help"])
  assert(positions["Close first-join help"] < positions["start real evolving round"])
  assert(step.role == "you" and step.kind == "rejoin" and step.target == "runner")
  assert(byName[step.opts.resumeAt].role == "runner" and positions[step.opts.resumeAt] > positions[name])
  local edit = byName["change the right mirror"]
  local signals = {}
  local ctx = {role = "runner", state = {}, signaled = function(role, name) return signals[role .. "/" .. name] end}
  assert(not edit.poll(ctx) and rebuilds == 0, "edit waits for the other role's screenshot and a server baseline")
  signals["you/briefing"] = true
  assert(not edit.poll(ctx) and rebuilds == 0, "edit waits for the round's unchanged queue")
  ctx.state.queued = {changes = {}}
  seated = nil
  assert(not pcall(edit.poll, ctx) and rebuilds == 0, "edit requires the assigned seat")
  seated = car
  assert(edit.poll(ctx) and rebuilds == 1, "edit uses the native respawn path once")
  assert(cfg.partsTree.children.right.chosenPartName == "covet_mirror_R", "edit leaves the original tree untouched")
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
do
  local steps = loadSuite("cnr_vehicle_modes", setmetatable({}, {__index = _G}))
  local list = names(steps)
  assert(list[1] == "preflight / connected and idle" and list[#list] == "restore / restore host settings",
    "cnr_vehicle_modes starts with the preflight and ends with the restore")
  local own = {}
  for _, step in ipairs(steps) do
    assert(not step.ask, "cnr_vehicle_modes runs unattended, without the question " .. step.name)
    for _, word in ipairs({"paint", "catch", "explo", "evolving", "frozen", " / go"}) do
      assert(not step.name:lower():find(word, 1, true), "cnr_vehicle_modes has no " .. word .. " step: " .. step.name)
    end
    if step.name:find("^#110 vehicle modes") then own[#own + 1] = step.name end
  end
  local first, second = "#110 vehicle modes first round", "#110 vehicle modes second round"
  local expected = {
    first .. " / watch vehicle modes", first .. " / " .. first .. " settings", first .. " / practice prep",
    first .. " / drive a nondefault mode", first .. " / vehicle modes saved", first .. " / stop round", first .. " / back to idle after stop",
    second .. " / start second round from the default mode", second .. " / second practice before the restore",
    second .. " / vehicle modes kept across rounds", second .. " / stop round", second .. " / back to idle after stop",
    second .. " / restore saved vehicle modes", second .. " / required mode observations",
  }
  assert(table.concat(own, "\n") == table.concat(expected, "\n"), "cnr_vehicle_modes runs the two-round mode steps and nothing else:\n" .. table.concat(own, "\n"))
  local carSteps = {}
  for _, name in ipairs(names(loadSuite("cnr_cars", setmetatable({}, {__index = _G})))) do carSteps[name] = true end
  for _, label in ipairs({"watch vehicle modes", "drive a nondefault mode", "vehicle modes saved"}) do
    assert(carSteps["#110 cars first round / " .. label], "cnr_cars keeps the shared step " .. label)
  end
  for _, label in ipairs({"start second round from the default mode", "second practice before the restore", "vehicle modes kept across rounds", "restore saved vehicle modes"}) do
    assert(carSteps["#110 cars second round / " .. label], "cnr_cars keeps the shared step " .. label)
  end
end
local libOk, libError = pcall(loadSuite, "cnr_lib", setmetatable({}, {__index = _G}))
assert(not libOk and tostring(libError):find("library", 1, true), "cnr_lib explains that it is a library")

do
  local eventTriggers = {}
  local function addHandler(event, source)
    eventTriggers[event] = {{source = source}}
  end
  for event in ([[planStart pickVehicle roundSetup spectate release heli countdown runnerGo
    paint penalty setupAI runnerShown notice top autoNext mode rules lobby myColor sitOut lastSeen nearestCop
    spotted requestSetup rebuild applied queued penaltyEnd state roundEnd requestStations boardState panelState
    stationList panelReply]]):gmatch("%S+") do
    addHandler("cnr_" .. event, "copsAndRobbers")
  end
  for _, event in ipairs({"sky", "lightningPositions", "lightningClock", "trafficStart", "roundCars", "parkBystanderCars"}) do
    addHandler("cnr_" .. event, "arcade")
  end
  local env = setmetatable({
    AddEventHandler = addHandler,
    extensions = {isExtensionLoaded = function() return true end},
  }, {__index = _G})
  local checks = {}
  for _, step in ipairs(loadSuite("cnr_weather", env)) do
    if step.name == "#73 load / extensions and handlers" then
      step.enter({state = {}, fail = function(_, why) error(why) end, check = function(name, ok, detail)
        assert(ok, name .. ": " .. detail)
        checks[name] = true
      end})
    end
  end
  assert(checks["cnr handler ownership"], "weather suite checks handler ownership")
end

local function settingsSent(steps, stepName, saved)
  for _, step in ipairs(steps) do
    if step.name == stepName then
      local sent
      local ctx = {state = {panel = {phase = "idle"}, saved = saved or setmetatable({}, {__index = function() return 1 end}), changed = {}, replies = {}}, t = 0,
        send = function(_, payload) sent = payload.values end,
        fail = function(_, why) error(why) end}
      step.enter(ctx)
      step.poll(ctx)
      return sent
    end
  end
  error("missing step " .. stepName)
end
local allSteps = loadSuite("cnr_all", setmetatable({}, {__index = _G}))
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

local settingsSteps = loadSuite("cnr_all", setmetatable({}, {__index = _G}))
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
  arcade = {ui = function() end, conditions = {weather = function() return "thunderstorm" end}},
}, {__index = _G})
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
  env.arcade = {apps = {isOpen = function() return false end}, traffic = {roundCar = function(pid)
    assert(pid == 3)
    return assignedKey
  end}}
  env.require = function(name)
    assert(name == "copsAndRobbers/game")
    return {ownVehicle = function() return seated end}
  end
  local sighting, dom = "place", nil
  env.arcade.prefs = {values = function() return {sighting = sighting} end}
  env.arcade.ui = function(msg)
    assert(msg.action == "setting" and msg.key == "sighting")
    sighting = msg.value
  end
  local units = "imperial"
  env.settings = {getValue = function() return units end, setValue = function(_, value) units = value end}
  env.core_environment = {getGravity = function() return -9.81 end}
  env.be = {queueJS = function(_, js) dom = js end, getObjectByID = function(_, id) if id == 7 then return vehicle end end}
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
  assert(sighting == "distance", "show distance for the measured sightings")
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
  assert(dom:find('all(".hud-chase .info")', 1, true), "read the full HUD item with its age")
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
  assert(sighting == "place" and units == "imperial" and env.copsAndRobbers.panel == panel and not env.cnrDisplayReading)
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
game.core_vehicles.attachedCouplers = {{101, 102, 0, 0}}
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
  game.arcade = {ui = game.arcade.ui, conditions = {roofedAt = function(pos) roofedPos = pos return math.abs(pos.x - spots.rainCovered.x) < 1 end}}

  local function newCtx()
    local c = {state = {panel = {phase = "running"}, sightRows = {}}, t = 0, checks = {}, notes = {}, started = 0}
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

do
  local prefStep = steps[indexOf("#73 reload / local preferences kept after reload")]
  local reloadUnload = steps[indexOf("#73 reload / unload arcade")]
  local originalPrefs, originalUi, originalRead = game.arcade.prefs, game.arcade.ui, game.jsonReadFile
  local prefs = {headlights = true, siren = false, beam = true, sound = true, model = true, lightning = false, hudHidden = true, route = "never", sighting = "distance"}
  local savedPrefs = {lightning = false, hudHidden = true, route = "never", sighting = "distance"}
  game.arcade.prefs = {FILE = "prefs.json", values = function() return prefs end}
  game.jsonReadFile = function(path)
    assert(path == (game.arcade and "prefs.json" or "settings/cnr_settings.json"))
    return {lightning = savedPrefs.lightning, hudHidden = savedPrefs.hudHidden, route = savedPrefs.route, sighting = savedPrefs.sighting, extra = "saved"}
  end
  game.arcade.ui = function(msg) savedPrefs.route = msg.value prefs.route = msg.value end
  game.extensions = {isExtensionLoaded = function() return true end, unload = function() end}
  local prefResult, prefSkipped
  local prefCtx = {state = {panel = {phase = "running"}}, t = 0, check = function(name, ok) assert(name == "local preferences kept after reload") prefResult = ok end,
    fail = function(_, why) error(why) end, note = function() end, skip = function() prefSkipped = true end}
  reloadUnload.enter(prefCtx)
  assert(prefCtx.state.reloadRoute == "never" and savedPrefs.route == "always", "test a non-default route preference")
  prefCtx.state.unloaded = nil
  prefStep.enter(prefCtx)
  assert(prefResult == true, "compare loaded preferences with the saved file")
  prefs.sighting = "place"
  prefStep.enter(prefCtx)
  assert(prefResult == false, "detect changed sighting preferences")
  prefs.sighting = "distance"
  prefs.hudHidden = false
  prefStep.enter(prefCtx)
  assert(prefResult == false, "detect changed preferences, including keys absent from HUD settings")
  local manager = game.arcade
  game.arcade = nil
  prefStep.enter(prefCtx)
  assert(prefSkipped, "skip if no live preferences can be compared after reload")
  game.arcade = manager
  steps.cleanup(prefCtx, true)
  assert(savedPrefs.route == "never", "cleanup restores the route preference")
  game.arcade.prefs, game.arcade.ui, game.jsonReadFile = originalPrefs, originalUi, originalRead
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

local function gapWorld(client)
  local fakeG = {}
  local world = {G = fakeG, settingsWrites = 0, role = client or "first", own = {[1] = true}, readings = {signal = 0, orig = false}, existing = {[10] = true, [42] = true},
    seat = nil, removed = {}, queued = {}, switching = false, spot = nil, free = false, ownMap = {}, vehicles = {["7-0"] = {gameVehicleID = 42}},
    pid = 7, parkedFlag = false, pending = {}, started = 0, stopped = 0, handlerFirst = true}
  world.trafficModule = {
    roundCarOwners = function()
      local owners = {["5"] = world.runnerKey}
      if world.myKey then owners[tostring(world.pid)] = world.myKey end
      return owners
    end,
    removeOwn = function()
      local remove = world.game.gameplay_traffic and world.game.gameplay_traffic.removeTraffic
      if not remove then return end
      if world.seat and not world.guardForeign then pcall(remove, world.seat) end
      if world.guardForeign then
        for id in pairs(world.ownMap) do pcall(remove, id) end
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
        return {getID = function() return id end,
          getDynDataFieldbyName = function(_, field) return field == "spawnMeta" and world.spawnTags and world.spawnTags[id] end,
          delete = function() world.existing[id] = nil end,
          queueLuaCommand = function(_, cmd)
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
      spawnTraffic = function(_, group)
        local id = world.lobbySpawnId
        if id and group[1] and group[1].spawnMeta then
          world.spawnTags = {[id] = group[1].spawnMeta}
          world.existing[id] = true
          world.own[id] = true
          world.traffic = {[id] = {isAi = true}}
        end
        world.spawns = (world.spawns or 0) + 1
        return world.spawns
      end},
    getAllVehicles = function()
      local vehicles = {}
      for id in pairs(world.existing) do vehicles[#vehicles + 1] = world.game.be:getObjectByID(id) end
      return vehicles
    end,
    MPVehicleGE = {isOwn = function(id) return world.own[id] == true end,
      getOwnMap = function() return world.ownMap end, getVehicles = function() return world.vehicles end},
    MPConfig = {getNickname = function() return "Driver" end, getPlayerServerID = function() return world.pid end},
    commands = {isFreeCamera = function() return world.free end},
    settings = {getValue = function(key) return world.switching end, setValue = function(key, value)
      world.settingsWrites = (world.settingsWrites or 0) + 1
      world.switching = value
    end},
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
  ctx.passDetails = {}
  ctx.pass = function(name, detail)
    ctx.passes[#ctx.passes + 1] = name
    ctx.passDetails[#ctx.passes] = detail
  end
  ctx.fail = function(name, why) ctx.fails[#ctx.fails + 1] = tostring(name) .. ": " .. tostring(why) end
  ctx.skip = function(name, why) ctx.skips[#ctx.skips + 1] = tostring(name) .. ": " .. tostring(why) end
  ctx.say = function(text) ctx.said[#ctx.said + 1] = text end
  ctx.send = function(channel, payload) ctx.sent[#ctx.sent + 1] = {channel = channel, payload = payload} end
  ctx.callbacks = {}
  ctx.listen = function(event, fn)
    if not ctx.callbacks[event] then
      ctx.callbacks[event] = {}
      ctx.listeners[event] = function(data)
        for _, callback in ipairs(ctx.callbacks[event]) do
          local ok, err = pcall(callback, data)
          if not ok then ctx.fail(event, err) end
        end
      end
    end
    ctx.callbacks[event][#ctx.callbacks[event] + 1] = fn
  end
  ctx.emit = function(event, data)
    if ctx.listeners[event] then ctx.listeners[event](data) end
  end
  ctx.elapsed = function() return ctx.t - ctx.started end
  ctx.inputs, ctx.requests, ctx.signals, ctx.signalSet, ctx.replies = {}, {}, {}, {}, {}
  ctx.input = function(action) ctx.inputs[#ctx.inputs + 1] = action end
  ctx.request = function(kind, role, opts)
    ctx.requests[#ctx.requests + 1] = {kind = kind, role = role, opts = opts}
    return #ctx.requests
  end
  ctx.requestState = function(id) return ctx.replies[id] end
  ctx.signal = function(name) ctx.signals[#ctx.signals + 1] = name end
  ctx.signaled = function(role, name) return ctx.signalSet[role .. ":" .. name] == true end
  return ctx
end

local function gapStep(steps, name)
  for _, step in ipairs(steps) do if step.name == name then return step end end
  error("missing gap step " .. name)
end

local function drive(step, ctx, onFrame, dt)
  if ctx.lastStep then ctx.t = ctx.t + (dt or 0.5) end
  ctx.lastStep, ctx.started, ctx.answer = step, ctx.t, nil
  if step.enter then
    local ok, err = pcall(step.enter, ctx)
    if not ok then ctx.fail(step.name, err) return false end
  end
  local limit = step.timeout
  while true do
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
    if onFrame then onFrame(ctx) end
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

local function newRun(world, release)
  local suite = loadSuite("cnr_110_gaps", world.game, release)
  local ctx = gapCtx()
  ctx.role = world.role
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
          if text:find("^test") and not options.noSetup then c.emit("cnr_roundSetup", {}) end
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
  for _, spec in ipairs({
    {"check 1 / practice as runner", "c1", "runner"},
    {"check 4 / practice as cop", "c4", "cop"},
  }) do
    local name, key, role = table.unpack(spec)
    for _, withSetup in ipairs({true, false}) do
      local world = gapWorld(nil)
      local suite, ctx = newRun(world)
      local step = gapStep(suite, name)
      world.seat = 10
      ctx.state.panel = {phase = "idle"}
      step.enter(ctx)
      ctx.emit("cnr_roundSetup", {})
      assert(not step.poll(ctx) and sentCommand(ctx, "test " .. role))
      ctx.state.panel.phase = "prep"
      ctx.t = 5
      assert(not step.poll(ctx), "practice ignores setup from before its command and prep alone")
      if withSetup then
        ctx.emit("cnr_roundSetup", {})
        ctx.t = 6.9
        assert(not step.poll(ctx), "practice waits for replacement to settle")
        ctx.t = 7
        assert(step.poll(ctx) and ctx.state.gap[key].car == 10, "practice accepts the settled car at its original id")
      else
        world.seat = 42
        assert(not step.poll(ctx), "a changed seat cannot replace the setup event")
        ctx.t = 90
        assert(step.poll(ctx) and ctx.state.gap[key].unplaced)
        assert(hasNote(ctx, name .. ": the round car was not placed within 90 seconds"))
      end
    end
  end
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local step = gapStep(suite, "check 3a / switch into a traffic car")
  world.seat = 10
  local group, amount, attempts
  attempts = 0
  world.game.gameplay_traffic.spawnTraffic = function(n, cars)
    attempts, amount, group = attempts + 1, n, cars
    return nil
  end
  ctx.input = function(action)
    ctx.inputs[#ctx.inputs + 1] = action
    world.seat = world.traffic[50] and 50 or 53
    world.traffic[50] = nil
  end
  assert(drive(step, ctx, function(c)
    if c.t < 3 then assert(attempts == 0 and #c.inputs == 0, "switching off prevents spawn and input") end
    if c.t == 3 then
      world.switching = true
      world.existing[53], world.own[53] = true, true
      world.traffic = {[53] = {isAi = true}}
    end
    if c.t < 8 and world.seat == 53 then
      assert(not c.state.gap.c3a.lobbyCar, "unrelated AI traffic cannot meet the precondition")
    end
    if c.t == 8 then
      assert(attempts == 1 and amount == 3 and #group == amount, "switching on spawns exactly one group of three")
      world.spawnTags = {[50] = group[1].spawnMeta, [51] = group[2].spawnMeta, [52] = group[3].spawnMeta}
      world.own[50], world.own[51], world.own[52] = true, true, true
      world.existing[50], world.existing[51], world.existing[52] = true, true, true
      world.traffic = {[50] = {isAi = true}, [51] = {isAi = true}, [53] = {isAi = true}}
    end
  end))
  assert(ctx.state.gap.c3a.lobbyCar == 50 and attempts == 1, "the suite switches into the spawned AI traffic")
  assert(hasNote(ctx, "spawn requested (group nil)") and not hasNote(ctx, "could not spawn"))
  world.existing[52] = nil
  suite.cleanup(ctx)
  assert(world.existing[50] and not world.existing[51] and not world.existing[52] and world.existing[53],
    "cleanup keeps the seated car and unrelated traffic")
  assert(world.settingsWrites == 0)
  noFails(ctx, "lobby traffic cleanup")

  for _, failure in ipairs({"missing", "error"}) do
    local broken = gapWorld(nil)
    local brokenSuite, brokenCtx = newRun(broken)
    local calls = 0
    broken.seat, broken.switching = 10, true
    local function spawn()
      calls = calls + 1
      if failure == "error" then error("spawn broke", 0) end
    end
    broken.game.gameplay_traffic.spawnTraffic = failure ~= "missing" and spawn or nil
    assert(drive(gapStep(brokenSuite, step.name), brokenCtx, nil, 10) and brokenCtx.elapsed() == 120)
    local notes = 0
    for _, note in ipairs(brokenCtx.notes) do
      if note:find("check 3a inconclusive: the suite could not spawn lobby traffic: ", 1, true) then
        assert(failure ~= "error" or note:find("spawn broke", 1, true))
        notes = notes + 1
      end
    end
    assert(notes == 1 and calls == (failure == "missing" and 0 or 1), "spawn failure reports the reason once")
    noFails(brokenCtx, "lobby traffic spawn failure")
  end
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local step = gapStep(suite, "check 3a / switch into a traffic car")
  world.seat, world.switching = 74274, true
  local tag
  world.game.gameplay_traffic.spawnTraffic = function(_, group)
    tag = group[1].spawnMeta
    return 3
  end
  step.enter(ctx)
  assert(not step.poll(ctx))
  world.seat = 76775
  world.existing[76775], world.spawnTags = true, {[76775] = tag}
  world.own[76775] = true
  assert(not step.poll(ctx), "a spawn tag alone cannot prove traffic registration")
  world.traffic = {[76775] = {isAi = false}}
  world.own[76775] = false
  assert(not step.poll(ctx), "a seat without confirmed local ownership cannot start practice")
  world.own[76775] = true
  world.spawnTags[76775] = "another run"
  assert(not step.poll(ctx), "a local registered pickup must still carry this run's tag")
  world.spawnTags[76775] = tag
  assert(step.poll(ctx) and ctx.state.gap.c3a.lobbyCar == 76775,
    "recognize the suite pickup first registered while the player was driving it")
  assert(#ctx.checks == 0, "entering lobby traffic only establishes the practice precondition")
end

for _, earlyEnd in ipairs({true, false}) do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local step = gapStep(suite, "check 3a / switch into a traffic car")
  world.seat, world.switching, world.lobbySpawnId = 10, true, 50
  if earlyEnd then
    ctx.state.panel = {phase = "idle"}
    local practice = gapStep(suite, "check 1 / practice as runner")
    practice.enter(ctx)
    practice.poll(ctx)
    ctx.t = 60
    ctx.emit("cnr_roundEnd", {})
    gapStep(suite, "check 1 / end round").enter(ctx)
    assert(ctx.state.gap.c1.endAt == nil and ctx.state.gap.c1.registrationClosed == 60)
  else
    ctx.state.gap.c1.endAt = 60
  end
  step.enter(ctx)
  ctx.t = 65
  assert(not step.poll(ctx) and not world.spawns and #ctx.inputs == 0,
    "the prior round can still delete newly activated traffic for 15 seconds after it stops")
  ctx.t = 76
  assert(not step.poll(ctx) and world.spawns == 1, "spawn once the prior round's cleanup has finished")
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local start = gapStep(suite, "round / start")
  ctx.state.panel = {phase = "idle"}
  start.enter(ctx)
  assert(not start.poll(ctx) and not sentCommand(ctx, "start Driver"), "round start waits for the guest's signal")
  ctx.t = 120
  assert(start.poll(ctx) and hasNote(ctx, "check 2 and 3b inconclusive") and hasNote(ctx, "in-game"))
  assert(not sentCommand(ctx, "start Driver"))

  local guest = gapWorld("second")
  local guestSuite, guestCtx = newRun(guest)
  local ready = gapStep(guestSuite, "setup / second client in game")
  assert(guestSuite[2] == ready, "readiness runs before the rejoin sequence")
  guest.game.worldReadyState, guest.seat = 1, 10
  ready.enter(guestCtx)
  assert(not ready.poll(guestCtx) and #guestCtx.sent == 0)
  guest.game.worldReadyState = 2
  assert(not ready.poll(guestCtx) and guestCtx.sent[1].payload.action == "open" and #guestCtx.signals == 0)
  guestCtx.t = 2.9
  assert(not ready.poll(guestCtx) and #guestCtx.signals == 0, "a seat cannot bypass the loading settle")
  guestCtx.t = 4.9
  assert(not ready.poll(guestCtx) and #guestCtx.sent == 1, "panel retry waits five seconds")
  guestCtx.t = 5
  assert(not ready.poll(guestCtx) and #guestCtx.sent == 2 and guestCtx.sent[2].payload.action == "open", "the panel open is retried")
  guestCtx.t = 5.5
  guest.game.worldReadyState = 1
  assert(not ready.poll(guestCtx))
  guest.game.worldReadyState = 2
  guestCtx.emit("cnr_panelState", {phase = "idle"})
  guestCtx.t = 6
  assert(not ready.poll(guestCtx) and #guestCtx.signals == 0, "loading again resets the settle")
  guestCtx.t = 9
  assert(ready.poll(guestCtx) and guestCtx.signals[1] == "in-game" and #guestCtx.sent == 2)
  ctx.t = 0
  start.enter(ctx)
  ctx.signalSet["second:" .. guestCtx.signals[1]] = true
  start.poll(ctx)
  assert(sentCommand(ctx, "start Driver"), "round start follows the guest's signal")

  local earlySuite, earlyCtx = newRun(guest)
  local early = gapStep(earlySuite, ready.name)
  early.enter(earlyCtx)
  assert(not early.poll(earlyCtx))
  earlyCtx.emit("cnr_panelState", {phase = "idle"})
  earlyCtx.t = 2.9
  assert(not early.poll(earlyCtx) and #earlyCtx.signals == 0, "an early panel reply and seat cannot bypass the loading settle")
  earlyCtx.t = 3
  assert(early.poll(earlyCtx) and #earlyCtx.sent == 1)

  local seatlessSuite, seatlessCtx = newRun(guest)
  local seatless = gapStep(seatlessSuite, ready.name)
  guest.seat = nil
  seatless.enter(seatlessCtx)
  assert(not seatless.poll(seatlessCtx))
  seatlessCtx.emit("cnr_panelState", {phase = "idle"})
  guest.game.worldReadyState = 1
  seatlessCtx.t = 1
  assert(not seatless.poll(seatlessCtx))
  guest.game.worldReadyState = 2
  seatlessCtx.t = 2
  assert(not seatless.poll(seatlessCtx))
  seatlessCtx.t = 3
  assert(not seatless.poll(seatlessCtx) and #seatlessCtx.signals == 0, "a seatless guest also needs three stable seconds")
  seatlessCtx.t = 4.9
  assert(not seatless.poll(seatlessCtx) and #seatlessCtx.signals == 0)
  seatlessCtx.t = 5
  assert(seatless.poll(seatlessCtx) and seatlessCtx.signals[1] == "in-game")

  local timeoutSuite, timeoutCtx = newRun(guest)
  guest.game.worldReadyState = 1
  assert(drive(gapStep(timeoutSuite, ready.name), timeoutCtx, nil, 10) and timeoutCtx.elapsed() == 180)
  assert(#timeoutCtx.signals == 0 and hasNote(timeoutCtx, "180 seconds"))
end

do
  local seenSides = {}
  for _, side in ipairs({"first", "second"}) do
    local world = gapWorld(side == "second" and "second" or nil)
    local suite = loadSuite("cnr_110_gaps", world.game)
    local strict = setmetatable({}, {__index = function(_, key)
      if key == "role" then return side end
      error("a skipped step used ctx." .. key)
    end})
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
  ctx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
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
  litCtx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
  drive(gapStep(litSuite, "check 1 / baseline"), litCtx)
  drive(gapStep(litSuite, "check 1 / press the light-bar key"), litCtx)
  assert(not litCtx.state.gap.c1.met, "a car that was already lit never counts as a keypress")
  litCtx.state.gap.c1.ended = true
  drive(gapStep(litSuite, "check 1 / observe"), litCtx)
  assert(hasNote(litCtx, "inconclusive") and #litCtx.checks == 0, "an already lit light bar is inconclusive")
  noFails(litCtx, "light bar already lit")

  local locked = gapWorld(nil)
  locked.existing[42] = true
  local lockedSuite, lockedCtx = newRun(locked)
  locked.seat = 42
  lockedCtx.input = function(action) error("blocked: " .. action, 0) end
  lockedCtx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
  drive(gapStep(lockedSuite, "check 1 / baseline"), lockedCtx)
  assert(drive(gapStep(lockedSuite, "check 1 / press the light-bar key"), lockedCtx), "a blocked light-bar input ends the step")
  assert(not lockedCtx.state.gap.c1.met and lockedCtx.state.gap.c1.unmet:find("blocked: toggle_lightbar_signal", 1, true),
    "a blocked light-bar input is an unmet precondition that names the block")
  noFails(lockedCtx, "light-bar input blocked")

  local met = gapWorld(nil)
  met.existing[42] = true
  local metSuite, metCtx = newRun(met)
  met.seat = 42
  metCtx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
  drive(gapStep(metSuite, "check 1 / baseline"), metCtx)
  assert(metCtx.state.gap.c1.baseline == 0)
  assert(drive(gapStep(metSuite, "check 1 / press the light-bar key"), metCtx, function(c)
    if c.t >= 1 then met.readings.signal = 1 end
  end), "a keypress after a dark baseline meets the precondition")
  assert(metCtx.state.gap.c1.met, "the precondition is recorded")
  assert(#metCtx.inputs == 1 and metCtx.inputs[1] == "toggle_lightbar_signal", "the suite presses the light-bar key once")
  local metC = metCtx.state.gap.c1
  metC.endEntry, metC.roundEndSeq, metC.endAfterIdle, metC.endAt, metC.ended = "running", 1, false, metCtx.t, true
  metCtx.state.gap.reads.c1event = {id = 42, value = 1, at = metCtx.t}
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
  gapStep(suite, "check 2 / install the watch").enter(ctx)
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
  world.seat, world.lobbySpawnId = 10, 50
  ctx.input = function(action)
    ctx.inputs[#ctx.inputs + 1] = action
    if world.switching then world.seat = 50 end
  end
  assert(drive(gapStep(suite, "check 3a / switch into a traffic car"), ctx, function(c)
    if c.t == 3 then world.switching = true end
  end), "the suite switches into a traffic car once switching is on")
  assert(ctx.state.gap.c3a.lobbyCar == 50 and #ctx.inputs == 1 and ctx.inputs[1] == "switch_next_vehicle",
    "the vehicle switch is pressed only after the player turned switching on")
  noFails(ctx, "check 3a switch by input")

  local plain = gapWorld(nil)
  local plainSuite, plainCtx = newRun(plain)
  plain.seat, plain.switching, plain.traffic = 10, true, {[10] = {isAi = false}}
  assert(drive(gapStep(plainSuite, "check 3a / switch into a traffic car"), plainCtx, nil, 10), "the step ends by itself")
  assert(plainCtx.state.gap.c3a.lobbyCar == nil, "the player's own car listed in the traffic data is never a traffic car")
  inconclusive(plainCtx, "check 3a", "own car in the traffic data")

  local seated = gapWorld(nil)
  local seatedSuite, seatedCtx = newRun(seated)
  seated.seat, seated.switching, seated.traffic = 50, true, {[50] = {isAi = true}}
  seatedCtx.input = function(action) seatedCtx.inputs[#seatedCtx.inputs + 1] = action end
  assert(drive(gapStep(seatedSuite, "check 3a / switch into a traffic car"), seatedCtx, nil, 10), "the step ends by itself")
  assert(seatedCtx.state.gap.c3a.lobbyCar == nil, "a car seated before the switch is never counted as switched into")

  local switchWorld = gapWorld(nil)
  local switchSuite, switchCtx = newRun(switchWorld)
  switchWorld.seat, switchWorld.existing[11] = 10, true
  switchCtx.state.gap.c4 = {first = 10, patchSeen = true}
  switchCtx.input = function(action)
    switchCtx.inputs[#switchCtx.inputs + 1] = action
    if #switchCtx.inputs == 2 then switchWorld.seat = 11 end
  end
  assert(drive(gapStep(switchSuite, "check 4 / switch cars"), switchCtx), "the switch input changes the seat")
  local c4 = switchCtx.state.gap.c4
  assert(c4.switched and c4.second == 11 and switchCtx.inputs[1] == "switch_next_vehicle", "check 4 switches with the vehicle switch input")
  noFails(switchCtx, "check 4 switch by input")

  local lockedWorld = gapWorld(nil)
  local lockedSuite, lockedCtx = newRun(lockedWorld)
  lockedWorld.seat = 10
  lockedCtx.state.gap.c4 = {first = 10, patchSeen = true}
  lockedCtx.input = function(action) error("blocked: " .. action, 0) end
  assert(drive(gapStep(lockedSuite, "check 4 / switch cars"), lockedCtx), "a blocked switch ends the step by itself")
  assert(not lockedCtx.state.gap.c4.switched and lockedCtx.state.gap.c4.unmet:find("blocked: switch_next_vehicle", 1, true),
    "a blocked switch is an unmet precondition that names the block")
  noFails(lockedCtx, "check 4 switch blocked")
end

do
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  local g = ctx.state.gap
  world.seat, world.lobbySpawnId = 10, 50
  ctx.input = function() world.seat = 50 end
  assert(drive(gapStep(suite, "check 3a / switch into a traffic car"), ctx, function(c)
    if c.t == 1 then world.switching = true end
  end))
  assert(g.c3a.lobbyCar == 50, "a player in a traffic car meets the precondition")
  assert(world.switching == true, "the player's own switch stays on")
  ctx.state.gap.round = true
  ctx.state.gap.changed.trafficPerPlayer = true
  ctx.state.gap.saved = {trafficPerPlayer = 0}
  ctx.state.panel = {phase = "running"}
  local original = world.game.gameplay_traffic.removeTraffic
  suite.cleanup(ctx)
  assert(world.switching == true and world.settingsWrites == 0, "cleanup never writes the player's settings")
  assert(hasNote(ctx, "trafficEnableSwitching is now true"), "cleanup reminds the player to switch it back")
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
    if options.enterLobby then
      world.seat = 10
      world.lobbySpawnId = 50
      ctx.input = function() world.seat = 50 end
      assert(drive(gapStep(suite, "check 3a / switch into a traffic car"), ctx) and g.c3a.lobbyCar == 50, "entered the suite's lobby traffic")
    else
      g.c3a.lobbyCar = 50
    end
    ctx.state.panel = {phase = "idle", can = {go = true}}
    local base = panelDriver(world, {placeSeat = options.placeSeat})
    local runningFrames = 0
    local endedEarly, published = false, false
    local driver = function(c)
      local before = c.state.panel.phase
      base(c)
      if before == "running" and options.earlyEnd and not endedEarly then
        c.emit("cnr_roundEnd", {reason = "cancelled"})
        c.emit("cnr_roundCars", {keys = {"7-0"}})
        endedEarly = true
      end
      if before == "running" and options.onRunning then options.onRunning(c, world) end
      if before == "running" and options.registerLate then world.myKey = "7-0" end
      if not options.noPublication and not published and world.myKey and c.state.panel.phase ~= "idle" then
        c.emit("cnr_roundCars", {keys = {world.myKey}})
        published = true
      end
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
    assert(g.c3a.ended == (not endedEarly))
    return suite, ctx, world, g
  end
end

do
  local suite, ctx, world = practice({placeSeat = 50})
  assert(drive(gapStep(suite, "check 3a / observe"), ctx))
  local results = byCheck(ctx)
  assert(results["check 3a round car survives traffic"].ok == true, "a reused lobby car that survives passes")
  assert(hasNote(ctx, "the round car 50 reused the lobby traffic car: yes"))
  noFails(ctx, "3a pass")

  local lost, lostCtx, lostWorld = practice({placeSeat = 60, enterLobby = true})
  lostWorld.existing[60] = nil
  drive(gapStep(lost, "check 3a / observe"), lostCtx)
  local lostResult = byCheck(lostCtx)["check 3a round car survives traffic"]
  assert(lostResult and lostResult.ok == false and lostResult.detail:find("registered round car 60", 1, true),
    "losing the registered car fails even when the lobby car still exists")

  local other, otherCtx, otherWorld = practice({placeSeat = 60, enterLobby = true})
  otherWorld.existing[50] = nil
  drive(gapStep(other, "check 3a / observe"), otherCtx)
  local otherResult = byCheck(otherCtx)["check 3a round car survives traffic"]
  assert(otherResult and otherResult.ok == true and otherResult.detail:find("reused lobby traffic car 50: no", 1, true),
    "a different registered car survives even when the lobby car is gone")
  assert(hasNote(otherCtx, "the round car 60 reused the lobby traffic car: no"))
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
  local function takeover(missingAi, lostAtStart, registerAfterSwitch, registerLater)
    local world = gapWorld()
    local suite = loadSuite("cnr_147_takeover", world.game)
    local ctx = gapCtx()
    ctx.role = "first"
    world.game.AddEventHandler, world.game.TriggerServerEvent = true, true
    world.seat, world.switching, world.lobbySpawnId = 10, true, 50
    world.myKey = "7-0"
    world.vehicles["7-0"].gameVehicleID = 50
    local getCar = world.game.be.getObjectByID
    world.game.be.getObjectByID = function(be, id)
      local car = getCar(be, id)
      if car and id == 50 then car.vehicleGroup = world.seat == 50 and "player" or "autoTraffic" end
      return car
    end
    local isOwn = world.game.MPVehicleGE.isOwn
    world.game.MPVehicleGE.isOwn = function(id)
      if id == 50 then return world.seat == 50 end
      return isOwn(id)
    end
    if registerLater then
      local getTrafficData, reads = world.game.gameplay_traffic.getTrafficData, 0
      world.game.gameplay_traffic.getTrafficData = function()
        reads = reads + 1
        if reads == 1 then return {} end
        return getTrafficData()
      end
    end
    if registerAfterSwitch then
      local getTrafficData = world.game.gameplay_traffic.getTrafficData
      world.game.gameplay_traffic.getTrafficData = function()
        if world.seat ~= 50 then return {} end
        return getTrafficData()
      end
    end
    local presses = 0
    ctx.input = function(action)
      assert(action == "switch_next_vehicle")
      presses = presses + 1
      if registerLater and presses == 1 then return end
      world.seat = 50
      world.traffic[50].isAi = false
      if missingAi then world.traffic[50].isAi = nil end
    end

    local originalDelete = world.game.gameplay_traffic.deleteVehicles
    local originalStart = world.trafficModule.start
    local originalStop = world.trafficModule.stop
    world.game.gameplay_traffic.deleteVehicles = function()
      originalDelete()
      if lostAtStart then world.existing[50] = nil end
    end
    local panel = {phase = "idle", can = {go = true}, settings = {trafficPerPlayer = 0, carMode = "evolving",
      catchHoldSeconds = 5, runnerCountdownSeconds = 3, headStartSeconds = 4, roundTimeLimitSeconds = 90}}
    local runPractice = panelDriver(world, {placeSeat = 50})
    local driver = function(c)
      for _, sent in ipairs(c.sent) do
        if not sent.done and sent.payload.action == "open" then
          sent.done = true
          c.emit("cnr_panelState", panel)
        elseif not sent.done and sent.payload.action == "settings" then
          sent.done = true
          c.emit("cnr_panelReply", {id = sent.payload.id, ok = true})
        end
      end
      local before = panel.phase
      runPractice(c)
      if before == "idle" and panel.phase == "prep" then
        c.emit("cnr_roundCars", {keys = {"7-0"}})
      elseif before == "prep" and panel.phase == "running" then
        world.trafficModule.start()
      elseif before == "running" and panel.phase == "idle" then
        c.emit("cnr_roundEnd", {})
        world.trafficModule.stop()
      end
    end
    local guest = gapCtx()
    guest.role = "second"
    guest.signal = function(name) ctx.signalSet["second:" .. name] = true end
    world.game.worldReadyState = 2
    for _, step in ipairs(suite) do
      assert(step.name:match("^setup / ") or step.name:match("^check 3a / "), step.name)
      assert(not step.ask and not step.look, "check 3a asks no visual questions")
      assert(drive(step, guest, function(c) c.emit("cnr_panelState", panel) end), step.name)
      assert(drive(step, ctx, driver), step.name)
    end
    suite.cleanup(ctx)
    suite.cleanup(guest)
    assert(world.trafficModule.start == originalStart and world.trafficModule.stop == originalStop,
      "cleanup restores the traffic functions")
    assert(world.settingsWrites == 0 and not sentCommand(guest, "test cop"), "only the host runs Practice")
    noFails(ctx, "focused takeover")
    assert(#ctx.passes == 0, "setup must not add PASS results to a focused verdict")
    return ctx, byCheck(ctx)["check 3a round car survives traffic"]
  end

  local failures = {}
  local function case(name, test)
    local ok, err = pcall(test)
    if not ok then failures[#failures + 1] = name .. ": " .. tostring(err) end
  end
  case("focused takeover requires a verdict", function()
    local world = gapWorld()
    local required = loadSuite("cnr_147_takeover", world.game).required
    assert(required and next(required) == "first" and next(required, "first") == nil and
      #required.first == 1 and required.first[1] == "check 3a round car survives traffic",
      "only check 3a on the first client is required")
  end)
  case("gap suites keep their required verdicts", function()
    local world = gapWorld()
    local baseline = loadSuite("cnr_110_gaps", world.game, false).required
    assert(table.concat(baseline.first, "|") == "check 1 light bar after the round|check 3a round car survives traffic|" ..
      "check 4 recovery patch after the round|check 4 light bar after the round")
    assert(table.concat(baseline.second, "|") == "check 2 seat after the round|check 3b removeTraffic targets")
    local release = loadSuite("cnr_110_gaps", world.game, true).required
    assert(table.concat(release.first, "|") == "release / cop tags hidden|release / cop minimap marks hidden|release / cop tags cleared")
    assert(table.concat(release.second, "|") == "release / runner tag hidden|release / runner minimap mark hidden|" ..
      "release / runner tag cleared|release / late spectator cycling and return|check 12 gap 2 seat after the round|" ..
      "check 12 gap 3b removeTraffic targets")
  end)
  case("focused takeover sets and restores host settings", function()
    local world = gapWorld()
    local _, steps = names(loadSuite("cnr_147_takeover", world.game))
    assert(steps["setup / settings"], "focused takeover includes the shared settings step")
    local ctx = takeover(false, false)
    local setup, restore
    for _, sent in ipairs(ctx.sent) do
      local payload = sent.payload
      if payload.id == "gaps-setup / settings" then setup = payload.values end
      if payload.id == "gaps-cleanup" then restore = payload.values end
    end
    assert(setup and setup.carMode == "random" and setup.catchHoldSeconds == 3600 and
      setup.runnerCountdownSeconds == 0 and setup.headStartSeconds == 0 and setup.roundTimeLimitSeconds == 0)
    assert(restore and restore.carMode == "evolving" and restore.catchHoldSeconds == 5 and
      restore.runnerCountdownSeconds == 3 and restore.headStartSeconds == 4 and restore.roundTimeLimitSeconds == 90)
  end)
  case("focused takeover before traffic registration survives", function()
    local ctx, result = takeover(false, false, true)
    assert(hasNote(ctx, "before takeover: pickup 50, ownership=remote, isAi=not registered in traffic, vehicleGroup=autoTraffic"),
      "a tagged pickup can be sampled before traffic registration")
    assert(hasNote(ctx, "after takeover: pickup 50, ownership=local, isAi=false, vehicleGroup=player"))
    assert(result and result.ok == true, "the round car survives both traffic operations")
  end)
  case("focused takeover refreshes the before sample after traffic registration", function()
    local ctx, result = takeover(false, false, false, true)
    assert(hasNote(ctx, "before takeover: pickup 50, ownership=remote, isAi=true, vehicleGroup=autoTraffic"),
      "the last reading before the switch is reported, not the first one")
    assert(result and result.ok == true, "the round car survives both traffic operations")
  end)
  case("focused takeover survives", function()
    local ctx, result = takeover(false, false)
    assert(result and result.ok == true, "the round car survives both traffic operations")
    for _, note in ipairs({
      "before takeover: pickup 50, ownership=remote, isAi=true, vehicleGroup=autoTraffic",
      "after takeover: pickup 50, ownership=local, isAi=false, vehicleGroup=player",
      "Practice selected pickup 50 as round car 50: yes",
      "after traffic start: pickup 50 exists=true, round car 50 exists=true",
      "after traffic stop: pickup 50 exists=true, round car 50 exists=true",
    }) do
      assert(hasNote(ctx, note), note)
    end
  end)
  case("focused takeover missing a reading", function()
    local ctx, result = takeover(true, false)
    assert(not result, "missing isAi must not pass")
    assert(hasNote(ctx, "after takeover") and hasNote(ctx, "isAi unavailable"), "explain the missing isAi")
    assert(#ctx.skips == 1 and hasNote(ctx, "check 3a inconclusive"), "record inconclusive with a skip")
  end)
  case("focused takeover loses the round car", function()
    local ctx, result = takeover(false, true)
    assert(result and result.ok == false, "start deleted the round car")
    assert(hasNote(ctx, "after traffic start: pickup 50 exists=false, round car 50 exists=false"))
  end)
  assert(#failures == 0, table.concat(failures, "\n"))
end

local function panelPhase(c, phase)
  c.state.panel.phase = phase
  if c.listeners.cnr_panelState then c.listeners.cnr_panelState({phase = phase}) end
end

local function normalRun(driverOptions)
  local world = gapWorld(nil)
  local suite, ctx = newRun(world)
  ctx.state.panel = {phase = "idle", can = {go = true, reroll = true}}
  world.seat = 60
  ctx.signalSet["second:in-game"] = true
  return world, suite, ctx, panelDriver(world, driverOptions)
end

local function signalAfter(name, frames)
  local ticks = 0
  return function(c)
    ticks = ticks + 1
    if ticks == frames then c.signalSet[name] = true end
  end
end

local function finishNormal(suite, ctx, driver, what)
  assert(drive(gapStep(suite, "round / go"), ctx, driver), what .. ": the go step ends by itself")
  assert(drive(gapStep(suite, "round / hold"), ctx, driver), what .. ": the hold ends by itself")
  assert(drive(gapStep(suite, "round / end round"), ctx, driver), what .. ": the end step ends by itself")
end

do
  local world, suite, ctx, driver = normalRun()
  assert(drive(gapStep(suite, "round / start"), ctx, driver), "the normal round starts")
  assert(ctx.state.gap.normalRound and ctx.state.gap.normalFrom == 60)
  assert(#ctx.said == 0, "the normal round start asks nothing of a person")
  local ticks = 0
  assert(drive(gapStep(suite, "round / rejoin the second client"), ctx, function(c)
    ticks = ticks + 1
    if ticks == 4 then c.replies[1] = {state = "done"} end
  end), "the rejoin step ends when the conductor reports the rejoin done")
  local request = ctx.requests[1]
  assert(#ctx.requests == 1 and request.kind == "rejoin" and request.role == "second", "the suite asks the conductor to rejoin the second client")
  assert(request.opts and gapStep(suite, request.opts.resumeAt) == gapStep(suite, "check 2 / install the watch"),
    "the restarted second client resumes at the step that installs the watch")
  assert(ctx.state.gap.normal.rejoined, "the rejoin is recorded")
  assert(drive(gapStep(suite, "round / second client in your car"), ctx, signalAfter("second:seated-runner-car", 3)),
    "the first client waits for the second client's seat signal")
  assert(not sentCommand(ctx, "reroll"), "New car is not pressed before the second client sits in the round car")
  local picked
  assert(drive(gapStep(suite, "round / new car"), ctx, function(c)
    if sentCommand(c, "reroll") and not picked then
      picked = true
      panelPhase(c, "picking")
    elseif picked and c.state.panel.phase == "picking" then
      panelPhase(c, "prep")
      c.emit("cnr_roundSetup", {role = "runner"})
    end
  end), "the new car step ends once the round setup arrived and the car settled")
  assert(ctx.state.gap.normal.rerolled and picked, "the suite pressed New car and saw the new car placed")
  assert(not sentCommand(ctx, "go"), "New car never sends GO")
  local waitTicks = 0
  assert(drive(gapStep(suite, "round / second client in your new car"), ctx, function(c)
    waitTicks = waitTicks + 1
    if waitTicks == 3 then c.signalSet["second:seated-new-car"] = true end
  end), "the first client waits for the re-pick signal")
  assert(waitTicks == 3 and not sentCommand(ctx, "go"), "GO waits for the second client's re-pick")
  ctx.state.panel.phase = "prep"
  assert(drive(gapStep(suite, "round / go"), ctx, driver), "go on the normal route")
  assert(ctx.state.gap.normal.ran == true and sentCommand(ctx, "go"), "GO is sent once the second client sits in the new car")
  assert(drive(gapStep(suite, "round / hold"), ctx, driver))
  assert(drive(gapStep(suite, "round / end round"), ctx, driver), "end on the normal route")
  assert(ctx.state.gap.normal.ended == true)
  noFails(ctx, "normal route")

  local inPlace = gapWorld(nil)
  local inPlaceSuite, inPlaceCtx = newRun(inPlace)
  inPlaceCtx.state.panel = {phase = "prep", can = {go = true, reroll = true}}
  inPlaceCtx.state.gap.normal.seated = true
  inPlace.seat = 60
  local setupSent
  assert(drive(gapStep(inPlaceSuite, "round / new car"), inPlaceCtx, function(c)
    if sentCommand(c, "reroll") and not setupSent then setupSent = true c.emit("cnr_roundSetup", {}) end
  end), "a car replaced in place, with the same id and no visible picking phase, ends the step after the setup")
  assert(inPlaceCtx.state.gap.normal.rerolled, "the round setup after New car counts as the new car")

  local noSetup = gapWorld(nil)
  local noSetupSuite, noSetupCtx = newRun(noSetup)
  noSetupCtx.state.panel = {phase = "prep", can = {go = true, reroll = true}}
  noSetupCtx.state.gap.normal.seated = true
  noSetup.seat = 60
  assert(drive(gapStep(noSetupSuite, "round / new car"), noSetupCtx, function(c)
    if sentCommand(c, "reroll") then noSetup.seat = 61 end
  end), "the new car step ends by itself")
  assert(not noSetupCtx.state.gap.normal.rerolled and hasNote(noSetupCtx, "new car was not placed"),
    "a seat change without the round setup is not the new car")

  local lonely, lonelySuite, lonelyCtx, lonelyDriver = normalRun()
  assert(drive(gapStep(lonelySuite, "round / start"), lonelyCtx, lonelyDriver))
  lonelyCtx.replies[1] = {state = "done"}
  assert(drive(gapStep(lonelySuite, "round / rejoin the second client"), lonelyCtx))
  assert(not drive(gapStep(lonelySuite, "round / second client in your car"), lonelyCtx, nil, 100), "a missing seat signal times out")
  assert(hasNote(lonelyCtx, "did not report sitting in your round car"), "the timeout names the missing seat")
  assert(drive(gapStep(lonelySuite, "round / new car"), lonelyCtx, lonelyDriver), "New car skips")
  assert(not sentCommand(lonelyCtx, "reroll"), "New car is never pressed without the seat signal")
  assert(drive(gapStep(lonelySuite, "round / second client in your new car"), lonelyCtx), "the re-pick wait skips")
  finishNormal(lonelySuite, lonelyCtx, lonelyDriver, "no seat signal")
  assert(not sentCommand(lonelyCtx, "go") and sentCommand(lonelyCtx, "stop"), "the unconfirmed round is stopped without GO")
  assert(#lonelyCtx.fails == 1 and lonelyCtx.fails[1]:find("timed out", 1, true), "only the missed signal is a failure")

  local slow, slowSuite, slowCtx, slowDriver = normalRun()
  assert(drive(gapStep(slowSuite, "round / start"), slowCtx, slowDriver))
  slowCtx.replies[1] = {state = "done"}
  assert(drive(gapStep(slowSuite, "round / rejoin the second client"), slowCtx))
  slowCtx.signalSet["second:seated-runner-car"] = true
  assert(drive(gapStep(slowSuite, "round / second client in your car"), slowCtx))
  assert(drive(gapStep(slowSuite, "round / new car"), slowCtx, function(c)
    if sentCommand(c, "reroll") and not c.state.gap.normal.setupAt then
      panelPhase(c, "picking") panelPhase(c, "prep") c.emit("cnr_roundSetup", {})
    end
  end))
  assert(not drive(gapStep(slowSuite, "round / second client in your new car"), slowCtx, nil, 100), "a missing re-pick signal times out")
  finishNormal(slowSuite, slowCtx, slowDriver, "no re-pick signal")
  assert(not sentCommand(slowCtx, "go") and sentCommand(slowCtx, "stop"), "no re-pick signal stops the round without GO")

  local refused, refusedSuite, refusedCtx, refusedDriver = normalRun()
  assert(drive(gapStep(refusedSuite, "round / start"), refusedCtx, refusedDriver))
  refusedCtx.replies[1] = {state = "failed", error = "launcher refused"}
  assert(not drive(gapStep(refusedSuite, "round / rejoin the second client"), refusedCtx), "a failed rejoin fails the step")
  assert(#refusedCtx.fails == 1 and refusedCtx.fails[1]:find("launcher refused", 1, true), "the conductor's reason is reported")
  assert(drive(gapStep(refusedSuite, "round / second client in your car"), refusedCtx), "the seat wait skips after a failed rejoin")
  assert(drive(gapStep(refusedSuite, "round / new car"), refusedCtx, refusedDriver))
  assert(drive(gapStep(refusedSuite, "round / second client in your new car"), refusedCtx))
  finishNormal(refusedSuite, refusedCtx, refusedDriver, "failed rejoin")
  assert(not sentCommand(refusedCtx, "go") and sentCommand(refusedCtx, "stop"), "a failed rejoin stops the round without GO")

  local silent, silentSuite, silentCtx, silentDriver = normalRun({neverPrep = true})
  assert(drive(gapStep(silentSuite, "round / start"), silentCtx, silentDriver), "the start step ends by itself")
  assert(hasNote(silentCtx, "inconclusive"))
  assert(drive(gapStep(silentSuite, "round / rejoin the second client"), silentCtx), "the rejoin skips")
  assert(#silentCtx.requests == 0, "no rejoin is requested without a prepared round")
  assert(silentCtx.signals[1] == "no-normal-round", "the second client is told that no rejoin comes")
  assert(drive(gapStep(silentSuite, "round / second client in your car"), silentCtx), "nothing to wait for")
  assert(drive(gapStep(silentSuite, "round / new car"), silentCtx), "nothing to press")
  assert(drive(gapStep(silentSuite, "round / second client in your new car"), silentCtx), "nothing to wait for")
  finishNormal(silentSuite, silentCtx, silentDriver, "round never prepared")
  noFails(silentCtx, "round never prepared route")
end

do
  local world = gapWorld("second")
  local suite, ctx = newRun(world)
  ctx.signalSet["first:no-normal-round"] = true
  assert(drive(gapStep(suite, "check 2 / wait for the rejoin"), ctx), "the second client stops waiting when no rejoin comes")
  gapStep(suite, "check 2 / install the watch").enter(ctx)
  assert(ctx.state.gap.watch.events == nil and ctx.state.gap.cleanups == nil,
    "nothing is installed on a launch that was never rejoined")
  assert(drive(gapStep(suite, "check 2 / watch the round"), ctx), "the watch ends at once")
  gapStep(suite, "check 2 / observe").enter(ctx)
  gapStep(suite, "check 3b / observe").enter(ctx)
  inconclusive(ctx, "check 2", "no rejoin")
  inconclusive(ctx, "check 3b", "no rejoin")
  noFails(ctx, "no rejoin")

  local stale = gapWorld("second")
  local staleSuite, staleCtx = newRun(stale)
  assert(drive(gapStep(staleSuite, "check 2 / wait for the rejoin"), staleCtx, nil, 100), "the wait for the rejoin ends by itself")
  assert(hasNote(staleCtx, "was not restarted") and staleCtx.state.gap.noRejoin, "a rejoin that never comes is inconclusive")
  noFails(staleCtx, "rejoin never came")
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
  local suite, ctx = newRun(world, options.release)
  gapStep(suite, "check 2 / install the watch").enter(ctx)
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
  if options.switchError then
    ctx.input = function() error(options.switchError, 0) end
  elseif options.seatByInput then
    ctx.input = function(action)
      ctx.inputs[#ctx.inputs + 1] = action
      local vehicle = world.vehicles[world.runnerKey]
      world.seat = vehicle and vehicle.gameVehicleID
    end
  else
    at(0.5, function() world.seat = 76 end)
  end
  if not options.noSpectate then
    if options.entryOwnMap then at(1.5, function() world.ownMap = {[3] = {}} end) end
    at(2, spectate("prep", options.runnerId or 5))
    if options.spotAfterEntry then at(2.2, function() world.spot = {1, 2, 3} end) end
    if not options.single then
      for _, t in ipairs(options.callsBefore or {}) do at(t, function() traffic.removeTraffic(76) end) end
      if options.clearSeatBeforeRepick then at(2.9, function() world.seat = nil end) end
      if options.ownAtRepick then at(2.9, function() world.ownMap = {[1] = {}} end) end
      at(3, spectate(options.repickPhase or "prep", options.runnerId or 5))
      if not options.inPlace then
        at(options.replaceAt or 3.1, function()
          world.runnerKey = "5-1"
          world.vehicles["5-1"] = {gameVehicleID = 77}
          if not options.seatByInput then world.seat = 77 end
        end)
      end
      if options.foreignSecondRepick then
        at(3.9, function() world.guardForeign = false end)
        at(4, spectate("prep", options.runnerId or 5))
      end
      for _, t in ipairs(options.callsAt or {}) do at(t, function() traffic.removeTraffic(76) end) end
      for _, t in ipairs(options.callsAfter or {}) do at(t, function() traffic.removeTraffic(76) end) end
    end
  end
  if options.dropSeat then at(5, function() world.seat = 76 end) end
  if not options.noGo then at(6, function() ctx.emit("cnr_runnerGo", {headStartSeconds = 0}) end) end
  at(options.endAt or 8, function()
    if options.beforeEnd then options.beforeEnd(ctx, world, spectate) end
    if options.gameEndsFirst then world.runnerKey = nil end
    ctx.emit("cnr_roundEnd", {reason = options.reason or "called"})
    if options.afterEnd then options.afterEnd(ctx, world, spectate) end
  end)
  if options.lateSeat then
    at(9.5, function() world.seat, world.free = nil, true end)
  else
    at(options.endAt or 8, function() world.seat, world.free = nil, true end)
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
  assert(#ctx.signals == 2 and ctx.signals[1] == "seated-runner-car" and ctx.signals[2] == "seated-new-car",
    "the second client signals its seat in the runner's car and again in the new car")
  noFails(ctx, "watch")

  local steered = watchRun({seatByInput = true})
  assert(#steered.inputs >= 2 and steered.inputs[1] == "switch_next_vehicle",
    "the second client cycles into the runner's car with the vehicle switch input")
  assert(#steered.signals == 2 and steered.signals[2] == "seated-new-car", "the cycled seats are signalled")
  noFails(steered, "steered watch")

  local blocked = watchRun({seatByInput = true, switchError = "blocked: switch_next_vehicle"})
  local failures = 0
  for _, note in ipairs(blocked.notes) do
    if note:find("vehicle switch input failed: blocked: switch_next_vehicle", 1, true) then failures = failures + 1 end
  end
  assert(failures == 1 and #blocked.signals == 0, "a blocked switch is noted once and no seat is signalled")
  inconclusive(blocked, "check 2", "blocked switch")
  noFails(blocked, "blocked switch")

  local replaced = watchRun({inPlace = true})
  assert(#replaced.signals == 2 and replaced.signals[2] == "seated-new-car",
    "a runner car replaced in place under the same key still counts as the new car after the re-pick")

  local late = watchRun({seatByInput = true, replaceAt = 5.8})
  local lateSeat = byCheck(late)["check 2 seat after the round"]
  assert(lateSeat and lateSeat.ok == true, "a replacement that arrives after the new-car signal is followed before the round end")
  noFails(late, "late replacement")

  local settling = watchRun({inPlace = true, seatByInput = true})
  assert(#settling.inputs == 1, "a client already in the runner's car presses nothing while the re-pick settles")

  local unsteered = watchRun({single = true})
  assert(#unsteered.signals == 1 and unsteered.signals[1] == "seated-runner-car",
    "without a later spectator entry the second client never reports the new car")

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
  gapStep(suite, "check 2 / install the watch").enter(ctx)
  local watch = gapStep(suite, "check 2 / watch the round")
  assert(drive(watch, ctx), "an unobserved round ends the watch by itself")
  assert(hasNote(ctx, "15-minute watch"))
  gapStep(suite, "check 2 / observe").enter(ctx)
  inconclusive(ctx, "check 2", "watch deadline")
  noFails(ctx, "watch deadline")
end

do
  local world = gapWorld(nil)
  world.existing[42] = true
  world.async = true
  local suite, ctx = newRun(world)
  world.seat = 42
  ctx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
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
  local full = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true, baseline = 0, met = true, pressSignal = 1, endEntry = "running", roundEndSeq = 1,
    endAfterIdle = false, ended = true, endAt = 0}
  local lit = {id = 42, value = 1, at = 0}

  local pass = observe(copyTable(full), lit, 0)
  assert(#pass.checks == 1 and pass.checks[1].ok == true, "lit at the round-end event and dark two seconds later passes check 1")
  assert(pass.checks[1].detail:find("42", 1, true))
  noFails(pass, "check 1 pass")

  local fail = observe(copyTable(full), lit, 1)
  assert(#fail.checks == 1 and fail.checks[1].ok == false, "a signal still lit two seconds after the round fails check 1")

  for _, field in ipairs({"car", "registeredCar", "ran", "baseline", "met", "endEntry", "roundEndSeq", "endAfterIdle", "ended", "endAt"}) do
    local ctx = observe(without(full, field), lit, 0)
    assert(#ctx.checks == 0, "check 1 without " .. field .. " gives no result")
    inconclusive(ctx, "check 1", "check 1 without " .. field)
    noFails(ctx, "check 1 without " .. field)
  end

  local cases = {
    {"no reading at the round-end event", copyTable(full), nil, 0},
    {"a round-end reading from another car", copyTable(full), {id = 43, value = 1, at = 0}, 0},
    {"a round-end reading without a signal value", copyTable(full), {id = 42, at = 0}, 0},
    {"a round-end reading from a deleted car", copyTable(full), {id = 42, gone = true, at = 0}, 0},
    {"a signal that was already 0 at the round-end event", copyTable(full), {id = 42, value = 0, at = 0}, 0},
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
  ctx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true, baseline = 0}
  world.readings.signal = 1
  local step = gapStep(suite, "check 1 / press the light-bar key")
  local started = ctx.t
  assert(drive(step, ctx, function(c)
    if c.t - started > 4.7 then world.deliver() end
  end, 0.3), "the press step ends")
  assert(ctx.state.gap.c1.met == true and ctx.state.gap.c1.pressSignal == 1,
    "a reply stamped inside the five seconds counts even when it is first polled after them")
  noFails(ctx, "reply across a frame boundary")

  local nilWorld = gapWorld(nil)
  nilWorld.existing[42] = true
  nilWorld.readings.signal = nil
  local nilSuite, nilCtx = newRun(nilWorld)
  nilCtx.state.gap.c1 = {car = 42, registeredCar = 42, registeredKey = "7-0", ran = true}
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
  ownerCtx.state.gap.c4 = {ran = true, car = 10}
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
  local fields = {"lobbyCar", "car", "ran", "publishedKey", "registeredKey", "registeredCar", "registeredAt", "ended",
    "trafficStart", "trafficStart.seat", "trafficStart.existed", "trafficStart.deleteVehicles", "trafficStart.spawnTraffic", "trafficStart.returned",
    "trafficStop", "trafficStop.at", "trafficStop.existed", "trafficStop.deleteVehicles", "trafficStop.returned"}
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

  local seatFields = {"goSeq", "endSeq", "endReason", "events.2.seq", "start", "start.parked", "events", "events.1.cleanup", "events.1.cleanup.own", "events.1.cleanup.parked",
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
  local targetFields = {"goSeq", "endSeq", "endReason", "events.2.seq", "events.2.cleanup.removeAvailable", "events", "events.2.phase", "events.2.runnerId", "events.2.cleanup", "events.2.cleanup.seat",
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
  gapStep(thrownSuite, "check 2 / install the watch").enter(thrownCtx)
  local originalRemove = thrown.removed
  thrown.game.MPVehicleGE.getOwnMap = function() error("own map unavailable") end
  thrown.seat = 7
  assert(pcall(thrown.trafficModule.removeOwn), "a failing reader inside the recorder never breaks the game's cleanup")
  assert(#originalRemove == 1 and originalRemove[1] == 7, "the game's cleanup still ran")
  assert(thrownCtx.state.gap.cleanups[1].own == nil and thrownCtx.state.gap.cleanups[1].returned == true,
    "an unreadable own-car map stays unknown")
  thrownSuite.cleanup(thrownCtx)
end

do
  local name = "check 1 light bar after the round"
  local function lightRound(options)
    local world = gapWorld(nil)
    local suite, ctx = newRun(world)
    world.seat, world.async = 10, true
    local key = "7-2"
    world.vehicles[key] = {gameVehicleID = options.registered or 42}
    ctx.state.panel = {phase = "idle", can = {go = true}}
    local panel = panelDriver(world, {placeSeat = 42})
    drive(gapStep(suite, "check 1 / practice as runner"), ctx, function(c)
      panel(c)
      if c.state.panel.phase == "prep" then
        world.myKey = key
        c.emit("cnr_roundCars", {keys = {key}})
      end
    end)
    drive(gapStep(suite, "check 1 / go"), ctx, panel)
    drive(gapStep(suite, "check 1 / baseline"), ctx, world.deliver)
    world.readings.signal = 1
    drive(gapStep(suite, "check 1 / press the light-bar key"), ctx, function()
      if options.wrongOnPress then world.vehicles[key].gameVehicleID = 10 end
      world.deliver()
      world.vehicles[key].gameVehicleID = options.registered or 42
    end)
    local endAt
    local function frame(c)
      if not endAt and sentCommand(c, "end") then
        endAt = c.t
        if options.remap then world.vehicles[key].gameVehicleID = 10 end
        c.emit("cnr_roundEnd", {reason = "called"})
        if not options.delayEventReading then
          world.deliver()
          world.readings.signal = 0
        end
      end
      if not endAt then return end
      local since = c.t - endAt
      if since >= (options.idleDelay or 0.5) then c.state.panel.phase = "idle" end
      if options.delayEventReading and since < 1 then return end
      if since >= (options.replyDelay or 0) then world.deliver() end
      world.readings.signal = options.relight and since >= 4 and 1 or 0
    end
    drive(gapStep(suite, "check 1 / end round"), ctx, frame)
    drive(gapStep(suite, "check 1 / observe"), ctx, frame)
    noFails(ctx, "light-bar round")
    return ctx
  end
  local slowIdle = lightRound({idleDelay = 8, relight = true})
  assert(byCheck(slowIdle)[name] and byCheck(slowIdle)[name].ok, "delayed idle keeps the two-second light reading")
  local delayed = lightRound({idleDelay = 8, replyDelay = 5})
  assert(not byCheck(delayed)[name] and hasNote(delayed, "check 1 inconclusive"), "a late vehicle reply cannot pass")
  local eventLate = lightRound({delayEventReading = true})
  assert(not byCheck(eventLate)[name] and hasNote(eventLate, "check 1 inconclusive"), "a delayed event reading cannot establish the light at round end")
  local pressed = lightRound({wrongOnPress = true})
  assert(not byCheck(pressed)[name] and hasNote(pressed, "check 1 inconclusive"), "an unregistered car at the keypress reply cannot pass")
  local remapped = lightRound({remap = true})
  assert(not byCheck(remapped)[name] and hasNote(remapped, "check 1 inconclusive"), "a key remapped to another vehicle before round end cannot pass")
  local wrong = lightRound({registered = 10})
  assert(not byCheck(wrong)[name] and hasNote(wrong, "check 1 inconclusive"), "a different registered round car cannot pass")
end

do
  local function patchRound(away)
    local world = gapWorld(nil)
    local suite, ctx = newRun(world)
    world.seat, world.own[10], world.async = 10, true, true
    ctx.state.gap.round = true
    ctx.state.gap.c4 = {car = 10, running = 11, ran = true}
    ctx.state.panel = {phase = "running"}
    world.readings.orig = true
    drive(gapStep(suite, "check 4 / patch reading"), ctx, function()
      if #world.pending > 0 then
        world.seat = away and 11 or 10
        world.deliver()
        world.seat = 10
      end
    end)
    world.seat, world.readings.signal = 11, 1
    drive(gapStep(suite, "check 4 / switch cars"), ctx)
    drive(gapStep(suite, "check 4 / end round"), ctx, function(c)
      if sentCommand(c, "end") then
        c.emit("cnr_roundEnd", {reason = "called"})
        world.deliver()
        c.state.panel.phase = "idle"
      end
    end)
    world.readings.orig, world.readings.signal = false, 0
    drive(gapStep(suite, "check 4 / observe"), ctx, world.deliver)
    noFails(ctx, "recovery patch round")
    return ctx
  end
  local away = patchRound(true)
  assert(#away.checks == 0 and hasNote(away, "check 4 inconclusive"), "a patch reply while seated elsewhere cannot pass")
  local seated = byCheck(patchRound(false))
  assert(seated["check 4 recovery patch after the round"].ok and seated["check 4 light bar after the round"].ok,
    "a switch after a seated patch reply completes check 4")
end

do
  local seat, targets = "check 2 seat after the round", "check 3b removeTraffic targets"
  for _, case in ipairs({{"cancelled", {reason = "cancelled"}}, {"missing GO", {noGo = true}}, {"timeout", {endAt = 899, callsAfter = {899}}}}) do
    local options = case[2]
    options.guardForeign, options.ownAtRepick, options.noSpot = true, true, true
    local ctx = watchRun(options)
    local results = byCheck(ctx)
    if case[1] == "timeout" then assert(ctx.state.gap.watch.timedOut and ctx.state.gap.watch.after, "the watch expired with a post-end seat sample") end
    assert(not results[seat] and not results[targets] and hasNote(ctx, "check 2 inconclusive") and hasNote(ctx, "check 3b inconclusive"),
      "" .. case[1] .. " cannot give an own-only PASS")
    options.guardForeign = false
    local foreign = byCheck(watchRun(options))[targets]
    assert(foreign and not foreign.ok, "a known foreign target still fails on " .. case[1])
  end
  local absent = watchRun({mutate = function(w) w.game.gameplay_traffic.removeTraffic = nil end})
  assert(not byCheck(absent)[targets] and hasNote(absent, "check 3b inconclusive") and hasNote(absent, "unavailable"),
    "an absent removeTraffic cannot produce a foreign-target FAIL")
  local closed = watchRun({single = true, afterEnd = function(_, _, spectate) spectate("prep", 5)() end})
  assert(not byCheck(closed)[seat] and not byCheck(closed)[targets], "a re-pick after round end in the same frame cannot count")
  local function changeRegistration(c, w)
    w.runnerKey = "5-2"
    w.vehicles["5-2"] = {gameVehicleID = 78}
    c.emit("cnr_roundCars", {keys = {"5-2"}})
  end
  for _, case in ipairs({{"registration", changeRegistration}, {"re-pick", function(c, w, spectate) spectate("prep", 5)() end}}) do
    local stale = watchRun({beforeEnd = case[2]})
    assert(not byCheck(stale)[seat] and hasNote(stale, "check 2 inconclusive"), "a " .. case[1] .. " invalidates an earlier seat sample")
  end
end

do
  local stale, staleCtx = practice({placeSeat = 50, noPublication = true})
  drive(gapStep(stale, "check 3a / observe"), staleCtx)
  assert(#staleCtx.checks == 0 and hasNote(staleCtx, "check 3a inconclusive"), "a cached registration without a publication in this practice cannot pass")
  local restarted, nextRound = practice({placeSeat = 50, earlyEnd = true})
  drive(gapStep(restarted, "check 3a / observe"), nextRound)
  assert(#nextRound.checks == 0 and hasNote(nextRound, "check 3a inconclusive"),
    "an earlier practice registration cannot certify the next round's traffic stop")
  local suite, ctx = practice({placeSeat = 50, onRunning = function(c, w)
    w.vehicles["7-1"] = {gameVehicleID = 60}
    for _, key in ipairs({"7-1", "7-0"}) do
      c.emit("cnr_roundCars", {keys = {key}})
      w.myKey = key
    end
  end})
  drive(gapStep(suite, "check 3a / observe"), ctx)
  assert(#ctx.checks == 0 and hasNote(ctx, "check 3a inconclusive"), "a different registration between practice polls cannot pass")
end

do
  local managerOnly = function(world)
    world.game.arcade = {traffic = world.trafficModule, spectate = world.spectatorModule}
    world.game.require = function(name) error("moved module requested: " .. name) end
  end
  local ctx = watchRun({release = true, guardForeign = true, mutate = managerOnly})
  local result = byCheck(ctx)["check 12 gap 3b removeTraffic targets"]
  assert(result and result.ok and result.detail:find("no removeTraffic call", 1, true),
    "a confirmed release re-pick records the guarded no-removal path through the manager")
  local foreign = watchRun({release = true, mutate = managerOnly})
  assert(byCheck(foreign)["check 12 gap 3b removeTraffic targets"].ok == false,
    "the release verdict still fails if the cleanup targets the other player's car")

  local world = gapWorld("second")
  managerOnly(world)
  local release = loadSuite("cnr_110_gaps", world.game, true)
  local reruns = {}
  for _, check in ipairs(release.required.second) do
    if check:match("^check 12") then reruns[#reruns + 1] = check end
  end
  assert(#reruns == 2 and reruns[1]:match("gap 2 ") and reruns[2]:match("gap 3b "),
    "release requires precisely the confirmed gaps")
  local ctx = gapCtx()
  ctx.role = "second"
  gapStep(release, "check 2 / install the watch").enter(ctx)
  assert(ctx.state.gap.cleanups and ctx.state.gap.watch.start, "manager services supply the 3b recorder and spectator sample")
  release.cleanup(ctx)
end

do
  local world = gapWorld(nil)
  local target = {vids = {[42] = true}}
  local function filtered(id) return not target.vids[id] end
  world.game.ui_apps_minimap_vehicles = {drawOtherVehicles = function(id) return filtered(id) end}
  local suite, ctx = newRun(world, true)
  ctx.state.gap.tags = {ended = true, hidden = true, keys = {["7-0"] = true}}
  local label = "release / cop tags cleared"
  drive(gapStep(suite, label), ctx)
  noFails(ctx, "forwarded minimap draw")
  assert(#ctx.passes == 0 and #ctx.skips == 1 and ctx.skips[1]:find(label, 1, true),
    "a forwarding draw hides the minimap filter state and must yield an inconclusive release check")
end

do
  local loaded, restored, help, seen = false, nil, nil, true
  local backup = {contents = "original", seen = false}
  local env = setmetatable({
    extensions = {load = function(name) assert(name == "arcade") loaded = true end},
    require = function(name)
      if name == "arcade/apps" then
        assert(loaded, "restore the Help preference on the reloaded manager")
        return {restoreHelpSeen = function(value) seen = value end}
      end
      return {connect = function() end}
    end,
    arcade = {ui = function(msg) restored = msg.value end},
    jsonReadFile = function() return backup end,
    FS = {fileExists = function() return backup ~= nil end, removeFile = function() backup = nil end},
    writeFile = function(_, value) help = value end, readFile = function() return help end,
  }, {__index = _G})
  local ctx = {state = {unloaded = true, reloadRoute = "never", helpBackup = true},
    note = function() end, fail = function(_, why) error(why) end}
  loadSuite("cnr_reload", env).cleanup(ctx)
  assert(loaded and restored == "never", "aborted unload reloads arcade before restoring route")
  assert(help == "original", "aborted How to play check restores the help flag")
  assert(seen == false, "aborted How to play check restores the in-memory preference")
end

do
  local path = "settings/cnr_help_seen.json"
  local files = {[path] = "original player flag"}
  local seen = true
  local apps = {helpSeen = function() return seen end, restoreHelpSeen = function(value) seen = value end}
  local function start()
    local env = setmetatable({
      arcade = {apps = apps},
      FS = {fileExists = function(_, p) return files[p] ~= nil end, removeFile = function(_, p) files[p] = nil end},
      readFile = function(p) return files[p] end, writeFile = function(p, v) files[p] = v end,
      jsonReadFile = function(p) return copyTable(files[p]) end,
      jsonWriteFile = function(p, v) files[p] = copyTable(v) end,
      extensions = {unload = function() end, load = function() end, isExtensionLoaded = function() return true end},
      require = function(name) assert(name == "arcade/apps") return apps end,
    }, {__index = _G})
    local suite, ctx = loadSuite("cnr_howtoplay", env), gapCtx()
    drive(gapStep(suite, "#12 How to play / reset help flag"), ctx)
    noFails(ctx, "prepare first-join check")
    assert(files[path] == nil, "first-join check starts without a help flag")
    return suite, ctx
  end
  start() -- The game exits before cleanup and the first suite's memory is lost.
  files[path], seen = "test run flag", false
  local suite, ctx = start()
  suite.cleanup(ctx)
  noFails(ctx, "restore first-join check")
  assert(files[path] == "original player flag" and seen,
    "a new run must recover the interrupted run's original help flag and preference")
  for p in pairs(files) do assert(p == path, "recovered help backup was left on disk") end
end

local function evalIn(text, env, name)
  if setfenv then return setfenv(assert(loadstring(text, name)), env)() end
  return assert(load(text, name, "t", env))()
end

local function verdicts(ctx, label)
  local out = {pass = 0, fail = 0, skip = 0, details = {}}
  for index, name in ipairs(ctx.passes) do
    if name == label then
      out.pass = out.pass + 1
      local detail = ctx.passDetails and ctx.passDetails[index]
      if detail ~= nil then out.details[#out.details + 1] = tostring(detail) end
    end
  end
  for _, check in ipairs(ctx.checks) do
    if check.name == label then
      if check.ok then out.pass = out.pass + 1 else out.fail = out.fail + 1 end
      out.details[#out.details + 1] = tostring(check.detail)
    end
  end
  for _, text in ipairs(ctx.fails) do
    if text:find(label, 1, true) then out.fail = out.fail + 1 out.details[#out.details + 1] = text end
  end
  for _, text in ipairs(ctx.skips) do
    if text:sub(1, #label + 1) == label .. ":" then out.skip = out.skip + 1 out.details[#out.details + 1] = text end
  end
  out.detail = table.concat(out.details, " | ")
  return out
end

local function only(ctx, label, kind, what)
  local seen = verdicts(ctx, label)
  for _, other in ipairs({"pass", "fail", "skip"}) do
    assert(seen[other] == (other == kind and 1 or 0),
      what .. ": expected one " .. kind .. " for \"" .. label .. "\", got pass=" .. seen.pass .. " fail=" .. seen.fail .. " skip=" .. seen.skip .. " (" .. seen.detail .. ")")
  end
  return seen
end

do
  local KEPT, released, REMOVED = "round car kept on unload", "round car released on unload", "disposable round car removed on unload"
  local function unloadRun(options)
    options = options or {}
    local w = {cars = {}, scene = {cnr_heli_light = {}, cnr_heli_sound = {}, cnr_heli_van = {}}, traffic = {}, loaded = true,
      disposable = {}, vehicle = options.vehicle or {freezeState = false, lightbar = 0}}
    local env
    local function addCar(id, answers)
      local car = {getID = function() return id end}
      car.queueLuaCommand = function(_, text)
        if not answers then return end
        local vehicleEnv = {tostring = tostring, cnrOrig = w.vehicle.cnrOrig,
          electrics = {values = {freezeState = w.vehicle.freezeState, lightbar = w.vehicle.lightbar}},
          obj = {queueGameEngineLua = function(_, ge) evalIn(ge, _G, "ge") end}}
        evalIn(text, vehicleEnv, "vehicle")
      end
      w.cars[id] = car
      return car
    end
    w.addCar = addCar
    local roundCar = options.roundCar ~= false and addCar(50, not options.silent) or nil
    w.roundCar = options.registered ~= false and 50 or nil
    if roundCar and options.disposable then w.disposable[roundCar] = true end
    local aiCar = addCar(60, true)
    w.traffic[70] = {isAi = true}
    addCar(70, true)
    env = setmetatable({
      extensions = {
        unload = function(name)
          assert(name == "arcade", "the reload check unloads arcade")
          w.loaded, w.scene, w.traffic = false, {}, {}
          w.cars[60], w.cars[70] = nil, nil
          if options.loseCar or options.disposable then w.cars[50] = nil end
          if options.replaceOnUnload then addCar(50, true) end
        end,
        load = function(name) assert(name == "arcade") w.loaded = true end,
        isExtensionLoaded = function() return w.loaded end,
      },
      scenetree = {findObject = function(name) return w.scene[name] end,
        getAllObjects = function()
          local list = {}
          for name in pairs(w.scene) do list[#list + 1] = name end
          return list
        end},
      gameplay_traffic = {getTrafficData = function() return w.traffic end},
      be = {getObjectByID = function(_, id) return w.cars[id] end},
      arcade = {cars = {roundCar = function() return w.roundCar end,
        isDisposable = function(car) return w.disposable[car] == true end}},
      require = function(name)
        if name == "copsAndRobbers/ai" then return {objects = function() return {{obj = aiCar, role = "runner", id = 1}} end} end
        if name == "copsAndRobbers/hudfeed" then return {connect = function() end} end
        return require(name)
      end,
    }, {__index = _G})
    local suite = loadSuite("cnr_reload", env)
    local ctx = gapCtx()
    ctx.state.panel = {phase = "running"}
    assert(drive(gapStep(suite, "#110 reload / unload with helicopter and traffic"), ctx), "the unload step completes")
    assert(not w.loaded and ctx.state.unloaded, "the fixture unloaded arcade")
    assert(drive(gapStep(suite, "#110 reload / inspect effects after unload"), ctx), "the inspection completes")
    local read = gapStep(suite, "#110 reload / " .. released)
    w.readActive = read.active(ctx)
    drive(read, ctx, options.duringRead and function(c) options.duringRead(c, w) end)
    suite.cleanup(ctx)
    assert(w.loaded and rawget(_G, "cnrReleaseVehicleReading") == nil, "cleanup reloads arcade and removes the vehicle reader")
    return ctx, w
  end

  local ctx, w = unloadRun()
  only(ctx, KEPT, "pass", "a surviving round car")
  only(ctx, released, "pass", "a surviving, released round car")
  assert(w.readActive, "the release reading runs for a surviving round car")

  ctx = unloadRun({loseCar = true})
  only(ctx, KEPT, "fail", "a known round car that disappears on unload")
  assert(verdicts(ctx, released).pass == 0 and verdicts(ctx, released).skip == 0,
    "a lost round car is never recorded as a skipped or passed release")

  ctx = unloadRun({duringRead = function(_, world) world.cars[50] = nil end, silent = true})
  only(ctx, KEPT, "pass", "a round car present at the inspection")
  only(ctx, released, "fail", "a round car that disappears before it could be read")

  ctx, w = unloadRun({replaceOnUnload = true})
  only(ctx, KEPT, "fail", "another vehicle that reuses the round car's ID after unload")
  assert(not w.readActive and verdicts(ctx, released).pass == 0, "a vehicle that reuses the ID is never read as the round car")

  local function swap(_, world)
    if not world.swapped then
      world.swapped = true
      world.addCar(50, true)
    end
  end
  ctx = unloadRun({silent = true, duringRead = swap})
  only(ctx, KEPT, "pass", "the original round car at the inspection")
  only(ctx, released, "fail", "a released replacement that takes the round car's ID during the reading")

  ctx = unloadRun({duringRead = swap})
  only(ctx, released, "fail", "a replacement that takes the ID after the original answered")

  ctx, w = unloadRun({disposable = true, replaceOnUnload = true})
  assert(verdicts(ctx, REMOVED).pass == 0, "an ID that is still in use never proves the disposable car was removed")

  ctx, w = unloadRun({registered = false})
  only(ctx, KEPT, "skip", "an unload without a registered round car")
  assert(not w.readActive and verdicts(ctx, released).pass == 0, "nothing is read or passed without a known round car")

  ctx, w = unloadRun({roundCar = false})
  only(ctx, KEPT, "skip", "a registered round car that was already gone before unload")
  assert(not w.readActive and verdicts(ctx, released).pass == 0, "a car missing before unload proves nothing about the unload")

  ctx, w = unloadRun({disposable = true})
  only(ctx, REMOVED, "pass", "a disposable round car removed on unload")
  assert(not w.readActive and verdicts(ctx, KEPT).pass + verdicts(ctx, KEPT).fail + verdicts(ctx, KEPT).skip == 0,
    "a disposable round car is checked for removal only")

  ctx = unloadRun({silent = true})
  only(ctx, released, "skip", "a surviving round car whose vehicle Lua never answers")

  for _, state in ipairs({{freezeState = true, lightbar = 0}, {freezeState = false, lightbar = 2}, {freezeState = false, lightbar = 0, cnrOrig = {}}}) do
    ctx = unloadRun({vehicle = state})
    only(ctx, KEPT, "pass", "a kept round car")
    only(ctx, released, "fail", "a kept round car that is still frozen, patched or lit")
  end
end

do
  local SAVED, KEPT, DRIVEN = "vehicle modes saved", "vehicle modes kept across rounds", "nondefault mode driven"
  local FILE = "/settings/cnr_vehicle_modes.json"
  local TEST = "/settings/cnr_vehicle_modes.playtest.json"
  local LEGACY = "/settings/cnr_vehicle_modes.playtest-backup.json"
  local carModes = dofile("client/lua/ge/extensions/arcade/carModes.lua")
  local COVET = {controller = {grb_bhv = "arcade", escConfigKey = "sport", rpm = 3000, pumpBrake_hillAssistCoef = 1 / 3},
    powertrain = {transfercase_mode = "4wd", speed = 12}}
  local PICKUP = {controller = {grb_bhv = "arcade", escConfigKey = "comfort"}}
  local NO_GEARBOX_MODE = {controller = {escConfigKey = "sport"}}
  local REALISTIC_COVET = copyTable(COVET)
  REALISTIC_COVET.controller.grb_bhv = "realistic"
  local restoreProof = {BASE = "second car read before the restore", REQUIRED = "vehicle mode restore observed",
    REALISTIC_PICKUP = {controller = {grb_bhv = "realistic", escConfigKey = "comfort"}}}
  local PLAIN = {controller = {rpm = 900}, powertrain = {speed = 3}}
  local SWITCHED = copyTable(COVET)
  SWITCHED.controller.grb_bhv = "realistic"
  local function modesFile(byModel, last)
    return carModes.literal({byModel = byModel, last = last})
  end
  local stale = modesFile({covet = {controller = {grb_bhv = "realistic", escConfigKey = "comfort"}}, pickup = {powertrain = {transfercase_mode = "2wd"}}},
    {controller = {grb_bhv = "realistic", escConfigKey = "comfort"}})

  local function rounded(value)
    if type(value) == "number" then return tonumber(string.format("%.14g", value)) end
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = rounded(item) end
    return out
  end

  local function modesRun(options)
    options = options or {}
    local w = {files = {[FILE] = options.player, [TEST] = options.leftoverTest, [LEGACY] = options.legacy}, cars = {}, loads = {},
      active = false, pending = false, sinceCapture = 0, round = 0, placements = 0, touched = {}, gameDefault = not options.noGameDefault and (options.gameDefault or "arcade") or nil}
    local state, activeFile = carModes.new(), FILE
    local env
    local geEnv = setmetatable({}, {__index = function(_, key)
      if key == "arcade" then return env.arcade end
      return _G[key]
    end})
    local function decode(text)
      local ok, value = pcall(evalIn, "return " .. text, {}, "modes")
      return ok and value or nil
    end
    w.decode = decode
    local function touch(path) w.touched[path] = (w.touched[path] or 0) + 1 end
    local function newCar(id, model, template, traits)
      local car = {id = id, model = model, state = copyTable(template), traits = traits or {}, commands = {}}
      car.getID = function() return id end
      car.getJBeamFilename = function() return model end
      local function part(name)
        return {
          getState = function() return car.state[name] and copyTable(car.state[name]) or nil end,
          setState = function(data)
            if car.traits.deaf then return end
            car.state[name] = car.state[name] or {}
            for key, value in pairs(data) do
              if not (car.traits.ignore and car.traits.ignore[key]) then car.state[name][key] = value end
            end
          end,
        }
      end
      car.queueLuaCommand = function(_, text)
        car.commands[#car.commands + 1] = text
        evalIn(text, {controller = part("controller"), powertrain = part("powertrain"), serialize = carModes.literal, tostring = tostring,
          string = string, v = {data = {model = car.traits.vmModel or model}},
          obj = {getId = function() return id end, queueGameEngineLua = function(_, ge)
            if ge:find("cnrReleaseVehicleReading", 1, true) then
              car.readings = (car.readings or 0) + 1
              if car.traits.mute == true or (car.traits.mute and car.readings > car.traits.mute) then return end
            end
            evalIn(ge, geEnv, "ge")
          end}}, "vehicle")
        if car.traits.throwOnce and text:find("setState", 1, true) then
          car.traits.throwOnce = nil
          error("the engine refused the command")
        end
      end
      return car
    end
    local original = function(data, id, placement)
      if not w.active or not w.roundModel or id ~= w.roundCar or placement ~= w.placement then return end
      if options.managerDeaf then return end
      if carModes.remember(state, w.roundModel, data) then
        if options.saveBroken and (options.saveBroken == true or options.saveBroken == w.round) then return end
        local out = {byModel = state.byModel, last = state.last}
        if options.saveWrong then out = options.saveWrong(copyTable(out)) end
        env.jsonWriteFile(activeFile, out, true)
      end
    end
    env = setmetatable({
      FS = {fileExists = function(_, path) return w.files[path] ~= nil end,
        removeFile = function(_, path)
          touch(path)
          if not (options.stuck and options.stuck[path]) then w.files[path] = nil end
        end},
      readFile = function(path)
        if options.unreadable and options.unreadable[path] then return nil end
        return w.files[path]
      end,
      writeFile = function(path, text)
        touch(path)
        local refuse = options.refuseWrite and options.refuseWrite[path]
        if refuse == true then return end
        w.files[path] = refuse and refuse(text) or text
      end,
      jsonReadFile = function(path) return w.files[path] and decode(w.files[path]) or nil end,
      jsonWriteFile = function(path, value)
        touch(path)
        w.files[path] = carModes.literal(rounded(value))
        return true
      end,
      settings = {getValue = function(key)
        assert(key == "defaultGearboxBehavior", "the suite reads the game's default gearbox behaviour only")
        return w.gameDefault
      end},
      be = {getObjectByID = function(_, id) return w.cars[id] end, getPlayerVehicle = function() return w.player end},
      arcade = {
        cars = {
          load = function(file)
            if options.oldManager then file = nil end
            activeFile = file or FILE
            w.loads[#w.loads + 1] = activeFile
            state = carModes.new(env.jsonReadFile(activeFile))
            if not options.oldManager then return activeFile end
          end,
          roundCar = function() return w.roundCar end,
          roundPlacement = function() return w.placement end,
          pending = function() return w.pending or w.placingLeft ~= nil end,
          placing = not options.noPlacing and function() return w.placingLeft ~= nil end or nil,
        },
        vehicleModes = original,
        ui = function() end,
      },
      require = function(name)
        if name == "arcade/carModes" then
          if options.noModule then error("module 'arcade/carModes' not found") end
          return carModes
        end
        return require(name)
      end,
    }, {__index = _G})
    env.arcade.cars.load()
    w.loads, w.touched = {}, {}
    w.env, w.original, w.newCar = env, original, newCar
    w.activeFile = function() return activeFile end
    function w.startRound(spec)
      w.round = w.round + 1
      if not (options.samePlacement and w.round > 1) then w.placements = w.placements + 1 end
      local previous = w.player
      local car = newCar(spec.id or 11, spec.model or "covet", spec.state or COVET,
        {deaf = spec.deaf, ignore = spec.ignore, mute = spec.mute, vmModel = spec.vmModel, throwOnce = spec.throwOnce})
      local carried = options.carryOver and previous and previous.state.controller and previous.state.controller.grb_bhv
      if carried and car.state.controller and car.state.controller.grb_bhv then car.state.controller.grb_bhv = carried end
      w.cars, w.player = {[car.id] = car}, car
      w.active, w.roundModel, w.roundCar, w.placement = true, car.model, car.id, w.placements
      w.captures, w.sinceCapture, w.pending = spec.captures ~= false, 0, spec.pending == true
      local function restore()
        local command = not options.restoreDisabled and carModes.restoreCommand(carModes.forModel(state, car.model))
        w.restores = (w.restores or 0) + (command and 1 or 0)
        if command then car:queueLuaCommand(command) end
      end
      local frames = spec.placingFrames or options.placingFrames or 2
      if frames > 0 then
        w.placingLeft, w.restore = frames, restore
      else
        w.placingLeft = nil
        restore()
      end
    end
    function w.reply(data, id, placement)
      env.arcade.vehicleModes(copyTable(data), id, placement)
    end
    function w.endRound()
      w.active, w.roundModel, w.roundCar, w.placement, w.placingLeft = false, nil, nil, nil, nil
      if options.noLeftover then w.cars, w.player = {}, nil end
    end
    function w.frame(ctx)
      if options.onFrame then options.onFrame(ctx, w) end
      if w.placingLeft then
        w.placingLeft = w.placingLeft - 1
        if w.placingLeft <= 0 then
          w.placingLeft = nil
          w.restore()
        end
      end
      if not (w.active and w.captures) or w.placingLeft then return end
      w.sinceCapture = w.sinceCapture + 0.5
      if w.sinceCapture >= 3 then
        w.sinceCapture = 0
        w.player:queueLuaCommand(carModes.capture(w.placement))
      end
    end
    local suite = loadSuite(options.suite or "cnr_cars", env)
    local ctx = gapCtx()
    ctx.state.panel = {phase = "idle", build = {}}
    local function step(name) return gapStep(suite, name) end
    w.step, w.suite = step, suite
    local send = ctx.send
    ctx.send = function(channel, payload)
      send(channel, payload)
      if channel ~= "cnr_panel" or type(payload) ~= "table" or payload.action ~= "command" then return end
      if payload.text == "test runner" then
        local spec = w.round == 0 and (options.first or {}) or (options.second or {})
        if spec.round ~= false then w.startRound(spec) end
        ctx.state.panel.phase = "prep"
      elseif payload.text == "stop" then
        w.endRound()
        ctx.state.panel.phase = "idle"
      end
    end
    if options.suite then
      for _, each in ipairs(suite) do
        if each.name:find("^#110 vehicle modes") and not each.name:find(" settings$") then
          if options.before and options.before[each.name] then options.before[each.name](ctx, w) end
          drive(each, ctx, w.frame)
        end
      end
      suite.cleanup(ctx)
      return ctx, w
    end
    drive(step("#110 cars first round / check existing build"), ctx)
    drive(step("#110 cars first round / watch vehicle modes"), ctx)
    w.afterWatch = {player = w.files[FILE], test = w.files[TEST], legacy = w.files[LEGACY], wrapped = env.arcade.vehicleModes ~= original,
      active = activeFile}
    if options.stopAfterWatch then return ctx, w end
    w.startRound(options.first or {})
    w.firstPlacement = w.placement
    drive(step("#110 cars first round / drive a nondefault mode"), ctx, w.frame)
    if options.stopAfterDrive then return ctx, w end
    if options.beforeSaved then options.beforeSaved(ctx, w) end
    drive(step("#110 cars first round / " .. SAVED), ctx, w.frame)
    w.afterFirst = w.files[TEST]
    if options.afterSaved then options.afterSaved(ctx, w) end
    w.endRound()
    suite.cleanup(ctx, true)
    assert(env.arcade.vehicleModes ~= original or not w.afterWatch.wrapped, "a round-end cleanup keeps the capture watch for the second round")
    assert(activeFile == w.afterWatch.active, "a round-end cleanup keeps the mode storage of the check")
    if options.betweenRounds then options.betweenRounds(ctx, w) end
    drive(step("#110 cars second round / start second round from the default mode"), ctx, w.frame)
    w.beforeSecond = w.player and w.player.state.controller and w.player.state.controller.grb_bhv
    if options.beforeSecond then options.beforeSecond(ctx, w) end
    drive(step("#110 cars second round / second practice before the restore"), ctx, w.frame)
    if options.afterBaseline then options.afterBaseline(ctx, w) end
    drive(step("#110 cars second round / " .. KEPT), ctx, w.frame)
    w.endRound()
    ctx.state.panel.phase = "idle"
    suite.cleanup(ctx, true)
    if not options.skipRestoreStep then
      drive(step("#110 cars second round / restore saved vehicle modes"), ctx)
      w.loadsAfterRestore = #w.loads
    end
    suite.cleanup(ctx)
    assert(not w.loadsAfterRestore or #w.loads == w.loadsAfterRestore, "the final cleanup has nothing left to undo after the restore step")
    assert(rawget(_G, "cnrReleaseVehicleReading") == nil, "the final cleanup removes the vehicle reader")
    return ctx, w
  end
  local function untouched(w, player, what)
    assert(w.files[FILE] == player and w.touched[FILE] == nil, what .. ": the player's saved vehicle modes are never written or removed")
    assert(w.files[TEST] == nil, what .. ": the test-owned modes file is removed")
    assert(w.env.arcade.vehicleModes == w.original, what .. ": the capture watch is removed")
    assert(w.activeFile() == FILE and w.loads[#w.loads] == FILE, what .. ": the manager reloads the player's saved modes")
    local mode = w.player and w.player.state.controller and w.player.state.controller.grb_bhv
    assert(mode == nil or mode == "arcade" or w.player.traits.deaf, what .. ": the car is put back to its own gearbox behaviour")
  end
  local function neverPasses(ctx, label, what)
    local seen = verdicts(ctx, label)
    assert(seen.pass == 0 and seen.fail + seen.skip == 1, what .. ": " .. label .. " must not pass (" .. seen.detail .. ")")
    return seen
  end

  local ctx, w = modesRun({player = stale})
  noFails(ctx, "captured and kept modes")
  assert(w.afterWatch.player == stale and w.afterWatch.test == nil and w.afterWatch.wrapped and w.afterWatch.active == TEST,
    "the check keeps its modes in its own file and leaves the player's file where it is")
  only(ctx, DRIVEN, "pass", "the first car's gearbox behaviour switched away from its own")
  only(ctx, SAVED, "pass", "a capture saved in the first round")
  local keptDetail = only(ctx, KEPT, "pass", "the switched behaviour restored on the second car").detail
  assert(keptDetail:find("grb_bhv realistic restored", 1, true), "the pass names the restored mode: " .. keptDetail)
  local written = w.decode(w.afterFirst)
  assert(written.byModel.covet.controller.grb_bhv == "realistic" and written.byModel.covet.controller.escConfigKey == "sport"
    and written.byModel.pickup == nil, "the first-round entry holds this run's switched mode, not the player's file")
  assert(w.beforeSecond == "arcade", "the car left from the first round is put back to its own behaviour before the second round")
  untouched(w, stale, "a completed run")
  do
    local firstRead = only(ctx, restoreProof.BASE, "pass", "the second car read while the manager was still placing it").detail
    assert(firstRead:find("covet car 11, placement 2: grb_bhv arcade in reading 2 of 2", 1, true), "the reading names the car, placement and behaviour: " .. firstRead)
    assert(keptDetail:find("its own grb_bhv before the restore was arcade", 1, true), "the pass names the behaviour before the restore: " .. keptDetail)
    assert(w.restores == 1, "the simulated manager restored exactly once, for the second car")
  end

  ctx, w = modesRun({player = nil})
  only(ctx, SAVED, "pass", "a first capture without a player file")
  only(ctx, KEPT, "pass", "kept modes without a player file")
  untouched(w, nil, "a run without a player file")

  ctx, w = modesRun({player = stale, restoreDisabled = true})
  only(ctx, DRIVEN, "pass", "a switched mode on the first car")
  only(ctx, SAVED, "pass", "the switched mode saved")
  local unrestored = only(ctx, KEPT, "fail", "a second car left at its default because the restore is disabled").detail
  assert(unrestored:find("reports grb_bhv arcade, not the restored realistic", 1, true), "the failure names the missing restore: " .. unrestored)
  untouched(w, stale, "a run with the restore disabled")

  ctx, w = modesRun({player = stale, restoreDisabled = true, carryOver = true})
  assert(w.beforeSecond == "arcade", "the leftover car no longer holds the switched behaviour")
  only(ctx, KEPT, "fail", "a disabled restore when the engine carries a car's behaviour over")

  ctx, w = modesRun({player = stale, carryOver = true})
  only(ctx, KEPT, "pass", "a restore on a car that inherited the default from the car before it")

  ctx, w = modesRun({player = stale, noLeftover = true})
  only(ctx, KEPT, "pass", "a restore on a fresh car when no car was left from the first round")

  ctx, w = modesRun({player = stale, noLeftover = true, restoreDisabled = true})
  only(ctx, KEPT, "fail", "a disabled restore on a fresh car")

  ctx, w = modesRun({player = stale, carryOver = true, restoreDisabled = true, betweenRounds = function(_, world) world.player.traits.deaf = true end})
  neverPasses(ctx, KEPT, "a leftover car that keeps the switched behaviour")
  only(ctx, KEPT, "skip", "a second round that could not start from the default mode")

  ctx, w = modesRun({player = stale, betweenRounds = function(_, world) world.gameDefault = "realistic" end})
  only(ctx, KEPT, "skip", "a game default that equals the switched behaviour")

  ctx, w = modesRun({player = stale, noGameDefault = true})
  only(ctx, DRIVEN, "skip", "a first car while the game's default behaviour cannot be read")
  only(ctx, KEPT, "skip", "a second round while the game's default behaviour was never read")

  ctx, w = modesRun({player = stale, noGameDefault = true, first = {state = REALISTIC_COVET}})
  only(ctx, DRIVEN, "skip", "a first car in the player's own behaviour while the game's default cannot be read")
  neverPasses(ctx, KEPT, "a second car at the game's default that equals the switched behaviour")

  ctx, w = modesRun({player = stale, betweenRounds = function(_, world) world.gameDefault = nil end})
  only(ctx, DRIVEN, "pass", "a switch while the game's default is known")
  only(ctx, KEPT, "skip", "a second round after the game's default became unreadable")

  ctx, w = modesRun({player = stale, gameDefault = "realistic"})
  only(ctx, DRIVEN, "skip", "a first car whose own behaviour is not the game's default")
  only(ctx, KEPT, "skip", "a second round when a new car's behaviour is not known")

  ctx, w = modesRun({player = stale, onFrame = function(_, world)
    if world.round == 1 and world.player.state.controller.grb_bhv == "realistic" and not world.replaced then
      world.replaced = true
      world.player:queueLuaCommand(carModes.capture(world.placement))
      world.startRound({placingFrames = 0})
      world.restoredAtPlacement = world.player.state.controller.grb_bhv
    end
  end})
  assert(w.replaced and w.restoredAtPlacement == "realistic", "the first car was placed anew with the switched behaviour restored")
  only(ctx, DRIVEN, "pass", "a first car that is placed anew after the switch")
  local redriven = only(ctx, KEPT, "pass", "a restore after the first car was placed anew").detail
  assert(redriven:find("realistic", 1, true), "a new placement keeps the chosen behaviour: " .. redriven)

  ctx, w = modesRun({player = stale, first = {state = NO_GEARBOX_MODE}, second = {state = NO_GEARBOX_MODE}})
  only(ctx, DRIVEN, "skip", "a first car without a gearbox behaviour")
  only(ctx, SAVED, "pass", "saved settings of a car without a gearbox behaviour")
  only(ctx, KEPT, "skip", "two cars that can only report defaults")

  ctx, w = modesRun({player = stale, first = {ignore = {grb_bhv = true}}})
  only(ctx, DRIVEN, "skip", "a first car that does not take the switched behaviour")
  only(ctx, KEPT, "skip", "a second round without a switched mode")

  ctx, w = modesRun({player = stale, first = {ignore = {grb_bhv = true}}, betweenRounds = function(_, world) world.gameDefault = nil end})
  only(ctx, KEPT, "skip", "two cars at their default while the game's default is unknown")

  ctx, w = modesRun({player = stale, second = {model = "van", id = 12, state = NO_GEARBOX_MODE, ignore = {grb_bhv = true}}})
  only(ctx, KEPT, "skip", "a second car that cannot report the gearbox behaviour")

  local function fallBack(_, world)
    world.player.state.controller.grb_bhv = "arcade"
    world.player:queueLuaCommand(carModes.capture(world.placement))
  end
  ctx, w = modesRun({player = stale, beforeSaved = fallBack})
  only(ctx, SAVED, "skip", "a first car that fell back to its default before the save was read")
  only(ctx, KEPT, "skip", "a second round after the switched mode was lost")

  ctx, w = modesRun({player = stale, afterSaved = fallBack})
  only(ctx, SAVED, "pass", "a switched mode saved before the car fell back")
  only(ctx, KEPT, "skip", "a first round that ended with the default saved again")

  ctx, w = modesRun({player = stale, afterSaved = fallBack, second = {state = REALISTIC_COVET}})
  assert(w.player.state.controller.grb_bhv == "realistic",
    "cleanup undoes a restore of arcade on a second car whose measured original was realistic")

  ctx, w = modesRun({player = stale, afterSaved = function(_, world)
    world.player.state.controller.escConfigKey = "comfort"
    world.player:queueLuaCommand(carModes.capture(world.placement))
  end})
  only(ctx, KEPT, "pass", "settings changed later in the first round and restored with the switched mode")

  ctx, w = modesRun({player = stale, leftoverTest = modesFile({covet = SWITCHED}, SWITCHED), first = {captures = false}, second = {captures = false}})
  assert(w.afterWatch.test == nil, "a test-owned file left by an interrupted run is removed before the check")
  only(ctx, DRIVEN, "skip", "a first car that sends no capture")
  only(ctx, SAVED, "fail", "stale entries on disk without a capture in the first round")
  neverPasses(ctx, KEPT, "stale entries without captures")
  untouched(w, stale, "a run without captures")

  ctx, w = modesRun({player = stale, second = {captures = false}})
  only(ctx, SAVED, "pass", "a capture in the first round")
  only(ctx, KEPT, "fail", "no capture from the second round car")
  untouched(w, stale, "a run without a second capture")

  ctx, w = modesRun({player = stale, second = {round = false}})
  only(ctx, KEPT, "skip", "a second round car that is never placed")

  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {captures = false}, onFrame = function(_, world)
    if world.round == 2 and world.active then world.reply(SWITCHED, 11, world.firstPlacement) end
  end})
  only(ctx, KEPT, "fail", "late replies from the first car's placement that show the switched mode")

  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {captures = false, id = 12}, onFrame = function(_, world)
    if world.round == 2 and world.active then
      world.reply(SWITCHED, 11, world.placement)
      world.reply(SWITCHED, 11, world.firstPlacement)
      world.reply(SWITCHED, 12, world.firstPlacement)
      world.reply(SWITCHED, "12", world.placement)
      world.reply(SWITCHED)
    end
  end})
  only(ctx, KEPT, "fail", "replies that name another vehicle or another placement")

  ctx, w = modesRun({player = stale, samePlacement = true})
  neverPasses(ctx, KEPT, "a second round without a new placement")

  ctx, w = modesRun({player = stale, first = {captures = false}, onFrame = function(_, world)
    if world.round == 1 and world.active then
      world.reply(SWITCHED, 11, world.placement + 1)
      world.reply(SWITCHED, 12, world.placement)
      world.reply(SWITCHED)
    end
  end, second = {captures = false}})
  only(ctx, DRIVEN, "skip", "first-round replies that name another vehicle or placement")
  only(ctx, SAVED, "fail", "first-round replies that name another vehicle or placement")

  for _, empty in ipairs({PLAIN, {}}) do
    ctx, w = modesRun({player = stale, second = {state = empty, deaf = true}})
    only(ctx, SAVED, "pass", "a capture in the first round")
    only(ctx, KEPT, "fail", "a second capture of the same model without any settings")
  end

  ctx, w = modesRun({player = stale, second = {model = "pickup", id = 12, state = PLAIN, deaf = true}})
  only(ctx, KEPT, "skip", "a second car of another model without carry-over settings")

  ctx, w = modesRun({player = stale, second = {state = PICKUP, ignore = {escConfigKey = true}}})
  only(ctx, SAVED, "pass", "a capture in the first round")
  only(ctx, KEPT, "fail", "second-round settings that differ from the first round next to a restored mode")

  ctx, w = modesRun({player = stale, second = {state = PICKUP, ignore = {escConfigKey = true}}, saveBroken = 2})
  only(ctx, KEPT, "fail", "different second-round settings that never reach the file")

  ctx, w = modesRun({player = stale, second = {model = "pickup", id = 12, state = PICKUP}})
  only(ctx, KEPT, "pass", "the first model's entry kept while another model is restored, captured and saved")

  ctx, w = modesRun({player = stale, second = {model = "pickup", id = 12, state = PICKUP}, restoreDisabled = true})
  only(ctx, KEPT, "fail", "another model left at its default")

  ctx, w = modesRun({player = stale, second = {model = "pickup", id = 12, state = PICKUP}, saveBroken = 2})
  only(ctx, KEPT, "fail", "another model's capture that never reaches the file")

  ctx, w = modesRun({player = stale, saveBroken = true})
  only(ctx, SAVED, "fail", "captures with settings that never reach the file")
  only(ctx, KEPT, "skip", "a second round after a failed save")
  untouched(w, stale, "a run with a broken save")

  ctx, w = modesRun({player = stale, saveWrong = function(out)
    out.byModel.covet.powertrain = nil
    return out
  end})
  only(ctx, SAVED, "fail", "a saved entry that lacks part of the captured settings")

  ctx, w = modesRun({player = stale, saveWrong = function(out)
    out.byModel.covet.controller.escConfigKey = "comfort"
    return out
  end})
  only(ctx, SAVED, "fail", "a saved entry with another value than the captured one")

  ctx, w = modesRun({player = stale, managerDeaf = true})
  only(ctx, SAVED, "fail", "captures the manager does not save")

  ctx, w = modesRun({player = stale, first = {state = PLAIN}})
  only(ctx, DRIVEN, "skip", "a first car without any settings")
  only(ctx, SAVED, "skip", "a round car without carry-over settings")
  only(ctx, KEPT, "skip", "a second round after a car without settings")

  ctx, w = modesRun({player = stale, saveBroken = true, noModule = true})
  neverPasses(ctx, SAVED, "captures that cannot be inspected")

  ctx, w = modesRun({player = stale, first = {captures = false}, beforeSaved = function(c) c.state.carRoundEnd = {reason = "caught"} end})
  only(ctx, SAVED, "skip", "a round that ended before any capture could arrive")

  ctx, w = modesRun({player = stale, first = {pending = true}, second = {captures = false}})
  only(ctx, DRIVEN, "skip", "a first round car that is never placed")
  only(ctx, SAVED, "skip", "a first round car that is never placed")

  ctx, w = modesRun({player = stale, oldManager = true})
  assert(verdicts(ctx, "watch vehicle modes").fail == 1, "a manager that cannot keep modes in a test file fails the check")
  assert(verdicts(ctx, SAVED).pass + verdicts(ctx, KEPT).pass + verdicts(ctx, DRIVEN).pass == 0, "nothing passes on the player's own file")
  assert(w.files[FILE] == stale and w.touched[FILE] == nil and w.env.arcade.vehicleModes == w.original,
    "the player's file is left alone when the test storage is unavailable")

  ctx, w = modesRun({player = stale, skipRestoreStep = true})
  only(ctx, KEPT, "pass", "kept modes before an interrupted restore")
  untouched(w, stale, "a run whose restore step was skipped")

  ctx, w = modesRun({player = stale, stopAfterWatch = true})
  assert(w.activeFile() == TEST, "the check's storage is active while it runs")
  w.suite.cleanup(ctx)
  untouched(w, stale, "a run interrupted right after the watch started")
  noFails(ctx, "interrupted watch")

  ctx, w = modesRun({player = stale, stopAfterWatch = true})
  drive(w.step("#110 cars first round / practice prep"), ctx, w.frame)
  ctx.send = function() end
  w.suite.cleanup(ctx)
  w.reply(COVET, w.roundCar, w.placement)
  assert(w.files[FILE] == stale and w.touched[FILE] == nil,
    "an interrupted practice awaiting its stop cannot save to the normal file before the first drive poll")

  ctx, w = modesRun({player = stale, stopAfterDrive = true})
  only(ctx, DRIVEN, "pass", "a switched mode before an interruption")
  assert(w.player.state.controller.grb_bhv == "realistic" and w.active, "the interruption comes mid-round with the switched mode on the car")
  local interrupted = w.placement
  w.suite.cleanup(ctx)
  assert(w.player.state.controller.grb_bhv == "arcade", "an interrupted run puts the car back to its own gearbox behaviour")
  assert(w.activeFile() == FILE and w.files[TEST] == nil, "an interrupted run returns the manager to the player's file")
  w.reply(SWITCHED, 11, interrupted)
  w.player:queueLuaCommand(carModes.capture(interrupted))
  assert(w.files[FILE] == stale and w.touched[FILE] == nil, "captures from the check's own placement never reach the player's file")
  w.endRound()
  w.startRound({})
  w.player:queueLuaCommand(carModes.capture(w.placement))
  assert(w.touched[FILE] == 1 and w.decode(w.files[FILE]).byModel.pickup, "the next round's car is saved to the player's file as usual")
  noFails(ctx, "interrupted round")

  do
    ctx, w = modesRun({player = stale, stopAfterDrive = true})
    local switched, oldManager = w.player, w.env.arcade
    local foreign = function(...) return w.original(...) end
    w.step("#110 cars second round / start second round from the default mode").enter(ctx)
    _G.cnrReleaseVehicleReading = foreign
    w.env.arcade = {cars = {load = oldManager.cars.load, roundCar = oldManager.cars.roundCar,
      roundPlacement = oldManager.cars.roundPlacement}, vehicleModes = foreign, ui = function() end}
    w.endRound()
    w.env.arcade.cars.load()
    w.startRound({id = 12, model = "pickup", placingFrames = 0})
    w.cars[11] = switched
    w.files[TEST] = "private contents from the new manager"
    local loads, independentPlacement = #w.loads, w.placement
    ctx.state.round = true
    w.suite.cleanup(ctx)
    w.player:queueLuaCommand(carModes.capture(independentPlacement))
    assert(w.touched[FILE] == 1 and w.decode(w.files[FILE]).byModel.pickup.controller,
      "the independent placement's capture reaches the normal file after stale cleanup")
    assert(#w.loads == loads and w.env.arcade.vehicleModes == foreign and w.files[TEST] == "private contents from the new manager",
      "stale cleanup preserves the new manager's hooks and files")
    assert(_G.cnrReleaseVehicleReading == foreign, "stale cleanup preserves a replacement vehicle-reading hook")
    _G.cnrReleaseVehicleReading = nil
    assert(switched.state.controller.grb_bhv == "realistic", "stale cleanup cannot change vehicles under a new manager")
    noFails(ctx, "cleanup after reload")
  end

  ;(function()
  local ctx, w
  local BASE, REQUIRED, REALISTIC_PICKUP = restoreProof.BASE, restoreProof.REQUIRED, restoreProof.REALISTIC_PICKUP
  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {model = "pickup", id = 12, state = REALISTIC_PICKUP}})
  assert((w.restores or 0) == 0, "no restore happens in this run")
  local alreadyThere = only(ctx, BASE, "pass", "another model that starts at the switched behaviour").detail
  assert(alreadyThere:find("pickup car 12, placement 2: grb_bhv realistic", 1, true), "the reading shows the car's own behaviour: " .. alreadyThere)
  local same = only(ctx, KEPT, "skip", "another model that starts at the switched behaviour while the restore is disabled").detail
  assert(same:find("a pickup, already reported realistic before the restore", 1, true), "the skip names the car's own behaviour: " .. same)

  ctx, w = modesRun({player = stale, second = {model = "pickup", id = 12, state = REALISTIC_PICKUP}})
  only(ctx, KEPT, "skip", "a restore that cannot be told from the second car's own behaviour")

  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {state = REALISTIC_COVET}})
  only(ctx, KEPT, "skip", "the same model starting at the switched behaviour while the restore is disabled")

  ctx, w = modesRun({player = stale, second = {placingFrames = 0}})
  only(ctx, BASE, "skip", "a second car first seen after the restore")
  only(ctx, KEPT, "skip", "a restore without a reading before it")

  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {placingFrames = 0, model = "pickup", id = 12, state = REALISTIC_PICKUP}})
  neverPasses(ctx, KEPT, "a car at the switched behaviour that was never read before the restore")

  ctx, w = modesRun({player = stale, noPlacing = true})
  only(ctx, BASE, "skip", "a build that cannot tell when a car is still being placed")
  only(ctx, KEPT, "skip", "a restore on a build without the placing state")

  ctx, w = modesRun({player = stale, second = {mute = true}})
  only(ctx, BASE, "skip", "readings that are never answered")
  only(ctx, KEPT, "skip", "a restore after unanswered readings")

  ctx, w = modesRun({player = stale, second = {mute = 1}})
  local unanswered = only(ctx, BASE, "skip", "a last reading before the restore that is never answered").detail
  assert(unanswered:find("the last of 2 readings queued before the restore was not answered", 1, true), "the skip counts the readings: " .. unanswered)
  only(ctx, KEPT, "skip", "a restore after an earlier reading only")

  ctx, w = modesRun({player = stale, second = {state = NO_GEARBOX_MODE}})
  local missingBefore = only(ctx, KEPT, "skip", "a second car that reports a gearbox behaviour only after the restore").detail
  assert(missingBefore:find("reported no gearbox behaviour before the restore", 1, true), "the skip names the missing reading: " .. missingBefore)

  ctx, w = modesRun({player = stale, betweenRounds = function(_, world)
    local other = world.newCar(11, "covet", REALISTIC_COVET)
    world.cars[11], world.player, world.bystander = other, other, other
  end, beforeSecond = function(_, world) world.bystanderCommands = #world.bystander.commands end})
  assert(w.bystanderCommands == 0, "another vehicle that took the switched car's ID between the rounds is left untouched")

  ctx, w = modesRun({player = stale, restoreDisabled = true, second = {model = "pickup", id = 12, state = REALISTIC_PICKUP, vmModel = "covet"}})
  local stranger = only(ctx, BASE, "skip", "a reading answered by the vehicle Lua of another model").detail
  assert(stranger:find("answered by a covet, not by the second car, a pickup", 1, true), "the skip names both models: " .. stranger)
  only(ctx, KEPT, "skip", "a reading that does not come from the second car")

  ctx, w = modesRun({player = stale, restoreDisabled = true, afterBaseline = function(_, world)
    local impostor = world.newCar(11, "covet", REALISTIC_COVET)
    world.cars[11], world.player = impostor, impostor
  end})
  only(ctx, BASE, "pass", "a reading before the second car is replaced")
  only(ctx, KEPT, "skip", "another vehicle that took the second car's ID after the reading")

  ctx, w = modesRun({player = stale, restoreDisabled = true, afterBaseline = function(_, world)
    world.startRound({state = REALISTIC_COVET, placingFrames = 0})
  end})
  only(ctx, KEPT, "skip", "a second car placed anew after the reading")

  ctx, w = modesRun({player = stale, restoreDisabled = true, afterBaseline = function(_, world)
    world.placements = world.placements + 1
    world.placement = world.placements
    world.player.state.controller.grb_bhv = "realistic"
  end})
  local again = only(ctx, KEPT, "skip", "the same car placed again after the reading").detail
  assert(again:find("is not the car that was read before the restore", 1, true), "the skip names the new placement: " .. again)

  ctx, w = modesRun({player = stale, stopAfterWatch = true})
  w.startRound({})
  local driveStep = w.step("#110 cars first round / drive a nondefault mode")
  ctx.started = ctx.t
  driveStep.enter(ctx)
  local polls = 0
  while w.player.state.controller.grb_bhv ~= "realistic" do
    polls = polls + 1
    assert(polls < 40 and driveStep.poll(ctx) ~= true, "the switch is sent before the step ends")
    if w.player.state.controller.grb_bhv ~= "realistic" then w.frame(ctx) end
    ctx.t = ctx.t + 0.5
  end
  assert(verdicts(ctx, DRIVEN).pass == 0, "the interruption comes before the switch is observed")
  w.suite.cleanup(ctx)
  assert(w.player.state.controller.grb_bhv == "arcade", "a run interrupted between the switch and its capture puts the car back")
  noFails(ctx, "interrupted switch")

  ctx, w = modesRun({player = stale, stopAfterWatch = true})
  w.startRound({throwOnce = true})
  drive(w.step("#110 cars first round / drive a nondefault mode"), ctx, w.frame)
  assert(#ctx.fails == 1 and ctx.fails[1]:find("refused the command", 1, true) and w.player.state.controller.grb_bhv == "realistic",
    "the switch reaches the car although the engine call raises")
  w.suite.cleanup(ctx)
  assert(w.player.state.controller.grb_bhv == "arcade", "the undo is recorded before the switch is sent, so a failing send is still undone")

  ctx, w = modesRun({player = stale, stopAfterDrive = true})
  local switched = w.player
  local bystander = w.newCar(99, "pickup", REALISTIC_PICKUP)
  w.cars[99], w.player = bystander, bystander
  w.suite.cleanup(ctx)
  assert(switched.state.controller.grb_bhv == "arcade", "the car this check switched is put back although the player sits in another car")
  assert(bystander.state.controller.grb_bhv == "realistic" and #bystander.commands == 0, "an unrelated seated car is left untouched")

  ctx, w = modesRun({player = stale, stopAfterDrive = true})
  local impostor = w.newCar(11, "covet", REALISTIC_COVET)
  w.cars[11], w.player = impostor, impostor
  w.suite.cleanup(ctx)
  assert(impostor.state.controller.grb_bhv == "realistic" and #impostor.commands == 0, "another vehicle that took the switched car's ID is left untouched")

  ctx, w = modesRun({player = stale, stopAfterDrive = true})
  local sent = #w.player.commands
  w.placement = w.placement + 100
  w.suite.cleanup(ctx)
  assert(w.player.state.controller.grb_bhv == "realistic" and #w.player.commands == sent,
    "the same car under a later placement this check never saw is left to the manager")
  w.player:queueLuaCommand(carModes.capture(w.placement))
  assert(w.touched[FILE] == 1, "cleanup lets captures from the unobserved later placement reach the normal file")

  ctx, w = modesRun({player = stale, stopAfterDrive = true})
  w.endRound()
  w.startRound({id = 13, state = REALISTIC_COVET, placingFrames = 0})
  w.player:queueLuaCommand(carModes.capture(w.placement))
  w.suite.cleanup(ctx)
  assert(w.player.state.controller.grb_bhv == "realistic", "a capture alone cannot establish what to undo on a new car")

  ctx, w = modesRun({player = stale, second = {id = 13}, afterBaseline = function(c, world)
    assert(world.player.state.controller.grb_bhv == "realistic", "the manager applied the test file to the second car")
    world.suite.cleanup(c)
    assert(world.player.state.controller.grb_bhv == "arcade", "interrupted cleanup restores the second car's measured original mode")
  end})

  ctx, w = modesRun({player = stale, second = {id = 13}, onFrame = function(c, world)
    if world.round ~= 2 or world.placingLeft ~= 1 then return end
    world.restore()
    world.placingLeft = nil
    assert(world.player.state.controller.grb_bhv == "realistic", "the restore reached the car between baseline polls")
    world.suite.cleanup(c)
    assert(world.player.state.controller.grb_bhv == "arcade", "cleanup uses the last answered pre-restore reading during an interruption")
  end})

  ctx, w = modesRun({player = stale, betweenRounds = function(_, world)
    local other = world.newCar(99, "pickup", REALISTIC_PICKUP)
    world.switched, world.bystander = world.player, other
    world.cars[99], world.player = other, other
  end, beforeSecond = function(_, world)
    world.switchedBefore, world.bystanderCommands = world.switched.state.controller.grb_bhv, #world.bystander.commands
  end})
  assert(w.switchedBefore == "arcade", "the car this check switched is put back before the second round although the player sits elsewhere")
  assert(w.bystanderCommands == 0 and w.bystander.state.controller.grb_bhv == "realistic", "an unrelated seated car is left untouched before the second round")
  only(ctx, KEPT, "pass", "a restore after the player changed seats between the rounds")

  local FOCUSED = "cnr_vehicle_modes"
  ctx, w = modesRun({player = stale, suite = FOCUSED, first = {ignore = {grb_bhv = true}}, onFrame = function(_, world)
    if world.round ~= 1 then return end
    for _, command in ipairs(world.player.commands) do
      if command:find("controller.setState", 1, true) then
        world.startRound({state = REALISTIC_COVET, ignore = {grb_bhv = true}, placingFrames = 0})
        return
      end
    end
  end})
  only(ctx, DRIVEN, "skip", "a different placement already at the target after the first car ignored the switch")
  only(ctx, REQUIRED, "fail", "a restore without a switch observed on the commanded car")

  ctx, w = modesRun({player = stale, suite = FOCUSED})
  noFails(ctx, "the focused modes suite")
  only(ctx, DRIVEN, "pass", "the focused suite's switch")
  only(ctx, SAVED, "pass", "the focused suite's save")
  only(ctx, BASE, "pass", "the focused suite's reading before the restore")
  only(ctx, KEPT, "pass", "the focused suite's restore")
  local observed = only(ctx, REQUIRED, "pass", "the focused suite's required observations").detail
  assert(observed:find("first car 11 (covet), placement 1: grb_bhv arcade switched to realistic, saved as realistic", 1, true),
    "the required check reports the first car's actual modes: " .. observed)
  assert(observed:find("second car 11 (covet), placement 2: arcade in 2 readings before the restore, realistic after it", 1, true),
    "the required check reports the second car's actual modes: " .. observed)
  assert(w.round == 2 and w.restores == 1, "the focused suite runs two practices and one restore")
  untouched(w, stale, "the focused modes suite")

  ctx, w = modesRun({player = stale, suite = FOCUSED, second = {model = "pickup", id = 12, state = PICKUP}})
  observed = only(ctx, REQUIRED, "pass", "the focused suite with another second model").detail
  assert(observed:find("second car 12 (pickup), placement 2: arcade in 2 readings before the restore, realistic after it", 1, true),
    "the required check reports the other model: " .. observed)

  ctx, w = modesRun({player = stale, suite = FOCUSED, restoreDisabled = true})
  only(ctx, KEPT, "fail", "the focused suite with the restore disabled")
  observed = only(ctx, REQUIRED, "fail", "required observations with the restore disabled").detail
  assert(observed:find("not observed in this run: the restored mode on the second car", 1, true), "the failure names what is missing: " .. observed)
  untouched(w, stale, "the focused suite with the restore disabled")

  ctx, w = modesRun({player = stale, suite = FOCUSED, restoreDisabled = true, second = {model = "pickup", id = 12, state = REALISTIC_PICKUP}})
  only(ctx, KEPT, "skip", "the focused suite with a second model already at the switched behaviour")
  only(ctx, REQUIRED, "fail", "a skipped restore check in the focused suite")
  assert(w.player.state.controller.grb_bhv == "realistic",
    "cleanup preserves the second car's own realistic gearbox when the restore was disabled")

  ctx, w = modesRun({player = stale, suite = FOCUSED, first = {state = NO_GEARBOX_MODE}, second = {state = NO_GEARBOX_MODE}})
  observed = only(ctx, REQUIRED, "fail", "the focused suite on cars without a gearbox behaviour").detail
  assert(observed:find("the switch on the first car", 1, true), "the failure names the missing switch: " .. observed)

  for _, doctored in ipairs({
    function(e) e.baseline.mode = "realistic" end,
    function(e) e.restored.mode = "arcade" end,
    function(e) e.saved.mode = "arcade" end,
    function(e) e.saved.placement = 9 end,
    function(e) e.saved.id = 12 end,
    function(e) e.baseline.placement = 1 end,
    function(e) e.baseline.id = 12 end,
    function(e) e.restored.placement, e.baseline.placement = 1, 1 end,
    function(e) e.driven.value = "arcade" e.saved.mode = "arcade" e.restored.mode = "arcade" e.baseline.mode = "realistic" end,
  }) do
    ctx, w = modesRun({player = stale, suite = FOCUSED, before = {["#110 vehicle modes second round / required mode observations"] = function(c)
      doctored(c.state.modeEvidence)
    end}})
    only(ctx, REQUIRED, "fail", "required observations that contradict each other")
  end

  ctx, w = modesRun({player = stale, suite = FOCUSED, second = {placingFrames = 0}})
  observed = only(ctx, REQUIRED, "fail", "the focused suite without a reading before the restore").detail
  assert(observed:find("the second car's own behaviour before the restore", 1, true), "the failure names the missing reading: " .. observed)
  end)()

  local newer = modesFile({covet = SWITCHED, van = {controller = {escConfigKey = "sport"}}}, SWITCHED)

  ctx, w = modesRun({player = nil, legacy = stale})
  assert(w.afterWatch.player == stale and w.afterWatch.legacy == nil and hasNote(ctx, LEGACY),
    "a backup copy set aside by an interrupted earlier run is put back when no modes file exists")
  only(ctx, KEPT, "pass", "the check after putting a backup copy back")
  assert(w.files[FILE] == stale and w.touched[FILE] == 1 and w.files[LEGACY] == nil, "the restored file is written once and then left alone")

  ctx, w = modesRun({player = stale, legacy = stale})
  assert(w.afterWatch.legacy == nil and w.files[FILE] == stale and w.touched[FILE] == nil,
    "a backup copy identical to the modes file is removed without touching the file")

  ctx, w = modesRun({player = newer, legacy = stale})
  assert(w.files[FILE] == newer and w.touched[FILE] == nil and w.files[LEGACY] == stale and w.touched[LEGACY] == nil,
    "newer player modes and a differing backup copy are both kept untouched")
  assert(hasNote(ctx, LEGACY) and hasNote(ctx, FILE), "the note names both files to compare by hand")
  only(ctx, SAVED, "pass", "the check with both legacy files kept")
  only(ctx, KEPT, "pass", "the check with both legacy files kept")
  noFails(ctx, "a kept conflict")

  ctx, w = modesRun({player = nil, legacy = stale, refuseWrite = {[FILE] = true}})
  assert(w.files[LEGACY] == stale and w.touched[LEGACY] == nil and w.files[FILE] == nil and hasNote(ctx, LEGACY),
    "a refused write keeps the only backup copy")

  ctx, w = modesRun({player = nil, legacy = stale, refuseWrite = {[FILE] = function(text) return text:sub(1, #text - 1) end}})
  assert(w.files[LEGACY] == stale and w.touched[LEGACY] == nil and hasNote(ctx, LEGACY),
    "a write that does not read back completely keeps the backup copy")

  ctx, w = modesRun({player = newer, legacy = stale, unreadable = {[LEGACY] = true}})
  assert(w.files[LEGACY] == stale and w.files[FILE] == newer and w.touched[FILE] == nil and w.touched[LEGACY] == nil,
    "an unreadable backup copy and the modes file are both kept")

  ctx, w = modesRun({player = newer, legacy = stale, unreadable = {[FILE] = true}})
  assert(w.files[LEGACY] == stale and w.files[FILE] == newer and w.touched[FILE] == nil and w.touched[LEGACY] == nil,
    "a backup copy is kept next to a modes file that cannot be read")

  ctx, w = modesRun({player = stale, legacy = stale, stuck = {[LEGACY] = true}})
  assert(w.files[LEGACY] == stale and w.files[FILE] == stale and w.touched[FILE] == nil and hasNote(ctx, LEGACY),
    "a backup copy that cannot be removed is reported and nothing else changes")
  only(ctx, KEPT, "pass", "the check with a backup copy that cannot be removed")
end

local function checkLateJoinSuite()
  local roundCar, playerId = nil, 7
  local roundCarError
  local trafficStub = {roundCar = function(pid)
    assert(pid == tostring(playerId), "own server id")
    if roundCarError then error(roundCarError) end
    return roundCar
  end}
  local ljEnv = setmetatable({MPConfig = {getNickname = function() return "Runner" end, getPlayerServerID = function() return playerId end},
    worldReadyState = 2, core_gamestate = {loading = function() return false end},
    arcade = {traffic = trafficStub}},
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
    c.request = function() return 1 end
    c.requestState = function() return {state = "done"} end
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
end
checkLateJoinSuite()
if os.getenv("ARCADE_BASE") then dofile("tests/night_regression_runner.lua") end
print("playtest suite shapes and regressions passed")
