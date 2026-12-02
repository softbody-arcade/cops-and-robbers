local OWNER_FIELD = "cnr110IdentityOwner"

local function reserve(state, class, markerField)
  local name = "cnr110Identity_" .. state.token .. "_" .. class
  assert(scenetree.findObject(name) == nil, "occupied fixture name " .. name)
  local fixture = {name = name, class = class, marker = markerField}
  state.fixtures[#state.fixtures + 1] = fixture
  return fixture
end

local function observe(ctx, fixture, label, lookup)
  local same = lookup ~= nil and lookup == fixture.handle
  local outcome = lookup == nil and "missing" or (same and "equal" or "unequal")
  ctx.check(fixture.class .. " / " .. label, same, fixture.name .. " id=" .. fixture.id .. " " .. outcome)
  return same
end

local function observeScene(ctx, fixture, handle)
  fixture.handle = handle
  fixture.id = handle:getID()
  assert(type(fixture.id) == "number" and fixture.id > 0, "missing ID for " .. fixture.name)
  local byId = observe(ctx, fixture, "scene ID", scenetree.findObjectById(fixture.id))
  local byName = observe(ctx, fixture, "scene name", scenetree.findObject(fixture.name))
  fixture.seen = byId and byName
end

local function worldFixtures(ctx)
  local s = ctx.state
  s.token = Engine.generateUUID():gsub("[^%w]", "")
  assert(s.token ~= "", "missing fixture token")
  s.fixtures = {}
  s.world = dofile("/lua/ge/extensions/arcade/world.lua")
  assert(Sim and Sim.upcast, "Sim.upcast unavailable")
  for _, class in ipairs({"SpotLight", "SFXEmitter"}) do
    local f = reserve(s, class, OWNER_FIELD)
    local emitter = class == "SFXEmitter"
    local handle, err = s.world.createObject(class, f.name, function(obj)
      obj:setDynDataFieldbyName(OWNER_FIELD, 0, s.token)
      if emitter then
        obj:setField("fileName", 0, "/art/sound/cnr/heli_rotor.ogg")
        obj:setField("playOnAdd", 0, "0")
        obj:setField("volume", 0, "0")
      else
        obj:setField("isEnabled", 0, "0")
      end
    end, {upcast = emitter})
    observeScene(ctx, f, assert(handle, err))
  end
  s.world.reset()
  s.world = nil
  for _, f in ipairs(s.fixtures) do
    local byId = scenetree.findObjectById(f.id)
    local byName = scenetree.findObject(f.name)
    f.removed = byId == nil and byName == nil
    ctx.check(f.class .. " / reset", f.seen and f.removed,
      string.format("%s id=%d matched before=%s absent by ID=%s absent by name=%s",
        f.name, f.id, tostring(f.seen), tostring(byId == nil), tostring(byName == nil)))
  end
end

local function vehicleFixture(ctx)
  local s = ctx.state
  assert(be:getPlayerVehicle(0), "seat an existing car before running the probe")
  local f = reserve(s, "vehicle", "licenseText")
  local car = assert(core_vehicles.spawnNewVehicle("covet", {
    autoEnterVehicle = false, vehicleName = f.name, licenseText = s.token,
  }), "Covet spawn returned no handle")
  assert(car:getName() == f.name and car:getDynDataFieldbyName(f.marker, 0) == s.token,
    "spawn did not return the tagged " .. f.name)
  observeScene(ctx, f, car)
  observe(ctx, f, "getObjectByID", getObjectByID(f.id))
  observe(ctx, f, "be:getObjectByID", be:getObjectByID(f.id))
end

local function removeFixture(f, token)
  if f.removed then return end
  local named = scenetree.findObject(f.name)
  local obj = named or (f.id and scenetree.findObjectById(f.id))
  if not obj then return end
  assert(obj:getDynDataFieldbyName(f.marker, 0) == token and obj:getName() == f.name,
    "ownership changed at " .. f.name)
  local id = obj:getID()
  assert(not f.id or id == f.id, "ID changed at " .. f.name)
  if f.class == "vehicle" then
    local player = be:getPlayerVehicle(0)
    assert(not player or player:getID() ~= id, "fixture is the seated car")
  end
  obj:delete()
  assert(scenetree.findObject(f.name) == nil and scenetree.findObjectById(id) == nil,
    "fixture remains at " .. f.name)
end

local function cleanup(ctx)
  local s = ctx.state
  if s.world then
    local ok, err = pcall(s.world.reset)
    if not ok then ctx.fail("private world cleanup", tostring(err)) end
  end
  for _, f in ipairs(s.fixtures or {}) do
    local ok, err = pcall(removeFixture, f, s.token)
    if not ok then ctx.fail("cleanup " .. f.name, tostring(err)) end
  end
end

return function(helpers)
  local scene = helpers.action("world fixtures", worldFixtures)
  scene.description = "Compare the light and emitter handles and reset their private registry."
  scene.fatal = true
  local car = helpers.action("vehicle fixture", vehicleFixture)
  car.description = "Spawn an unoccupied Covet and compare its handle with engine and scene lookups."
  car.fatal = true
  return {scene, car, cleanup = cleanup}
end
