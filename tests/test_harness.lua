dofile("tests/client_trace.lua")

test("the recorder writes two numDrops writes as two lines", function()
  local lines = clientTraceRun({ steps = function()
    local rain = createObject("Precipitation")
    rain:registerObject("traceRain")
    rain.numDrops = 120
    assertEq(rain:getField("numDrops", 0), "120")
    rain.numDrops = 300
  end })
  assertEq(lines[#lines - 1], 'field "traceRain" "numDrops" 120.0000')
  assertEq(lines[#lines], 'field "traceRain" "numDrops" 300.0000')
end)

test("the recorder snapshots effects in call order and forwards them to the fakes", function()
  local lines = clientTraceRun({ steps = function(env)
    local wind = vec3(0, 1.5, -2)
    core_environment.setState({ groundWind = wind })
    be:setGroundWind(wind)
    be:queueAllObjectLua("test")
    core_environment.enableChanges(false)
    wind.y = 20
    local obj = createObject("SFXEmitter")
    obj:registerObject("traceSound")
    scenetree.MissionGroup:addObject(obj)
    obj:play()
    require("utils/debugDraw").drawTriSolid(1, 2, 3)
    TriggerServerEvent("cnr_probe", {2, 1})
    guihooks.trigger("test", nil, true)
    ui_message("end")
    env.sky.endMission({})
    assertEq(env.sky.locked, true)
    assertEq(env.sky.triangles, 1)
    assertEq(env.sky.played[1], obj)
    assertEq(env.sky.deleted[1], "traceSound")
  end })
  local expected = {
    'core_environment.setState {["groundWind"]={["x"]=0.0000,["y"]=1.5000,["z"]=-2.0000}}',
    'be:setGroundWind {["x"]=0.0000,["y"]=1.5000,["z"]=-2.0000}',
    'be:queueAllObjectLua "test"', 'core_environment.enableChanges false',
    'createObject "SFXEmitter"', 'call "SFXEmitter#1" "registerObject" "traceSound"',
    'MissionGroup:addObject "traceSound"', 'call "traceSound" "play"',
    'debugDrawer:drawTriSolid 1.0000 2.0000 3.0000',
    'TriggerServerEvent "cnr_probe" {[1.0000]=2.0000,[2.0000]=1.0000}',
    'guihooks.trigger "test" nil true', 'ui_message "end"', 'call "traceSound" "delete"',
  }
  for i, line in ipairs(expected) do assertEq(lines[#lines - #expected + i], line) end
end)

test("the recorder captures RGBA draws with its own fakes and restores existing spies", function()
  local previousColor, previousDraw = color, package.loaded["utils/debugDraw"]
  local spyColor = function() return 0 end
  local spyDraw = { drawTriSolid = function() end }
  _G.color, package.loaded["utils/debugDraw"] = spyColor, spyDraw
  local ok, lines = pcall(clientTraceRun, { steps = function()
    require("utils/debugDraw").drawTriSolid(1, 2, 3, color(190, 207, 255, 2), true)
  end })
  local restoredColor, restoredDraw = color, package.loaded["utils/debugDraw"]
  _G.color, package.loaded["utils/debugDraw"] = previousColor, previousDraw
  assert(ok, lines)
  assertEq(lines[#lines], "debugDrawer:drawTriSolid 1.0000 2.0000 3.0000 "
    .. "{[1.0000]=190.0000,[2.0000]=207.0000,[3.0000]=255.0000,[4.0000]=2.0000} true")
  assertEq(restoredColor, spyColor)
  assertEq(restoredDraw, spyDraw)
end)

test("the recorder pins the ground model, temperature and sphere wraps", function()
  local lines = clientTraceRun({ steps = function()
    be:setGroundModel("ASPHALT", { staticFrictionCoefficient = 0.5 })
    core_environment.setTemperatureProfile(1, 2)
    debugDrawer:drawSphere(1, 2)
  end })
  assertEq(lines[#lines - 2], 'be:setGroundModel "ASPHALT" {["staticFrictionCoefficient"]=0.5000}')
  assertEq(lines[#lines - 1], "core_environment.setTemperatureProfile 1.0000 2.0000")
  assertEq(lines[#lines], "debugDrawer:drawSphere 1.0000 2.0000")
end)

test("the recorder writes negative zero as zero and NaN as nan", function()
  local lines = clientTraceRun({ steps = function()
    be:setGroundWind(vec3(-0.00001, 0 / 0, -0.0))
  end })
  assertEq(lines[#lines], 'be:setGroundWind {["x"]=0.0000,["y"]=nan,["z"]=0.0000}')
end)

test("labelling a deleted object doesn't touch it", function()
  local touches
  local lines = clientTraceRun({ steps = function(env)
    local obj = createObject("TSStatic")
    obj:registerObject("traceGone")
    obj:delete()
    touches = env.sky.deadTouches
    scenetree.MissionGroup:addObject(obj)
    touches = env.sky.deadTouches - touches
  end })
  assertEq(touches, 0)
  assertEq(lines[#lines], 'MissionGroup:addObject "traceGone"')
end)

test("a recorder error surfaces even when client code swallows it", function()
  local ok, err = pcall(clientTraceRun, { steps = function()
    pcall(TriggerServerEvent, "cnr_probe", function() end)
  end })
  assertEq(ok, false)
  assertEq(tostring(err):find("unsupported trace argument", 1, true) ~= nil, true)
end)

test("owned names resolve to their own side", function()
  assertEq(type(require("arcade.sky").pick), "function")
  assertEq(type(require("cnr.round")), "table")
  assertEq(type(require("copsAndRobbers/game")), "table")
  for _, name in ipairs({ "cnr/round", "copsAndRobbers.game", "arcade/settings" }) do
    local ok, err = pcall(require, name)
    assertEq(ok, false, name)
    assert(tostring(err):find("module '" .. name .. "' not found on its side", 1, true), err)
  end
end)

test("slash and dot arcade modules are each side's own", function()
  local clientSky = require("arcade/sky")
  local serverSky = require("arcade.sky")
  assertEq(type(clientSky.apply), "function")
  assertEq(type(clientSky.restore), "function")
  assertEq(type(serverSky.pick), "function")
  assertEq(type(serverSky.payload), "function")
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

test("field writes reach the effect hook in order", function()
  local fake, effects = fakeEnvironment(), {}
  local obj = createObject("Precipitation")
  fake.onEffect = function(kind, target, key, value)
    assertEq(target, obj)
    effects[#effects + 1] = table.concat({kind, key, value}, " ")
  end
  obj.numDrops = 120
  obj.numDrops = 300
  assertEq(obj:getField("numDrops"), "300")
  assertEq(table.concat(effects, ","), "field numDrops 120,field numDrops 300")
end)

test("scene calls keep their arguments and only registration assigns an id", function()
  local fake, calls = fakeEnvironment(), {}
  local obj = createObject("SFXEmitter")
  assertEq(obj:getID(), 0)
  local position = vec3(4, 5, 6)
  fake.onEffect = function(kind, target, method, ...)
    assertEq(kind, "call")
    assertEq(target, obj)
    if method == "setPosition" then
      assertEq(select("#", ...), 1)
      assertEq(..., position)
      calls[#calls + 1] = method
    else
      calls[#calls + 1] = table.concat({method, ...}, " ")
    end
  end
  local id = fake.nextObjectId
  obj:registerObject("sound")
  assertEq(obj:getID(), id)
  assertEq(obj:getName(), "sound")
  assertEq(scenetree.findObjectById(id), obj)
  scenetree.MissionGroup:addObject(obj)
  obj:setPosRot(1, 2, 3, 0, 0, 0, 1)
  assertEq(obj:getPosition().y, 2)
  obj:setPosition(position)
  assertEq(obj:getPosition().y, 5)
  obj:setVolumePitchCT(0.5, 1)
  obj:play()
  assertEq(obj.playing, true)
  obj:stop()
  assertEq(obj.playing, false)
  assertEq(obj.volume, 0.5)
  assertEq(obj.inMission, true)
  assertEq(table.concat(calls, ","), "registerObject sound,setPosRot 1 2 3 0 0 0 1,setPosition,setVolumePitchCT 0.5 1,play,stop")
  fake.onEffect = function() end
  local nextObj = createObject("SimObject")
  nextObj:registerObject("other")
  assert(nextObj:getID() > id)
  assertEq(obj:getID(), id)
end)

test("deleted objects count touches", function()
  local fake = fakeEnvironment()
  local obj = createObject("Precipitation")
  obj:registerObject("rain")
  local id = obj:getID()
  obj.numDrops = 100
  obj:delete()
  local effects = 0
  fake.onEffect = function() effects = effects + 1 end
  obj.numDrops = 200
  obj:play()
  assertEq(fake.deadTouches, 2)
  assertEq(obj.numDrops, 100)
  assertEq(#fake.played, 0)
  assertEq(obj:getID(), nil)
  assertEq(fake.deadTouches, 3)
  assertEq(effects, 0)
  assertEq(scenetree.findObject("rain"), nil)
  assertEq(scenetree.findObjectById(id), nil)
end)

test("end mission runs the hooks before deleting the mission objects", function()
  local fake, order = fakeEnvironment(), {}
  local kept, removed, unnamed = createObject("SimObject"), createObject("TSStatic"), createObject("TSStatic")
  kept:registerObject("outside")
  removed:registerObject("rod")
  local id = removed:getID()
  local deletedInHook = createObject("SimObject")
  scenetree.MissionGroup:addObject(deletedInHook)
  scenetree.MissionGroup:addObject(removed)
  fake.endMission({
    function()
      assertEq(scenetree.findObjectById(id), removed)
      order[#order + 1] = "game"
      scenetree.MissionGroup:addObject(unnamed)
    end,
    function()
      assertEq(scenetree.findObject("rod"), removed)
      deletedInHook:delete()
      order[#order + 1] = "manager"
    end,
  })
  assertEq(table.concat(order, ","), "game,manager")
  assertEq(scenetree.findObjectById(id), nil)
  assertEq(scenetree.findObject("rod"), nil)
  assertEq(scenetree.findObject("outside"), kept)
  scenetree.MissionGroup:deleteAllObjects()
  assertEq(fake.deadTouches, 0)
  unnamed:play()
  removed:play()
  assertEq(fake.deadTouches, 2)
end)

test("each frame sees the harness runtime and each boot has its own thunder fakes", function()
  for _ = 1, 2 do
    local env = bootClient()
    local times = {}
    env.M.onUpdate = function() times[#times + 1] = Engine.Platform.getRuntime() end
    env.tick(0.5, 0.25)
    assertEq(times[1], 0.25)
    assertEq(times[2], 0.5)
    assertEq(Engine.Platform.getRuntime(), 0.5)
    assertEq(env.sky.triangles, 0)
    require("utils/debugDraw").drawTriSolid(vec3(), vec3(), vec3(), color(1, 2, 3, 4), true)
    assertEq(env.sky.triangles, 1)
    assertEq(scenetree.findObject("cnrLightningBoltRod"), nil)
    local path = "/art/shapes/cnrLightning/main.materials.json"
    loadJsonMaterialsFile(path)
    assert(scenetree.findObject("cnrLightningBoltRod"))
    assertEq(env.materials[#env.materials], path)
  end
end)
