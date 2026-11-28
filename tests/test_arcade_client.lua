dofile("tests/client_trace.lua")

test("arcade loads the game and marks it manual", function()
  local env = bootClient()
  assertEq(extensions.isExtensionLoaded("arcade"), true)
  assertEq(env.manager, _G.arcade)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  assertEq(env.M, _G.copsAndRobbers)
  assertEq(table.concat(env.manualExtensions, ","), "copsAndRobbers")
  for _, name in ipairs({ "cnr_sky", "cnr_lightningPositions", "cnr_lightningClock" }) do
    assertEq(table.concat(env.handlerSources(name), ","), "arcade", name)
  end
  extensions.unload("arcade")
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
  assertEq(#env.manualExtensions, 0)
  assertEq(package.loaded["arcade/sky"], nil)
end)

test("bare module names resolve the client extensions after a cache miss", function()
  bootClient({ entry = "empty" })
  package.loaded.arcade, package.loaded.copsAndRobbers, package.loaded.cnr = nil, nil, nil
  assertEq(type(require("arcade").conditions), "table")
  assertEq(type(require("copsAndRobbers").requestReset), "function")
  local ok, err = pcall(require, "cnr")
  assertEq(ok, false)
  assert(tostring(err):find("module 'cnr' not found on its side", 1, true), err)
end)

local function recordErrors()
  local errors = {}
  _G.log = function(level, tag, message)
    if level == "E" and tag == "arcade" then errors[#errors + 1] = message end
  end
  return errors
end

test("a sky with no hooks is not applied", function()
  clientTraceRun({ steps = function(env, lines)
    env.manager.conditions.clearGameHooks()
    local before, errors = #lines, recordErrors()
    env.fire("cnr_sky", { weather = "snow" })
    assertEq(#lines, before)
    assertEq(#errors, 1)
  end })
end)

test("a sky whose gate throws is not applied and is logged", function()
  clientTraceRun({ steps = function(env, lines)
    local called = false
    env.manager.conditions.setGameHooks({
      gate = function() error("gate failure") end,
      onSky = function() called = true end,
    })
    local before, errors = #lines, recordErrors()
    env.fire("cnr_sky", { weather = "snow" })
    assertEq(#lines, before)
    assertEq(called, false)
    assertEq(#errors, 1)
    assert(errors[1]:find("gate failure", 1, true))
  end })
end)

test("a sky requires the boolean true from the game gate", function()
  clientTraceRun({ steps = function(env, lines)
    local calls = 0
    local before = #lines
    for _, result in ipairs({ false, 1 }) do
      env.manager.conditions.setGameHooks({
        gate = function() return result end,
        onSky = function() calls = calls + 1 end,
      })
      env.fire("cnr_sky", { weather = "snow" })
    end
    assertEq(calls, 0)
    assertEq(#lines, before)
  end })
end)

test("after a setup with no sky a new sky is applied and the listener gets the payload", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "prep" })
  env.fire("cnr_sky", { weather = "snow" })
  assertEq(env.manager.conditions.weather(), "snow")
  assertEq(require("copsAndRobbers/traffic").weather(), "snow")
  env.tick(0.2)
  assert(env.hud().center.car:find("Snow", 1, true))
end)

test("a listener receives decoded sky after apply and its error is logged", function()
  local env = bootClient()
  local conditions = env.manager.conditions
  local observed, weather = nil, nil
  conditions.setGameHooks({
    gate = function() return true end,
    onSky = function(decoded)
      observed, weather = decoded.weather, conditions.weather()
      error("listener failure")
    end,
  })
  _G.jsonDecode = function(data)
    assertEq(data, "encoded snow")
    return { weather = "snow" }
  end
  local errors = recordErrors()
  env.fire("cnr_sky", "encoded snow")
  assertEq(observed, "snow")
  assertEq(weather, "snow")
  assertEq(#errors, 1)
  assert(errors[1]:find("listener failure", 1, true))
end)

local function assertIdleReset(conditions, lines)
  local find, lookups, before = scenetree.findObject, 0, #lines
  scenetree.findObject = function(...)
    lookups = lookups + 1
    return find(...)
  end
  conditions.reset()
  scenetree.findObject = find
  assertEq(lookups, 0)
  assertEq(#lines, before)
end

test("reset does nothing when nothing is applied", function()
  clientTraceRun({ steps = function(env, lines)
    local c = env.manager.conditions
    assertIdleReset(c, lines)
    c.apply(nil, true)
    assertIdleReset(c, lines)
    c.apply({ time = "night" }, true)
    local writes = #env.sky.setStates
    c.reset()
    assertEq(#env.sky.setStates, writes + 1)
    assertEq(env.sky.state.time, 0.1)
    assertIdleReset(c, lines)
  end })
end)

test("reset finishes a pending sky restore and skips a finished restore", function()
  clientTraceRun({ steps = function(env, lines)
    local c = env.manager.conditions
    for _, seconds in ipairs({ 1, 4 }) do
      env.sky.locked = true
      c.apply({ time = "night" }, true)
      c.restore(false)
      c.update(seconds)
      if seconds == 1 then
        local writes = #env.sky.setStates
        c.reset()
        assertEq(#env.sky.setStates, writes + 1)
      end
      assertIdleReset(c, lines)
      assertEq(env.sky.state.time, 0.1)
      assertEq(env.sky.locked, true)
    end
  end })
end)

test("reset deletes live lightning before restoring the saved sky", function()
  clientTraceRun({ steps = function(env, lines)
    local c = env.manager.conditions
    c.apply({
      weather = "thunderstorm", lightningSeed = 55, lightningMinSeconds = 5, lightningMaxSeconds = 5,
      lightningPositions = { { id = 1198924488, at = 5, x = 343, y = 0, z = 0 } },
    }, true)
    c.startClock(0)
    c.update(5.01)
    c.lightningStep(true)
    assert(env.sky.objects.cnr_lightning_flash)
    local before = #lines
    c.reset()
    local deleted, restored
    for i = before + 1, #lines do
      if lines[i] == 'call "cnr_lightning_flash" "delete"' then deleted = i end
      if lines[i]:find("core_environment.setState ", 1, true) then restored = i end
    end
    assert(deleted and restored and deleted < restored, "expected flash deletion before the environment write")
    assertIdleReset(c, lines)
  end })
end)
