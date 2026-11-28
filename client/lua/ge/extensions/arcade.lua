local sky = require("arcade/sky")
local lightning = require("arcade/lightning")
local roof = require("arcade/roof")

local conditions = {
  label = sky.label, prepLabel = sky.prepLabel, weather = sky.weather,
  weatherBlend = sky.weatherBlend, isNight = sky.isNight, isBadWeather = sky.isBadWeather,
  forecast = sky.forecast, WEATHER = sky.WEATHER, startClock = sky.startClock,
}
local M = { conditions = conditions }
local lightningState = lightning.new()
local gameHooks, restoreRemaining

local function hasSky()
  local _, _, progress = sky.weatherBlend()
  return progress ~= nil
end

function conditions.apply(p, prep)
  sky.apply(p, prep)
  if hasSky() then restoreRemaining = nil end
end

function conditions.update(dt)
  local change = sky.update(dt, lightning.hasVisualTail(lightningState))
  if restoreRemaining and core_environment then
    restoreRemaining = restoreRemaining - dt
    if restoreRemaining <= 0 then restoreRemaining = nil end
  end
  return change
end

function conditions.lightningStep(flashes)
  local p, lo, hi, covered, intersectsStorm = sky.lightningFrame()
  lightning.tick(lightningState, p, lo, hi, flashes, covered, intersectsStorm)
end

function conditions.hideLightning()
  lightning.hide(lightningState)
end

function conditions.clearLightning()
  lightning.clear(lightningState)
end

function conditions.restore(immediate)
  local startingBlend = not immediate and core_environment and hasSky()
  sky.restore(immediate)
  if immediate then
    restoreRemaining = nil
  elseif startingBlend then
    restoreRemaining = sky.BLEND_SECONDS + 0.5
  end
end

function conditions.drop()
  sky.drop()
  restoreRemaining = nil
end

function conditions.reset()
  if not (hasSky() or restoreRemaining or lightningState.seed) then return end
  conditions.clearLightning()
  conditions.restore(true)
end

local function castUp(pos, range)
  return castRayStatic(pos, vec3(0, 0, 1), range)
end

function conditions.roofedAt(pos)
  return roof.roofed(pos, castUp)
end

function conditions.setGameHooks(hooks)
  gameHooks = hooks
end

function conditions.clearGameHooks()
  gameHooks = nil
end

local function onSky(data)
  local hooks = gameHooks
  if not hooks or not hooks.gate then
    log("E", "arcade", "cnr_sky received without a game gate")
    return
  end
  local ok, allowed = pcall(hooks.gate)
  if not ok then
    log("E", "arcade", "cnr_sky gate failed: " .. tostring(allowed))
    return
  end
  if allowed ~= true then return end
  local decoded = jsonDecode(data) or {}
  conditions.apply(decoded)
  local notified, err = pcall(hooks.onSky, decoded)
  if not notified then log("E", "arcade", "cnr_sky listener failed: " .. tostring(err)) end
end

function M.onExtensionLoaded()
  if AddEventHandler then
    AddEventHandler("cnr_sky", onSky, "arcade")
    AddEventHandler("cnr_lightningPositions", function(data) sky.setLightningPositions(jsonDecode(data)) end, "arcade")
    AddEventHandler("cnr_lightningClock", function(data) sky.syncLightningClock(jsonDecode(data)) end, "arcade")
  end
  extensions.load("copsAndRobbers")
  setExtensionUnloadMode("copsAndRobbers", "manual")
end

function M.onExtensionUnloaded()
  setExtensionUnloadMode("copsAndRobbers", "auto")
  pcall(extensions.unload, "copsAndRobbers")
  for name in pairs(package.loaded) do
    if name:find("^arcade/") then package.loaded[name] = nil end
  end
end

return M
