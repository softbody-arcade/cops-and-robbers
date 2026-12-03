local M = {}
local tag = "cnrCopSightProbe"
local patches = {}
local observers = {}
local row
local elapsed = 0
local sampling = false
local fixtureNames = {"bridge_lightpole_light1111111", "areaLight_cityWallLights_0360631"}

local function value(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, first, second = pcall(fn, ...)
  if ok then return first, second end
end

local function xyz(v)
  if v then return {v.x, v.y, v.z} end
end

local function emit(kind, data)
  local encoded = jsonEncode(data)
  log("I", tag, kind .. " " .. encoded)
  if kind ~= "observation" then return end
  for listener in pairs(observers) do
    local ok, err = pcall(listener, data, encoded)
    if not ok then
      observers[listener] = nil
      log("E", tag, tostring(err))
    end
  end
end

function M.subscribeObservations(listener)
  observers[listener] = true
  return function() observers[listener] = nil end
end

local function snapshot()
  local car = getPlayerVehicle(0)
  if not car then return end
  local id = car:getID()
  local tod = value(core_environment and core_environment.getTimeOfDay)
  local solar = value(core_solarTimeOfDay and core_solarTimeOfDay.getSolarTimeOfDayValues, tod)
  local events = value(core_solarTimeOfDay and core_solarTimeOfDay.getSolarTimeOfDayEvents, tod)
  local fog, levelInfo = value(core_environment and core_environment.getFogDensity)
  value(core_vehicleBridge and core_vehicleBridge.registerValueChangeNotification, car, "lights_state")
  local pos = car:getPosition()
  local data = {
    map = value(getMissionFilename), time = tod and tod.time, sunrise = solar and solar.sunrise,
    sunset = solar and solar.sunset, polar = events and events.polar,
    fog = fog, levelInfo = levelInfo ~= nil, car = id, position = xyz(pos),
    lamps = value(core_vehicleBridge and core_vehicleBridge.getCachedVehicleData, id, "lights_state"),
    mode = value(core_camera and core_camera.getActiveCamName, 0), free = value(commands and commands.isFreeCamera),
    gaze = xyz(value(core_camera and core_camera.getForward)), heading = xyz(car:getDirectionVector())
  }
  data.fixtures = {}
  for _, name in ipairs(fixtureNames) do
    local light = scenetree.findObject(name)
    if light then
      local origin = light:getPosition()
      local transform = value(light.getTransform, light)
      local axis = transform and value(transform.getColumn, transform, 1)
      local fields = {}
      for _, key in ipairs({"isEnabled", "brightness", "intensity", "range", "radius", "outerAngle", "nightLight"}) do
        fields[key] = value(light.getField, light, key, 0)
      end
      data.fixtures[name] = {position = xyz(origin), axis = xyz(axis), fields = fields, enabled = value(light.getLightEnabled, light), distance = (pos - origin):length()}
    end
  end
  emit("engine", data)
end

function M.engine()
  sampling = true
  elapsed = 0
  snapshot()
end

local function wrap(module, key, makeWrapper)
  local original = module[key]
  local replacement = makeWrapper(original)
  patches[#patches + 1] = {module, key, original, replacement}
  module[key] = replacement
end

local function sameXY(a, b)
  return a and b and math.abs(a.x - b.x) < 0.001 and math.abs(a.y - b.y) < 0.001
end

local function angle(cosine)
  return cosine and math.deg(math.acos(math.max(-1, math.min(1, cosine))))
end

function M.trace()
  if #patches > 0 then return end
  local sight = require("copsAndRobbers/sight")
  local visibility = require("copsAndRobbers/visibility")
  local ai = require("copsAndRobbers/ai")
  local conditions = require("copsAndRobbers/sightConditions")
  assert(type(sight.lookDirection) == "function" and type(visibility.range) == "function", "Load the staged cop sight build first")
  wrap(conditions, "reset", function(original)
    return function(...)
      row = nil
      return original(...)
    end
  end)
  wrap(sight, "lookDirection", function(original)
    return function(cop, attached)
      row = nil
      local gaze, forward = original(cop, attached)
      if cop then
        row = {id = cop:getID(), observer = cop:getPosition(), gaze = xyz(gaze), heading = xyz(forward), bearings = {}}
        for _, car in ipairs(ai.objects()) do
          if car.obj and car.obj:getID() == row.id then row.slot, row.instance = car.id, car.instance end
        end
      end
      return gaze, forward
    end
  end)
  wrap(visibility, "bearing", function(original)
    return function(axis, delta)
      local cosine = original(axis, delta)
      if row then row.bearings[#row.bearings + 1] = {axis = xyz(axis), delta = delta, cosine = cosine} end
      return cosine
    end
  end)
  wrap(visibility, "range", function(original)
    return function(maximum, gaze, forward, daylight, lamps, street, fog, precip)
      local range = original(maximum, gaze, forward, daylight, lamps, street, fog, precip)
      if row and #row.bearings == 2 then
        local a, b = row.bearings[1], row.bearings[2]
        if sameXY(a.delta, b.delta) and a.cosine == gaze and b.cosine == forward then
          row.delta, row.range = a.delta, range
          row.gazeAngle, row.rearAngle = angle(gaze), angle(forward and -forward)
          row.daylight, row.lamps, row.street, row.fog, row.precip = daylight, lamps, street, fog, precip
        end
      end
      return range
    end
  end)
  wrap(sight, "visible", function(original)
    return function(observer, target, dir, range, cast)
      local pending = row
      row = nil
      local seen, distance = original(observer, target, dir, range, cast)
      if pending and observer and target and pending.range == range and sameXY(pending.delta, target - observer)
          and sameXY(pending.observer, observer) and math.abs(pending.observer.z - observer.z) < 0.001 then
        pending.distance, pending.seen = distance, seen
        pending.observer, pending.target, pending.delta, pending.bearings = xyz(observer), xyz(target), nil, nil
        emit("observation", pending)
      end
      return seen, distance
    end
  end)
  emit("tracing", {active = true})
end

function M.onUpdate(dtReal)
  row = nil
  if sampling then
    elapsed = elapsed + dtReal
    if elapsed >= 2 then
      elapsed = 0
      snapshot()
    end
  end
end

function M.onClientEndMission()
  row = nil
  sampling = false
end

function M.onExtensionUnloaded()
  observers = {}
  for _, entry in ipairs(patches) do
    if entry[1][entry[2]] == entry[4] then entry[1][entry[2]] = entry[3] end
  end
  patches = {}
  row = nil
  sampling = false
end

return M
