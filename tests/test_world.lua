dofile("tests/client_trace.lua")

local function worldFor(env)
  assertEq(type(env.manager.world), "table", "manager world service")
  return env.manager.world
end

local function boot()
  local env = bootClient({ engineFakes = true })
  return worldFor(env), env
end

local function setup(obj)
  obj:setField("shapeName", 0, "test.dae")
end

local function fail()
  error("injected failure", 0)
end

test("create records and returns the object in engine order", function()
  local world, env = boot()
  local calls = {}
  local function record(name) calls[#calls + 1] = name end
  local create, find = createObject, scenetree.findObject
  local add = scenetree.MissionGroup.addObject
  _G.createObject = function(class)
    record("create")
    return create(class)
  end
  local upcast = create("TSStatic")
  Sim.upcast = function(obj)
    assert(obj ~= upcast)
    record("upcast")
    return upcast
  end
  scenetree.findObject = function(name) record("find"); return find(name) end
  scenetree.MissionGroup.addObject = function(group, obj) record("add"); add(group, obj) end
  env.sky.onEffect = function(_, _, key) record(key) end
  local obj = assert(world.createObject("TSStatic", "example", setup, { upcast = true }))
  assertEq(table.concat(calls, ","), "create,upcast,setField,canSave,registerObject,find,add")
  assertEq(obj, upcast)
  assertEq(obj, find("example"))
  assertEq(obj.canSave, false)
  assertEq(#world.pending(), 0)
  world.reset()
  assertEq(find("example"), nil)
end)

local failures = {
  { "allocator throws", function() _G.createObject = fail end },
  { "allocator returns nil", function() _G.createObject = function() end end, "no TSStatic" },
  { "upcast throws", function() Sim.upcast = fail end },
  { "setup throws", function() end, nil, fail },
  { "registerObject throws", function(env) env.sky.onEffect = function(_, _, key)
    if key == "registerObject" then fail() end
  end end },
  { "findObject throws", function()
    local find = scenetree.findObject
    scenetree.findObject = function(name)
      scenetree.findObject = find
      fail()
    end
  end },
  { "registration check fails", function()
    local find = scenetree.findObject
    scenetree.findObject = function()
      scenetree.findObject = find
      return nil
    end
  end, "registration failed" },
  { "addObject throws", function() scenetree.MissionGroup.addObject = fail end },
  { "getID throws", function()
    local create = createObject
    _G.createObject = function(class)
      local obj = create(class)
      obj.getID = fail
      return obj
    end
  end },
}

for _, case in ipairs(failures) do
  test("a create that fails leaves no object when " .. case[1], function()
    local world, env = boot()
    case[2](env)
    local obj, err = world.createObject("TSStatic", "example", case[4] or setup,
      { upcast = true, checkMessage = "registration failed" })
    assertEq(obj, nil)
    assertEq(err, case[3] or "injected failure")
    assertEq(scenetree.findObject("example"), nil)
    assertEq(scenetree.findObjectById(1), nil)
    assertEq(#world.pending(), 0)
  end)
end

for i = 1, 2 do
  local case = failures[i]
  test("a warm-up that fails leaves no object when " .. case[1], function()
    local world, env = boot()
    case[2](env)
    world.warmObject("TSStatic", "example", function() error("unexpected setup") end)
    assertEq(scenetree.findObject("example"), nil)
    assertEq(#world.pending(), 0)
  end)
end

local function preventDelete(throws)
  local create, restore = createObject
  _G.createObject = function(class)
    local obj = create(class)
    local original = obj.delete
    obj.delete = throws and fail or function() end
    restore = function() obj.delete = original; return obj end
    return obj
  end
  return function() return restore() end
end

test("a warm-up whose delete silently fails stays pending", function()
  local world = boot()
  preventDelete(false)
  world.warmObject("TSStatic", "example", setup)
  assert(scenetree.findObject("example"))
  assertEq(world.pending()[1], "example")
end)

test("a warm-up hands back its object only while the delete is pending, for a retry by that handle", function()
  local world = boot()
  assertEq(world.warmObject("TSStatic", "example", setup), nil)
  local restore = preventDelete(true)
  local warm = world.warmObject("TSStatic", "example", setup)
  assertEq(warm, scenetree.findObject("example"))
  assertEq(world.removeObject(warm), false)
  restore()
  local replacement = createObject("TSStatic")
  replacement:registerObject("example")
  assertEq(world.removeObject(warm), true)
  assertEq(scenetree.findObjectById(warm:getID()), nil)
  assertEq(scenetree.findObject("example"), replacement)
  assertEq(#world.pending(), 0)
end)

test("a failed create before registration is deleted by its handle", function()
  local world, env = boot()
  local create, allocated, deleted = createObject
  _G.createObject = function(class)
    allocated = create(class)
    return allocated
  end
  Sim.upcast = function() return {} end
  env.sky.onEffect = function(_, obj, key) if key == "delete" then deleted = obj end end
  assertEq(world.createObject("TSStatic", "example", fail, { upcast = true }), nil)
  assert(allocated)
  assertEq(deleted, allocated)
end)

test("an object that survives its delete stays pending and is retried at reset", function()
  local world = boot()
  local restore = preventDelete(false)
  local obj = assert(world.createObject("TSStatic", "example", setup))
  assertEq(world.removeObject(obj), false)
  assertEq(world.pending()[1], "example")
  restore()
  world.reset()
  assertEq(scenetree.findObject("example"), nil)
  assertEq(#world.pending(), 0)
end)

test("the warm-up keeps its sequence", function()
  local world, env = boot()
  local calls = {}
  local create = createObject
  _G.createObject = function(class)
    calls[#calls + 1] = "create"
    return create(class)
  end
  env.sky.onEffect = function(_, _, key) calls[#calls + 1] = key end
  scenetree.MissionGroup.addObject = function()
    calls[#calls + 1] = "unexpected add"
    fail()
  end
  world.warmObject("TSStatic", "example", setup)
  assertEq(table.concat(calls, ","), "create,setField,canSave,registerObject,delete")
  assertEq(scenetree.findObject("example"), nil)
end)

test("removeObject by name removes an unlisted leftover", function()
  local world = boot()
  local obj = createObject("TSStatic")
  obj:registerObject("example")
  assertEq(world.removeObject("example"), true)
  assertEq(scenetree.findObject("example"), nil)
  assertEq(world.removeObject("example"), true)
end)

test("removeObject reports the last lookup or delete error", function()
  local world = boot()
  local obj = createObject("TSStatic")
  obj:registerObject("example")
  local find = scenetree.findObject
  local remove = obj.delete
  local lookupFails = true
  scenetree.findObject = function(name)
    if lookupFails then error("lookup failed", 0) end
    return find(name)
  end
  local gone, err = world.removeObject("example")
  assertEq(gone, false)
  assertEq(err, "lookup failed")

  lookupFails = false
  obj.delete = function() error("delete failed", 0) end
  gone, err = world.removeObject("example")
  assertEq(gone, false)
  assertEq(err, "delete failed")

  obj.delete = function()
    lookupFails = true
    error("delete failed", 0)
  end
  gone, err = world.removeObject(obj)
  assertEq(gone, false)
  assertEq(err, "lookup failed")

  lookupFails = false
  obj.delete = remove
  gone, err = world.removeObject("example")
  assertEq(gone, true)
  assertEq(err, nil)
end)

test("a lookup that throws counts as alive", function()
  local world = boot()
  local find = scenetree.findObjectById
  local obj = assert(world.createObject("TSStatic", "example", setup))
  local id = obj:getID()
  scenetree.findObjectById = fail
  assertEq(world.removeObject(obj), false)
  assertEq(world.pending()[1], "example")
  scenetree.findObjectById = find
  assertEq(find(id), obj, "identity was unavailable")
  world.reset()
  assertEq(find(id), nil)
  assertEq(#world.pending(), 0)
end)

test("reset drops a stale scene record when an id is reused", function()
  local world, env = boot()
  local obj = assert(world.createObject("TSStatic", "example", setup))
  local id = obj:getID()
  obj:delete()
  env.sky.nextObjectId = id
  local replacement = createObject("TSStatic")
  replacement:registerObject("replacement")
  world.reset()
  assertEq(scenetree.findObjectById(id), replacement)
  assertEq(env.sky.deadTouches, 0)
  assertEq(#world.pending(), 0)
end)

test("removeObject accepts a live handle whose id belonged to a stale record", function()
  local world, env = boot()
  local old = assert(world.createObject("TSStatic", "example", setup))
  local id = old:getID()
  old:delete()
  env.sky.nextObjectId = id
  local replacement = createObject("TSStatic")
  replacement:registerObject("replacement")
  assertEq(world.removeObject(replacement), true)
  assertEq(scenetree.findObjectById(id), nil)
  assertEq(env.sky.deadTouches, 0)
end)

test("removeObject by name also removes a leftover replacing a stale record", function()
  local world = boot()
  local obj = assert(world.createObject("TSStatic", "example", setup))
  obj:delete()
  local replacement = createObject("TSStatic")
  replacement:registerObject("example")
  assertEq(world.removeObject("example"), true)
  assertEq(scenetree.findObject("example"), nil)
end)

test("an equivalent engine handle retries the existing pending removal", function()
  local world = boot()
  local original = assert(world.createObject("TSStatic", "example", setup))
  local id = original:getID()
  local mt = getmetatable(original)
  local alias = setmetatable({}, mt)
  mt.__eq = function(a, b)
    return (rawequal(a, original) and rawequal(b, alias)) or (rawequal(a, alias) and rawequal(b, original))
  end
  local find = scenetree.findObjectById
  scenetree.findObjectById = fail
  assertEq(world.removeObject(original), false)
  scenetree.findObjectById = find
  assertEq(world.removeObject(alias), true)
  assertEq(find(id), nil)
  assertEq(#world.pending(), 0)
end)

for _, survivor in ipairs({ "original", "replacement", "unrelated" }) do
  test("a failed lookup retains removals across id reuse when the survivor is " .. survivor, function()
    local world, env = boot()
    local original = assert(world.createObject("TSStatic", "original", setup))
    local id = original:getID()
    local find = scenetree.findObjectById
    scenetree.findObjectById = fail
    assertEq(world.removeObject(original), false)
    if survivor ~= "original" then original:delete() end
    local replacement = createObject("TSStatic")
    if survivor == "original" then
      replacement.getID = function() return id end
    else
      env.sky.nextObjectId = id
      replacement:registerObject("replacement")
    end
    local gone, err = world.removeObject(replacement)
    assertEq(gone, false)
    assertEq(err, "injected failure")
    assertEq(#world.pending(), 2)
    local unrelated
    if survivor == "unrelated" then
      replacement:delete()
      env.sky.nextObjectId = id
      unrelated = createObject("TSStatic")
      unrelated:registerObject("unrelated")
    end
    scenetree.findObjectById = find
    world.reset()
    assertEq(find(id), unrelated)
    assertEq(env.sky.deadTouches, 0)
    assertEq(#world.pending(), 0)
  end)
end

for _, operation in ipairs({ "warm-up", "failed create", "named leftover" }) do
  test("cleanup retries the renamed " .. operation .. " by identity after a silent refusal", function()
    local world, env = boot()
    local create = createObject
    local restore = preventDelete(false)
    if operation == "warm-up" then
      world.warmObject("TSStatic", "example", setup)
    elseif operation == "failed create" then
      scenetree.MissionGroup.addObject = fail
      assertEq(world.createObject("TSStatic", "example", setup), nil)
    else
      local leftover = createObject("TSStatic")
      leftover:registerObject("example")
      assertEq(world.removeObject("example"), false)
    end
    local original = restore()
    local id = original:getID()
    original:registerObject("renamed")
    local unrelated = create("TSStatic")
    unrelated:registerObject("example")
    local find = scenetree.findObjectById
    scenetree.findObjectById = fail
    world.reset()
    assertEq(world.pending()[1], "example")
    assertEq(find(id), original)
    scenetree.findObjectById = find
    world.reset()
    assertEq(find(id), nil)
    assertEq(scenetree.findObject("example"), unrelated)
    assertEq(env.sky.deadTouches, 0)
    assertEq(#world.pending(), 0)
  end)
end

test("a failed upcast registration retains the original id when the upcast id is unavailable", function()
  local world = boot()
  local restore = preventDelete(false)
  Sim.upcast = function(original)
    return {
      registerObject = function(_, name) original:registerObject(name) end,
      getID = fail,
    }
  end
  scenetree.MissionGroup.addObject = fail
  assertEq(world.createObject("TSStatic", "example", function() end, { upcast = true }), nil)
  local original = restore()
  original:registerObject("renamed")
  world.reset()
  assertEq(scenetree.findObject("renamed"), nil)
  assertEq(#world.pending(), 0)
end)

test("a throwing name lookup stays pending until reset can remove the object", function()
  local world = boot()
  local obj = createObject("TSStatic")
  obj:registerObject("example")
  local find = scenetree.findObject
  scenetree.findObject = fail
  assertEq(world.removeObject("example"), false)
  assertEq(world.pending()[1], "example")
  scenetree.findObject = find
  world.reset()
  assertEq(find("example"), nil)
  assertEq(#world.pending(), 0)
end)

test("a failed create with a throwing cleanup lookup stays pending", function()
  local world, env = boot()
  local find = scenetree.findObject
  scenetree.findObject = fail
  local obj, err = world.createObject("TSStatic", "example", fail)
  assertEq(obj, nil)
  assertEq(err, "injected failure")
  assertEq(world.pending()[1], "example")
  scenetree.findObject = find
  world.reset()
  assertEq(#world.pending(), 0)
  assertEq(env.sky.deadTouches, 0)
end)

test("a failed create keeps its original handle when scenetree is absent", function()
  local world, env = boot()
  local restore = preventDelete(true)
  local scene = scenetree
  local obj, err = world.createObject("TSStatic", "example", function()
    _G.scenetree = nil
    fail()
  end)
  assertEq(obj, nil)
  assertEq(err, "injected failure")
  assertEq(world.pending()[1], "example")
  _G.scenetree = scene
  local original = restore()
  local deleted
  env.sky.onEffect = function(_, handle, key) if key == "delete" then deleted = handle end end
  world.reset()
  assertEq(deleted, original)
  assertEq(#world.pending(), 0)
end)

for _, callback in ipairs({
  { "onBeforeVehicleReplaced" },
  { "onVehicleDestroyed", "vehicleDestroyed" },
}) do
  test("a vehicle undo never reaches a replacement car after " .. callback[1], function()
    local world, env = boot()
    local car = env.addObject(713)
    if callback[2] then
      env.manager.game.attach({
        [callback[2]] = function(id)
          assertEq(id, 713)
          world.setVehicle(car, "signal", "on", "off")
        end,
      })
    else
      world.setVehicle(car, "signal", "on", "off")
    end
    env.engineHook(callback[1], 713)
    assertEq(car.commands[1], "on", "undo registered before registry cleanup")
    local lookup = getObjectByID
    _G.getObjectByID = function(id)
      assertEq(id, 713)
      car.commands[#car.commands + 1] = "unexpected lookup"
      return lookup(id)
    end
    local replacement = env.addObject(713)
    world.undoVehicles("signal")
    assertEq(#replacement.commands, 0)
    assertEq(#car.commands, 1, "callback discarded the undo entry")
  end)
end

test("clearVehicle sends final without an entry", function()
  local world, env = boot()
  local car = env.addObject(713)
  world.clearVehicle(car, "signal", "off")
  assertEq(table.concat(car.commands, ","), "off")
end)

test("undoVehicles makes no engine call without entries", function()
  local world = boot()
  local calls = 0
  _G.getObjectByID = function() calls = calls + 1 end
  world.undoVehicles("signal")
  assertEq(calls, 0)
end)

test("undoVehicles uses the latest undo and forgetVehicles drops its key", function()
  local world, env = boot()
  local car = env.addObject(713)
  world.setVehicle(car, "first", "on", "obsolete")
  world.setVehicle(car, "first", "update", "off")
  world.setVehicle(car, "second", "other", "forgotten")
  world.forgetVehicles("second")
  world.undoVehicles("first")
  world.undoVehicles("first")
  world.reset()
  assertEq(table.concat(car.commands, ","), "on,update,other,off")
end)

test("a kept cache file survives reset and a stray variant does not", function()
  local world, env = boot()
  local dir, glob, pattern = "/temp/example", "model_*.dae", "^model_%d+%.dae$"
  local keep, stray, unrelated = dir .. "/model_1.dae", dir .. "/model_2.dae", dir .. "/model_old.dae"
  env.files[keep], env.files[stray], env.files[unrelated] = "cache", "stray", "other"
  world.sweepFiles(dir, glob, pattern, "model_1.dae")
  assertEq(env.files[stray], nil, "immediate sweep")
  world.reset()
  assertEq(env.files[keep], "cache")
  assertEq(env.files[stray], nil)
  assertEq(env.files[unrelated], "other")
  env.files[stray] = "stray again"
  world.reset()
  assertEq(env.files[stray], nil, "file entries survive reset")
end)

test("a write marked keep survives a later sweep of its folder", function()
  local world, env = boot()
  local dir = "/temp/example"
  local keep, stray = dir .. "/model_1.dae", dir .. "/model_2.dae"
  assert(world.writeFile(keep, "cache", { keep = true }))
  env.files[stray] = "stray"
  world.sweepFiles(dir, "model_*.dae", "^model_%d+%.dae$")
  world.reset()
  assertEq(env.files[keep], "cache")
  assertEq(env.files[stray], nil)
end)

test("writeFile validates the folder and pattern before any filesystem call", function()
  local world, env = boot()
  local dir, other = "/temp/example", "/temp/other"
  local path = dir .. "/model_1.dae"
  local outside = other .. "/model_1.dae"
  env.files[outside] = "unrelated"
  local calls = 0
  local write = writeFile
  _G.writeFile = function(...)
    calls = calls + 1
    return write(...)
  end
  for _, opts in ipairs({
    { dir = other },
    { dir = other, mkdir = other },
    { dir = dir, mkdir = other },
    { dir = dir, mkdir = dir, pattern = "%.cdae$" },
    { pattern = "[" },
  }) do
    assertEq(world.writeFile(path, "refused", opts), false)
  end
  assertEq(calls, 0)
  assertEq(#env.directories, 0)
  assert(world.writeFile(path, "temporary", { dir = dir, mkdir = dir, pattern = "%.dae$" }))
  assertEq(env.directories[1], dir)
  world.reset()
  assertEq(env.files[path], nil)
  assertEq(env.files[outside], "unrelated")
end)

test("the model write and cache sweeps supersede both old copies", function()
  local world, env = boot()
  local dir, cache = "/temp/example", "/temp/temp/example"
  for i = 1, 2 do
    local name = "model_" .. i
    assert(world.writeFile(dir .. "/" .. name .. ".dae", "model", { keep = true, mkdir = dir }))
    env.files[cache .. "/" .. name .. ".cdae"] = "cache"
    world.sweepFiles(dir, "model_*.dae", "^model_%d+%.dae$", name .. ".dae")
    world.sweepFiles(cache, "model_*.cdae", "^model_%d+%.cdae$", name .. ".cdae")
  end
  world.sweepFiles(dir, "*.dae", "%.dae$")
  world.sweepFiles(cache, "*.cdae", "%.cdae$")
  world.reset()
  assertEq(env.files[dir .. "/model_1.dae"], nil)
  assertEq(env.files[cache .. "/model_1.cdae"], nil)
  assertEq(env.files[dir .. "/model_2.dae"], "model")
  assertEq(env.files[cache .. "/model_2.cdae"], "cache")
end)

test("a new keep written for a pattern supersedes its earlier keep", function()
  local world, env = boot()
  local dir, pattern = "/temp/example", "^model_%d+%.dae$"
  assert(world.writeFile(dir .. "/model_1.dae", "old", { pattern = pattern, keep = true }))
  assert(world.writeFile(dir .. "/model_2.dae", "current", { pattern = pattern, keep = true }))
  world.reset()
  assertEq(env.files[dir .. "/model_1.dae"], nil)
  assertEq(env.files[dir .. "/model_2.dae"], "current")
end)

test("sweep entries preserve both globs for the same folder and Lua pattern", function()
  local world, env = boot()
  local dir, pattern = "/temp/example", "^model_%d+%."
  local model, cache = dir .. "/model_1.dae", dir .. "/model_1.cdae"
  env.files[cache] = "cache"
  world.sweepFiles(dir, "*.dae", pattern)
  assertEq(env.files[cache], "cache", "passed the supplied glob")
  world.sweepFiles(dir, "*.cdae", pattern)
  assertEq(env.files[cache], nil)
  env.files[model], env.files[cache] = "model", "cache"
  world.reset()
  assertEq(env.files[model], nil)
  assertEq(env.files[cache], nil)
end)

test("overlapping Lua patterns supersede only the keep in the swept glob", function()
  local world, env = boot()
  local dir, pattern = "/temp/example", "^model_%d+%."
  for _, name in ipairs({ "model_1.cdae", "model_1.dae", "model_2.dae" }) do
    assert(world.writeFile(dir .. "/" .. name, name, { keep = true }))
  end
  world.sweepFiles(dir, "*.dae", pattern, "model_2.dae")
  world.reset()
  assertEq(env.files[dir .. "/model_1.cdae"], "model_1.cdae")
  assertEq(env.files[dir .. "/model_1.dae"], nil)
  world.sweepFiles(dir, "*.cdae", pattern, "model_1.cdae")
  world.reset()
  assertEq(env.files[dir .. "/model_2.dae"], "model_2.dae")
  assertEq(env.files[dir .. "/model_1.cdae"], "model_1.cdae")
end)

test("sweep removes only files in the requested parent folder", function()
  local world, env = boot()
  local dir = "/temp/example"
  local inside, outside = dir .. "/model_1.dae", dir .. "/nested/model_1.dae"
  env.files[inside], env.files[outside] = "stray", "unrelated"
  FS.findFiles = function() return { inside, outside } end
  world.sweepFiles(dir, "*.dae", "%.dae$")
  assertEq(env.files[inside], nil)
  assertEq(env.files[outside], "unrelated")
end)

test("world leave undoes what it holds", function()
  local world, env = boot()
  local car = env.addObject(713)
  world.setVehicle(car, "signal", "on", "off")
  assert(world.createObject("TSStatic", "example", setup))
  assert(world.writeFile("/temp/example/temporary.txt", "temporary", {}))
  env.serverLeave()
  assertEq(scenetree.findObject("example"), nil)
  assertEq(table.concat(car.commands, ","), "on,off")
  assertEq(env.files["/temp/example/temporary.txt"], nil)
end)

test("world reset has the same cleanup level as leave", function()
  local world, env = boot()
  local car = env.addObject(713)
  world.setVehicle(car, "signal", "on", "off")
  world.reset()
  assertEq(table.concat(car.commands, ","), "on,off")
  world.leave()
  assertEq(table.concat(car.commands, ","), "on,off")
end)

test("world leave and reset are idle when nothing is held", function()
  clientTraceRun({
    effects = "full",
    steps = function(env, lines)
      local world = worldFor(env)
      local reads = 0
      for _, api in ipairs({
        { scenetree, "findObject" }, { scenetree, "findObjectById" },
        { _G, "getObjectByID" }, { FS, "findFiles" }, { FS, "fileExists" }, { _G, "readFile" },
      }) do
        local owner, key = api[1], api[2]
        local original = owner[key]
        owner[key] = function(...)
          reads = reads + 1
          return original(...)
        end
      end
      local before = #lines
      world.leave()
      assertEq(#lines, before, "empty leave effects")
      assertEq(reads, 0, "empty leave reads")
      world.reset()
      assertEq(#lines, before, "empty reset effects")
      assertEq(reads, 0, "empty reset reads")
    end,
  })
end)

test("world leave is idle after the game's normal cleanup", function()
  clientTraceRun({
    effects = "full",
    steps = function(env, lines)
      local world = worldFor(env)
      env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "prep" })
      env.tick(2)
      assert(env.lastSent("cnr_myVehicle"))
      env.fire("cnr_roundEnd", { reason = "cancelled" })
      local before = #lines
      world.leave()
      assertEq(#lines, before)
    end,
  })
end)

for _, beforeRegistration in ipairs({ false, true }) do
  local label = beforeRegistration and "delete throws before registration" or "object survives deletion"
  test("unresolved objects are logged when the manager unloads: " .. label, function()
    local world, env = boot()
    preventDelete(beforeRegistration)
    local obj = world.createObject("TSStatic", "example", beforeRegistration and fail or setup)
    assertEq(obj == nil, beforeRegistration)
    local messages = {}
    _G.log = function(_, tag, message)
      if tag == "arcade" then messages[#messages + 1] = message end
    end
    env.unload("arcade")
    assertEq(#messages, 1)
    assert(messages[1]:find("example", 1, true))
    assertEq(package.loaded["arcade/world"], nil)
  end)
end

test("reset survives a stale handle whose comparison throws", function()
  local world, env = boot()
  local obj = assert(world.createObject("TSStatic", "example", setup))
  local replacement = createObject("TSStatic")
  local mt = getmetatable(obj)
  if not mt then
    mt = {}
    setmetatable(obj, mt)
    setmetatable(replacement, mt)
  end
  local eq = mt.__eq
  mt.__eq = fail
  local byId = scenetree.findObjectById
  scenetree.findObjectById = function() return replacement end
  local ok, err = pcall(world.reset)
  mt.__eq, scenetree.findObjectById = eq, byId
  assert(ok, err)
end)

test("writeFile refuses a path with a backslash and a sweep skips one", function()
  local world, env = boot()
  local dir = "/temp/example"
  local calls = 0
  local write = writeFile
  _G.writeFile = function(...)
    calls = calls + 1
    return write(...)
  end
  assertEq(world.writeFile(dir .. "/sub\\model_1.dae", "refused", { dir = dir, mkdir = dir, pattern = "%.dae$" }), false)
  _G.writeFile = write
  assertEq(calls, 0)
  local stray = dir .. "/sub\\model_2.dae"
  env.files[stray] = "elsewhere"
  world.sweepFiles(dir, "*.dae", "%.dae$")
  world.reset()
  assertEq(env.files[stray], "elsewhere")
end)
