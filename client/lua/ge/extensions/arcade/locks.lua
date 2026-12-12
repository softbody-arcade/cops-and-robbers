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
local GROUP_RELEASE_RETRY_INTERVAL = 1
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
local wrapped, patched = {}, {}
local pendingGroupKey = "arcade/pendingLockGroups"
local blockedGroups = package.loaded[pendingGroupKey] or {}
package.loaded[pendingGroupKey] = nil

local function blocker()
  game.notify(LOCK_MESSAGE, "warn")
end

local function spawnBlocker()
  game.notify(SPAWN_MESSAGE, "warn")
end

local function removeBlocker()
  game.notify(REMOVE_MESSAGE, "warn")
end

local function setSlot(owner, name, value)
  if owner == _G then
    rawset(owner, name, value)
  else
    owner[name] = value
  end
end

local function restoreSlot(w)
  if w.tbl[w.name] == w.wrapper then setSlot(w.tbl, w.name, w.fn) end
end

local function hookSlot(hooks, key, owner, name, block)
  local previous = hooks[key]
  local gate = previous and previous.gate or { block = block }
  if previous then
    if previous.tbl == owner and owner[name] == previous.wrapper then return end
    restoreSlot(previous)
  end
  local original = owner[name]
  local function wrapper(...)
    local handler = gate.block or original
    if handler then return handler(...) end
  end
  hooks[key] = { tbl = owner, name = name, fn = original, wrapper = wrapper, gate = gate }
  setSlot(owner, name, wrapper)
end

local function wrap(moduleName, name, block)
  local tbl = rawget(_G, moduleName)
  if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then return end
  hookSlot(wrapped, moduleName .. "." .. name, tbl, name, block or blocker)
end

local function cleanup(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    local converted, message = pcall(tostring, err)
    if not converted or type(message) ~= "string" then message = "(error object could not be converted)" end
    log("E", "arcade", "locks cleanup " .. label .. " failed: " .. message)
  end
  return ok
end

local function restoreHook(hooks, name)
  local hook = hooks[name]
  if hook and cleanup(name, restoreSlot, hook) then
    hook.gate.block = nil
    hooks[name] = nil
  end
end

local function restore(moduleName, name)
  restoreHook(wrapped, moduleName .. "." .. name)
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

local resetHooks = {}
local unlockedActions
local lastVehiclePatch = -math.huge
local lastGroupRetry = -math.huge

local function actionTemplates()
  local templates = core_input_actionFilter.getActionTemplates and core_input_actionFilter.getActionTemplates()
  return templates and templates.competitive or {}
end

local function lockedActions(templates, freeCam, spectator, aiCars)
  local seen, list = {}, {}
  local function add(name)
    if type(name) == "string" and not seen[name] and not GATED_ACTIONS[name] and not (freeCam and FREE_CAM_ACTIONS[name])
      and not (spectator and SWITCH_ACTIONS[name]) then
      seen[name] = true
      list[#list + 1] = name
    end
  end
  for _, name in ipairs(templates) do add(name) end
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

local function installHook(owner, name, block)
  if not owner or resetHooks[name] then return end
  hookSlot(resetHooks, name, owner, name, block)
end

local function installResetHooks()
  installHook(rawget(_G, "freeroam_bigMapMode"), "teleportToPoi", function()
    game.notify("Teleporting is disabled during a Cops and Robbers round", "warn")
  end)
  installHook(_G, "resetGameplay", function() game.call("requestReset", "place") end)
  installHook(spawn, "teleportToLastRoad", function() game.call("requestReset", "road") end)
  lastVehiclePatch = -math.huge
end

local function restoreResetHooks()
  restoreHook(resetHooks, "teleportToPoi")
  restoreHook(resetHooks, "resetGameplay")
  restoreHook(resetHooks, "teleportToLastRoad")
end

local function setGroup(name, actions, blocked)
  core_input_actionFilter.setGroup(name, actions)
  if blocked then blockedGroups[name] = "locked" end
  core_input_actionFilter.addAction(0, name, blocked)
  if not blocked then blockedGroups[name] = nil end
end

local function releaseGroup(name)
  if blockedGroups[name] then blockedGroups[name] = "pending release" end
  core_input_actionFilter.addAction(0, name, false)
  blockedGroups[name] = nil
end

local recoveryClock

local function retryGroupReleases(now)
  if now - lastGroupRetry < GROUP_RELEASE_RETRY_INTERVAL then return end
  lastGroupRetry = now
  for name, state in pairs(blockedGroups) do
    if state == "pending release" then cleanup(name, releaseGroup, name) end
  end
end

local function configureUnlockedGroup()
  core_input_actionFilter.setGroup("cnr_locked", unlockedActions or lockedActions(actionTemplates()))
end

local function unpatchSeated()
  local vehicle = getPlayerVehicle(0)
  if vehicle then vehicle:queueLuaCommand(VEHICLE_UNPATCH) end
end

function M.lock(on, freeCam, spectator, aiCars)
  if not on then
    cleanup("configure unlocked actions", configureUnlockedGroup)
    cleanup("cnr_locked", releaseGroup, "cnr_locked")
    restoreResetHooks()
    if cleanup("seated vehicle", unpatchSeated) then patched = {} end
    return
  end
  local cmds = rawget(_G, "commands")
  if not freeCam and cmds and cmds.isFreeCamera and cmds.isFreeCamera() then cmds.setGameCamera() end
  local templates = actionTemplates()
  unlockedActions = lockedActions(templates)
  local actions = unlockedActions
  if freeCam or spectator or aiCars then actions = lockedActions(templates, freeCam, spectator, aiCars) end
  setGroup("cnr_locked", actions, true)
  installResetHooks()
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

local function configureAndReleaseGroup(name, actions)
  cleanup(name, function() core_input_actionFilter.setGroup(name, actions) end)
  cleanup(name, releaseGroup, name)
end

function M.unlockAll()
  editMode, spawnsLocked = nil, false
  M.lock(false)
  configureAndReleaseGroup("cnr_resetKey", RESET_ACTIONS)
  configureAndReleaseGroup("cnr_parts", PARTS_ACTIONS)
  configureAndReleaseGroup("cnr_lightbar", LIGHTBAR_ACTIONS)
  M.enforceEditLock()
end

function M.held()
  return not not (next(blockedGroups) or next(resetHooks) or next(wrapped) or next(patched))
end

function M.preservePendingGroups()
  if next(blockedGroups) then
    package.loaded[pendingGroupKey] = blockedGroups
    blockedGroups = {}
  end
end

function M.forget(id)
  patched[id] = nil
end

local function unpatch(id)
  local vehicle = getObjectByID(id)
  if vehicle then vehicle:queueLuaCommand(VEHICLE_UNPATCH) end
end

function M.leave()
  editMode, spawnsLocked = nil, false
  for name in pairs(blockedGroups) do cleanup(name, releaseGroup, name) end
  restoreResetHooks()
  M.enforceEditLock()
  for id in pairs(patched) do
    if cleanup("patched vehicle", unpatch, id) then patched[id] = nil end
  end
end

function M.recoverRound()
  recoveryClock = clock.now()
  M.leave()
end

function M.recoveryStep(dt)
  if not recoveryClock then return end
  for _, status in pairs(blockedGroups) do
    if status == "pending release" then
      recoveryClock = recoveryClock + math.max(dt or 0, 0)
      retryGroupReleases(recoveryClock)
      return
    end
  end
  recoveryClock = nil
end

function M.reset()
  recoveryClock = nil
  lastVehiclePatch = -math.huge
  lastGroupRetry = -math.huge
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
  local now = clock.now()
  retryGroupReleases(now)
  local ok, active = game.call("active")
  active = ok and active == true
  if not active then
    local watching, spectating = game.call("spectating")
    if not watching or spectating ~= true then return false, nil end
  end
  if now - lastVehiclePatch < VEHICLE_PATCH_INTERVAL then return false, nil end
  lastVehiclePatch = now
  local vehicle = active and carUtil.ownVehicle() or nil
  if vehicle then
    vehicle:queueLuaCommand(M.VEHICLE_PATCH)
    patched[vehicle:getID()] = true
  end
  return true, vehicle
end

return M
