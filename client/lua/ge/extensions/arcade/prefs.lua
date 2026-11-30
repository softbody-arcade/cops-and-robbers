local M = {}

M.FILE = "settings/cnr_settings.json"

local keys = {
  headlights = { default = true },
  hudHidden = { default = false },
  lightning = { default = true },
}
local prefs, unknown = {}, {}

local function valid(spec, value)
  return type(value) == type(spec.default) and (not spec.choices or spec.choices[value])
end

local function readKey(key, spec)
  local value = unknown[key]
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
  for key, spec in pairs(keys) do readKey(key, spec) end
end

function M.declare(declared)
  for key, spec in pairs(declared) do
    if not keys[key] then
      keys[key] = spec
      readKey(key, spec)
    end
  end
end

function M.values()
  return prefs
end

function M.set(key, value)
  local spec = keys[key]
  if not spec or not valid(spec, value) or prefs[key] == value then return false end
  prefs[key] = value
  local saved = {}
  for name, raw in pairs(unknown) do saved[name] = raw end
  for name in pairs(keys) do saved[name] = prefs[name] end
  pcall(jsonWriteFile, M.FILE, saved, true)
  return true
end

return M
