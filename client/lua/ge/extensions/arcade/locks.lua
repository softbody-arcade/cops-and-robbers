local game = require("arcade/game")
local clock = require("arcade/clock")
local carUtil = require("arcade/carUtil")

local M = {}

local LOCKED_ACTIONS = {
  "recover_vehicle", "recover_vehicle_alt", "recover_to_last_road", "loadHome", "saveHome",
  "reload_vehicle", "reload_all_vehicles", "reset_all_physics", "vehicle_selector",
  "dropPlayerAtCamera", "dropPlayerAtCameraNoReset", "nodegrabberGrab", "switch_next_vehicle",
  "switch_previous_vehicle", "toggleWalkingMode",
}
local EXTRA_LOCKED_ACTIONS = {
  "toggleWalkingMode", "photomode", "toggleTrackBuilder", "toggleConsoleNG", "cefdev_console_toggle", "lua_reload",
  "toggleTraffic", "toggleAITraffic", "debugmode_reset",
}
local RESET_BUTTONS = { reset_physics = true, recover_vehicle = true, recover_vehicle_alt = true, recover_to_last_road = true, loadHome = true }
local GATED_ACTIONS = { reset_physics = true, parts_selector = true, recover_vehicle = true, recover_vehicle_alt = true, recover_to_last_road = true, loadHome = true }
local FREE_CAM_ACTIONS = { toggleCamera = true, dropCameraAtPlayer = true }
local SWITCH_ACTIONS = { switch_next_vehicle = true, switch_previous_vehicle = true }
local SPECTATOR_LOCKED_ACTIONS = { "recover_vehicle", "recover_vehicle_alt", "recover_to_last_road", "loadHome" }
local AI_CAR_LOCKED_ACTIONS = {
  "accelerate", "brake", "accelerate_brake", "steer_left", "steer_right", "steering", "clutch",
  "parkingbrake", "parkingbrake_temporary", "parkingbrake_toggle", "shiftUp", "shiftDown", "gearR", "gearN",
  "gear1", "gear2", "gear3", "gear4", "gear5", "gear6", "gear7", "gear8", "toggleShifterMode", "activateStarterMotor",
  "setIgnitionLevel0", "setIgnitionLevel1", "setIgnitionLevel2", "setIgnitionLevel3",
  "setIgnitionLevel1Momentary", "setIgnitionLevel2Momentary", "setIgnitionLevel3Momentary",
  "toggleESCMode", "nextESCMode", "previousESCMode", "toggle_headlights", "highbeam", "toggle_foglights",
  "toggle_left_signal", "toggle_right_signal", "toggle_hazard_signal", "toggle_lightbar_signal", "toggle_underglow",
  "toggleLightbarMode", "horn", "toggleDiffMode", "toggle4WDStatus", "toggleRangeStatus", "toggleTransbrake",
  "toggleLineLock", "overrideNitrousOxide", "toggleNitrousOxide", "toggleTwoStep", "increaseTwoStepRPM",
  "decreaseTwoStepRPM", "set_cc_speed", "reset_cc_speed", "increase_cc_speed", "decrease_cc_speed",
  "increase_cc_speed_large", "decrease_cc_speed_large", "disable_cc",
  "toggleRadialMenuFavorites", "toggleRadialMenuMulti", "toggleRadialMenuPlayerVehicle", "toggleRadialMenuSandbox",
  "toggleRadialMenuVehicleFeatures",
}
local RESET_ACTIONS = { "reset_physics" }
local PARTS_ACTIONS = { "parts_selector" }
local LIGHTBAR_ACTIONS = { "toggle_lightbar_signal", "toggleLightbarMode" }
local VEHICLE_PATCH_INTERVAL = 2
local VEHICLE_UNPATCH = "if cnrOrig then recovery.startRecovering, recovery.stopRecovering, recovery.loadHome = cnrOrig.s, cnrOrig.t, cnrOrig.h; cnrOrig = nil end"

M.VEHICLE_PATCH = table.concat({
  "if not cnrOrig then cnrOrig = { s = recovery.startRecovering, t = recovery.stopRecovering, h = recovery.loadHome } end",
  "recovery.startRecovering = function() obj:queueGameEngineLua('if arcade then arcade.requestReset(\"place\") end') end",
  "recovery.stopRecovering = function() end",
  "recovery.loadHome = function() obj:queueGameEngineLua('if arcade then arcade.requestReset(\"road\") end') end",
}, " ")

local PART_EDITS = {
  "setNewParts", "setConfig", "setConfigOfVehicle", "setPartsConfig", "setPartsTreeConfig",
  "resetConfig", "reset", "loadLocal", "setConfigVars",
}
local PAINT_EDITS = { { "core_vehicle_partmgmt", "setConfigPaints" }, { "core_vehicle_colors", "setVehicleColor" }, { "core_vehicle_colors", "setVehiclePaint" } }
local LOCK_MESSAGE = "Parts and paint are locked during a round. Use Settings for your car colour"
local SPAWN_EDITS = { "spawnNewVehicle", "replaceVehicle", "cloneCurrent", "spawnDefault" }
local SPAWN_MESSAGE = "You can't spawn a car while watching the AI"
local REMOVE_MESSAGE = "You can't remove a car while watching the AI"

local editMode
local spawnsLocked = false
local wrapped, blockedGroups, patched = {}, {}, {}

local function blocker()
  game.notify(LOCK_MESSAGE, "warn")
end

local function spawnBlocker()
  game.notify(SPAWN_MESSAGE, "warn")
end

local function removeBlocker()
  game.notify(REMOVE_MESSAGE, "warn")
end

local function wrap(moduleName, name, block)
  block = block or blocker
  local key = moduleName .. "." .. name
  local tbl = rawget(_G, moduleName)
  if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then return end
  local w = wrapped[key]
  if w and w.tbl == tbl and tbl[name] == block then return end
  wrapped[key] = { tbl = tbl, name = name, fn = tbl[name], block = block }
  tbl[name] = block
end

local function restore(moduleName, name)
  local key = moduleName .. "." .. name
  local w = wrapped[key]
  if not w then return end
  if w.tbl[name] == w.block then w.tbl[name] = w.fn end
  wrapped[key] = nil
end

function M.enforceEditLock()
  local lockParts = editMode == "all"
  local lockPaint = editMode == "all" or editMode == "paint"
  for _, name in ipairs(PART_EDITS) do
    if lockParts then wrap("core_vehicle_partmgmt", name) else restore("core_vehicle_partmgmt", name) end
  end
  for _, e in ipairs(PAINT_EDITS) do
    if lockPaint then wrap(e[1], e[2]) else restore(e[1], e[2]) end
  end
  for _, name in ipairs(SPAWN_EDITS) do
    if spawnsLocked then wrap("core_vehicles", name, spawnBlocker) else restore("core_vehicles", name) end
  end
  if spawnsLocked then wrap("core_vehicles", "removeCurrent", removeBlocker) else restore("core_vehicles", "removeCurrent") end
end

function M.lockSpawns(on)
  spawnsLocked = on == true
  M.enforceEditLock()
end

function M.lockEditing(mode)
  editMode = mode
  M.enforceEditLock()
end

local bigMapHook, resetHook, roadHook
local lastVehiclePatch = -math.huge

local function lockedActions(freeCam, spectator, aiCars)
  local seen, list = {}, {}
  local function add(name)
    if type(name) == "string" and not seen[name] and not GATED_ACTIONS[name] and not (freeCam and FREE_CAM_ACTIONS[name])
      and not (spectator and SWITCH_ACTIONS[name]) then
      seen[name] = true
      list[#list + 1] = name
    end
  end
  local templates = core_input_actionFilter.getActionTemplates and core_input_actionFilter.getActionTemplates()
  for _, name in ipairs(templates and templates.competitive or {}) do add(name) end
  for _, name in ipairs(LOCKED_ACTIONS) do add(name) end
  for _, name in ipairs(EXTRA_LOCKED_ACTIONS) do add(name) end
  for _, name in ipairs(spectator and SPECTATOR_LOCKED_ACTIONS or {}) do
    if not seen[name] then
      seen[name] = true
      list[#list + 1] = name
    end
  end
  for _, name in ipairs(aiCars and AI_CAR_LOCKED_ACTIONS or {}) do
    if not seen[name] then
      seen[name] = true
      list[#list + 1] = name
    end
  end
  return list
end

local function guardBigMapTeleport(on)
  local bigMap = rawget(_G, "freeroam_bigMapMode")
  if on and bigMap and not bigMapHook then
    bigMapHook = { owner = bigMap, original = bigMap.teleportToPoi }
    bigMap.teleportToPoi = function()
      game.notify("Teleporting is disabled during a Cops and Robbers round", "warn")
    end
  elseif not on and bigMapHook then
    bigMapHook.owner.teleportToPoi = bigMapHook.original
    bigMapHook = nil
  end
end

local function hookResetButtons(on)
  if on then
    if not resetHook then
      resetHook = { original = rawget(_G, "resetGameplay") }
      rawset(_G, "resetGameplay", function() game.call("requestReset", "place") end)
    end
    if spawn and not roadHook then
      roadHook = { owner = spawn, original = spawn.teleportToLastRoad }
      spawn.teleportToLastRoad = function() game.call("requestReset", "road") end
    end
    lastVehiclePatch = -math.huge
  else
    if resetHook then
      rawset(_G, "resetGameplay", resetHook.original)
      resetHook = nil
    end
    if roadHook then
      roadHook.owner.teleportToLastRoad = roadHook.original
      roadHook = nil
    end
  end
end

local function setGroup(name, actions, blocked)
  core_input_actionFilter.setGroup(name, actions)
  core_input_actionFilter.addAction(0, name, blocked)
  blockedGroups[name] = blocked or nil
end

local function setLock(on, freeCam, spectator, aiCars)
  local cmds = rawget(_G, "commands")
  if on and not freeCam and cmds and cmds.isFreeCamera and cmds.isFreeCamera() then cmds.setGameCamera() end
  setGroup("cnr_locked", lockedActions(freeCam, spectator, aiCars), on)
  guardBigMapTeleport(on)
  hookResetButtons(on)
end

function M.lock(on, freeCam, spectator, aiCars)
  setLock(on, freeCam, spectator, aiCars)
  if not on then
    local veh = getPlayerVehicle(0)
    if veh then veh:queueLuaCommand(VEHICLE_UNPATCH) end
    patched = {}
  end
end

function M.setResetKey()
  setGroup("cnr_resetKey", RESET_ACTIONS, false)
end

function M.setPartsMenu(allowed)
  setGroup("cnr_parts", PARTS_ACTIONS, not allowed)
end

function M.setLightbarKeys(locked)
  setGroup("cnr_lightbar", LIGHTBAR_ACTIONS, locked == true)
end

local function releaseEditsAndGroups()
  M.setResetKey()
  M.setPartsMenu(true)
  M.setLightbarKeys(false)
  M.lockEditing(nil)
end

function M.unlockAll()
  spawnsLocked = false
  M.lock(false)
  releaseEditsAndGroups()
end

function M.held()
  return not not (next(blockedGroups) or bigMapHook or resetHook or roadHook or next(wrapped) or next(patched))
end

function M.forget(id)
  patched[id] = nil
end

function M.leave()
  editMode, spawnsLocked = nil, false
  if not M.held() then return end
  setLock(false)
  releaseEditsAndGroups()
  for id in pairs(patched) do
    local veh = getObjectByID(id)
    if veh then veh:queueLuaCommand(VEHICLE_UNPATCH) end
    patched[id] = nil
  end
end

function M.reset()
  lastVehiclePatch = -math.huge
  M.leave()
end

function M.resetIsBound()
  for _, device in ipairs(core_input_bindings and core_input_bindings.bindings or {}) do
    for _, b in ipairs(device.contents and device.contents.bindings or {}) do
      if RESET_BUTTONS[b.action] and not b.unused then return true end
    end
  end
  return false
end

function M.patchStep()
  local ok, active = game.call("active")
  active = ok and active == true
  if not active then
    local watching, spectating = game.call("spectating")
    if not watching or spectating ~= true then return false end
  end
  local now = clock.now()
  if now - lastVehiclePatch < VEHICLE_PATCH_INTERVAL then return false end
  lastVehiclePatch = now
  if active then
    local veh = carUtil.ownVehicle()
    if veh then
      veh:queueLuaCommand(M.VEHICLE_PATCH)
      patched[veh:getID()] = true
      return true, veh
    end
  end
  return true
end

return M
