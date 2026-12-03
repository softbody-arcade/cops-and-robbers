local suitePath = "probes/playtest/suites/cnr_110_identity.lua"
local worldPath = "/lua/ge/extensions/arcade/world.lua"

local function scenario(options)
  options = options or {}
  local ids, names, created, results = {}, {}, {}, {}
  local upcasts, nextId = 0, 40
  local env = setmetatable({}, {__index = _G})
  local function object(class)
    nextId = nextId + 1
    local obj = {class = class, id = nextId, fields = {}}
    function obj:getID() return self.id end
    function obj:getName() return self.name end
    function obj:setDynDataFieldbyName(key, _, value) self.fields[key] = value end
    function obj:getDynDataFieldbyName(key) return self.fields[key] end
    function obj:setField(key, _, value) self.fields[key] = value end
    function obj:registerObject(name)
      assert(not names[name], "occupied")
      self.name = name
      ids[self.id], names[name] = self, self
      created[class] = self
    end
    function obj:delete()
      assert(ids[self.id] == self, "deleted stale handle")
      if options.noDelete == class then options.noDelete = nil; return end
      ids[self.id], names[self.name] = nil, nil
    end
    return obj
  end
  local player = object("player")
  player:registerObject("thePlayer")
  env.Engine = {generateUUID = function() return "ab-cd" end}
  env.scenetree = {
    MissionGroup = {addObject = function() end},
    findObject = function(name)
      local obj = names[name]
      if options.occupied and not obj and name:find(options.occupied, 1, true) then
        local foreign = object("foreign")
        foreign:registerObject(name)
        return foreign
      end
      return obj
    end,
    findObjectById = function(id)
      local obj = ids[id]
      if obj and obj.class == options.unequal then return setmetatable({}, {__index = obj}) end
      if obj and obj.class == options.missing then return nil end
      return obj
    end,
  }
  env.createObject = object
  env.Sim = {upcast = function(raw)
    assertEq(raw.class, "SFXEmitter")
    upcasts = upcasts + 1
    return object(raw.class)
  end}
  if options.noUpcast then env.Sim = {} end
  env.dofile = function(path)
    assertEq(path, worldPath)
    return assert(loadfile("client" .. path, "t", env))()
  end
  local private = env.dofile(worldPath)
  local sentinel = assert(private.createObject("TSStatic", "game_owned", function() end))
  env.arcade = {world = private}
  env.getObjectByID = function(id)
    local obj = ids[id]
    if obj and obj.class == "vehicle" and options.otherEngineHandle then
      return setmetatable({}, {__index = obj})
    end
    return obj
  end
  env.be = {
    getPlayerVehicle = function() if not options.unseated then return player end end,
    getObjectByID = function(_, id) return ids[id] end,
  }
  env.core_vehicles = {spawnNewVehicle = function(model, opts)
    assertEq(model, "covet")
    assertEq(opts.autoEnterVehicle, false)
    if options.returnPlayer then return player end
    local veh = object("vehicle")
    if options.reuseLightId then veh.id = created.SpotLight.id end
    veh:registerObject(opts.vehicleName)
    veh.fields.licenseText = opts.licenseText
    if options.spawnThrows then error("spawn interrupted") end
    return veh
  end}
  local function record(name, ok, detail)
    results[name] = {ok = ok, detail = detail}
  end
  local ctx = {state = {}, check = record, fail = function(name, detail) record(name, false, detail) end}
  local helpers = {action = function(name, fn) return {name = name, enter = fn} end}
  local factory = assert(loadfile(suitePath, "t", env))()
  local steps = factory(helpers)
  for _, step in ipairs(steps) do
    local ok, err = pcall(step.enter, ctx)
    if not ok then
      ctx.fail(step.name, err)
      if step.fatal then break end
    end
  end
  steps.cleanup(ctx)
  if created.foreign then assertEq(names[created.foreign.name], created.foreign) end
  assertEq(names.thePlayer, player)
  assertEq(names.game_owned, sentinel)
  for name, obj in pairs(names) do
    assert(obj == player or obj == sentinel or obj.class == "foreign", "leaked fixture " .. name)
  end
  return results, upcasts, created
end

test("identity suite obtains all observations through its own fixtures", function()
  local r, upcasts = scenario()
  assertEq(upcasts, 1)
  for _, class in ipairs({"SpotLight", "SFXEmitter", "vehicle"}) do
    for _, lookup in ipairs({"scene ID", "scene name"}) do
      assertEq(r[class .. " / " .. lookup].ok, true)
    end
  end
  for _, class in ipairs({"SpotLight", "SFXEmitter"}) do assertEq(r[class .. " / reset"].ok, true) end
  assertEq(r["vehicle / getObjectByID"].ok, true)
  assertEq(r["vehicle / be:getObjectByID"].ok, true)
  for name, result in pairs(r) do assert(result.ok, name .. " failed") end
end)

test("unequal scene and engine wrappers fail even when their numeric IDs match", function()
  local r = scenario({unequal = "SFXEmitter", otherEngineHandle = true})
  assertEq(r["SFXEmitter / scene ID"].ok, false)
  assertEq(r["SFXEmitter / reset"].ok, false)
  assertEq(r["vehicle / getObjectByID"].ok, false)
end)

test("reset reports a failed removal before fallback cleanup gets a second try", function()
  local r = scenario({noDelete = "SpotLight"})
  assertEq(r["SpotLight / reset"].ok, false)
  assertEq(r["SFXEmitter / reset"].ok, true)
end)

test("missing pre-reset lookup cannot establish removal", function()
  local r = scenario({missing = "SpotLight"})
  assertEq(r["SpotLight / scene ID"].ok, false)
  assertEq(r["SpotLight / reset"].ok, false)
end)

test("occupied fixture name survives an aborted setup", function()
  local r, _, created = scenario({occupied = "SFXEmitter"})
  assert(created.foreign)
  assert(not created.SFXEmitter)
  assertEq(r["world fixtures"].ok, false)
end)

test("missing upcast cannot report identity on a plain emitter", function()
  local r = scenario({noUpcast = true})
  assertEq(r["world fixtures"].ok, false)
  assert(not r["SFXEmitter / scene ID"])
end)

test("cleanup recovers an interrupted spawn by its run-specific marker", function()
  local r = scenario({spawnThrows = true})
  assertEq(r["vehicle fixture"].ok, false)
  assert(not r["vehicle / getObjectByID"])
end)

test("vehicle can reuse the ID of a fixture already observed absent", function()
  local r = scenario({reuseLightId = true})
  for name, result in pairs(r) do assert(result.ok, name .. " failed") end
end)

test("unexpected player handle is rejected before fixture cleanup", function()
  local r = scenario({returnPlayer = true})
  assertEq(r["vehicle fixture"].ok, false)
  assert(not r["vehicle / getObjectByID"])
end)

test("launcher can probe the unoccupied fixture from an empty seat", function()
  local results = scenario({unseated = true})
  assertEq(results["vehicle / be:getObjectByID"].ok, true)
end)
