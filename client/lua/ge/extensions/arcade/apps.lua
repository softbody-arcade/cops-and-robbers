local placement = require("arcade/placement")
local clock = require("arcade/clock")
local net = require("arcade/net")

local M = {}

local APPS = {
  hud = { app = "copsAndRobbersHud", dir = "CopsAndRobbersHud", sticky = true,
    placement = { left = "50%", right = "", top = "", bottom = "2em", width = "40em", height = "22em" } },
  announce = { app = "copsAndRobbersAnnouncements", dir = "CopsAndRobbersAnnouncements", sticky = true,
    placement = { left = "50%", right = "", top = "10em", bottom = "", width = "40em", height = "12em" } },
  howto = { app = "copsAndRobbersHowToPlay", dir = "CopsAndRobbersHowToPlay",
    placement = { left = "50%", right = "", top = "50%", bottom = "", width = "40em", height = "26em" } },
  panel = { app = "copsAndRobbersPanel", dir = "CopsAndRobbersPanel",
    placement = { left = "", right = "1em", top = "6em", width = "27.5em", height = "34em" } },
  board = { app = "copsAndRobbersLeaderboard", dir = "CopsAndRobbersLeaderboard",
    placement = { left = "1em", top = "6em", width = "25em", height = "32em" } },
}

local ORDER = { "hud", "announce", "howto", "panel", "board" }
local PLACEMENT_INTERVAL = 2
local PLACED_INTERVAL = 10
local LAYOUT_SETTLE_SECONDS = 0.5
local USER_LAYOUTS = "/settings/ui_apps/layouts/"
local ORIGINAL_LAYOUTS = "/settings/ui_apps/originalLayouts/"
local SCAN_RETRY_INTERVAL = 5
local PLACEMENT_DELAY = 3
local PLACEMENTS_FILE = "settings/cnr_app_placements.json"
local HELP_FILE = "settings/cnr_help_seen.json"
local helpSeen = false
local routeDrawn = false
local pending = {}
local pendingScan
local hadLayoutApi = false
local savedPlacements

local group = placement.group()
local states = {}
for _, name in ipairs(ORDER) do
  local def = APPS[name]
  def.files = { "/ui/modules/apps/" .. def.dir .. "/app.json", "/ui/modules/apps/" .. def.dir .. "/app.vue" }
  states[name] = placement.new(def.app, def.placement, { sticky = def.sticky, group = group })
  states[name].name = name
end

local placed = false
local lastPlacementCheck = 0
local forcedCheckAt
local loadedAt

local function layoutsApi()
  return rawget(_G, "ui_appLayouts") or (extensions and extensions.ui_appLayouts)
end

local function readJson(filename)
  local ok, data = pcall(jsonReadFile, filename)
  return ok and type(data) == "table" and data or nil
end

local function savePlacements()
  pcall(jsonWriteFile, PLACEMENTS_FILE, savedPlacements, true)
end

local function fromMod(filename)
  if type(filename) ~= "string" or not FS.getFileOriginInfo then return false end
  local ok, origin = pcall(FS.getFileOriginInfo, FS, filename)
  local archive = ok and type(origin) == "table" and origin.archivePath
  return type(archive) == "string" and archive ~= ""
end

local function layoutFileExists(filename)
  local exists = FS:fileExists(filename)
  assert(type(exists) == "boolean", "layout file existence unavailable")
  return exists
end

local function placementEnv(name)
  local api = layoutsApi()
  if api then hadLayoutApi = true end
  if not api or not api.getCurrentLayout or not api.saveLayout
    or not api.setCurrentLayout or not FS or not FS.fileExists then
    return nil
  end
  return {
    api = api,
    savedPlacements = savedPlacements and not APPS[name].sticky and savedPlacements[name],
    savePlacements = savePlacements,
    appExists = FS:fileExists(APPS[name].files[1]),
    readLayout = readJson,
    fileExists = layoutFileExists,
    readOriginal = function(filename)
      if filename:sub(1, #USER_LAYOUTS) == USER_LAYOUTS then
        return readJson(ORIGINAL_LAYOUTS .. filename:sub(#USER_LAYOUTS + 1))
      end
    end,
    fromMod = fromMod,
    copyGone = function(filename, kind)
      return not layoutFileExists(filename) or (kind == "removeUserFile" and fromMod(filename))
    end,
    removeUserFile = function(filename)
      if type(filename) == "string" and filename:sub(1, #USER_LAYOUTS) == USER_LAYOUTS then
        local ok, result = pcall(FS.removeFile, FS, filename)
        return ok and result == 0
      end
      return false
    end,
  }
end

local function keepPending(operations)
  for _, operation in ipairs(operations or {}) do pending[#pending + 1] = operation end
end

local function leaveApp(state, env, layouts, protected, closeTarget)
  keepPending(placement.leave(state, env, layouts, protected, closeTarget))
end

local function tickApp(name)
  local env = placementEnv(name)
  if not env then return false end
  local ok, isPlaced, operations, layout = pcall(placement.tick, states[name], env)
  if ok then
    keepPending(operations)
    if pendingScan and layout then
      local protected = pendingScan.protected[name] or {}
      protected[layout] = true
      pendingScan.protected[name] = protected
    end
  end
  return ok and isPlaced == true
end

local function currentAppLayout(env, appName)
  if not env then return end
  local current = env.api.getCurrentLayout()
  if type(current) ~= "table" or not current.filename then return end
  local name = current.filename
  local layout
  if env.fileExists(name) then layout = env.readLayout(name) else layout = env.readOriginal(name) end
  if placement.appIndex(layout, appName) then return layout, name end
end

function M.placed()
  return placed
end

function M.isOpen(name)
  local def = APPS[name]
  local env = def and placementEnv(name)
  if not env then return false end
  local ok, layout = pcall(currentAppLayout, env, def.app)
  return ok and layout ~= nil
end

function M.open(name)
  local def = APPS[name]
  if not def or def.sticky then return end
  local state = states[name]
  if not M.isOpen(name) then state.placed, state.optedOut = {}, {} end
  placement.activate(state)
  if placed then tickApp(name) end
end

function M.close(name, dismissed)
  local def = APPS[name]
  if not def or def.sticky then return end
  local state = states[name]
  local env = placementEnv(name)
  local target
  if not dismissed then
    local ok, layout, filename = pcall(currentAppLayout, env, def.app)
    if ok and layout then target = placement.closeTarget(state, layout, filename) end
  end
  if not state.active and not target then return end
  if not (env and env.api.getAvailableLayouts and pcall(leaveApp, state, env, nil, nil, target)) then
    pending[#pending + 1] = { kind = "scan", layout = "list", data = state, closeTarget = target }
  end
  state.active = false
end

function M.toggle(name)
  if M.isOpen(name) then M.close(name) else M.open(name) end
end

function M.dismissed(name)
  local state = states[name]
  return state ~= nil and state.active and not state.sticky and next(state.optedOut) ~= nil
end

function M.refreshApps()
  local files = {}
  for _, name in ipairs(ORDER) do
    for _, f in ipairs(APPS[name].files) do files[#files + 1] = { filename = f, type = "added" } end
  end
  pcall(extensions.hook, "onFilesChanged", files)
end

function M.start()
  loadedAt = clock.now()
  if pendingScan then pendingScan.nextAt = math.min(pendingScan.nextAt, loadedAt + SCAN_RETRY_INTERVAL) end
  savedPlacements = savedPlacements or readJson(PLACEMENTS_FILE) or {}
  for _, name in ipairs(ORDER) do
    if states[name].sticky then
      placement.activate(states[name])
    elseif type(savedPlacements[name]) ~= "table" then
      savedPlacements[name] = {}
    end
  end
end

function M.layoutChanged()
  forcedCheckAt = clock.now() + LAYOUT_SETTLE_SECONDS
end

function M.helpSeen()
  if not helpSeen then
    local saved = readJson(HELP_FILE)
    helpSeen = saved ~= nil and saved.seen == true
  end
  return helpSeen
end

function M.markHelpSeen()
  helpSeen = true
  pcall(jsonWriteFile, HELP_FILE, { seen = true }, true)
end

function M.restoreHelpSeen(seen)
  helpSeen = seen == true
end

function M.setRoute(target)
  if not core_groundMarkers then return false end
  if pcall(core_groundMarkers.setPath, target) then routeDrawn = true end
  return true
end

function M.clearRoute()
  if core_groundMarkers and pcall(core_groundMarkers.setPath, nil) then routeDrawn = false end
end

function M.recoverRound(scope, _, hud)
  M.clearRoute()
  if hud then net.view(hud, {}, net.scope() or scope) end
end

function M.pending()
  if not pendingScan then return pending end
  local operations = {}
  for i, operation in ipairs(pending) do operations[i] = operation end
  operations[#operations + 1] = pendingScan
  return operations
end

local function retryPending()
  if #pending == 0 then return end
  local previous = pending
  local failed = {}
  pending = {}
  for _, operation in ipairs(previous) do
    local state = operation.data
    local targeted = operation.kind == "remove" or operation.kind == "scan"
    local name = targeted and state.name or "hud"
    local envOk, env = pcall(placementEnv, name)
    local ok, done, copy
    if envOk and env and not failed[operation.layout] then
      if operation.kind == "scan" then
        ok = pcall(leaveApp, state, env, nil, nil, operation.closeTarget)
        done = ok
      else
        ok, done, copy = pcall(placement.retry, operation, env)
      end
    end
    if not ok or not done then
      failed[operation.layout] = true
      pending[#pending + 1] = operation
    elseif copy then
      pending[#pending + 1] = copy
    end
  end
  local envOk, env = pcall(placementEnv, "hud")
  if not envOk or not env then return end
  local ok, current = pcall(env.api.getCurrentLayout)
  if ok and type(current) == "table" and current.filename then pcall(env.api.setCurrentLayout, current.filename) end
end

local function scanLayouts(protected)
  local env = placementEnv("hud")
  if not env or not env.api.getAvailableLayouts then error("layout API unavailable") end
  local layouts = env.api.getAvailableLayouts()
  assert(type(layouts) == "table", "layout list unavailable")
  for _, name in ipairs(ORDER) do
    leaveApp(states[name], placementEnv(name), layouts, protected and (protected[name] or {}))
  end
end

local function tryScan(protected)
  local ok, err = pcall(scanLayouts, protected)
  if ok then
    pendingScan = nil
  else
    if not pendingScan then
      local converted, message = pcall(tostring, err)
      log("E", "arcade", "could not scan layouts: " .. (converted and type(message) == "string" and message or "(error object could not be converted)"))
      pendingScan = { kind = "scan", layout = "list" }
    end
    pendingScan.protected = protected or {}
    pendingScan.nextAt = clock.now() + SCAN_RETRY_INTERVAL
  end
end

function M.leave()
  retryPending()
  if loadedAt or pendingScan then
    if layoutsApi() or hadLayoutApi or pendingScan then tryScan() end
    loadedAt, placed = nil, false
    for _, state in pairs(states) do state.active = false end
  end
  if routeDrawn then M.clearRoute() end
end

function M.reset()
  M.leave()
  lastPlacementCheck, forcedCheckAt = 0, nil
end

function M.update()
  local now = clock.now()
  if pendingScan and now >= pendingScan.nextAt then tryScan(loadedAt and pendingScan.protected) end
  local interval = placed and PLACED_INTERVAL or PLACEMENT_INTERVAL
  local due = now - lastPlacementCheck >= interval or (forcedCheckAt and now >= forcedCheckAt)
  if loadedAt and now - loadedAt >= PLACEMENT_DELAY and due then
    lastPlacementCheck = now
    forcedCheckAt = nil
    local all = true
    for _, name in ipairs(ORDER) do
      local state = states[name]
      if state.active and not tickApp(name) and state.sticky then all = false end
    end
    placed = all
  end
end

return M
