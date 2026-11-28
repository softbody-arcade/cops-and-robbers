dofile("tests/client_stubs.lua")

local function formatValue(value)
  local kind = type(value)
  if kind == "number" then return string.format("%.4f", value) end
  if kind == "string" then return (string.format("%q", value):gsub("\\\n", "\\n")) end
  if kind == "nil" or kind == "boolean" then return tostring(value) end
  assert(kind == "table", "unsupported trace argument: " .. kind)
  local keys, fields = {}, {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b)
    if type(a) ~= type(b) then return type(a) < type(b) end
    return a < b
  end)
  for i, key in ipairs(keys) do
    fields[i] = "[" .. formatValue(key) .. "]=" .. formatValue(value[key])
  end
  return "{" .. table.concat(fields, ",") .. "}"
end

function clientTraceRun(scenario)
  local lines = {}
  local function record(name, ...)
    local parts = { name }
    for i = 1, select("#", ...) do parts[i + 1] = formatValue(select(i, ...)) end
    lines[#lines + 1] = table.concat(parts, " ")
  end
  local function wrap(owner, key, name, firstArg)
    local original = owner[key]
    owner[key] = function(...)
      record(name, select(firstArg, ...))
      return original(...)
    end
  end
  local function attach(env)
    for _, key in ipairs({ "setState", "setTemperatureProfile", "enableChanges" }) do
      wrap(core_environment, key, "core_environment." .. key, 1)
    end
    for _, key in ipairs({ "setGroundModel", "setGroundWind", "queueAllObjectLua" }) do
      wrap(be, key, "be:" .. key, 2)
    end
    for _, key in ipairs({ "drawTriSolid", "drawSphere" }) do
      wrap(debugDrawer, key, "debugDrawer:" .. key, 2)
    end
    wrap(_G, "TriggerServerEvent", "TriggerServerEvent", 1)
    wrap(guihooks, "trigger", "guihooks.trigger", 1)
    wrap(_G, "ui_message", "ui_message", 1)

    local create, add = createObject, scenetree.MissionGroup.addObject
    local labels, count = {}, 0
    _G.createObject = function(class)
      record("createObject", class)
      local obj = create(class)
      count = count + 1
      labels[obj] = class .. "#" .. count
      return obj
    end
    local function label(obj) return obj:getName() or labels[obj] end
    function scenetree.MissionGroup:addObject(obj)
      record("MissionGroup:addObject", label(obj))
      return add(self, obj)
    end
    env.sky.onEffect = function(kind, obj, key, ...)
      record(kind, label(obj), key, ...)
    end
  end

  local env = bootClient({ entry = scenario.entry, beforeLoad = attach })
  scenario.steps(env)
  return lines
end

function clientTraceCheck(name, scenario)
  local lines = clientTraceRun(scenario)
  local path = "tests/client_traces/" .. name .. ".txt"
  if os.getenv("RECORD_CLIENT_TRACES") == "1" then
    assert(os.execute("mkdir -p tests/client_traces"))
    local file = assert(io.open(path, "wb"))
    for _, line in ipairs(lines) do assert(file:write(line, "\n")) end
    assert(file:close())
  else
    local file = assert(io.open(path, "rb"))
    for i = 1, #lines + 1 do
      local expected = file:read("L")
      local actual = lines[i] and (lines[i] .. "\n")
      if expected ~= actual then
        file:close()
        error(string.format("%s line %d\nexpected %s\nactual   %s", name, i,
          expected or "<EOF>", actual or "<EOF>"), 2)
      end
    end
    assert(file:close())
  end
  return lines
end
