package.loaded["arcadePlaytest/suites/cnr_lib"] = nil
local lib = require("arcadePlaytest/suites/cnr_lib")

local group = "#12 night sight / "
local numeric = "Streetlight, lamps off: 160–200 m. Dark, lamps off: 120 m. Dark, lamps on: 220 m.\nDid the range shrink outside the streetlight and grow with low beam on?"
local missing = "Optional cnrCopSightProbe missing. Streetlight, lamps off: unavailable. Dark, lamps off: unavailable. Dark, lamps on: unavailable.\nPress Skip when numeric readings are unavailable."

local function sameCar(s)
  assert(be:getPlayerVehicle(0) == s.car and be:getObjectByID(s.id) == s.car, "test vehicle changed")
  return s.car
end

local function lampReading(s, write)
  local token = {}
  local reading, nextRead = nil, 0
  local car = sameCar(s)
  if write ~= nil then car:queueLuaCommand("electrics.setLightsState(" .. write .. ")") end
  s.receiveLamp = function(reply, id, value)
    if reply == tostring(token) and id == s.id and (value == 0 or value == 1 or value == 2) then
      reading = value
    end
  end
  local prefix = string.format("if cnrNightRegressionLamp then cnrNightRegressionLamp(%q, ", tostring(token))
  local query = string.format(
    "local v = electrics.values.lights_state if v == 0 or v == 1 or v == 2 then obj:queueGameEngineLua(%q .. obj:getID() .. ', ' .. tostring(v) .. ') end') end", prefix)
  return function(t)
    sameCar(s)
    if t >= nextRead then
      car:queueLuaCommand(query)
      nextRead = t + 0.15
    end
    return reading
  end
end

local function observation(car, lampState, street)
  local sight = require("copsAndRobbers/sight")
  local visibility = require("copsAndRobbers/visibility")
  local origin = car:getPosition()
  local gaze, forward = sight.lookDirection(car, false)
  local delta = forward * 20
  local range = visibility.range(400, visibility.bearing(gaze, delta), visibility.bearing(forward, delta),
    0, lampState > 0, street, 0.0004, 1)
  sight.visible(origin, origin + delta, forward, range, castRayStatic)
end

local function observeHud(s, expected)
  local token = {}
  local prompt, toast, nextRead = false, false, 0
  s.receiveHud = function(reply, p, m)
    if reply == tostring(token) then prompt, toast = p, m end
  end
  local js = [[(() => {
    const normalize = s => s.replace(/\s+/g, " ").trim()
    const matches = selector => Array.from(document.querySelectorAll(selector)).some(el =>
      el.getClientRects().length && getComputedStyle(el).visibility === "visible" &&
      normalize(el.innerText) === normalize(%s))
    const prompt = matches(".playtest .question p")
    const toast = matches(".messages-app .message-row .text-cell")
    window.bngApi.engineLua(%s + prompt + ", " + toast + ") end")
  })()]]
  local prefix = string.format("if cnrNightRegressionHud then cnrNightRegressionHud(%q, ", tostring(token))
  js = string.format(js, jsonEncode(expected), jsonEncode(prefix))
  return function(t)
    if t >= nextRead then
      be:queueJS(js)
      nextRead = t + 0.25
    end
    return prompt, toast
  end
end

local function manualSteps(helpers, mode)
  local options = {spots = {}}
  if mode == "sampling timeout" then options.sightProbeName = "cnrNightRegressionAbsentProbe" end
  local night = lib(helpers, {"night"}, options)
  local steps = {}
  for _, step in ipairs(night) do
    if step.name:sub(1, #group) == group then
      local label = step.name:sub(#group + 1)
      step.name = mode .. " / " .. label
      steps[label] = step
    end
  end
  return steps, night.cleanup
end

local function stoppedSample(helpers)
  local runner, read, last
  return {name = "stop manual fallback", description = "Stopping the runner during sampling after verifying that the vehicle's lamps are off.",
    timeout = 15, fatal = true,
    enter = function(ctx)
      local manual, cleanup = manualSteps(helpers, "stop")
      local sample = manual["sample night ranges"]
      local steps = {manual["save headlights before practice"], sample, cleanup = cleanup}
      assert(sample.active(ctx), "manual fallback inactive")
      local engine = require("arcadePlaytest/runner")
      runner = engine.new({status = function() end, toast = function() end, line = ctx.note})
      ctx.state.nested = runner
      runner:start("cnr_night", steps)
      last = ctx.t
    end,
    poll = function(ctx)
      runner:update(ctx.t - last)
      last = ctx.t
      assert(runner.running and runner.counts.fail == 0, "inner runner failed before stop")
      if runner.index == 2 then
        if not read then read = lampReading(ctx.state, 0) end
        if read(ctx.t) == 0 then
          runner:stop()
          assert(runner.stopReason == "stop" and runner.counts.fail == 0, "inner runner stop failed")
          return true
        end
      end
    end}
end

return function(helpers)
  local night = lib(helpers, {"night"})
  local required = {}
  local steps = {required = {you = required}}
  local function add(name, description, enter, poll, timeout)
    steps[#steps + 1] = {name = name, description = description, timeout = timeout, fatal = true, enter = enter, poll = poll}
  end
  local function checkLamps(name, change)
    local read
    required[#required + 1] = name
    add(name, "Waiting for high-beam readback from the seated vehicle.",
      function(ctx) read = lampReading(ctx.state, change) end,
      function(ctx)
        if read(ctx.t) == 2 then ctx.pass(name, "lights_state = 2") return true end
      end, 5)
  end

  add("check idle lobby", "Checking the server's lobby state before changing the vehicle.", function(ctx)
    assert(extensions.isExtensionLoaded("arcade") and extensions.isExtensionLoaded("copsAndRobbers"), "game extensions are not loaded")
    local function receive(lobby)
      if type(lobby) == "table" and type(lobby.active) == "boolean" then
        ctx.state.panel = {phase = (lobby.active or lobby.practice) and "running" or "idle"}
      end
    end
    ctx.listen("cnr_lobby", receive)
    local hud = require("copsAndRobbers/hud")
    local payload = hud.payload
    hud.payload = function(state, now, info)
      receive(info.lobby)
      return payload(state, now, info)
    end
    local ok, err = pcall(function() require("copsAndRobbers/hudfeed").pushNow() end)
    hud.payload = payload
    assert(ok, err)
  end, function(ctx)
    local panel = ctx.state.panel
    if not panel then return end
    assert(panel.phase == "idle", "stop the round before running the fixture")
    ctx.pass("check idle lobby", "server is idle")
    return true
  end, 15)

  local original
  add("save original vehicle lamps", "Reading the seated vehicle's original lamp state.", function(ctx)
    local s = ctx.state
    assert(not _G.cnrNightRegressionLamp and not _G.cnrNightRegressionHud, "regression reader already active")
    s.lampCallback = function(...) if s.receiveLamp then s.receiveLamp(...) end end
    s.hudCallback = function(...) if s.receiveHud then s.receiveHud(...) end end
    _G.cnrNightRegressionLamp, _G.cnrNightRegressionHud = s.lampCallback, s.hudCallback
    s.car = be:getPlayerVehicle(0)
    if not s.car or s.car:getJBeamFilename() == "unicycle" then
      if s.car then
        local pos, rot = gameplay_walk.getPosRot(0)
        assert(pos and rot, "cannot save the walking pose")
        s.walkPosition, s.walkRotation = pos, rot
      end
      s.spawned = assert(core_vehicles.spawnNewVehicle("covet", {autoEnterVehicle = true}), "fixture vehicle spawn failed")
      s.car = s.spawned
    end
    s.id = s.car:getID()
  end, function(ctx)
    local s = ctx.state
    if be:getPlayerVehicle(0) ~= s.car then return end
    if not original then original = lampReading(s) end
    s.original = original(ctx.t)
    return s.original ~= nil
  end, 15)

  local function fallback(mode, timeout)
    local manual = manualSteps(helpers, mode)
    steps[#steps + 1] = manual["save headlights before practice"]
    steps[#steps + 1] = manual["record night sight lines"]
    local sample = manual["sample night ranges"]
    local read, stage
    local changed, timedOut = false, false
    local pollSample, onTimeout = sample.poll, sample.onTimeout
    sample.timeout = 12
    sample.poll = function(ctx)
      assert(sample.active(ctx), "manual fallback inactive")
      local result = pollSample(ctx)
      if result then return result end
      if not read then read, stage = lampReading(ctx.state, 0), 0 end
      local actual = read(ctx.t)
      if actual ~= stage then return end
      if stage == 0 then
        observation(ctx.state.car, actual, 1)
        observation(ctx.state.car, actual, 0.5)
        observation(ctx.state.car, actual, 0)
        read, stage = lampReading(ctx.state, 1), 1
      else
        observation(ctx.state.car, actual, 0)
        changed = true
        if timeout then
          sample.timeout = ctx.elapsed()
        else
          arcadePlaytest.answer("pass", "three lighting conditions sampled")
          return pollSample(ctx)
        end
      end
    end
    sample.onTimeout = function(ctx)
      timedOut = true
      onTimeout(ctx)
      if not (timeout and changed) then ctx.fail(sample.name, "timed out before the three fixture conditions were observed") end
    end
    steps[#steps + 1] = sample
    if timeout then checkLamps("sampling timeout restored high beams before the range prompt") end
    local show, prompt = manual["show captured lines"], manual["night ranges"]
    local render, toast = show.enter
    show.enter = function(ctx)
      assert(changed and timedOut == timeout, "sampling did not take the expected exit")
      local send = ctx.toast
      ctx.toast = function(text, ttl)
        toast = text
        send(text, ttl)
      end
      local ok, err = pcall(render, ctx)
      ctx.toast = send
      assert(ok, err)
    end
    steps[#steps + 1] = show
    local expected = timeout and missing or numeric
    local name = timeout and "sampling timeout fallback HUD" or "completion fallback HUD"
    required[#required + 1] = name
    local pollPrompt, hud = prompt.poll
    local sawPrompt, sawToast = false, false
    prompt.timeout = 10
    prompt.fatal = true
    prompt.poll = function(ctx)
      assert(prompt.question == expected, "unexpected fallback question: " .. tostring(prompt.question))
      assert(toast == expected, "unexpected fallback toast: " .. tostring(toast))
      if not hud then hud = observeHud(ctx.state, expected) end
      sawPrompt, sawToast = hud(ctx.t)
      if sawPrompt and sawToast then
        ctx.pass(name, expected)
        arcadePlaytest.answer(timeout and "skip" or "pass", "checked the prompt and toast in the HUD")
        return pollPrompt(ctx)
      end
    end
    prompt.onTimeout = function(ctx)
      ctx.fail(name, string.format("expected HUD text observed: question=%s, message=%s", tostring(sawPrompt), tostring(sawToast)))
    end
    steps[#steps + 1] = prompt
    steps[#steps + 1] = manual["back to idle after stop"]
  end

  checkLamps("completion baseline", 2)
  fallback("completion", false)
  checkLamps("completed night round restored high beams")
  checkLamps("stop baseline", 2)
  steps[#steps + 1] = stoppedSample(helpers)
  checkLamps("stop cleanup retained high beams")
  checkLamps("sampling timeout baseline", 2)
  fallback("sampling timeout", true)

  local restore = "original vehicle lamps restored"
  required[#required + 1] = restore
  add(restore, "Restoring the pre-test lamp state and confirming it in vehicle electrics.",
    function(ctx) original = lampReading(ctx.state, ctx.state.original) end,
    function(ctx)
      if original(ctx.t) == ctx.state.original then
        ctx.state.originalRestored = true
        ctx.pass(restore, "lights_state = " .. ctx.state.original)
        return true
      end
    end, 5)

  steps.cleanup = function(ctx)
    local s = ctx.state
    if s.nested and s.nested.running then s.nested:stop() end
    night.cleanup(ctx)
    if _G.cnrNightRegressionLamp == s.lampCallback then _G.cnrNightRegressionLamp = nil end
    if _G.cnrNightRegressionHud == s.hudCallback then _G.cnrNightRegressionHud = nil end
    if s.spawned and s.walkPosition then
      local ok, restored = pcall(function()
        local seat = be:getPlayerVehicle(0)
        if seat and seat:getJBeamFilename() == "unicycle" then
          spawn.safeTeleport(seat, s.walkPosition)
          gameplay_walk.setRot(s.walkRotation * vec3(0, 1, 0), vec3(0, 0, 1), 0)
          return true
        end
        return gameplay_walk.setWalkingMode(true, s.walkPosition, s.walkRotation, true, 0)
      end)
      if not ok or not restored then ctx.fail("restore walking pose", "could not re-enter walking mode: " .. tostring(restored)) end
    end
    if s.spawned and be:getObjectByID(s.id) == s.spawned then
      s.spawned:delete()
    elseif not s.originalRestored and s.original ~= nil and be:getObjectByID(s.id) == s.car then
      s.car:queueLuaCommand("electrics.setLightsState(" .. s.original .. ")")
    end
  end
  return steps
end
