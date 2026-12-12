dofile("tests/client_trace.lua")
dofile("tests/server_boot.lua")

test("station discovery echoes the request id and works with an older server", function()
  local env = bootClient()
  _G.freeroam_facilities = { getFacilitiesByType = function() return {} end }
  _G.freeroam_gasStations = {}
  for _, id in ipairs({ "request-for-this-map", false }) do
    env.fire("cnr_requestStations", { map = "west_coast_usa", requestId = id or nil })
    local reply = env.sent[#env.sent]
    assertEq(reply.ev, "cnr_stations")
    assertEq(reply.data.requestId, id or nil)
    assertEq(reply.data.map, "west_coast_usa")
  end
end)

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
  assertEq(type(require("copsAndRobbers").onUpdate), "function")
  local ok, err = pcall(require, "cnr")
  assertEq(ok, false)
  assert(tostring(err):find("module 'cnr' not found on its side", 1, true), err)
end)

local function recordErrors(tag)
  local errors = {}
  _G.log = function(level, source, message)
    if level == "E" and source == (tag or "arcade") then errors[#errors + 1] = message end
  end
  return errors
end

test("arcade.ui with no game attached does nothing", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts })
  arcade.game.detach()
  local layoutCalls = 0
  for name in pairs(layouts.api) do
    layouts.api[name] = function() layoutCalls = layoutCalls + 1 end
  end
  env.written, env.triggers, env.sent = {}, {}, {}
  assertEq(type(arcade.ui), "function")
  arcade.ui({ action = "help", open = false })
  arcade.ui({ action = "toggleApp", name = "panel" })
  arcade.ui({ action = "apply" })
  assertEq(next(env.written), nil)
  assertEq(layoutCalls, 0)
  assertEq(#env.triggers, 0)
  assertEq(#env.sent, 0)
end)

local function settingsListEvents(env)
  local lists = {}
  for _, event in ipairs(env.triggers) do
    if event.name == "ArcadeSettingsList" then lists[#lists + 1] = event end
  end
  return lists
end

test("settings list answers a request", function()
  local env = bootClient()
  env.manager.ui({ action = "settingsList" })
  local lists = settingsListEvents(env)
  assertEq(#lists, 1)
  assertEq(#lists[1].data.groups, 9)
  assertEq(lists[1].data.own.carMode, true)
end)

test("settings list before attach sends nothing", function()
  local env = bootClient({ beforeLoad = function()
    require("arcade").ui({ action = "settingsList" })
  end })
  assertEq(#settingsListEvents(env), 0)
end)

test("attach and unload send no list", function()
  local env = bootClient()
  assertEq(#settingsListEvents(env), 0, "attach")
  extensions.unload("arcade")
  assertEq(#settingsListEvents(env), 0, "unload")
  env = bootClient()
  env.manager.game.detach()
  assertEq(#settingsListEvents(env), 0, "detach")
end)

test("a game without settingsDisplay gets no answer", function()
  local env = bootClient()
  local calls = 0
  local hooks = { ui = function() calls = calls + 1 end }
  env.manager.game.attach(hooks)
  env.manager.ui({ action = "settingsList" })
  assertEq(#settingsListEvents(env), 0, "missing hook")
  hooks.settingsDisplay = function() return false end
  env.manager.ui({ action = "settingsList" })
  assertEq(#settingsListEvents(env), 0, "non-table result")
  assertEq(calls, 0, "settingsList must not reach the game UI hook")
end)

test("prefs rows equal the committed fixture", function()
  local env = bootClient()
  local file = assert(io.open("tests/fixtures/prefs_rows_4a.json", "r"))
  local expected = decodeJson(assert(file:read("*a")))
  file:close()
  env.manager.ui({ action = "prefsList" })
  local actual = env.lastTrigger("ArcadePrefsList")
  assertEq(type(actual), "table", "prefsList answer")
  assertEq(serverBoot.encode(actual, true), serverBoot.encode(expected, true))
end)

test("a throwing settings list build logs the error and sends no list", function()
  local env = bootClient()
  local errors = recordErrors()
  env.manager.game.attach({ settingsDisplay = function() return { LAYOUT = { { title = "x" } } } end })
  local ok, err = pcall(env.manager.ui, { action = "settingsList" })
  assert(ok, err)
  assertEq(#settingsListEvents(env), 0)
  assertEq(#errors, 1)
  assert(errors[1]:find("settingsList build failed:", 1, true))
end)

test("a throwing prefs list build logs the error and sends no list", function()
  local env = bootClient()
  local errors = recordErrors()
  local prefs = require("arcade/prefs")
  local rows = prefs.rows
  prefs.rows = function() error("injected prefs failure", 0) end
  local ok, err = pcall(env.manager.ui, { action = "prefsList" })
  prefs.rows = rows
  assert(ok, err)
  assertEq(env.lastTrigger("ArcadePrefsList"), nil)
  assertEq(#errors, 1)
  assertEq(errors[1], "prefsList build failed: injected prefs failure")
end)

test("labelled prefs without numeric order follow ordered rows by key", function()
  bootClient()
  local prefs = require("arcade/prefs")
  prefs.declare({
    alpha = { default = false, label = "Alpha", order = "1" },
    last = { default = true, label = "Last" },
    ordered = { default = false, label = "Ordered", order = 50 },
  })
  local keys = {}
  for i, row in ipairs(prefs.rows()) do keys[i] = row.key end
  assertEq(table.concat(keys, ","), "headlights,lightning,ordered,alpha,last")
end)

test("hudHidden is not a prefs row", function()
  bootClient()
  local prefs = require("arcade/prefs")
  assertEq(prefs.values().hudHidden, false)
  assertEq(type(prefs.rows), "function", "prefs row builder")
  local rows = prefs.rows()
  assertEq(#rows, 8)
  for _, row in ipairs(rows) do assert(row.key ~= "hudHidden") end
end)

test("prefsList answers only when asked", function()
  local env = bootClient({ beforeLoad = function()
    require("arcade").ui({ action = "prefsList" })
  end })
  assertEq(env.lastTrigger("ArcadePrefsList"), nil, "request before attach and attach")
  local actions = {}
  env.manager.game.attach({ ui = function(msg) actions[#actions + 1] = msg.action end })
  env.manager.ui({ action = "hello" })
  assertEq(env.lastTrigger("ArcadePrefsList"), nil, "other action")
  env.manager.ui({ action = "prefsList" })
  local replies = 0
  for _, event in ipairs(env.triggers) do
    if event.name == "ArcadePrefsList" then replies = replies + 1 end
  end
  assertEq(replies, 1)
  assertEq(table.concat(actions, ","), "hello", "actions passed to the game")
  env.triggers = {}
  env.manager.game.detach()
  env.manager.ui({ action = "prefsList" })
  assertEq(env.lastTrigger("ArcadePrefsList"), nil, "detach and request after detach")
  env = bootClient()
  extensions.unload("arcade")
  assertEq(env.lastTrigger("ArcadePrefsList"), nil, "unload")
end)

test("a throwing ui hook is logged and nothing else runs", function()
  local env = bootClient()
  local errors = recordErrors()
  local msg = { action = "apply" }
  local calls = 0
  arcade.game.attach({
    ui = function(received, changed)
      calls = calls + 1
      assertEq(received, msg)
      assertEq(changed, false)
      error("injected ui failure", 0)
    end,
  })
  env.written, env.triggers, env.sent = {}, {}, {}
  assertEq(type(arcade.ui), "function")
  arcade.ui("apply")
  assertEq(calls, 0)
  arcade.ui(msg)
  assertEq(calls, 1)
  assertEq(#errors, 1)
  assertEq(errors[1], "ui hook failed: injected ui failure")
  assertEq(next(env.written), nil)
  assertEq(next(env.lastTrigger("CnRHud")) ~= nil, true)
  assertEq(env.lastTrigger("CnRHud").center, nil)
  arcade.ui(msg)
  assertEq(calls, 1)
  assert(env.lastSent("cnr_clientFault"))
end)

test("the apps call arcade.ui", function()
  local files = assert(io.popen("find client/ui -type f"))
  local legacy
  for path in files:lines() do
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    if source:find("copsAndRobbers.ui", 1, true) then legacy = legacy or path end
  end
  assert(files:close())
  assertEq(legacy, nil, "legacy UI bridge")
end)

test("call reports detached, missing and error reasons", function()
  local env = bootClient()
  local game = require("arcade/game")
  local errors = recordErrors()
  local function expectFailure(reason)
    local ok, result, why = game.call("active")
    assertEq(ok, false)
    assertEq(result, nil)
    assertEq(why, reason)
  end
  env.manager.game.detach()
  expectFailure("detached")
  env.manager.game.attach({})
  expectFailure("missing")
  assertEq(#errors, 0)
  for _, err in ipairs({ "gate failure", {} }) do
    env, game = bootClient(), require("arcade/game")
    errors = recordErrors()
    env.manager.game.attach({ active = function() error(err, 0) end })
    expectFailure("error")
    expectFailure("quarantined")
    assertEq(errors[1], "active hook failed: " .. tostring(err))
    assertEq(#errors, 1)
  end
end)

test("call distinguishes false from unavailable", function()
  local env = bootClient()
  local game = require("arcade/game")
  env.manager.game.attach({ active = function() return false end })
  local ok, result, reason = game.call("active")
  assertEq(ok, true)
  assertEq(result, false)
  assertEq(reason, nil)
end)

test("call contains a throwing error formatter", function()
  local env = bootClient()
  local game = require("arcade/game")
  local err = setmetatable({}, { __tostring = function() error("formatter failed") end })
  env.manager.game.attach({ active = function() error(err, 0) end })
  local errors = recordErrors()
  local ok, result, reason = game.call("active")
  assertEq(ok, false)
  assertEq(result, nil)
  assertEq(reason, "error")
  assertEq(#errors, 1)
  assertEq(errors[1], "active hook failed: (error object could not be converted)")
end)

test("cnr_sky applies when spectating", function()
  local env = bootClient()
  env.manager.game.attach({
    active = function() return false end,
    spectating = function() return true end,
  })
  local errors = recordErrors()
  env.fire("cnr_sky", { weather = "snow" })
  assertEq(env.manager.conditions.weather(), "snow")
  assertEq(#errors, 0)
end)

test("attach resets conditions before storing hooks", function()
  local env = bootClient()
  local game = require("arcade/game")
  local conditions = env.manager.conditions
  local observed
  env.manager.game.attach({ active = function() return "old" end })
  conditions.apply({ weather = "snow" }, true)
  local restore = conditions.restore
  conditions.restore = function(...)
    local _, result = game.call("active")
    observed = result
    return restore(...)
  end
  env.manager.game.attach({ active = function() return "new" end })
  assertEq(observed, "old")
  assertEq(conditions.weather(), nil)
  local _, result = game.call("active")
  assertEq(result, "new")
end)

test("attach resets the clock", function()
  local env = bootClient()
  local clock = require("arcade/clock")
  assertEq(clock.now(), 0)
  env.tick(1)
  assertNear(clock.now(), 1, 0.00001)
  env.manager.game.setClock(500)
  assertEq(clock.now(), 500)
  env.manager.game.attach({})
  assertEq(clock.now(), 0)
end)

test("a sky with no hooks is not applied", function()
  clientTraceRun({ steps = function(env, lines)
    env.manager.game.detach()
    local before, errors = #lines, recordErrors()
    env.fire("cnr_sky", { weather = "snow" })
    assertEq(#lines, before)
    assertEq(#errors, 1)
  end })
end)

test("a sky whose gate throws is not applied and is logged", function()
  clientTraceRun({ steps = function(env, lines)
    local called = false
    env.manager.game.attach({
      active = function() error("gate failure") end,
      onSky = function() called = true end,
    })
    local errors = recordErrors()
    env.fire("cnr_sky", { weather = "snow" })
    assertEq(env.manager.conditions.weather(), nil)
    assertEq(called, false)
    assertEq(#errors, 1)
    assert(errors[1]:find("gate failure", 1, true))
  end })
end)

test("a sky requires the boolean true from the game gate", function()
  clientTraceRun({ steps = function(env, lines)
    local calls = 0
    local before, errors = #lines, recordErrors()
    for _, fixture in ipairs({ { "active", false }, { "active", 1 }, { "spectating", 1 } }) do
      env.manager.game.attach({
        [fixture[1]] = function() return fixture[2] end,
        onSky = function() calls = calls + 1 end,
      })
      env.fire("cnr_sky", { weather = "snow" })
    end
    assertEq(calls, 0)
    assertEq(#lines, before)
    assertEq(#errors, 0)
  end })
end)

test("after a setup with no sky a new sky is applied and the listener gets the payload", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "prep" })
  env.fire("cnr_sky", { weather = "snow" })
  assertEq(env.manager.conditions.weather(), "snow")
  assertEq(require("arcade/traffic").weather(), "snow")
  env.tick(0.2)
  assert(env.hud().center.car:find("Snow", 1, true))
end)

test("a throwing onSky restores the sky and logs the error", function()
  local env = bootClient()
  local conditions = env.manager.conditions
  local observed, weather = nil, nil
  env.manager.game.attach({
    active = function() return true end,
    onSky = function(decoded)
      observed, weather = decoded.weather, conditions.weather()
      error("listener failure")
    end,
  })
  _G.jsonDecode = function(data)
    if data == "encoded snow" then return { weather = "snow" } end
    return data
  end
  local errors = recordErrors()
  env.fire("cnr_sky", "encoded snow")
  assertEq(observed, "snow")
  assertEq(weather, "snow")
  assertEq(conditions.weather(), nil)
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
    c.lightningStep()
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

local gameEvents = {
  "cnr_planStart", "cnr_pickVehicle", "cnr_roundSetup", "cnr_spectate",
  "cnr_release", "cnr_heli", "cnr_countdown", "cnr_runnerGo", "cnr_paint", "cnr_penalty", "cnr_setupAI",
  "cnr_runnerShown", "cnr_notice", "cnr_top", "cnr_autoNext",
  "cnr_mode", "cnr_rules", "cnr_lobby", "cnr_myColor", "cnr_sitOut", "cnr_lastSeen", "cnr_nearestCop",
  "cnr_spotted", "cnr_requestSetup", "cnr_rebuild", "cnr_applied", "cnr_queued", "cnr_penaltyEnd",
  "cnr_state", "cnr_roundEnd", "cnr_requestStations", "cnr_boardState", "cnr_panelState", "cnr_stationList",
  "cnr_panelReply",
}
local managerEvents = { "cnr_sky", "cnr_lightningPositions", "cnr_lightningClock", "cnr_trafficStart", "cnr_roundCars", "cnr_parkBystanderCars" }

local function assertHandlers(env, count, checkSources)
  for source, events in pairs({ copsAndRobbers = gameEvents, arcade = managerEvents }) do
    for _, event in ipairs(events) do
      assertEq(env.handlerCount(event), count, event)
      if checkSources then assertEq(table.concat(env.handlerSources(event), ","), source, event) end
    end
  end
end

local function unloadManager()
  extensions.unload("arcade")
  assertEq(extensions.isExtensionLoaded("arcade"), false)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
end

local function setupRound(env, sky)
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running", sky = sky })
end

local function failCleanup()
  error("injected cleanup failure")
end

local function countResets(env, name)
  local count = 0
  for _, event in ipairs(env.triggers) do
    if event.name == name and next(event.data) == nil then count = count + 1 end
  end
  return count
end

test("after the manager unloads no game handler answers", function()
  local env = bootClient()
  unloadManager()
  assertHandlers(env, 0)
end)

test("batch unload tears down the game once when its hook runs before the manager", function()
  local env = bootClient()
  env.M.onExtensionUnloaded()
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  unloadManager()
  assertEq(countResets(env, "CnRPanel"), 1)
  assertEq(countResets(env, "CnRBoard"), 1)
end)

test("loading the game again enables teardown for its next unload", function()
  local env = bootClient()
  extensions.unload("copsAndRobbers")
  assertEq(countResets(env, "CnRPanel"), 1)
  env.extensionFiles.copsAndRobbers = function() return env.M end
  extensions.load("copsAndRobbers")
  extensions.unload("copsAndRobbers")
  assertEq(countResets(env, "CnRPanel"), 2)
  assertEq(countResets(env, "CnRBoard"), 2)
end)

test("an outside unload of the game leaves the sky untouched", function()
  clientTraceRun({ entry = "empty", steps = function(env, lines)
    local manager = require("arcade")
    local conditions = manager.conditions
    local attach, calls = manager.game.attach, 0
    manager.game.attach = function(hooks)
      local active = hooks.active
      hooks.active = function()
        calls = calls + 1
        return active()
      end
      attach(hooks)
    end
    extensions.load("arcade")
    setupRound(env)
    env.fire("cnr_sky", { weather = "rain" })
    assertEq(calls, 1)
    assertEq(conditions.weather(), "rain")
    manager.tags.unload = failCleanup
    extensions.unload("copsAndRobbers")
    assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
    local before = #lines
    calls = 0
    assertEq(env.dispatch("cnr_sky", { weather = "snow" }), 1)
    assertEq(calls, 0)
    assertEq(#env.dispatchErrors, 0)
    assertEq(#lines, before)
  end })
end)

test("the game's own unload calls unloaded", function()
  local env = bootClient()
  local game = require("arcade/game")
  local conditions = env.manager.conditions
  setupRound(env, { weather = "rain" })
  assertEq(game.attached(), true)
  assertEq(conditions.weather(), "rain")
  require("copsAndRobbers/ai").removeCars = failCleanup
  extensions.unload("copsAndRobbers")
  assertEq(game.attached(), false)
  assertEq(conditions.weather(), nil)
  assertEq(env.sky.objects.cnr_precipitation, nil)
end)

local function firstProbe(env)
  local before = #env.sent
  setupRound(env, { weather = "thunderstorm", lightningSeed = 55, lightningMinSeconds = 5,
    lightningMaxSeconds = 5, lightningClockSync = true })
  env.tick(0.1)
  for i = before + 1, #env.sent do
    if env.sent[i].ev == "cnr_lightningClock" then return env.sent[i].data.id end
  end
  error("missing strike-clock request")
end

test("a reloaded game is fresh and has one handler per event", function()
  local env = bootClient()
  assertEq(firstProbe(env), 1)
  local oldHudfeed = require("copsAndRobbers/hudfeed")
  env.manager.tags.unload = failCleanup
  unloadManager()
  extensions.load("arcade")
  assertHandlers(env, 1, true)
  assert(_G.copsAndRobbers and _G.copsAndRobbers ~= env.M)
  assert(require("copsAndRobbers/hudfeed") ~= oldHudfeed)
  assertEq(firstProbe(env), 1)
end)

test("a stale game is unloaded before a fresh load", function()
  local env = bootClient()
  local unload = extensions.unload
  local gameUnload, unloadCalls = env.M.onExtensionUnloaded, 0
  env.M.onExtensionUnloaded = function()
    unloadCalls = unloadCalls + 1
    gameUnload()
  end
  extensions.unload = function(name)
    if name == "copsAndRobbers" then error("engine unload failed") end
    unload(name)
  end
  extensions.unload("arcade")
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  assertEq(unloadCalls, 0)
  assertEq(countResets(env, "CnRBoard"), 0)
  extensions.unload = unload
  extensions.load("arcade")
  assertEq(unloadCalls, 1)
  assertEq(countResets(env, "CnRPanel"), 1)
  assertEq(countResets(env, "CnRBoard"), 1)
  assert(extensions.isExtensionLoaded("copsAndRobbers"))
  assert(_G.copsAndRobbers ~= env.M)
  assertHandlers(env, 1, true)
end)

local function assertStaleUnloadRefused(refuse)
  local env = bootClient()
  local unload = extensions.unload
  extensions.unload = function(name)
    if name == "copsAndRobbers" then return refuse() end
    unload(name)
  end
  extensions.unload("arcade")
  assertEq(_G.copsAndRobbers, env.M)
  local load, attempts = extensions.load, 0
  extensions.load = function(name)
    if name == "copsAndRobbers" then attempts = attempts + 1 end
    load(name)
  end
  local errors = recordErrors()
  extensions.load("arcade")
  assertEq(#errors, 1)
  assert(errors[1]:find("game extension is still loaded after unload", 1, true))
  assertEq(attempts, 0)
  assertEq(#env.manualExtensions, 0)
  assertEq(require("arcade/game").attached(), false)
  for _, name in ipairs(managerEvents) do assertEq(env.handlerCount(name), 0, name) end
  extensions.unload = unload
  return errors[1], env
end

test("reload leaves a stale game in auto mode when the engine refuses to unload it", function()
  assertEq(assertStaleUnloadRefused(function() end), "game extension is still loaded after unload")
end)

test("an ordinary manager load after refused startup receives sky updates exactly once", function()
  local _, env = assertStaleUnloadRefused(function() end)
  extensions.load("arcade")
  assert(_G.copsAndRobbers ~= env.M)
  assertEq(table.concat(env.manualExtensions, ","), "copsAndRobbers")
  assertHandlers(env, 1, true)
  setupRound(env)
  env.fire("cnr_sky", { weather = "rain" })
  assertEq(arcade.conditions.weather(), "rain")
end)

local function surviveManagerUnload(env)
  local unload = extensions.unload
  extensions.unload = function(name)
    if name ~= "copsAndRobbers" then unload(name) end
  end
  extensions.unload("arcade")
  extensions.unload = unload
  assertEq(arcade, nil)
  assertEq(_G.copsAndRobbers, env.M)
end

test("round setup after a refused unload leaves the environment available through reload", function()
  local env = bootClient()
  local rain = { weather = "rain", time = "night" }
  setupRound(env, rain)
  env.tick(8, 1)
  assertEq(core_environment.canChange(), false)
  surviveManagerUnload(env)
  assertEq(env.sky.state.time, 0.1)
  assertEq(core_environment.canChange(), true)
  local writes = #env.sky.setStates
  setupRound(env, rain)
  env.tick(8, 1)
  extensions.unload("copsAndRobbers")
  assertEq(#env.sky.setStates, writes)
  assertEq(env.sky.state.time, 0.1)
  assertEq(core_environment.canChange(), true)
  extensions.load("arcade")
  assertHandlers(env, 1, true)
  setupRound(env, rain)
  env.tick(8, 1)
  assertEq(arcade.conditions.weather(), "rain")
  assertEq(core_environment.canChange(), false)
  unloadManager()
  assertEq(env.sky.state.time, 0.1)
  assertEq(core_environment.canChange(), true)
end)

test("an orphaned game ignores AI setup and resumes it on a fresh manager", function()
  local env = bootClient()
  local setup = { model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } }
  surviveManagerUnload(env)
  env.fire("cnr_setupAI", setup)
  assertEq(#env.spawned, 0)
  extensions.load("arcade")
  env.fire("cnr_setupAI", setup)
  local car = assert(env.spawned[1]).veh
  env.tick(1)
  assert(#car.commands > 0)
  unloadManager()
  assertEq(getObjectByID(car.id), nil)
end)

local function surviveWithPendingSkyRestore(env)
  setupRound(env, { weather = "rain", time = "night" })
  env.tick(8, 1)
  local setState = core_environment.setState
  core_environment.setState = failCleanup
  surviveManagerUnload(env)
  assertEq(env.sky.state.time, 0.5)
  core_environment.setState = setState
end

test("reloading the manager retries its orphaned game's pending sky restore", function()
  local env = bootClient()
  surviveWithPendingSkyRestore(env)
  extensions.load("arcade")
  assertHandlers(env, 1, true)
  assertEq(env.sky.state.time, 0.1)
  assertEq(core_environment.canChange(), true)
end)

test("an orphaned game's pending sky restore leaves a new mission alone", function()
  local env = bootClient()
  surviveWithPendingSkyRestore(env)
  local expired = { __eq = function() error("expired mission group") end }
  setmetatable(scenetree.MissionGroup, expired)
  scenetree.MissionGroup = setmetatable({}, expired)
  core_environment.setState({ time = 0.9 })
  extensions.load("arcade")
  assertHandlers(env, 1, true)
  assertEq(env.sky.state.time, 0.9)
end)

test("an orphaned game leaves an AI car that survived deletion idle", function()
  local env = bootClient()
  env.fire("cnr_setupAI", { model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } })
  local car = assert(env.spawned[1]).veh
  car.delete = function() end
  surviveManagerUnload(env)
  assertEq(getObjectByID(car.id), car)
  local before, sent = #car.commands, #env.sent
  env.tick(3)
  assertEq(#car.commands, before)
  assertEq(#env.sent, sent)
end)

local function surviveWithPendingAIDeletion(env, delayedSpawn, duringDelete)
  core_vehicles.vehsCouplerCache = {}
  local function spawned(car)
    core_vehicles.vehsCouplerCache[car.id] = {}
    env.engineHook("onVehicleSpawned", car.id)
  end
  if not delayedSpawn then env.onVehicle = spawned end
  env.fire("cnr_setupAI", { model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } })
  env.onVehicle = nil
  local car = assert(env.spawned[1]).veh
  if delayedSpawn then spawned(car) end
  local delete, attempts = car.delete, 0
  function car:delete()
    attempts = attempts + 1
    if duringDelete then duringDelete(car) end
  end
  surviveManagerUnload(env)
  assertEq(attempts, 1)
  assertEq(getObjectByID(car.id), car)
  return car, function(self)
    delete(self)
    env.engineHook("onVehicleDestroyed", self.id)
  end
end

for _, recoverAt in ipairs({ "reload", "reload after the orphan unloads", "next unload" }) do
  test("a surviving disposable AI car is deleted at " .. recoverAt, function()
    local env = bootClient()
    local car, delete = surviveWithPendingAIDeletion(env, recoverAt == "next unload")
    if recoverAt == "reload after the orphan unloads" then extensions.unload("copsAndRobbers") end
    if recoverAt ~= "next unload" then car.delete = delete end
    extensions.load("arcade")
    assertHandlers(env, 1, true)
    if recoverAt == "next unload" then
      assertEq(getObjectByID(car.id), car)
      car.delete = delete
      unloadManager()
    end
    assertEq(getObjectByID(car.id), nil)
  end)
end

test("a respawn during failed disposable deletion cannot give ownership of the new spawn to the next manager", function()
  local env = bootClient()
  local car, delete = surviveWithPendingAIDeletion(env, false, function(car)
    core_vehicles.vehsCouplerCache[car.id] = {}
    env.engineHook("onVehicleSpawned", car.id)
  end)
  car.delete = delete
  extensions.load("arcade")
  unloadManager()
  assertEq(getObjectByID(car.id), car)
end)

for _, change in ipairs({ "reused ID", "in-place replacement", "new mission", "missing spawn identity" }) do
  test("pending disposable AI deletion is discarded after " .. change, function()
    local env = bootClient()
    local car, delete = surviveWithPendingAIDeletion(env)
    car.delete = delete
    local keep = car
    if change == "reused ID" then
      env.engineHook("onVehicleDestroyed", car.id)
      keep = env.addObject(car.id)
      local expired = { __eq = function() error("expired vehicle") end }
      setmetatable(car, expired)
      setmetatable(keep, expired)
      env.engineHook("onVehicleSpawned", car.id)
    elseif change == "in-place replacement" then
      env.engineHook("onBeforeVehicleReplaced", car.id)
      core_vehicles.vehsCouplerCache[car.id] = {}
      env.engineHook("onVehicleSpawned", car.id)
    elseif change == "new mission" then
      env.engineHook("onClientEndMission")
      local expired = { __eq = function() error("expired mission group") end }
      setmetatable(scenetree.MissionGroup, expired)
      scenetree.MissionGroup = setmetatable({}, expired)
    else
      core_vehicles.vehsCouplerCache[car.id] = nil
    end
    local commands = #keep.commands
    extensions.load("arcade")
    assertHandlers(env, 1, true)
    unloadManager()
    assertEq(getObjectByID(car.id), keep)
    assertEq(#keep.commands, commands)
  end)
end

test("manager reload leaves a replacement at a stale AI car's ID untouched", function()
  local env = bootClient()
  env.fire("cnr_setupAI", { model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } })
  local car = assert(require("copsAndRobbers/ai").objects()[1]).obj
  local id = car:getID()
  surviveManagerUnload(env)
  assertEq(getObjectByID(id), nil)
  local replacement = env.addObject(id)
  extensions.load("arcade")
  assertEq(#replacement.commands, 0)
  assertEq(getObjectByID(id), replacement)
  assertHandlers(env, 1, true)
end)

test("engine updates are harmless after the manager unloads during an active round", function()
  local env = bootClient()
  local other = env.addObject(201, vec3(0, 40, 0))
  env.mpVehicles["2-201"] = { gameVehicleID = other:getID(), isSpawned = true }
  env.fire("cnr_roundSetup", {
    role = "cop", runnerId = 2, model = "pickup", phase = "running", sightMaxMeters = 400,
    sky = { weather = "rain" },
  })
  env.fire("cnr_roundCars", { keys = { "2-201" } })
  env.fire("cnr_release", {})
  env.fire("cnr_trafficStart", { count = 2 })
  surviveManagerUnload(env)
  local errors = recordErrors("cnr")
  env.tick(3)
  assertEq(#errors, 0)
end)

local PIGEON = { ["/vehicles/pigeon/pigeon.dae"] = '<COLLADA><node id="pigeon_bed" name="pigeon_bed"></node></COLLADA>' }

local function heliObjects(env)
  local names = {}
  for name in pairs(env.sky.objects) do
    if name:find("^cnr_heli_") then names[#names + 1] = name end
  end
  table.sort(names)
  return table.concat(names, ",")
end

local function trackingRound(env)
  env.fire("cnr_roundSetup", {
    role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc",
    phase = "running", sky = { time = "night" }, heli = { phase = "arriving", seconds = 60, seed = 17 },
  })
  env.tick(2, 0.25)
  env.fire("cnr_heli", { phase = "tracking", seconds = 100, seed = 17 })
  env.tick(0.25, 0.25)
end

local function recordStaleEffects(env)
  local seen = { errors = {}, made = {}, files = {} }
  _G.log = function(level, source, message)
    if level == "E" then seen.errors[#seen.errors + 1] = source .. ": " .. tostring(message) end
  end
  local create, write = createObject, writeFile
  _G.createObject = function(class)
    local obj = create(class)
    seen.made[#seen.made + 1] = obj
    return obj
  end
  _G.writeFile = function(path, data)
    seen.files[#seen.files + 1] = path
    return write(path, data)
  end
  function seen.helicopter()
    local names = {}
    for _, obj in ipairs(seen.made) do
      local name = env.sky.peekName(obj)
      if name and name:find("^cnr_heli_") then names[#names + 1] = name end
    end
    for _, path in ipairs(seen.files) do
      if path:find("pigeon_heli_", 1, true) then names[#names + 1] = path end
    end
    return table.concat(names, ",")
  end
  return seen
end

test("a game surviving the manager unload during a tracking round recreates no helicopter effect", function()
  local env = bootClient({ gameFiles = PIGEON })
  trackingRound(env)
  assertEq(heliObjects(env), "cnr_heli_light,cnr_heli_sound,cnr_heli_van")
  surviveManagerUnload(env)
  assertEq(heliObjects(env), "")
  local seen = recordStaleEffects(env)
  env.tick(3, 0.25)
  env.fire("cnr_heli", { phase = "searching", seconds = 100, seed = 17 })
  env.tick(3, 0.25)
  env.fire("cnr_heli", { phase = "tracking", seconds = 100, seed = 17 })
  env.tick(3, 0.25)
  assertEq(seen.helicopter(), "")
  assertEq(heliObjects(env), "")
  assertEq(table.concat(seen.errors, "\n"), "")
end)

test("a game surviving the manager unload in the lobby starts no helicopter effect in a later round", function()
  local env = bootClient({ gameFiles = PIGEON })
  surviveManagerUnload(env)
  local seen = recordStaleEffects(env)
  trackingRound(env)
  env.tick(3, 0.25)
  assertEq(seen.helicopter(), "")
  assertEq(heliObjects(env), "")
  assertEq(table.concat(seen.errors, "\n"), "")
end)

test("the world service of an unloaded manager makes nothing new and still removes what it holds", function()
  local env = bootClient({ gameFiles = PIGEON })
  local world = env.manager.world
  local kept = assert(world.createObject("TSStatic", "cnr_probe_kept", function() end))
  local remove = kept.delete
  kept.delete = function() end
  surviveManagerUnload(env)
  assertEq(scenetree.findObject("cnr_probe_kept"), kept)
  local seen = recordStaleEffects(env)
  local obj, err = world.createObject("TSStatic", "cnr_probe", function() end)
  assertEq(obj, nil)
  assertEq(err, "world service is unloaded")
  assertEq(world.warmObject("TSStatic", "cnr_probe_warm", function() end), nil)
  assertEq(world.writeFile("/temp/cnr/probe.txt", "x", { mkdir = "/temp/cnr" }), false)
  local car = env.addObject(410)
  world.setVehicle(car, "probe", "probe.on()", "probe.off()")
  assertEq(#car.commands, 0)
  assertEq(#seen.made, 0)
  assertEq(#seen.files, 0)
  kept.delete = remove
  assertEq(world.removeObject(kept), true)
  assertEq(scenetree.findObject("cnr_probe_kept"), nil)
end)

test("a surviving game unlocks inputs and resets the board when it unloads", function()
  local env = bootClient()
  setupRound(env)
  assertEq(env.actionFilter.cnr_locked, true)
  surviveManagerUnload(env)
  local resets = countResets(env, "CnRBoard")
  local errors = recordErrors("cnr")
  extensions.unload("copsAndRobbers")
  assertEq(countResets(env, "CnRBoard"), resets + 1)
  assertEq(env.actionFilter.cnr_locked, false)
  assertEq(#errors, 0)
end)

test("reload logs a single error when the engine throws and leaves the stale game loaded", function()
  local message = assertStaleUnloadRefused(failCleanup)
  assert(message:find("injected cleanup failure", 1, true))
end)

test("manager unload contains a throwing unload error formatter", function()
  local env = bootClient()
  local unload = extensions.unload
  local err = setmetatable({}, { __tostring = function() error("formatter failed") end })
  extensions.unload = function(name)
    unload(name)
    if name == "copsAndRobbers" then error(err, 0) end
  end
  local errors = recordErrors()
  local ok = pcall(env.manager.onExtensionUnloaded)
  extensions.unload = unload
  assertEq(ok, true)
  assertEq(errors[1], "(error object could not be converted)")
  assertEq(require("arcade/game").attached(), false)
end)

test("a stale unload error is logged when the registration check also fails", function()
  local env = bootClient()
  local unload, isLoaded = extensions.unload, extensions.isExtensionLoaded
  extensions.unload = function(name)
    if name == "copsAndRobbers" then error("engine unload failed", 0) end
    unload(name)
  end
  extensions.unload("arcade")
  local checks = 0
  extensions.isExtensionLoaded = function(name)
    if name == "copsAndRobbers" then
      checks = checks + 1
      if checks > 1 then error("registration check failed", 0) end
    end
    return isLoaded(name)
  end
  local errors = recordErrors()
  extensions.load("arcade")
  extensions.unload, extensions.isExtensionLoaded = unload, isLoaded
  local text = table.concat(errors, "\n")
  assert(text:find("engine unload failed", 1, true), text)
  assert(text:find("registration check failed", 1, true), text)
end)

test("a game reloaded under the same manager gets fresh modules after cleanup fails", function()
  local env = bootClient()
  local hudfeed = require("copsAndRobbers/hudfeed")
  local unload = env.manager.tags.unload
  env.manager.tags.unload = failCleanup
  extensions.unload("copsAndRobbers")
  env.manager.tags.unload = unload
  extensions.load("copsAndRobbers")
  assertEq(_G.arcade, env.manager)
  assert(require("copsAndRobbers/hudfeed") ~= hudfeed, "reload reused the game HUD feed module")
  assertHandlers(env, 1, true)
end)

for _, failedStep in ipairs({ "tags.unload", "leaveServer" }) do
  test("a reloaded spectator starts at the server clock after a failed " .. failedStep, function()
    local env = bootClient()
    local conditions = env.manager.conditions
    setupRound(env, { weather = "rain" })
    env.tick(30, 1)
    if failedStep == "tags.unload" then
      env.manager.tags.unload = failCleanup
    else
      require("copsAndRobbers/ai").removeCars = failCleanup
    end
    extensions.unload("copsAndRobbers")
    if failedStep == "tags.unload" then
      assertEq(countResets(env, "CnRPanel"), 1, "panel resets")
      assertEq(countResets(env, "CnRBoard"), 1, "board resets")
    end
    extensions.load("copsAndRobbers")
    local attachedWeather = conditions.weather()
    env.fire("cnr_spectate", { phase = "running", sky = {
      weather = "clear", clockSeconds = 2, changes = { { at = 10, to = "rain" } },
    } })
    local from, to = conditions.weatherBlend()
    assertEq(from, "clear")
    assertEq(to, "clear")
    assertEq(conditions.weather(), "clear")
    assertEq(env.sky.objects.cnr_precipitation, nil)
    assertEq(attachedWeather, nil, "weather on attachment")
  end)
end

test("a failed mission sky drop still resets the game panel and board", function()
  local env = bootClient()
  env.manager.conditions.drop = failCleanup
  local errors = recordErrors("cnr")
  env.engineHook("onClientEndMission")
  assertEq(countResets(env, "CnRPanel"), 1)
  assertEq(countResets(env, "CnRBoard"), 1)
  assertEq(#errors, 1)
  assert(errors[1]:find("injected cleanup failure", 1, true))
end)

test("a game whose manager was missing during load can finish unloading", function()
  local env = bootClient({ entry = "empty" })
  local ok, err = pcall(extensions.load, "copsAndRobbers")
  assertEq(ok, false)
  assert(tostring(err):find("arcade", 1, true), err)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  local errors = recordErrors("cnr")
  extensions.unload("copsAndRobbers")
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
  assertEq(package.loaded["copsAndRobbers/hudfeed"], nil)
  assert(env.lastTrigger("CnRBoard"), "game did not finish leaving the server")
  assertEq(#errors, 0)
end)

test("UI settings are ignored after a failed game load and work after arcade recovers", function()
  local env = bootClient({ entry = "empty" })
  local ok, err = pcall(extensions.load, "copsAndRobbers")
  assertEq(ok, false)
  assert(tostring(err):find("arcade", 1, true), err)
  assertEq(arcade, nil)
  assertEq(copsAndRobbers.ui, nil)
  local settings = "settings/cnr_settings.json"
  local modelOff = { action = "setting", key = "model", value = false }
  if arcade then arcade.ui(modelOff) end
  assertEq(env.written[settings], nil, "model-off click without arcade wrote preferences")

  extensions.load("arcade")
  arcade.ui(modelOff)
  assertEq(env.written[settings] and env.written[settings].model, false, "model-off click after recovery")
  arcade.ui({ action = "setting", key = "model", value = true })
  assertEq(env.written[settings].model, true)
  arcade.ui({ action = "setting", key = "lightning", value = false })
  assertEq(env.written[settings].lightning, false)
  env.tick(0.1)
end)

test("pin: leave and rejoin keeps one handler per event", function()
  local env = bootClient()
  setupRound(env)
  env.serverLeave()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().mode, "lobby")
  setupRound(env)
  env.fire("cnr_sky", { weather = "rain" })
  assertEq(env.manager.conditions.weather(), "rain")
  assertEq(_G.copsAndRobbers, env.M)
  assertEq(_G.arcade, env.manager)
  assertHandlers(env, 1)
end)

test("pin: map change then round setup keeps one handler per event", function()
  local env = bootClient()
  setupRound(env)
  env.endMission()
  setupRound(env)
  env.fire("cnr_sky", { weather = "snow" })
  assertEq(env.manager.conditions.weather(), "snow")
  assertEq(_G.copsAndRobbers, env.M)
  assertEq(_G.arcade, env.manager)
  assertHandlers(env, 1)
end)

local function assertSavedSky(actual, saved)
  for key, value in pairs(saved) do
    if key == "groundWind" then
      for _, axis in ipairs({ "x", "y", "z" }) do assertEq(actual[key][axis], value[axis], axis) end
    else
      assertEq(actual[key], value, key)
    end
  end
end

for _, phase in ipairs({ "mid-round thunderstorm", "locked sky restore blend" }) do
  test("unloading with a throwing game cleanup still resets the conditions: " .. phase, function()
    local env = bootClient()
    local sky = env.sky
    local locked = phase == "locked sky restore blend"
    sky.locked = locked
    local saved = core_environment.getState()
    saved.groundWind = vec3(saved.groundWind.x, saved.groundWind.y, saved.groundWind.z)
    local asphalt = sky.models.ASPHALT.cdata
    setupRound(env, { time = "night", weather = "thunderstorm", driving = true, lightningSeed = 55,
      lightningMinSeconds = 5, lightningMaxSeconds = 5,
      lightningPositions = { { id = 1198924488, at = 5, x = 0, y = 0, z = 0 } } })
    env.tick(5, 0.25)
    assert(sky.objects.cnr_precipitation and sky.objects.cnr_rain_sound)
    assert(sky.objects.cnr_lightning_flash and sky.objects.cnr_thunder_1)
    assert(sky.objects.cnr_lightning_bolt_1_1)
    assert(asphalt.staticFrictionCoefficient < 0.98)
    if locked then
      env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", runnerId = 1, survivedSeconds = 5 })
      env.tick(1, 1)
      assertEq(sky.locked, false)
      assert(sky.objects.cnr_precipitation)
    end
    env.manager.tags.unload = failCleanup
    local writes = #sky.setStates
    unloadManager()
    assertEq(#sky.setStates, writes + 1)
    assertEq(sky.lerps[#sky.setStates], nil)
    assertEq(sky.locked, locked)
    assertSavedSky(sky.state, saved)
    assertEq(asphalt.staticFrictionCoefficient, 0.98)
    assertEq(asphalt.slidingFrictionCoefficient, 0.70)
    for name in pairs(sky.objects) do
      assert(name ~= "cnr_precipitation" and name ~= "cnr_rain_sound" and name ~= "cnr_lightning_flash"
        and not name:match("^cnr_lightning_bolt_") and not name:match("^cnr_thunder_"), name)
    end
  end)
end

for _, hook in ipairs({ "onExtensionUnloaded", "onClientEndMission", "onBeamMPServerLeave" }) do
  test("game hook returns normally and logs its failed cleanup: " .. hook, function()
    local env = bootClient()
    env.manager.tags.unload = failCleanup
    env.manager.conditions.drop = failCleanup
    env.manager.conditions.clearLightning = function() error("leaveServer lightning failure") end
    local errors = recordErrors("cnr")
    if hook == "onExtensionUnloaded" then env.M.onExtensionUnloaded() else env.engineHook(hook) end
    assertEq(#errors, hook == "onBeamMPServerLeave" and 1 or 2)
    if hook ~= "onBeamMPServerLeave" then assert(errors[1]:find("injected cleanup failure", 1, true)) end
    assert(errors[#errors]:find("leaveServer lightning failure", 1, true))
  end)
end

test("pin: unloading without BeamMP returns normally", function()
  bootClient({ beforeLoad = function() AddEventHandler, RemoveEventHandler = nil, nil end })
  unloadManager()
end)

test("pin: only handlers registered during load are removed", function()
  bootClient({ beforeLoad = function() AddEventHandler = nil end })
  local removes = 0
  RemoveEventHandler = function() removes = removes + 1 end
  unloadManager()
  assertEq(removes, 0)
end)

test("pin: extensions can unload after BeamMP has gone away", function()
  bootClient()
  RemoveEventHandler = nil
  local errors = recordErrors("cnr")
  unloadManager()
  assertEq(#errors, 0)
end)

test("manager reports when the engine leaves the game registered", function()
  bootClient()
  local unload = extensions.unload
  extensions.unload = function(name)
    if name == "copsAndRobbers" then error("engine unload failed") end
    unload(name)
  end
  local errors = recordErrors()
  extensions.unload("arcade")
  assertEq(extensions.isExtensionLoaded("arcade"), false)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  assertEq(#errors, 2)
  assert(errors[1]:find("engine unload failed", 1, true))
  assert(errors[2]:find("game extension is still loaded after unload", 1, true))
end)

test("the manager evicts only the game and its submodules from the game cache", function()
  bootClient()
  local sentinel = {}
  package.loaded.copsAndRobbersLeaderboard = sentinel
  extensions.unload = function() end
  arcade.onExtensionUnloaded()
  local remaining = package.loaded.copsAndRobbersLeaderboard
  package.loaded.copsAndRobbersLeaderboard = nil
  assertEq(package.loaded.copsAndRobbers, nil)
  assertEq(package.loaded["copsAndRobbers/hudfeed"], nil)
  assertEq(remaining, sentinel, "unrelated module was evicted")
end)

local function missionEndEffects(fixture, managerFirst)
  local first
  local lines = clientTraceRun({ steps = function(env, effects)
    local fake = env.sky
    local locked = fixture == "locked blend"
    fake.locked = locked
    local saved = core_environment.getState()
    saved.groundWind = vec3(saved.groundWind.x, saved.groundWind.y, saved.groundWind.z)
    setupRound(env, { weather = "rain", time = "night" })
    env.tick(4, 1)
    assert(fake.objects.cnr_precipitation)
    if fixture ~= "rain applied" then
      env.fire("cnr_roundEnd", { reason = "called", runnerId = 1, runnerName = "Bob", survivedSeconds = 4 })
      env.tick(1, 1)
      assertEq(core_environment.canChange(), true)
    end
    first = #effects + 1
    local beforeWrites = #fake.setStates
    local game = env.M.onClientEndMission or function() end
    local manager = env.manager.onClientEndMission or function() end
    fake.endMission(managerFirst and { manager, game } or { game, manager })
    local writes = 0
    for i = first, #effects do
      if effects[i]:match("^core_environment%.setState ") then writes = writes + 1 end
    end
    assertEq(writes, locked and 1 or 0)
    assertEq(#fake.setStates - beforeWrites, writes)
    if locked then assertSavedSky(fake.setStates[#fake.setStates], saved) end
    assertEq(core_environment.canChange(), not locked)
  end })
  return table.concat(lines, "\n", first)
end

for _, fixture in ipairs({ "rain applied", "unlocked blend", "locked blend" }) do
  test("pin: mission end has the same effects in either hook order with " .. fixture, function()
    assertEq(missionEndEffects(fixture, false), missionEndEffects(fixture, true))
  end)
end

for _, hook in ipairs({ "endMission", "unload" }) do
  test("the manager clears the street-light index at " .. hook, function()
    local env = bootClient()
    extensions.unload("copsAndRobbers")
    local lights = require("arcade/streetLights")
    local scans = 0
    scenetree.findClassObjects = function() scans = scans + 1; return {} end
    lights.beginMissionIndex()
    local first = scans
    assert(first > 0)
    if hook == "endMission" then env.endMission() else unloadManager() end
    lights.beginMissionIndex()
    assertEq(scans, 2 * first)
  end)

  test("the manager continues cleanup after a locked restore fails at " .. hook, function()
    local env = bootClient()
    extensions.unload("copsAndRobbers")
    local conditions = env.manager.conditions
    env.sky.locked = true
    conditions.apply({ time = "night", weather = "rain" }, true)
    conditions.restore(false)
    conditions.update(1)
    assertEq(env.sky.locked, false)
    core_environment.setState = failCleanup
    local lights = require("arcade/streetLights")
    local scans = 0
    scenetree.findClassObjects = function() scans = scans + 1; return {} end
    lights.beginMissionIndex()
    local first = scans
    assert(first > 0)
    local errors = recordErrors()
    if hook == "endMission" then
      local object = createObject("SimObject")
      object:registerObject("missionCleanupFixture")
      scenetree.MissionGroup:addObject(object)
      local id = object:getID()
      assertEq(scenetree.findObjectById(id), object)
      env.endMission()
      assertEq(scenetree.findObjectById(id), nil)
    else
      local cleared = false
      local detach = env.manager.game.detach
      env.manager.game.detach = function() cleared = true; detach() end
      unloadManager()
      assertEq(cleared, true)
      assertHandlers(env, 0)
      assertEq(package.loaded["arcade/sky"], nil)
    end
    assertEq(#errors, 1)
    assert(errors[1]:find("injected cleanup failure", 1, true))
    lights.beginMissionIndex()
    assertEq(scans, 2 * first)
  end)
end

local function interruptedStorm()
  local state
  local env = bootClient({ beforeLoad = function()
    local lightning = require("arcade/lightning")
    local new = lightning.new
    lightning.new = function()
      state = new()
      return state
    end
  end })
  setupRound(env, {
    weather = "thunderstorm", lightningSeed = 55, lightningMinSeconds = 1, lightningMaxSeconds = 1,
    lightningPositions = {
      { id = 1198924488, at = 1, x = 0, y = 0, z = 0 },
      { id = 775890826, at = 3, x = 3430, y = 0, z = 0 },
    },
  })
  env.tick(3, 0.25)
  local fake = env.sky
  assert(fake.objects.cnr_lightning_flash)
  assert(state.visuals[1].scene.segments[1].obj.inMission)
  assert(fake.objects.cnr_thunder_1.playing)
  assertEq(#state.pending, 1)
  assertEq(state.pending[1].dueAt, 13)
  assertEq(#state.awaiting, 1)
  assertEq(state.awaiting[1].event.id, 91816196)
  assert(state.cursor)
  require("copsAndRobbers/ai").removeCars = failCleanup
  local errors = recordErrors("cnr")
  env.endMission()
  assertEq(#errors, 1)
  assert(errors[1]:find("injected cleanup failure", 1, true))
  assertEq(fake.objects.cnr_lightning_flash, nil)
  assertEq(fake.objects.cnr_thunder_1, nil)
  return env, state
end

test("switching lightning off after mission teardown skips dead handles", function()
  local env, state = interruptedStorm()
  arcade.ui({ action = "setting", key = "lightning", value = false })
  assertEq(env.sky.deadTouches, 0)
  assertEq(#state.visuals, 0)
end)

for _, nextSky in ipairs({ "same seed", "no sky" }) do
  for _, tickFirst in ipairs({ true, false }) do
    local timing = tickFirst and "after an ordinary tick" or "before the next tick"
    test("a game that throws at mission end leaves no lightning on the next map: " .. nextSky .. " " .. timing, function()
      local env, state = interruptedStorm()
      local fake = env.sky
      local plays = #fake.played
      if tickFirst then env.tick(0.1) end
      local sky
      if nextSky == "same seed" then
        sky = { weather = "thunderstorm", lightningSeed = 55, lightningMinSeconds = 30, lightningMaxSeconds = 30 }
      end
      setupRound(env, sky)
      assertEq(#state.pending, 0, "pending thunder at setup")
      assertEq(#state.awaiting, 0, "strikes awaiting positions at setup")
      assertEq(state.cursor, nil, "schedule cursor at setup")
      assertEq(#state.visuals, 0, "old visual tail at setup")
      env.fire("cnr_lightningPositions", { lightningSeed = 55, positions = {
        { id = 91816196, at = 2, x = 343, y = 0, z = 0 },
      } })
      env.tick(0.25, 0.25)
      assertEq(#state.pending, 0, "delayed position queued old thunder")
      env.tick(14, 0.25)
      assertEq(fake.deadTouches, 0)
      for i = plays + 1, #fake.played do
        assert(not fake.peekName(fake.played[i]):match("^cnr_thunder_"), "old thunder played")
      end
      assertEq(fake.objects.cnr_lightning_flash, nil)
    end)
  end
end

test("the manager drops the applied sky when the game is absent at mission end", function()
  local env = bootClient()
  extensions.unload("copsAndRobbers")
  local c = env.manager.conditions
  c.apply({ weather = "rain" }, true)
  c.update(4)
  assertEq(core_environment.canChange(), false)
  env.endMission()
  assertEq(c.weather(), nil)
  assertEq(core_environment.canChange(), true)
end)

test("sky apply reports whether a round was already applied even on early returns", function()
  bootClient()
  local sky = require("arcade/sky")
  assertEq(sky.apply(nil, true), true)
  assertEq(sky.apply({ weather = "rain" }), true)
  assertEq(sky.apply({ weather = "snow" }), false)
  assertEq(sky.apply(nil, true), false)
  local previous = core_environment
  core_environment = nil
  local newRound = sky.apply({ weather = "rain" })
  core_environment = previous
  assertEq(newRound, true)
end)

test("pin: the game is marked manual only after it loads", function()
  local loadedAtMark
  bootClient({ beforeLoad = function()
    local mark = _G.setExtensionUnloadMode
    _G.setExtensionUnloadMode = function(name, mode)
      if name == "copsAndRobbers" and mode == "manual" then
        loadedAtMark = extensions.isExtensionLoaded("copsAndRobbers")
      end
      return mark(name, mode)
    end
  end })
  assertEq(loadedAtMark, true)
end)

test("pin: a reset without the environment keeps a pending restore for the next reset", function()
  local env = bootClient()
  local sky = env.sky
  sky.locked = true
  local saved = core_environment.getState()
  saved.groundWind = vec3(saved.groundWind.x, saved.groundWind.y, saved.groundWind.z)
  setupRound(env, { time = "night", weather = "rain", driving = true })
  env.tick(2, 0.25)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", runnerId = 1, survivedSeconds = 2 })
  env.tick(1, 1)
  assertEq(sky.locked, false)
  local previous = core_environment
  core_environment = nil
  env.manager.conditions.reset()
  core_environment = previous
  env.manager.conditions.reset()
  assertEq(sky.locked, true)
  assertSavedSky(sky.state, saved)
end)

local function stormWithBolt(env)
  setupRound(env, { time = "night", weather = "thunderstorm", driving = true, lightningSeed = 55,
    lightningMinSeconds = 5, lightningMaxSeconds = 5,
    lightningPositions = { { id = 1198924488, at = 5, x = 0, y = 0, z = 0 } } })
  env.tick(5, 0.25)
  assert(env.sky.objects.cnr_thunder_1 and env.sky.objects.cnr_lightning_bolt_1_1)
end

test("manager unload restores the sky and grip when lightning cleanup fails", function()
  local env = bootClient()
  local sky = env.sky
  local saved = core_environment.getState()
  saved.groundWind = vec3(saved.groundWind.x, saved.groundWind.y, saved.groundWind.z)
  stormWithBolt(env)
  local asphalt = sky.models.ASPHALT.cdata
  assert(sky.locked and asphalt.staticFrictionCoefficient < 0.98)
  assert(sky.objects.cnr_precipitation and sky.objects.cnr_rain_sound)
  local scene = require("arcade/lightningScene")
  local remove = scene.remove
  scene.remove = failCleanup
  local errors = recordErrors()
  local ok, err = pcall(unloadManager)
  scene.remove = remove
  assert(ok, err)
  assertEq(sky.locked, false)
  assertSavedSky(sky.state, saved)
  assertEq(asphalt.staticFrictionCoefficient, 0.98)
  assertEq(asphalt.slidingFrictionCoefficient, 0.70)
  assertEq(sky.objects.cnr_precipitation, nil)
  assertEq(sky.objects.cnr_rain_sound, nil)
  assertEq(#errors, 2)
  for _, message in ipairs(errors) do assert(message:find("injected cleanup failure", 1, true), message) end
end)

test("manager unload retries a failed immediate sky restore", function()
  local env = bootClient()
  local sky = env.sky
  sky.locked = true
  local saved = core_environment.getState()
  saved.groundWind = vec3(saved.groundWind.x, saved.groundWind.y, saved.groundWind.z)
  setupRound(env, { time = "night", weather = "rain", driving = true })
  env.tick(4)
  assert(sky.locked and sky.objects.cnr_precipitation)
  require("copsAndRobbers/ai").removeCars = failCleanup
  local setState, attempts = core_environment.setState, 0
  core_environment.setState = function(...)
    attempts = attempts + 1
    if attempts == 1 then error("injected first restore failure") end
    return setState(...)
  end
  local errors = recordErrors()
  unloadManager()
  assertEq(sky.locked, true)
  assertEq(sky.objects.cnr_precipitation, nil)
  assertSavedSky(sky.state, saved)
  assertEq(attempts, 2)
  assertEq(#errors, 1)
  assert(errors[1]:find("injected first restore failure", 1, true))
end)

test("pin: the manager's update passes its own lightning tail to the sky", function()
  local env = bootClient()
  local sky = require("arcade/sky")
  local update, tails = sky.update, {}
  sky.update = function(dt, tail, ...)
    tails[#tails + 1] = tail
    return update(dt, tail, ...)
  end
  local ok, err = pcall(function()
    env.manager.conditions.update(0.1)
    assertEq(tails[#tails], false)
    stormWithBolt(env)
    env.manager.conditions.update(0.1)
    assertEq(tails[#tails], true)
  end)
  sky.update = update
  assert(ok, err)
end)

test("pin: a reset clears live lightning while the sky is idle", function()
  local env = bootClient()
  stormWithBolt(env)
  require("arcade/sky").drop()
  assertEq(require("arcade/sky").busy(), false)
  env.manager.conditions.reset()
  for name in pairs(env.sky.objects) do
    assert(not name:match("^cnr_thunder_") and not name:match("^cnr_lightning_bolt_"), name)
  end
end)

local function recordAllErrors()
  local errors = {}
  _G.log = function(level, source, message)
    if level == "E" then errors[#errors + 1] = tostring(source) .. ": " .. tostring(message) end
  end
  return errors
end

test("pin: neither extension logs an error unloading after BeamMP has gone", function()
  bootClient()
  RemoveEventHandler = nil
  local errors = recordAllErrors()
  unloadManager()
  assertEq(#errors, 0, table.concat(errors, "; "))
end)

local managerUnloadSteps = {
  { "unload mode", function() _G.setExtensionUnloadMode = failCleanup end },
  { "still-loaded check", function() extensions.isExtensionLoaded = failCleanup end },
  { "street lights", function() require("arcade/streetLights").clear = failCleanup end },
  { "game hooks", function(env) env.manager.game.detach = failCleanup end },
  { "handler removal", function() RemoveEventHandler = failCleanup end, true },
}

for _, step in ipairs(managerUnloadSteps) do
  test("pin: a throwing manager unload step is contained: " .. step[1], function()
    local env = bootClient()
    local isLoaded, unloadMode = extensions.isExtensionLoaded, _G.setExtensionUnloadMode
    step[2](env)
    local errors = recordErrors()
    local ok, err = pcall(extensions.unload, "arcade")
    extensions.isExtensionLoaded, _G.setExtensionUnloadMode = isLoaded, unloadMode
    assert(ok, err)
    assertEq(extensions.isExtensionLoaded("arcade"), false)
    assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
    assert(#errors >= 1, "no arcade error logged")
    for _, message in ipairs(errors) do assert(message:find("injected cleanup failure", 1, true), message) end
    if not step[3] then assertEq(#errors, 1) end
    assertEq(package.loaded["arcade/sky"], nil)
    assertEq(package.loaded["arcade/streetLights"], nil)
  end)
end

test("pin: a throwing street-light clear at mission end still lets the mission tear down", function()
  local env = bootClient()
  require("arcade/streetLights").clear = failCleanup
  local object = createObject("SimObject")
  object:registerObject("missionCleanupStreetLights")
  scenetree.MissionGroup:addObject(object)
  local id = object:getID()
  local errors = recordErrors()
  env.endMission()
  assertEq(scenetree.findObjectById(id), nil)
  assertEq(#errors, 1)
  assert(errors[1]:find("injected cleanup failure", 1, true), errors[1])
end)

test("pin: a throwing game handler removal is contained", function()
  bootClient()
  RemoveEventHandler = failCleanup
  local errors = recordErrors("cnr")
  local ok, err = pcall(extensions.unload, "copsAndRobbers")
  assert(ok, err)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
  assert(#errors >= 1, "no cnr error logged")
  for _, message in ipairs(errors) do assert(message:find("injected cleanup failure", 1, true), message) end
  assertEq(package.loaded["copsAndRobbers/hudfeed"], nil)
end)

test("a throwing game lifecycle call is contained without an extra cnr error", function()
  local env = bootClient()
  env.manager.game.unloaded = failCleanup
  local errors = recordErrors("cnr")
  local ok, err = pcall(extensions.unload, "copsAndRobbers")
  assert(ok, err)
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), false)
  assertEq(#errors, 0)
  assertEq(package.loaded["copsAndRobbers/hudfeed"], nil)
end)

local function lightningLeft(objects)
  local left = {}
  for name in pairs(objects) do
    if name:match("^cnr_lightning_") or name:match("^cnr_thunder_") then left[#left + 1] = name end
  end
  table.sort(left)
  return left
end

for _, target in ipairs({ "cnr_lightning_flash", "cnr_lightning_bolt_1_1", "cnr_thunder_1" }) do
  test("a failing lookup for one lightning object still clears every lightning object: " .. target, function()
    local env = bootClient()
    stormWithBolt(env)
    local flash = assert(env.sky.objects[target])
    local flashId = flash:getID()
    local lookup = scenetree.findObjectById
    scenetree.findObjectById = function(id, ...)
      if id == flashId then error("injected lookup failure") end
      return lookup(id, ...)
    end
    unloadManager()
    scenetree.findObjectById = lookup
    local left = lightningLeft(env.sky.objects)
    assertEq(#left, 0, table.concat(left, ","))
    extensions.load("arcade")
    stormWithBolt(env)
    assert(env.sky.objects.cnr_lightning_flash, "the next storm has no flash")
  end)
end

test("vehicle Lua calls reach the game through arcade", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", runnerPos = { x = 0, y = 0, z = 0 } })
  env.tick(1)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { resetAllowed = true })
  env.tick(0.2)
  local before = env.teleported
  env.veh.pos = vec3(500, 500, 0)
  env.manager.requestReset("place")
  assertEq(env.teleported, before + 1)
end)

test("forwarders do nothing with no game loaded", function()
  local env = bootClient()
  extensions.unload("copsAndRobbers")
  local commands, teleported = #env.veh.commands, env.teleported
  env.manager.requestReset("road")
  env.manager.vehicleModes({})
  assertEq(#env.veh.commands, commands)
  assertEq(env.teleported, teleported)
end)

test("forwarders do nothing for a detached but loaded game", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", runnerPos = { x = 0, y = 0, z = 0 } })
  env.tick(1)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { resetAllowed = true })
  env.tick(0.2)
  env.veh.pos = vec3(500, 500, 0)
  local before = env.teleported
  env.manager.game.detach()
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  env.manager.requestReset("place")
  assertEq(env.teleported, before)
end)

local function bootWithHook(name, hook)
  return bootClient({ beforeLoad = function()
    local game = require("arcade").game
    local attach = game.attach
    game.attach = function(hooks)
      hooks[name] = hook
      attach(hooks)
    end
  end })
end

local vehicleCallbacks = {
  { "onVehicleDestroyed", "vehicleDestroyed", 203 },
}

test("each engine vehicle callback reaches the game once through arcade", function()
  local env = bootClient()
  local calls, hooks = {}, {}
  for _, callback in ipairs(vehicleCallbacks) do
    local hook = callback[2]
    hooks[hook] = function(...) calls[#calls + 1] = { hook, ... } end
  end
  env.manager.game.attach(hooks)
  for i, callback in ipairs(vehicleCallbacks) do
    env.engineHook(callback[1], table.unpack(callback, 3))
    assertEq(#calls, i, callback[1])
    assertEq(table.concat(calls[i], ","), table.concat(callback, ",", 2), callback[1])
  end
end)

local engineVehicleCallbacks = {
  { "onVehicleSpawned", 201 },
  { "onBeforeVehicleReplaced", 202 },
  { "onVehicleDestroyed", 203 },
  { "onVehicleResetted", 204 },
  { "onVehicleCycleSwitchPerformedByUser", -1, 0, 205 },
}

test("without hooks the callbacks change nothing", function()
  local env = bootClient()
  env.manager.game.detach()
  local errors = recordErrors()
  local sent, triggers, spawned = #env.sent, #env.triggers, #env.spawned
  for _, callback in ipairs(engineVehicleCallbacks) do
    assertEq(type(env.manager[callback[1]]), "function", callback[1])
    env.engineHook(callback[1], table.unpack(callback, 2))
  end
  assertEq(#env.sent, sent)
  assertEq(#env.triggers, triggers)
  assertEq(#env.spawned, spawned)
  assertEq(#errors, 0)
end)

test("a throwing vehicleDestroyed hook is logged and the manager's part still runs", function()
  local env = bootWithHook("vehicleDestroyed", function() error("destroy failure", 0) end)
  local errors = recordErrors()
  local cleanup = {}
  require("arcade/locks").forget = function(id) cleanup[#cleanup + 1] = "locks:" .. id end
  require("arcade/world").vehicleGone = function(id) cleanup[#cleanup + 1] = "world:" .. id end
  env.engineHook("onVehicleDestroyed", 203)
  assertEq(table.concat(cleanup, ","), "locks:203,world:203")
  assertEq(#errors, 1)
  assertEq(errors[1], "vehicleDestroyed hook failed: destroy failure")
end)

test("the game no longer exports engine callbacks", function()
  local env = bootClient()
  for _, callback in ipairs(engineVehicleCallbacks) do
    assertEq(env.M[callback[1]], nil, callback[1])
  end
  assertEq(env.M.onClientEndMission, nil)
  assertEq(env.M.onBeamMPServerLeave, nil)
end)

test("mission end calls the game's missionEnd, then the drop, then leave", function()
  local order = {}
  local env = bootWithHook("missionEnd", function() order[#order + 1] = "missionEnd" end)
  assertEq(env.M.onClientEndMission, nil)
  env.manager.conditions.drop = function() order[#order + 1] = "drop" end
  require("arcade/streetLights").clear = function() order[#order + 1] = "streetLights" end
  require("arcade/resets").add("spy", {
    leave = function() order[#order + 1] = "leave" end,
    reset = failCleanup,
  })
  env.engineHook("onClientEndMission")
  assertEq(table.concat(order, ","), "missionEnd,drop,streetLights,leave")
end)

test("the manager's mission end leaves lightning alone", function()
  local env = bootWithHook("missionEnd", function() end)
  stormWithBolt(env)
  local objects = env.sky.objects
  assert(objects.cnr_lightning_flash and objects.cnr_thunder_1)
  local live = {}
  for _, name in ipairs(lightningLeft(objects)) do live[name] = objects[name] end
  env.engineHook("onClientEndMission")
  for name, object in pairs(live) do assertEq(objects[name], object, name) end
end)

test("pin: normal mission cleanup clears lightning", function()
  local env = bootClient()
  stormWithBolt(env)
  env.engineHook("onClientEndMission")
  assertEq(#lightningLeft(env.sky.objects), 0)
end)

test("server leave runs the condition reset after leave", function()
  local env = bootWithHook("serverLeave", failCleanup)
  assertEq(env.M.onBeamMPServerLeave, nil)
  local saved = core_environment.getState()
  setupRound(env, { time = "night", weather = "rain", driving = true })
  env.tick(4)
  assert(env.sky.objects.cnr_precipitation)
  local order = {}
  local resets = require("arcade/resets")
  resets.add("cars", {
    leave = function()
      assert(env.sky.objects.cnr_precipitation)
      order[#order + 1] = "cars"
    end,
    reset = failCleanup,
  })
  resets.add("tags", {
    leave = function()
      assert(env.sky.objects.cnr_precipitation)
      order[#order + 1] = "tags"
      failCleanup()
    end,
    reset = failCleanup,
  })
  local errors = recordErrors()
  env.engineHook("onBeamMPServerLeave")
  assertEq(table.concat(order, ","), "tags,cars")
  assertEq(#errors, 2)
  assert(errors[1]:find("serverLeave hook failed", 1, true))
  assert(errors[2]:find("injected cleanup failure", 1, true))
  assertEq(env.sky.objects.cnr_precipitation, nil)
  assertSavedSky(core_environment.getState(), saved)
end)

test("reset levels only call the current service after re-registration", function()
  bootClient()
  local resets = require("arcade/resets")
  local calls = {}
  local function service(name)
    return {
      leave = function() calls[#calls + 1] = name .. ".leave" end,
      reset = function() calls[#calls + 1] = name .. ".reset" end,
    }
  end
  resets.add("cars", service("old"))
  resets.add("cars", service("current"))
  resets.leave()
  resets.reset()
  assertEq(table.concat(calls, ","), "current.leave,current.reset")
end)

test("game attach resets services before conditions", function()
  local order = {}
  bootClient({ beforeLoad = function()
    require("arcade/resets").add("spy", {
      leave = failCleanup,
      reset = function() order[#order + 1] = "services" end,
    })
    local manager = require("arcade")
    local reset = manager.conditions.reset
    manager.conditions.reset = function()
      order[#order + 1] = "conditions"
      reset()
    end
  end })
  assertEq(table.concat(order, ","), "services,conditions")
  assertEq(require("arcade/game").attached(), true)
end)

test("manager unload resets services after the engine unload returns", function()
  local env = bootClient()
  local order = {}
  local game = require("arcade/game")
  local unload = extensions.unload
  extensions.unload = function(name)
    unload(name)
    if name == "copsAndRobbers" then order[#order + 1] = "unloaded" end
  end
  env.manager.game.unloaded = failCleanup
  require("arcade/resets").add("spy", {
    leave = failCleanup,
    reset = function()
      assert(not extensions.isExtensionLoaded("copsAndRobbers"))
      order[#order + 1] = "services"
    end,
  })
  local reset = env.manager.conditions.reset
  env.manager.conditions.reset = function()
    order[#order + 1] = "conditions"
    reset()
  end
  unloadManager()
  assertEq(table.concat(order, ","), "unloaded,services,conditions")
  assertEq(game.attached(), false)
end)

test("a game that unloads itself runs the reset level once and calls no hook", function()
  bootClient()
  local game = require("arcade/game")
  local call, calls = game.call, {}
  game.call = function(name, ...)
    calls[#calls + 1] = name
    return call(name, ...)
  end
  local resets = 0
  require("arcade/resets").add("spy", {
    leave = failCleanup,
    reset = function() resets = resets + 1 end,
  })
  local errors = recordErrors()
  extensions.unload("copsAndRobbers")
  assertEq(resets, 1)
  assertEq(table.concat(calls, ","), "")
  assertEq(#errors, 0)
  assertEq(game.attached(), false)
end)

test("an interrupted round end quarantines both round gates", function()
  for _, gate in ipairs({ "active", "spectating" }) do
    local env = bootClient()
    local game = require("arcade/game")
    if gate == "active" then setupRound(env) else env.fire("cnr_spectate", { phase = "running" }) end
    local ok, value = game.call(gate)
    assert(ok and value == true)
    require("copsAndRobbers/groundSight").configure = failCleanup
    local errors = recordErrors()
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assert(errors[1]:find("injected cleanup failure", 1, true))
    for _, name in ipairs({ "active", "spectating" }) do
      local called, _, why = game.call(name)
      assertEq(called, false)
      assertEq(why, "quarantined")
    end
  end
end)

for _, placed in ipairs({ true, false }) do
  test("pin: round end during prep unfreezes the round car " .. (placed and "after placement" or "pending placement"), function()
    local env = bootClient()
    env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "prep" })
    if placed then env.tick(2) end
    assertEq(env.lastSent("cnr_myVehicle") ~= nil, placed)
    local car = getPlayerVehicle(0)
    local before = #car.commands
    assert(table.concat(car.commands, "\n"):find("controller.setFreeze(1)", 1, true))
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assert(table.concat(car.commands, "\n", before + 1):find("controller.setFreeze(0)", 1, true))
  end)
end

for _, step in ipairs({ "AI deletion", "ground sight" }) do
  test("endRound detaches the AI records before " .. step .. " can fail", function()
    local env = bootClient()
    local ai = require("copsAndRobbers/ai")
    ai.setup({ model = "pickup", ai = { { id = -1, role = "cop", name = "AI cop" } } })
    local car = assert(ai.objects()[1]).obj
    local deletes = 0
    car.delete = function() deletes = deletes + 1; failCleanup() end
    if step == "ground sight" then
      require("copsAndRobbers/groundSight").configure = failCleanup
    end
    local errors = recordErrors()
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assert(errors[1]:find("injected cleanup failure", 1, true))
    assertEq(deletes, step == "AI deletion" and 2 or 1)
    assertEq(#ai.objects(), 0)
    env.nextId = car:getID() - 1
    local replacement = core_vehicles.spawnNewVehicle("pickup", { autoEnterVehicle = false })
    assertEq(replacement:getID(), car:getID())
    assertEq(#ai.tick(10), 0)
    assertEq(#replacement.commands, 0)
  end)
end

local function assertHudDisconnectAfterCleanupError(cleanup, message)
  local env = bootClient()
  setupRound(env)
  local hud = require("copsAndRobbers/hudfeed")
  local order = {}
  hud.leave = function() order[#order + 1] = "leave" end
  hud.connect = function(on)
    assertEq(on, false)
    order[#order + 1] = "disconnect"
  end
  require("copsAndRobbers/groundSight").configure = cleanup
  local errors = recordErrors("cnr")
  env.engineHook("onBeamMPServerLeave")
  assertEq(table.concat(order, ","), "leave,disconnect")
  assertEq(#errors, 1)
  assert(errors[1]:find(message, 1, true), errors[1])
end

test("leaveServer disconnects the HUD even when endRound throws", function()
  assertHudDisconnectAfterCleanupError(failCleanup, "injected cleanup failure")
end)

test("leaveServer disconnects the HUD when the cleanup error cannot be converted to text", function()
  local err = setmetatable({}, { __tostring = failCleanup })
  assertHudDisconnectAfterCleanupError(function() error(err) end, "(error object could not be converted)")
end)

for _, role in ipairs({ "runner", "cop" }) do
  test("a throwing mission-end cleanup brings no round back on the next map: " .. role, function()
    local heliState
    local env = bootClient({ beforeLoad = function()
      local heli = require("copsAndRobbers/heli")
      local new = heli.new
      heli.new = function(...)
        heliState = new(...)
        return heliState
      end
    end })
    env.fire("cnr_roundSetup", {
      role = role, runnerId = role == "runner" and 1 or -1, model = "pickup", phase = role == "runner" and "prep" or "running",
      evolving = true, config = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = { gear1 = 3.1 } },
      heli = { phase = "searching", seconds = 100 }, sky = { time = "night" },
    })
    if role == "cop" then
      env.fire("cnr_setupAI", { model = "pickup", ai = { { id = -1, role = "runner", name = "AI runner" } } })
    end
    env.tick(2)
    assertEq(heliState.phase, "searching")
    if role == "runner" then
      local change = assert(env.lastSent("cnr_change"))
      assertEq(#change.changes, 0)
      local vehicles = require("copsAndRobbers/vehicles")
      assertEq(vehicles.currentSetup().parts.pickup_engine, "v8")
      env.liveParts.pickup_engine = "v8_60"
      assertEq(vehicles.currentSetup().parts.pickup_engine, "v8_60")
      assertEq(env.lastSent("cnr_change"), change)
    else
      assert(heliState.flight, "the cop's helicopter must be flying")
    end
    require("copsAndRobbers/groundSight").configure = failCleanup
    local errors = recordErrors("cnr")
    env.endMission()
    assertEq(#errors, 1)
    assert(errors[1]:find("injected cleanup failure", 1, true))
    local effects = 0
    local create = createObject
    _G.createObject = function(...)
      effects = effects + 1
      return create(...)
    end
    local sent, triggers = #env.sent, #env.triggers
    env.tick(10)
    for i = sent + 1, #env.sent do assert(env.sent[i].ev ~= "cnr_change") end
    for i = triggers + 1, #env.triggers do
      local event = env.triggers[i]
      assert(event.name ~= "CnRHud" or event.data.mode ~= "round")
    end
    assertEq(effects, 0)
  end)
end

test("cnr_trafficStart is ignored without hooks", function()
  local env = bootClient()
  env.manager.game.detach()
  env.fire("cnr_trafficStart", { count = 2 })
  assertEq(#env.trafficSpawns, 0)
  assertEq(env.trafficDeletes, 0)
end)

test("a missing or throwing trafficHeld ignores the event", function()
  for _, hooks in ipairs({ {}, { trafficHeld = function() error("gate failure") end } }) do
    local env = bootClient()
    env.manager.game.attach(hooks)
    env.fire("cnr_trafficStart", { count = 2 })
    assertEq(#env.trafficSpawns, 0)
    assertEq(env.trafficDeletes, 0)
  end
end)

test("cnr_roundCars is ignored without hooks", function()
  local env = bootClient()
  local extra = {}
  env.mpVehicles["2-1"] = extra
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.tick(1)
  assertEq(extra.hideNametag, true)
  env.manager.game.detach()
  env.fire("cnr_roundCars", { keys = {} })
  assertEq(extra.hideNametag, true)
end)

test("onRoundCars gets the previous owners", function()
  local env = bootClient()
  local previous
  env.manager.game.attach({ onRoundCars = function(owners) previous = owners end })
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  assert(previous and not next(previous), "first list has no previous owners")
  env.fire("cnr_roundCars", { keys = { "2-1" } })
  assertEq(previous["2"], "2-0")
  assertEq(env.manager.traffic.roundCar(2), "2-1")
end)

test("a throwing onRoundCars clears the locally owned list during recovery", function()
  local env = bootClient()
  env.manager.game.attach({ onRoundCars = function() error("list failure") end })
  local errors = recordErrors()
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  assertEq(#errors, 1)
  assert(errors[1]:find("list failure", 1, true))
  assertEq(env.manager.traffic.roundCar(2), nil)
end)

test("a missing notify drops the notice and logs it", function()
  local env = bootClient()
  env.manager.game.attach({ trafficHeld = function() return false end })
  gameplay_traffic.spawnTraffic = nil
  local errors = recordErrors()
  local notices, event = 0, require("copsAndRobbers/hudfeed").event
  require("copsAndRobbers/hudfeed").event = function(...)
    notices = notices + 1
    return event(...)
  end
  env.fire("cnr_trafficStart", { count = 2 })
  assertEq(notices, 0)
  assertEq(#errors, 1)
  assertEq(errors[1], "notice dropped: Traffic could not spawn")
end)

test("a throwing notify logs the fault once", function()
  local env = bootClient()
  env.manager.game.attach({
    trafficHeld = function() return false end,
    notify = function() error("notice failure", 0) end,
  })
  gameplay_traffic.spawnTraffic = nil
  local errors = recordErrors()
  env.fire("cnr_trafficStart", { count = 2 })
  assertEq(#errors, 1)
  assertEq(errors[1], "notify hook failed: notice failure")
end)

test("the manager sends cnr_trafficCars at the traffic step", function()
  local env = bootClient()
  env.fire("cnr_trafficStart", { count = 2 })
  assertEq(env.lastSent("cnr_trafficCars"), nil)
  local expected = {}
  for id in pairs(env.gameTraffic) do expected[#expected + 1] = id end
  table.sort(expected)
  assertEq(#expected, 2)
  env.manager.traffic.step()
  assertEq(table.concat(env.lastSent("cnr_trafficCars").vids, ","), table.concat(expected, ","))
end)
