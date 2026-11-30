local placement = require("arcade/placement")
local clock = require("arcade/clock")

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
local PLACEMENT_DELAY = 3
local PLACEMENTS_FILE = "settings/cnr_app_placements.json"
local HELP_FILE = "settings/cnr_help_seen.json"
local helpSeen = false
local routeDrawn = false
local pending = {}
local pendingScan
local savedPlacements

local group = placement.group()
local states = {}
for _, name in ipairs(ORDER) do
  local def = APPS[name]
  def.files = { "/ui/modules/apps/" .. def.dir .. "/app.json", "/ui/modules/apps/" .. def.dir .. "/app.vue" }
  states[name] = placement.new(def.app, def.placement, { sticky = def.sticky, group = group })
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

local function placementEnv(name)
  local api = layoutsApi()
  if not api or not api.getCurrentLayout or not api.saveLayout
    or not api.setCurrentLayout or not api.getAvailableLayouts then
    return nil
  end
  return {
    api = api,
    savedPlacements = savedPlacements and not APPS[name].sticky and savedPlacements[name],
    savePlacements = savePlacements,
    appExists = FS:fileExists(APPS[name].files[1]),
    readLayout = readJson,
    fromMod = fromMod,
    copyGone = function(filename, kind)
      return not FS:fileExists(filename) or (kind == "removeUserFile" and fromMod(filename))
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

local function leaveApp(state, env, closeLayout)
  local ok, operations = pcall(placement.leave, state, env, closeLayout)
  if ok then
    keepPending(operations)
  else
    local converted, message = pcall(tostring, operations)
    log("E", "arcade", "could not scan layouts: " .. (converted and type(message) == "string" and message or "(error object could not be converted)"))
  end
  return ok
end

local function tickApp(name)
  local env = placementEnv(name)
  if not env then return false end
  local ok, isPlaced, operations = pcall(placement.tick, states[name], env)
  if ok then keepPending(operations) end
  return ok and isPlaced == true
end

local function inLayout(env, appName)
  local current = env.api.getCurrentLayout()
  if type(current) ~= "table" or not current.filename then return false end
  return placement.appIndex(env.readLayout(current.filename) or current, appName) ~= nil
end

function M.placed()
  return placed
end

function M.isOpen(name)
  local def = APPS[name]
  local env = def and placementEnv(name)
  if not env then return false end
  local ok, open = pcall(inLayout, env, def.app)
  return ok and open == true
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
  if not state.active and not M.isOpen(name) then return end
  local env = placementEnv(name)
  if env then
    local current = not dismissed and env.api.getCurrentLayout()
    leaveApp(state, env, current and current.filename)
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

function M.setRoute(target)
  if not core_groundMarkers then return false end
  if pcall(core_groundMarkers.setPath, target) then routeDrawn = true end
  return true
end

function M.clearRoute()
  if core_groundMarkers and pcall(core_groundMarkers.setPath, nil) then routeDrawn = false end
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
  local env = placementEnv("hud")
  if not env then return end
  local previous = pending
  local failed = {}
  pending = {}
  for _, operation in ipairs(previous) do
    local ok, done = false, false
    if not failed[operation.layout] then ok, done = pcall(placement.retry, operation, env) end
    if not ok or not done then
      failed[operation.layout] = true
      pending[#pending + 1] = operation
    end
  end
  local current = env.api.getCurrentLayout()
  if type(current) == "table" and current.filename then pcall(env.api.setCurrentLayout, current.filename) end
end

function M.leave()
  retryPending()
  if loadedAt then
    local scanned = true
    for _, name in ipairs(ORDER) do
      local state = states[name]
      local env = placementEnv(name)
      if env then
        if not leaveApp(state, env) then scanned = false end
      elseif pendingScan then
        scanned = false
      else
        state.active = false
      end
    end
    if scanned then
      loadedAt, placed, pendingScan = nil, false, nil
      local count = #pending
      for i = 1, count do
        local operation = pending[i]
        local copy = group.copies[operation.layout]
        if operation.kind == "remove" and copy then
          pending[#pending + 1] = copy
          group.copies[operation.layout] = nil
        end
      end
      group.copies = {}
    else
      pendingScan = { kind = "scan", layout = "list" }
    end
  end
  if routeDrawn then M.clearRoute() end
end

function M.reset()
  M.leave()
  lastPlacementCheck, forcedCheckAt = 0, nil
end

function M.update()
  local now = clock.now()
  local interval = placed and PLACED_INTERVAL or PLACEMENT_INTERVAL
  local due = now - lastPlacementCheck >= interval or (forcedCheckAt and now >= forcedCheckAt)
  if loadedAt and not pendingScan and now - loadedAt >= PLACEMENT_DELAY and due then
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
