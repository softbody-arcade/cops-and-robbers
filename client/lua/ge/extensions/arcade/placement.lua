local M = {}

local function deepCopy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = deepCopy(v) end
  return c
end

local function appIndex(layout, appName)
  for i, app in ipairs(type(layout) == "table" and layout.apps or {}) do
    if app.appName == appName then return i end
  end
  return nil
end

M.appIndex = appIndex

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local UNITS = { [""] = true, ["%"] = true, px = true, em = true, rem = true }
local GEOMETRY_KEYS = { "left", "right", "top", "bottom", "width", "height" }

local function placementLength(value)
  if type(value) == "string" then
    local number, unit = value:lower():match("^%s*(-?%d*%.?%d+)%s*([%a%%]*)%s*$")
    value = UNITS[unit] and tonumber(number)
  end
  if type(value) == "number" and math.abs(value) < math.huge then return value end
end

local function usablePlacement(value, defaults)
  if type(value) ~= "table" then return nil end
  local result = deepCopy(value)
  local usable = false
  for _, key in ipairs(GEOMETRY_KEYS) do
    local length = placementLength(value[key])
    local size = key == "width" or key == "height"
    if length and (not size or length > 0) then
      usable = true
    elseif size then
      result[key] = defaults[key]
    elseif value[key] ~= "" then
      result[key] = nil
    end
  end
  return usable and result or nil
end

function M.group()
  return { copies = {} }
end

function M.new(appName, placement, opts)
  opts = opts or {}
  return { appName = appName, placement = placement, sticky = opts.sticky or false, active = false, placed = {}, optedOut = {}, group = opts.group or M.group() }
end

function M.activate(state)
  state.active = true
end

local function autoPlaced(app)
  return type(app.settings) == "table" and app.settings.cnrAutoPlaced == true
end

function M.closeTarget(state, layout, name)
  local entries = {}
  for _, app in ipairs(layout.apps) do
    if type(app) == "table" and app.appName == state.appName and not autoPlaced(app) then
      entries[#entries + 1] = deepCopy(app)
    end
  end
  return { layout = name, entries = entries }
end

local function takeMatchingEntry(entries, app)
  for i, entry in ipairs(entries or {}) do
    if same(entry, app) then
      table.remove(entries, i)
      return true
    end
  end
  return false
end

local function finishCopy(operation, env, layout)
  local name = operation.layout
  if env.copyGone(name, operation.kind) then return true end
  if not layout then return false end
  if not same(operation.data, layout) then return true end
  local ok
  if operation.kind == "resetCopy" then
    ok = pcall(env.api.resetLayout, name)
  else
    ok = env.removeUserFile(name)
  end
  return ok and env.copyGone(name, operation.kind)
end

local function matchesWrite(layout, name, written)
  local expected = deepCopy(layout)
  expected.filename = written.filename ~= nil and name or nil
  return same(expected, written)
end

local function saveLayout(env, name, layout)
  local update = deepCopy(layout)
  update.filename = name
  local ok, result = pcall(env.api.saveLayout, update)
  local written = env.readLayout(name)
  if not ok then return nil end
  update.resettable, update.userFileExists = nil, nil
  if not written and result ~= false then return nil, update end
  if written and matchesWrite(update, name, written) then return written end
end

local function ownedCopy(group, name, persisted)
  local copy = group.copies[name]
  if not copy then return nil end
  if copy.expected and persisted and matchesWrite(copy.expected, name, persisted) then
    copy.data = deepCopy(persisted)
  end
  copy.expected = nil
  if not copy.data or not same(copy.data, persisted) then
    group.copies[name] = nil
    return nil
  end
  return copy
end

local function removeApp(state, env, name, manualEntries)
  local group = state.group
  local exists = env.fileExists(name)
  local fresh
  if exists then
    fresh = env.readLayout(name)
  else
    group.copies[name] = nil
    if not manualEntries or #manualEntries == 0 then return true end
    fresh = env.readOriginal(name)
  end
  if not fresh then return false end
  local copy = ownedCopy(group, name, fresh)
  local saved = env.savedPlacements
  local unmatched = deepCopy(manualEntries)
  local removed, changed = false, false
  for i = #(fresh.apps or {}), 1, -1 do
    local app = fresh.apps[i]
    if app.appName == state.appName and (autoPlaced(app) or takeMatchingEntry(unmatched, app)) then
      if saved then
        local geometry = usablePlacement(app.placement, state.placement)
        if same(geometry, state.placement) then geometry = nil end
        if not same(saved[name], geometry) then
          saved[name] = geometry
          changed = true
        end
      end
      table.remove(fresh.apps, i)
      removed = true
    end
  end
  if removed then
    local written, expected = saveLayout(env, name, fresh)
    if copy and expected then copy.expected = expected end
    if not written then return false, nil, changed end
    fresh = written
  end
  if copy then
    copy.data = deepCopy(fresh)
    if same(copy.baseApps, fresh.apps or {}) then
      group.copies[name] = nil
      if not finishCopy(copy, env, fresh) then return true, copy, changed end
    end
  end
  return true, nil, changed
end

function M.retry(operation, env)
  if operation.kind ~= "remove" then
    return finishCopy(operation, env, env.readLayout(operation.layout))
  end
  local ok, copy, changed = removeApp(operation.data, env, operation.layout, operation.manualEntries)
  if changed then env.savePlacements() end
  return ok, copy
end

function M.leave(state, env, layouts, protected, closeTarget)
  layouts = layouts or env.api.getAvailableLayouts()
  assert(type(layouts) == "table", "layout list unavailable")
  if not protected then
    state.active = false
    state.placed, state.optedOut = {}, {}
  end
  local pending = {}
  local changed = false
  for _, layout in ipairs(layouts) do
    local name = layout.filename
    if not protected or not protected[name] then
      local manualEntries = closeTarget and name == closeTarget.layout and closeTarget.entries or nil
      local ok, copy, saved = removeApp(state, env, name, manualEntries)
      changed = changed or saved
      if not ok then
        pending[#pending + 1] = { kind = "remove", layout = name, data = state, manualEntries = manualEntries }
      elseif copy then
        pending[#pending + 1] = copy
      end
    end
  end
  if changed then env.savePlacements() end
  local api = env.api
  local ok, current = pcall(api.getCurrentLayout)
  if ok and type(current) == "table" and current.filename then pcall(api.setCurrentLayout, current.filename) end
  return pending
end

function M.tick(state, env)
  if not state.active then return false end
  if not env.appExists then
    return false, M.leave(state, env)
  end
  local api = env.api
  local current = api.getCurrentLayout()
  if type(current) ~= "table" or not current.filename then return false end
  local name = current.filename
  local exists = env.fileExists(name)
  local persisted = exists and env.readLayout(name) or nil
  local fresh = persisted
  if not exists then fresh = env.readOriginal(name) end
  if not fresh then return false end
  local copy = ownedCopy(state.group, name, persisted)
  if appIndex(fresh, state.appName) then
    state.placed[name] = true
    return true, nil, name
  end
  if state.placed[name] then
    state.placed[name] = nil
    if not state.sticky then
      state.optedOut[name] = true
      return false
    end
  end
  if state.optedOut[name] then return false end
  local copyKind
  if not copy then
    if not exists then
      copyKind = "resetCopy"
    elseif env.fromMod and env.fromMod(name) then
      copyKind = "removeUserFile"
    end
  end
  local updated = deepCopy(fresh)
  updated.apps = updated.apps or {}
  local remembered = env.savedPlacements and usablePlacement(env.savedPlacements[name], state.placement)
  updated.apps[#updated.apps + 1] = { appName = state.appName, placement = remembered or deepCopy(state.placement), settings = { cnrAutoPlaced = true } }
  local written, expected = saveLayout(env, name, updated)
  local normalized = written or expected
  local index = appIndex(normalized, state.appName)
  if not index or not autoPlaced(normalized.apps[index]) then return false end
  if copyKind then
    local baseApps = deepCopy(normalized.apps)
    table.remove(baseApps, index)
    copy = { kind = copyKind, layout = name, baseApps = baseApps }
    state.group.copies[name] = copy
  end
  if copy then
    if written then
      copy.data = deepCopy(written)
    else
      copy.expected = expected
    end
  end
  if not written then return false end
  state.placed[name] = true
  api.setCurrentLayout(name)
  return true, nil, name
end

return M
