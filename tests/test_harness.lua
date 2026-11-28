dofile("tests/client_stubs.lua")

test("owned names resolve to their own side", function()
  assertEq(type(require("cnr.round")), "table")
  assertEq(type(require("copsAndRobbers/game")), "table")
  for _, name in ipairs({ "cnr/round", "copsAndRobbers.game", "arcade/settings" }) do
    local ok, err = pcall(require, name)
    assertEq(ok, false, name)
    assert(tostring(err):find("module '" .. name .. "' not found on its side", 1, true), err)
  end
end)

test("unrelated names fall through", function()
  assertEq(type(require("tests.fake_game")), "table")
end)

local function record(calls, label)
  return function() calls[#calls + 1] = label end
end

test("beammp keeps an old single handler when re-added", function()
  local env, calls = bootClient(), {}
  AddEventHandler("event", record(calls, "A"), "s")
  AddEventHandler("event", record(calls, "B"), "s")
  assertEq(env.dispatch("event"), 2)
  assertEq(table.concat(calls), "AB")
  assertEq(pcall(env.fire, "event"), false)
end)

test("beammp replace and remove keep its order", function()
  local env, calls = bootClient(), {}
  AddEventHandler("event", record(calls, "A"), "s1")
  AddEventHandler("event", record(calls, "B"), "s2")
  AddEventHandler("event", record(calls, "C"), "s3")
  AddEventHandler("event", record(calls, "D"), "s1")
  assertEq(table.concat(env.handlerSources("event"), ","), "s3,s2,s1")
  assertEq(env.dispatch("event"), 3)
  assertEq(table.concat(calls), "CBD")
  RemoveEventHandler("event", "s3")
  assertEq(table.concat(env.handlerSources("event"), ","), "s1,s2")
  assertEq(env.dispatch("event"), 2)
  assertEq(table.concat(calls), "CBDDB")
end)

test("remove then add leaves one handler with the caller's source", function()
  local env, calls = bootClient(), {}
  AddEventHandler("event", record(calls, "A"))
  assertEq(env.handlerSources("event")[1], debug.getinfo(1).source)
  RemoveEventHandler("event")
  AddEventHandler("event", record(calls, "B"))
  assertEq(env.handlerCount("event"), 1)
  env.fire("event")
  assertEq(table.concat(calls), "B")
end)

test("a handler error doesn't stop later handlers", function()
  local env = bootClient()
  local seen
  AddEventHandler("event", function() error("first", 0) end, "s1")
  AddEventHandler("event", function(data) seen = data end, "s2")
  assertEq(env.dispatch("event", "payload"), 2)
  assertEq(seen, "payload")
  assertEq(#env.dispatchErrors, 1)
  assertEq(env.dispatchErrors[1], "first")
end)

test("fire rethrows a handler error after dispatch", function()
  local env = bootClient()
  local failure = {}
  AddEventHandler("event", function() error(failure) end, "s")
  local ok, err = pcall(env.fire, "event")
  assertEq(ok, false)
  assertEq(err, failure)
  assertEq(env.dispatchErrors[1], failure)
  RemoveEventHandler("event", "s")
  AddEventHandler("event", function() end, "s")
  env.fire("event")
  assertEq(pcall(env.fire, "missing"), false)
end)

test("a throwing unload leaves the extension registered, and a second unload removes it", function()
  local env = bootClient()
  local calls = 0
  env.extensionFiles.fixture = function()
    return { onExtensionUnloaded = function()
      calls = calls + 1
      error("unload", 0)
    end }
  end
  extensions.load("fixture")
  local instance = assert(_G.fixture)
  local ok, err = pcall(extensions.unload, "fixture")
  assertEq(ok, false)
  assertEq(err, "unload")
  assertEq(extensions.isExtensionLoaded("fixture"), true)
  assertEq(_G.fixture, instance)
  extensions.unload("fixture")
  assertEq(calls, 1)
  assertEq(extensions.isExtensionLoaded("fixture"), false)
  assertEq(_G.fixture, nil)
end)

test("a second load keeps the instance and doesn't run its hook again", function()
  local env, calls = bootClient(), {}
  env.extensionFiles.fixture = function() return { onExtensionLoaded = record(calls, "load") } end
  assertEq(select("#", extensions.load("fixture")), 0)
  local instance = assert(_G.fixture)
  assertEq(select("#", extensions.load("fixture")), 0)
  assertEq(_G.fixture, instance)
  assertEq(env.loadHookCalls.fixture, 1)
  assertEq(table.concat(calls), "load")
  extensions.unload("fixture")
  extensions.load("fixture")
  assert(_G.fixture ~= instance)
  assertEq(env.loadHookCalls.fixture, 2)
end)

test("boot loads the game through extensions and ticks it", function()
  local env = bootClient()
  assertEq(extensions.isExtensionLoaded("copsAndRobbers"), true)
  assertEq(env.M, _G.copsAndRobbers)
  local steps = {}
  env.M.onUpdate = function(dt) steps[#steps + 1] = dt end
  env.tick(0.5, 0.25)
  assertEq(#steps, 2)
  assertEq(steps[1], 0.25)
  assertEq(steps[2], 0.25)
end)

test("a custom entry loads its child and receives lifecycle hooks in load order", function()
  local calls, obj = {}, nil
  local env = bootClient({ entry = "parent", beforeLoad = function(e)
    obj = createObject("SimObject")
    obj:registerObject("fixtureObject")
    scenetree.MissionGroup:addObject(obj)
    e.extensionFiles.parent = function()
      return {
        onExtensionLoaded = function()
          extensions.load("child")
          setExtensionUnloadMode("child", "manual")
          setExtensionUnloadMode("child", "manual")
        end,
        onUpdate = record(calls, "pU"), onBeamMPServerLeave = record(calls, "pL"),
        onClientEndMission = record(calls, "pE"),
        onExtensionUnloaded = function() extensions.unload("child") end,
      }
    end
    e.extensionFiles.child = function()
      return {
        onUpdate = record(calls, "cU"), onBeamMPServerLeave = record(calls, "cL"),
        onClientEndMission = function()
          assertEq(scenetree.findObject("fixtureObject"), obj)
          calls[#calls + 1] = "cE"
        end,
      }
    end
  end })
  assertEq(env.M, nil)
  assertEq(table.concat(env.manualExtensions), "child")
  setExtensionUnloadMode("child", "auto")
  assertEq(#env.manualExtensions, 0)
  env.tick(0.1)
  env.serverLeave()
  env.endMission()
  assertEq(scenetree.findObject("fixtureObject"), nil)
  extensions.unload("parent")
  env.tick(0.1)
  assertEq(table.concat(calls, ","), "pU,cU,pL,cL,pE,cE")
  assertEq(extensions.isExtensionLoaded("child"), false)
end)

test("boot clears client modules and registrations and keeps the live server module", function()
  local settings = require("arcade.settings")
  local env = bootClient()
  env.extensionFiles.fixture = function() return {} end
  extensions.load("fixture")
  local game = require("copsAndRobbers/game")
  package.loaded["arcade/fixture"] = {}
  package.loaded.arcade = {}
  bootClient({ beforeLoad = function()
    assertEq(_G.fixture, nil)
    assertEq(extensions.isExtensionLoaded("fixture"), false)
    assertEq(package.loaded["arcade/fixture"], nil)
    assertEq(package.loaded.arcade, nil)
  end })
  assert(require("copsAndRobbers/game") ~= game)
  assertEq(require("arcade.settings"), settings)
end)

test("fire rethrows the original error even when it is nil", function()
  local env = bootClient()
  local function fail() error(nil, 0) end
  local _, expected = pcall(fail)
  AddEventHandler("event", fail, "s")
  local ok, err = pcall(env.fire, "event")
  assertEq(ok, false)
  assertEq(err, expected)
end)

test("fire respects an error handled inside the callback", function()
  local env = bootClient()
  AddEventHandler("inner", function() error("inner", 0) end, "s")
  AddEventHandler("outer", function() assertEq(pcall(env.fire, "inner"), false) end, "s")
  env.fire("outer")
  assertEq(env.dispatchErrors[1], "inner")
  assertEq(#env.dispatchErrors, 1)
end)

test("a file-backed extension shares its module until unload", function()
  local env = bootClient()
  assertEq(require("copsAndRobbers"), env.M)
  extensions.unload("copsAndRobbers")
  assertEq(package.loaded.copsAndRobbers, nil)
  extensions.load("copsAndRobbers")
  assert(_G.copsAndRobbers ~= env.M)
  assertEq(require("copsAndRobbers"), _G.copsAndRobbers)
end)
