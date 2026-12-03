local carUtil = require("arcade/carUtil")
local clock = require("arcade/clock")
local game = require("arcade/game")
local prefs = require("arcade/prefs")
local sky = require("arcade/sky")
local traffic = require("arcade/traffic")

local M = {}
local HEADLIGHTS_ON = "if (electrics.values.lights_state or 0) == 0 then electrics.setLightsState(1) end"
local HEADLIGHTS_OFF = "electrics.setLightsState(0)"
local state, placedFlag
local lastLightsCheck, lastLightSync, lightSyncCount = 0, 0, 0

local function new(enabled)
  return { enabled = enabled == true, dark = nil }
end

local function step(state, enabled, dark, placed)
  local wasEnabled, wasDark = state.enabled, state.dark
  state.enabled, state.dark = enabled, dark
  if not enabled then return nil end
  if placed or not wasEnabled or wasDark == nil then return dark and "on" or nil end
  if wasDark == dark then return nil end
  return dark and "on" or "off"
end

local SYNC_INTERVAL = 5

local function syncCommand(n)
  return string.format("if MPElectricsVE and electrics then local e = electrics.values obj:queueGameEngineLua('if MPElectricsGE then MPElectricsGE.sendElectrics(' .. string.format('%%q', jsonEncode({ lights_state = e.lights_state, lightbar = e.lightbar, cnrLightSync = %d })) .. ', ' .. obj:getID() .. ') end') end", n)
end

local function gate(name)
  local ok, value = game.call(name)
  return ok and value == true
end

function M.startRound()
  state = new(prefs.values().headlights)
  placedFlag = false
end

function M.stop()
  state = nil
end

function M.placed()
  placedFlag = true
end

function M.headlightStep()
  if not state or not gate("active") or arcade.cars.pending() then return end
  local now = clock.now()
  if not placedFlag and now - lastLightsCheck < 1 then return end
  lastLightsCheck = now
  local veh = carUtil.ownVehicle()
  if not veh then return end
  local dark = sky.isNight() or sky.isBadWeather(traffic.weather())
  local cmd = step(state, prefs.values().headlights, dark, placedFlag)
  placedFlag = false
  if cmd then veh:queueLuaCommand(cmd == "on" and HEADLIGHTS_ON or HEADLIGHTS_OFF) end
end

function M.syncStep(extraCars)
  local now = clock.now()
  if now - lastLightSync < SYNC_INTERVAL then return end
  local active = gate("active")
  if not active and not gate("spectating") then return end
  lastLightSync = now
  lightSyncCount = lightSyncCount + 1
  local cmd = syncCommand(lightSyncCount)
  local veh = active and carUtil.ownVehicle()
  if veh then veh:queueLuaCommand(cmd) end
  if type(extraCars) == "function" then extraCars = extraCars() end
  for _, car in ipairs(extraCars) do arcade.cars.queue(car.obj, cmd, car.ownership) end
  for _, obj in ipairs(traffic.objects()) do obj:queueLuaCommand(cmd) end
end

function M.leave()
  M.stop()
end

function M.reset()
  M.leave()
  lastLightsCheck, lastLightSync, lightSyncCount = 0, 0, 0
end

return M
