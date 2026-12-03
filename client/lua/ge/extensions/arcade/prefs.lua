local M = {}

M.FILE = "settings/cnr_settings.json"

local globalKeys = {
  headlights = { default = true },
  hudHidden = { default = false },
  lightning = { default = true },
}
local gameKeys, prefs, unknown = {}, {}, {}

local function valid(spec, value)
  return type(value) == type(spec.default) and (not spec.choices or spec.choices[value])
end

local function readKey(key, spec, value)
  if not valid(spec, value) then value = spec.default end
  prefs[key] = value
  unknown[key] = nil
end

function M.load()
  local ok, decoded = pcall(jsonReadFile, M.FILE)
  unknown = {}
  if ok and type(decoded) == "table" then
    for key, value in pairs(decoded) do unknown[key] = value end
  end
  for key, spec in pairs(globalKeys) do readKey(key, spec, unknown[key]) end
  for key, spec in pairs(gameKeys) do readKey(key, spec, unknown[key]) end
end

function M.declare(declared)
  for key in pairs(gameKeys) do
    if declared[key] == nil then
      unknown[key] = prefs[key]
      prefs[key], gameKeys[key] = nil, nil
    end
  end
  for key, spec in pairs(declared) do
    if not globalKeys[key] then
      local value = prefs[key]
      if value == nil then value = unknown[key] end
      gameKeys[key] = spec
      readKey(key, spec, value)
    end
  end
end

function M.values()
  return prefs
end

function M.set(key, value)
  local spec = globalKeys[key] or gameKeys[key]
  if not spec or not valid(spec, value) or prefs[key] == value then return false end
  prefs[key] = value
  local saved = {}
  for name, raw in pairs(unknown) do saved[name] = raw end
  for name in pairs(globalKeys) do saved[name] = prefs[name] end
  for name in pairs(gameKeys) do saved[name] = prefs[name] end
  pcall(jsonWriteFile, M.FILE, saved, true)
  return true
end

return M
