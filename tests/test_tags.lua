local tags, clock

local saved = {}
local seen
local vehicles

local function iterator(ctx)
  local ids = { 1, 2, 3 }
  local i = 0
  return function()
    i = i + 1
    if ids[i] then return ids[i], { id = ids[i] } end
  end, ctx
end

local function draw()
  seen = {}
  for id in activeVehiclesIterator({}) do seen[#seen + 1] = id end
end

local function setup()
  package.loaded["arcade/tags"] = nil
  tags = require("arcade/tags")
  clock = require("arcade/clock")
  local previousTime = clock.now()
  for _, k in ipairs({ "MPVehicleGE", "activeVehiclesIterator", "ui_apps_minimap_vehicles", "log" }) do saved[k] = _G[k] end
  _G.log = function() end
  vehicles = { ["2-0"] = {} }
  MPVehicleGE = { getVehicles = function() return vehicles end }
  activeVehiclesIterator = iterator
  ui_apps_minimap_vehicles = { drawOtherVehicles = draw }
  seen = nil
  return previousTime
end

local function teardown()
  tags.unload()
  _G.MPVehicleGE = saved.MPVehicleGE
  _G.activeVehiclesIterator = saved.activeVehiclesIterator
  _G.ui_apps_minimap_vehicles = saved.ui_apps_minimap_vehicles
  _G.log = saved.log
end

local function run(fn)
  local previousTime = setup()
  local ok, err = pcall(fn)
  teardown()
  clock.set(previousTime)
  if not ok then error(err, 0) end
end

local function ids()
  return table.concat(seen, ",")
end

test("a hidden runner has no name tag and no minimap marker", function()
  run(function()
    tags.set({ vids = { [2] = true }, keys = { ["2-0"] = true } })
    clock.set(0)
    tags.tick()
    assertEq(vehicles["2-0"].hideNametag, true)
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(ids(), "1,3")
    assertEq(activeVehiclesIterator, iterator)
  end)
end)

test("an error in the draw still restores the iterator and does not escape", function()
  run(function()
    ui_apps_minimap_vehicles.drawOtherVehicles = function() error("boom") end
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(activeVehiclesIterator, iterator)
  end)
end)

test("a draw error is logged once per load", function()
  run(function()
    local logs = {}
    _G.log = function(level, tag, msg) logs[#logs + 1] = { level = level, tag = tag, msg = msg } end
    local ok, err = pcall(function()
      local function failing() error("boom") end
      ui_apps_minimap_vehicles.drawOtherVehicles = failing
      tags.set({ vids = { [2] = true } })
      clock.set(0)
      tags.tick()
      ui_apps_minimap_vehicles.drawOtherVehicles()
      ui_apps_minimap_vehicles.drawOtherVehicles()
      tags.unload()
      package.loaded["arcade/tags"] = nil
      tags = require("arcade/tags")
      tags.set({ vids = { [2] = true } })
      clock.set(0)
      tags.tick()
      assert(ui_apps_minimap_vehicles.drawOtherVehicles ~= failing)
      ui_apps_minimap_vehicles.drawOtherVehicles()
    end)
    assert(ok, err)
    assertEq(#logs, 2)
    assertEq(logs[1].level, "E"); assertEq(logs[1].tag, "cnr_hiding")
    assertEq(logs[1].msg:find("boom", 1, true) ~= nil, true)
  end)
end)

test("a draw error is logged again after unload without reloading the module", function()
  run(function()
    local logs = {}
    _G.log = function(level, tag, msg) logs[#logs + 1] = msg end
    local ok, err = pcall(function()
      ui_apps_minimap_vehicles.drawOtherVehicles = function() error("boom") end
      tags.set({ vids = { [2] = true } })
      clock.set(0)
      tags.tick()
      ui_apps_minimap_vehicles.drawOtherVehicles()
      tags.unload()
      ui_apps_minimap_vehicles.drawOtherVehicles = function() error("boom") end
      tags.set({ vids = { [2] = true } })
      clock.set(10)
      tags.tick()
      ui_apps_minimap_vehicles.drawOtherVehicles()
    end)
    assert(ok, err)
    assertEq(#logs, 2)
  end)
end)

test("with no target the draw sees every vehicle", function()
  run(function()
    tags.set(nil)
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(ids(), "1,2,3")
  end)
end)

test("an empty minimap set delegates with the original iterator, arguments and result", function()
  run(function()
    ui_apps_minimap_vehicles.drawOtherVehicles = function(arg)
      assertEq(activeVehiclesIterator, iterator)
      draw()
      return arg
    end
    tags.set({ vids = {} })
    clock.set(0)
    tags.tick()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles("pass"), "pass")
    assertEq(ids(), "1,2,3")
  end)
end)

test("a tag-only target leaves the minimap untouched", function()
  run(function()
    tags.set({ keys = { ["2-0"] = true } })
    clock.set(0)
    tags.tick()
    assertEq(vehicles["2-0"].hideNametag, true)
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(ids(), "1,2,3")
  end)
end)

test("clear shows the name tag again", function()
  run(function()
    tags.set({ keys = { ["2-0"] = true } })
    clock.set(0)
    tags.tick()
    tags.set(nil)
    assertEq(vehicles["2-0"].hideNametag, nil)
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(ids(), "1,2,3")
  end)
end)

test("a changed key clears the old name tag", function()
  run(function()
    vehicles["2-1"] = {}
    tags.set({ keys = { ["2-0"] = true } })
    tags.set({ keys = { ["2-1"] = true } })
    assertEq(vehicles["2-0"].hideNametag, nil)
    assertEq(vehicles["2-1"].hideNametag, true)
  end)
end)

test("a rebuilt vehicle table gets the flag back within a second", function()
  run(function()
    tags.set({ keys = { ["2-0"] = true } })
    clock.set(0)
    tags.tick()
    vehicles = { ["2-0"] = {} }
    tags.set({ keys = { ["2-0"] = true } })
    clock.set(0.5)
    tags.tick()
    clock.set(1.0)
    tags.tick()
    assertEq(vehicles["2-0"].hideNametag, true)
  end)
end)

test("the minimap is wrapped lazily and again after a reload", function()
  run(function()
    local original = ui_apps_minimap_vehicles
    ui_apps_minimap_vehicles = nil
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles = original
    assertEq(original.drawOtherVehicles, draw)
    clock.set(1)
    tags.tick()
    assert(original.drawOtherVehicles ~= draw)
    local fresh = { drawOtherVehicles = draw }
    ui_apps_minimap_vehicles = fresh
    clock.set(2)
    tags.tick()
    assert(fresh.drawOtherVehicles ~= draw)
    fresh.drawOtherVehicles()
    assertEq(ids(), "1,3")
  end)
end)

test("unload restores the original and leaves a foreign replacement", function()
  run(function()
    clock.set(0)
    tags.tick()
    tags.unload()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, draw)
    clock.set(1)
    tags.tick()
    local foreign = function() end
    ui_apps_minimap_vehicles.drawOtherVehicles = foreign
    tags.unload()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, foreign)
  end)
end)

test("an older wrapped table coming back never makes the wrapper call itself", function()
  run(function()
    local calls = 0
    local extA = { drawOtherVehicles = function()
      calls = calls + 1
      if calls > 5 then error("recursed") end
      draw()
    end }
    local extB = { drawOtherVehicles = draw }
    ui_apps_minimap_vehicles = extA
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles = extB
    clock.set(1)
    tags.tick()
    ui_apps_minimap_vehicles = extA
    clock.set(2)
    tags.tick()
    debug.sethook(function() error("draw did not return") end, "", 1000000)
    local ok1, e1 = pcall(extA.drawOtherVehicles)
    tags.set(nil)
    local ok2, e2 = pcall(extA.drawOtherVehicles)
    debug.sethook()
    assert(ok1, e1)
    assert(ok2, e2)
    assert(calls <= 5)
    assertEq(ids(), "1,2,3")
  end)
end)

test("after unload a leftover wrapper is a pure pass-through", function()
  run(function()
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    local wrapper = ui_apps_minimap_vehicles.drawOtherVehicles
    tags.unload()
    wrapper()
    assertEq(ids(), "1,2,3")
  end)
end)

test("several keys are hidden together and cleared together", function()
  run(function()
    vehicles["3-0"] = {}
    vehicles["4-0"] = {}
    tags.set({ keys = { ["3-0"] = true, ["4-0"] = true } })
    assertEq(vehicles["3-0"].hideNametag, true)
    assertEq(vehicles["4-0"].hideNametag, true)
    assertEq(vehicles["2-0"].hideNametag, nil)
    tags.set(nil)
    assertEq(vehicles["3-0"].hideNametag, nil)
    assertEq(vehicles["4-0"].hideNametag, nil)
  end)
end)

test("a key leaving the target gets its name tag back", function()
  run(function()
    vehicles["3-0"] = {}
    tags.set({ keys = { ["2-0"] = true, ["3-0"] = true } })
    tags.set({ keys = { ["3-0"] = true } })
    assertEq(vehicles["2-0"].hideNametag, nil)
    assertEq(vehicles["3-0"].hideNametag, true)
    tags.set(nil)
    assertEq(vehicles["3-0"].hideNametag, nil)
  end)
end)

test("a cop key received before its vehicle entry is retried without a new target", function()
  run(function()
    tags.set({ keys = { ["3-0"] = true } })
    clock.set(0)
    tags.tick()
    vehicles["3-0"] = {}
    clock.set(1)
    tags.tick()
    assertEq(vehicles["3-0"].hideNametag, true)
    tags.set(nil)
    assertEq(vehicles["3-0"].hideNametag, nil)
  end)
end)

test("the wrapper skips several vids", function()
  run(function()
    tags.set({ vids = { [1] = true, [3] = true } })
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(ids(), "2")
    assertEq(activeVehiclesIterator, iterator)
  end)
end)

test("the re-assert restores every hidden key after a rebuilt vehicle table", function()
  run(function()
    vehicles["3-0"] = {}
    tags.set({ keys = { ["2-0"] = true, ["3-0"] = true } })
    clock.set(0)
    tags.tick()
    vehicles = { ["2-0"] = {}, ["3-0"] = {} }
    clock.set(1)
    tags.tick()
    assertEq(vehicles["2-0"].hideNametag, true)
    assertEq(vehicles["3-0"].hideNametag, true)
  end)
end)

local function namedDraw(name, calls)
  return function()
    calls[#calls + 1] = name
    draw()
  end
end

test("an older minimap table coming back draws with its own original, and unload gives each table its own", function()
  run(function()
    local calls = {}
    local drawA, drawB = namedDraw("A", calls), namedDraw("B", calls)
    local extA, extB = { drawOtherVehicles = drawA }, { drawOtherVehicles = drawB }
    ui_apps_minimap_vehicles = extA
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    ui_apps_minimap_vehicles = extB
    clock.set(1)
    tags.tick()
    ui_apps_minimap_vehicles = extA
    clock.set(2)
    tags.tick()
    extA.drawOtherVehicles()
    assertEq(table.concat(calls, ","), "A")
    assertEq(ids(), "1,3")
    tags.unload()
    assertEq(extA.drawOtherVehicles, drawA)
    assertEq(extB.drawOtherVehicles, drawB)
  end)
end)

test("after the minimap reloads, the old table gets its original back and its old wrapper keeps to it", function()
  run(function()
    local calls = {}
    local drawA, drawB = namedDraw("A", calls), namedDraw("B", calls)
    local extA, extB = { drawOtherVehicles = drawA }, { drawOtherVehicles = drawB }
    ui_apps_minimap_vehicles = extA
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    local oldWrapper = extA.drawOtherVehicles
    ui_apps_minimap_vehicles = extB
    clock.set(1)
    tags.tick()
    assertEq(extA.drawOtherVehicles, drawA)
    assert(extB.drawOtherVehicles ~= drawB)
    oldWrapper()
    assertEq(table.concat(calls, ","), "A")
    extB.drawOtherVehicles()
    assertEq(table.concat(calls, ","), "A,B")
    assertEq(ids(), "1,3")
  end)
end)

test("hiding applies, reasserts and clears tags in key order", function()
  run(function()
    local keys = setmetatable({ ["2-0"] = true, ["3-0"] = true }, {
      __pairs = function()
        local order, i = { "3-0", "2-0" }, 0
        return function()
          i = i + 1
          if order[i] then return order[i], true end
        end
      end,
    })
    local writes = {}
    for _, key in ipairs({ "2-0", "3-0" }) do
      vehicles[key] = setmetatable({}, {
        __newindex = function(_, field, value)
          assertEq(field, "hideNametag")
          writes[#writes + 1] = key .. "=" .. tostring(value)
        end,
      })
    end
    tags.set({ keys = keys })
    assertEq(table.concat(writes, ","), "2-0=true,3-0=true")
    writes = {}
    clock.set(0)
    tags.tick()
    assertEq(table.concat(writes, ","), "2-0=true,3-0=true")
    writes = {}
    tags.set(nil)
    assertEq(table.concat(writes, ","), "2-0=nil,3-0=nil")
    tags.set({ keys = keys })
    writes = {}
    tags.leave()
    assertEq(table.concat(writes, ","), "2-0=nil,3-0=nil")
  end)
end)

dofile("tests/client_trace.lua")

local function hideTags(env)
  env.manager.game.setClock(10)
  env.mpVehicles["2-0"] = {}
  env.manager.tags.set({ vids = { [2] = true }, keys = { ["2-0"] = true } })
  env.manager.tags.tick()
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
end

test("tags reset unwraps the minimap", function()
  clientTraceRun({ effects = "full", steps = function(env)
    local original = ui_apps_minimap_vehicles.drawOtherVehicles
    hideTags(env)
    assert(ui_apps_minimap_vehicles.drawOtherVehicles ~= original)
    require("arcade/resets").reset()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, original)
    assertEq(env.mpVehicles["2-0"].hideNametag, nil)
  end })
end)

test("tags leave keeps the wrapper installed", function()
  run(function()
    tags.set({ vids = { [2] = true } })
    clock.set(0)
    tags.tick()
    local wrapper = ui_apps_minimap_vehicles.drawOtherVehicles
    assert(wrapper ~= draw)
    tags.leave()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, wrapper)
    wrapper()
    assertEq(ids(), "1,2,3")
  end)
end)

test("tags leave undoes what it holds", function()
  clientTraceRun({ effects = "full", steps = function(env)
    hideTags(env)
    require("arcade/resets").leave()
    assertEq(env.mpVehicles["2-0"].hideNametag, nil)
  end })
end)

test("tags reset also clears its timestamps", function()
  clientTraceRun({ effects = "full", steps = function(env)
    local original = ui_apps_minimap_vehicles.drawOtherVehicles
    hideTags(env)
    env.manager.tags.reset()
    assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, original)
    env.manager.game.setClock(0)
    env.manager.tags.tick()
    assert(ui_apps_minimap_vehicles.drawOtherVehicles ~= original)
  end })
end)

local function assertTagsIdle(lines, action)
  local before = #lines
  local getVehicles = MPVehicleGE.getVehicles
  MPVehicleGE.getVehicles = function() error("unexpected vehicle lookup") end
  local ok, err = pcall(action)
  MPVehicleGE.getVehicles = getVehicles
  assert(ok, err)
  assertEq(#lines, before)
end

test("tags leave and reset are idle when nothing is held", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    assertTagsIdle(lines, env.manager.tags.leave)
    assertTagsIdle(lines, env.manager.tags.reset)
  end })
end)

local function startTaggedRound(env)
  env.addObject(300, vec3(0, 100, 0))
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running" })
  env.fire("cnr_roundCars", { keys = { "1-100", "2-0" } })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
end

test("tags leave is idle after the game's normal cleanup", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    startTaggedRound(env)
    env.fire("cnr_roundEnd", { reason = "called", runnerId = 1 })
    assertEq(env.mpVehicles["2-0"].hideNametag, nil)
    assertTagsIdle(lines, env.manager.tags.leave)
  end })
end)

test("tags reset is idle after the game's unload", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local original = ui_apps_minimap_vehicles.drawOtherVehicles
    startTaggedRound(env)
    assert(ui_apps_minimap_vehicles.drawOtherVehicles ~= original)
    local resets = 0
    local unloaded = env.manager.game.unloaded
    env.manager.game.unloaded = function()
      assertEq(env.mpVehicles["2-0"].hideNametag, nil)
      assertEq(ui_apps_minimap_vehicles.drawOtherVehicles, original)
      assertTagsIdle(lines, env.manager.tags.reset)
      resets = resets + 1
      unloaded()
    end
    env.unload("copsAndRobbers")
    assertEq(resets, 1)
  end })
end)
