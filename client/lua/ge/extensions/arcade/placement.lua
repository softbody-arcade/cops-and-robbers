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

local function saveRemoval(env, name, layout)
  local update = deepCopy(layout)
  update.filename = name
  local ok = pcall(env.api.saveLayout, update)
  local written = env.readLayout(name)
  return ok and written and same(written.apps or {}, layout.apps or {}), written
end

local function autoPlaced(app)
  return type(app.settings) == "table" and app.settings.cnrAutoPlaced == true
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

function M.retry(operation, env)
  local name = operation.layout
  local layout = env.readLayout(name)
  if operation.kind ~= "remove" then return finishCopy(operation, env, layout) end
  if not layout then
    for _, available in ipairs(env.api.getAvailableLayouts() or {}) do
      if available.filename == name then
        layout = deepCopy(available)
        break
      end
    end
  end
  if not layout then return true end

  local removed = false
  for i = #(layout.apps or {}), 1, -1 do
    local app = layout.apps[i]
    if app.appName == operation.data and autoPlaced(app) then
      table.remove(layout.apps, i)
      removed = true
    end
  end
  if not removed then return true end
  return saveRemoval(env, name, layout)
end

function M.leave(state, env, closeLayout)
  local layouts = env.api.getAvailableLayouts() or {}
  state.active = false
  state.placed, state.optedOut = {}, {}
  local api = env.api
  local saved = env.savedPlacements
  local changed = false
  local pending = {}
  for _, layout in ipairs(layouts) do
    local name = layout.filename
    local persisted = env.readLayout(name)
    local fresh = persisted or deepCopy(layout)
    local removed = false
    for i = #(fresh.apps or {}), 1, -1 do
      local app = fresh.apps[i]
      if app.appName == state.appName and (name == closeLayout or autoPlaced(app)) then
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
    local savedLayout = true
    if removed then
      savedLayout, persisted = saveRemoval(env, name, fresh)
      if not savedLayout then
        pending[#pending + 1] = { kind = "remove", layout = name, data = state.appName }
      end
    end
    local copy = state.group.copies[name]
    if savedLayout and copy and same(copy.data, persisted) then
      if not finishCopy(copy, env, persisted) then pending[#pending + 1] = copy end
      state.group.copies[name] = nil
    end
  end
  if changed then env.savePlacements() end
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
  local copyKind
  if not state.group.copies[name] then
    if current.userFileExists == false then
      copyKind = "resetCopy"
    elseif env.fromMod and env.fromMod(name) then
      copyKind = "removeUserFile"
    end
  end
  local updated = deepCopy(fresh)
  updated.filename = name
  updated.apps = updated.apps or {}
  local remembered = env.savedPlacements and usablePlacement(env.savedPlacements[name], state.placement)
  updated.apps[#updated.apps + 1] = { appName = state.appName, placement = remembered or deepCopy(state.placement), settings = { cnrAutoPlaced = true } }
  api.saveLayout(updated)
  local written = env.readLayout(name)
  local index = appIndex(written, state.appName)
  if index then
    state.placed[name] = true
    if copyKind then
      local baseline = deepCopy(written)
      table.remove(baseline.apps, index)
      state.group.copies[name] = { kind = copyKind, layout = name, data = baseline }
    end
    api.setCurrentLayout(name)
    return true
  end
  return false
end

return M
