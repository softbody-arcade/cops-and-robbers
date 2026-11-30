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
  return { createdCopy = {}, hidMod = {} }
end

function M.new(appName, placement, opts)
  opts = opts or {}
  return { appName = appName, placement = placement, sticky = opts.sticky or false, active = false, placed = {}, optedOut = {}, group = opts.group or M.group() }
end

function M.activate(state)
  state.active = true
end

local function saveRemoval(env, layout)
  local ok = pcall(env.api.saveLayout, layout)
  local written = env.readLayout(layout.filename)
  return ok and written and same(written.apps or {}, layout.apps or {}), written
end

local function try(fn, ...)
  local ok, result = pcall(fn, ...)
  return ok and result ~= false
end

local function resetCopy(env, name, layout)
  local original = env.readOriginal(name)
  if type(original) ~= "table" or not same(original.apps or {}, layout.apps or {}) then return true end
  return try(env.api.resetLayout, name)
end

function M.retry(operation, env)
  local name = operation.layout
  local layout = env.readLayout(name)
  if not layout then
    for _, available in ipairs(env.api.getAvailableLayouts() or {}) do
      if available.filename == name then layout = deepCopy(available); break end
    end
  end
  if not layout then return true end

  if operation.kind == "resetCopy" then
    if not env.api.resetLayout then return false end
    return resetCopy(env, name, layout)
  end
  if operation.kind == "removeUserFile" then
    if not same(operation.data, layout.apps or {}) then return true end
    return try(env.removeUserFile, name)
  end

  local removed = false
  for _, expected in ipairs(operation.data) do
    for i, app in ipairs(layout.apps or {}) do
      if same(expected, app) then
        table.remove(layout.apps, i)
        removed = true
        break
      end
    end
  end
  if not removed then return true end
  return saveRemoval(env, layout)
end

function M.leave(state, env, closeLayout)
  local group = state.group
  state.active = false
  state.placed, state.optedOut = {}, {}
  local api = env.api
  local saved = env.savedPlacements
  local changed = false
  local pending = {}
  for _, layout in ipairs(api.getAvailableLayouts() or {}) do
    local name = layout.filename
    local fresh = env.readLayout(name) or deepCopy(layout)
    local removed = {}
    for i = #(fresh.apps or {}), 1, -1 do
      local app = fresh.apps[i]
      if app.appName == state.appName and (name == closeLayout or (type(app.settings) == "table" and app.settings.cnrAutoPlaced == true)) then
        if saved then
          local geometry = usablePlacement(app.placement, state.placement)
          if same(geometry, state.placement) then geometry = nil end
          if not same(saved[name], geometry) then
            saved[name] = geometry
            changed = true
          end
        end
        table.remove(fresh.apps, i)
        removed[#removed + 1] = app
      end
    end
    if #removed > 0 then
      local savedLayout, written = saveRemoval(env, fresh)
      if not savedLayout then
        pending[#pending + 1] = { kind = "remove", layout = name, data = removed }
      end
      fresh = written or layout
    end
    if group.createdCopy[name] and api.resetLayout and env.readOriginal then
      local original = env.readOriginal(name)
      if type(original) == "table" and same(original.apps or {}, fresh.apps or {}) then
        if not try(api.resetLayout, name) then
          pending[#pending + 1] = { kind = "resetCopy", layout = name }
        end
        group.createdCopy[name] = nil
      end
    end
    local modApps = group.hidMod[name]
    if modApps and env.removeUserFile and same(modApps, fresh.apps or {}) then
      if not try(env.removeUserFile, name) then
        pending[#pending + 1] = { kind = "removeUserFile", layout = name, data = modApps }
      end
      group.hidMod[name] = nil
    end
  end
  if changed then env.savePlacements() end
  local current = api.getCurrentLayout()
  if type(current) == "table" and current.filename then pcall(api.setCurrentLayout, current.filename) end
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
  local fresh = env.readLayout(name) or current
  if appIndex(fresh, state.appName) then
    state.placed[name] = true
    return true
  end
  if state.placed[name] then
    state.placed[name] = nil
    if not state.sticky then
      state.optedOut[name] = true
      return false
    end
  end
  if state.optedOut[name] then return false end
  local makesCopy = current.userFileExists == false
  local modApps = not makesCopy and env.fromMod and env.fromMod(name) and deepCopy(fresh.apps or {})
  local updated = deepCopy(fresh)
  updated.apps = updated.apps or {}
  local remembered = env.savedPlacements and usablePlacement(env.savedPlacements[name], state.placement)
  updated.apps[#updated.apps + 1] = { appName = state.appName, placement = remembered or deepCopy(state.placement), settings = { cnrAutoPlaced = true } }
  api.saveLayout(updated)
  local written = env.readLayout(name)
  if written and appIndex(written, state.appName) then
    state.placed[name] = true
    if makesCopy then state.group.createdCopy[name] = true end
    if modApps and not state.group.hidMod[name] then state.group.hidMod[name] = modApps end
    api.setCurrentLayout(name)
    return true
  end
  return false
end

return M
