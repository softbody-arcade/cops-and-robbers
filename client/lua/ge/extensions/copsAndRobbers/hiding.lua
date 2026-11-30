local M = {}

local TICK_INTERVAL = 1

local target
local hiddenKeys = {}
local lastTick = -math.huge
local wrapped
local drawFailed = false

local function vehicleEntry(key)
  if not key or not MPVehicleGE or not MPVehicleGE.getVehicles then return nil end
  local v = (MPVehicleGE.getVehicles() or {})[key]
  return type(v) == "table" and v or nil
end

local function clearTag(key)
  local v = vehicleEntry(key)
  if v then v.hideNametag = nil end
  hiddenKeys[key] = nil
end

local function sortedKeys(set)
  local keys = {}
  for key in pairs(set) do keys[#keys + 1] = key end
  table.sort(keys)
  return keys
end

local function clearTags()
  for _, key in ipairs(sortedKeys(hiddenKeys)) do clearTag(key) end
end

local function hideKey(key)
  if hiddenKeys[key] then return end
  local v = vehicleEntry(key)
  if v then
    v.hideNametag = true
    hiddenKeys[key] = true
  end
end

local function makeWrapper(original)
  return function(...)
    local vids = target and target.vids
    if not vids or not next(vids) then return original(...) end
    local realIterator = activeVehiclesIterator
    activeVehiclesIterator = function(ctx)
      local iterate, state = realIterator(ctx)
      local function skip(s, control)
        local id, veh = iterate(s, control)
        while id ~= nil and vids[id] do
          id, veh = iterate(s, id)
        end
        return id, veh
      end
      return skip, state
    end
    local ok, err = pcall(original, ...)
    activeVehiclesIterator = realIterator
    if not ok and not drawFailed then
      drawFailed = true
      log("E", "cnr_hiding", "minimap draw failed: " .. tostring(err))
    end
  end
end

local function unwrap()
  if wrapped and wrapped.ext.drawOtherVehicles == wrapped.wrapper then
    wrapped.ext.drawOtherVehicles = wrapped.original
  end
  wrapped = nil
end

local function wrap()
  local ext = ui_apps_minimap_vehicles
  if type(ext) ~= "table" or type(ext.drawOtherVehicles) ~= "function" then return end
  if wrapped and wrapped.ext == ext and ext.drawOtherVehicles == wrapped.wrapper then return end
  unwrap()
  local original = ext.drawOtherVehicles
  wrapped = { ext = ext, original = original, wrapper = makeWrapper(original) }
  ext.drawOtherVehicles = wrapped.wrapper
end

function M.set(newTarget)
  target = newTarget
  local keys = newTarget and newTarget.keys or {}
  for _, key in ipairs(sortedKeys(hiddenKeys)) do
    if not keys[key] then clearTag(key) end
  end
  for _, key in ipairs(sortedKeys(keys)) do hideKey(key) end
end

function M.tick(clock)
  if clock - lastTick < TICK_INTERVAL then return end
  lastTick = clock
  for _, key in ipairs(sortedKeys(hiddenKeys)) do
    local v = vehicleEntry(key)
    if v then v.hideNametag = true end
  end
  if target and target.keys then
    for _, key in ipairs(sortedKeys(target.keys)) do hideKey(key) end
  end
  wrap()
end

function M.clear()
  clearTags()
  target = nil
end

function M.unload()
  M.clear()
  unwrap()
  drawFailed = false
end

return M
