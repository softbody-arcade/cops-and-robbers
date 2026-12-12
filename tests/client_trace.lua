dofile("tests/client_stubs.lua")

local EFFECT_SETS = { conditions = true, full = true }
local MISSING = {}
local carLabels, carCount = setmetatable({}, { __mode = "k" }), 0

local function isVehicle(value)
  return type(rawget(value, "queueLuaCommand")) == "function" and type(rawget(value, "getID")) == "function"
end

local function carLabel(veh)
  if not carLabels[veh] then
    carCount = carCount + 1
    carLabels[veh] = "car#" .. carCount
  end
  return carLabels[veh]
end

local formatValue

function formatValue(value)
  local kind = type(value)
  if value == MISSING then return formatValue("missing") end
  if kind == "number" then
    if value ~= value then return "nan" end
    local text = string.format("%.4f", value)
    if text == "-0.0000" then return "0.0000" end
    return text
  end
  if kind == "string" then return (string.format("%q", value):gsub("\\\n", "\\n")) end
  if kind == "nil" or kind == "boolean" then return tostring(value) end
  assert(kind == "table", "unsupported trace argument: " .. kind)
  if isVehicle(value) then return formatValue(carLabel(value)) end
  local keys, fields = {}, {}
  for key, field in pairs(value) do
    if type(field) ~= "function" then keys[#keys + 1] = key end
  end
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
  local effects = scenario.effects or "conditions"
  assert(EFFECT_SETS[effects], "unknown trace effect set: " .. tostring(effects))
  local full = effects == "full"
  carLabels, carCount = setmetatable({}, { __mode = "k" }), 0
  local lines, failure = {}, nil
  local function record(name, ...)
    local parts = { name }
    for i = 1, select("#", ...) do
      local ok, text = pcall(formatValue, (select(i, ...)))
      if not ok then
        failure = failure or text
        error(text, 0)
      end
      parts[i + 1] = text
    end
    lines[#lines + 1] = table.concat(parts, " ")
  end
  local function wrap(owner, key, name, firstArg, carArgs)
    local original = owner[key]
    owner[key] = function(...)
      if carArgs then
        local args = { n = select("#", ...), ... }
        local shown = {}
        for i = firstArg, args.n do shown[i - firstArg + 1] = args[i] end
        for _, i in ipairs(carArgs) do
          if shown[i] == nil then shown[i] = MISSING end
        end
        record(name, table.unpack(shown, 1, math.max(args.n - firstArg + 1, #carArgs)))
      else
        record(name, select(firstArg, ...))
      end
      return original(...)
    end
  end
  local function wrapIfFunction(owner, key, name, firstArg, carArgs)
    if type(owner) == "table" and type(owner[key]) == "function" then wrap(owner, key, name, firstArg, carArgs) end
  end

  local restoreGlobals = function() end
  local function attachFull(env)
    local function trackVehicle(veh)
      veh.setClusterPosRelRot = veh.setClusterPosRelRot or function() end
      veh.setDynDataFieldbyName = veh.setDynDataFieldbyName or function() end
      for _, key in ipairs({ "queueLuaCommand", "setClusterPosRelRot", "setDynDataFieldbyName", "delete" }) do
        wrap(veh, key, "veh:" .. key, 1)
      end
    end
    env.onVehicle = trackVehicle
    for _, veh in pairs(env.objects) do trackVehicle(veh) end

    for _, key in ipairs({ "spawnNewVehicle", "replaceVehicle" }) do
      wrapIfFunction(core_vehicles, key, "core_vehicles." .. key, 1)
    end
    wrapIfFunction(spawn, "safeTeleport", "spawn.safeTeleport", 1, { 1 })
    wrapIfFunction(be, "enterVehicle", "be:enterVehicle", 2, { 2 })
    for _, key in ipairs({ "setFreeCamera", "setGameCamera" }) do
      wrapIfFunction(rawget(_G, "commands"), key, "commands." .. key, 1)
    end
    for _, key in ipairs({ "setGroup", "addAction" }) do
      wrapIfFunction(core_input_actionFilter, key, "core_input_actionFilter." .. key, 1)
    end
    for _, key in ipairs({ "spawnTraffic", "deleteVehicles", "removeTraffic", "setTrafficVars" }) do
      wrapIfFunction(gameplay_traffic, key, "gameplay_traffic." .. key, 1)
    end
    for _, key in ipairs({ "saveLayout", "setCurrentLayout", "resetLayout" }) do
      wrapIfFunction(rawget(_G, "ui_appLayouts"), key, "ui_appLayouts." .. key, 1)
    end
    wrapIfFunction(extensions, "hook", "extensions.hook", 1)
    wrap(_G, "jsonWriteFile", "jsonWriteFile", 1)
    wrap(_G, "writeFile", "writeFile", 1)
    wrapIfFunction(FS, "removeFile", "FS:removeFile", 2)
    wrapIfFunction(FS, "directoryCreate", "FS:directoryCreate", 2)
    wrapIfFunction(rawget(_G, "core_groundMarkers"), "setPath", "core_groundMarkers.setPath", 1)

    local function observe(globalName)
      local real = rawget(_G, globalName)
      if type(real) ~= "table" then return end
      local boot = {}
      for key, value in pairs(real) do boot[key] = value end
      rawset(_G, globalName, setmetatable({}, {
        __index = real,
        __newindex = function(_, key, value)
          if type(value) == "function" or type(real[key]) == "function" then
            record(value == boot[key] and "restore" or "replace", globalName .. "." .. key)
          end
          real[key] = value
        end,
      }))
    end
    for _, name in ipairs({ "spawn", "freeroam_bigMapMode", "ui_apps_minimap_vehicles",
      "core_vehicle_partmgmt", "core_vehicle_colors", "core_vehicles" }) do
      observe(name)
    end

    local realRawset, previousMeta = rawset, getmetatable(_G)
    local bootReset = rawget(_G, "resetGameplay")
    local shadow = { activeVehiclesIterator = rawget(_G, "activeVehiclesIterator") }
    local bootShadow = { activeVehiclesIterator = shadow.activeVehiclesIterator }
    realRawset(_G, "activeVehiclesIterator", nil)
    _G.rawset = function(target, key, value)
      if target == _G and key == "resetGameplay" then
        record(value == bootReset and "restore" or "replace", key)
      end
      return realRawset(target, key, value)
    end
    assert(previousMeta == nil, "a trace run needs a plain global table")
    setmetatable(_G, {
      __index = function(_, key) return shadow[key] end,
      __newindex = function(target, key, value)
        if bootShadow[key] ~= nil or key == "activeVehiclesIterator" then
          record(value == bootShadow[key] and "restore" or "replace", key)
          shadow[key] = value
        else
          realRawset(target, key, value)
        end
      end,
    })
    restoreGlobals = function()
      setmetatable(_G, nil)
      _G.rawset = realRawset
      realRawset(_G, "activeVehiclesIterator", bootShadow.activeVehiclesIterator)
    end

    local entries = {}
    local function entryProxy(key, real)
      if type(real) ~= "table" then return real end
      if not entries[real] then
        entries[real] = setmetatable({}, {
          __index = real,
          __newindex = function(_, field, value)
            if field == "hideNametag" then record("hideNametag", key, value) end
            real[field] = value
          end,
          __pairs = function() return next, real, nil end,
        })
      end
      return entries[real]
    end
    local store = {}
    for key, real in pairs(env.mpVehicles) do store[key] = entryProxy(key, real) end
    env.mpVehicles = setmetatable({}, {
      __index = store,
      __newindex = function(_, key, value) store[key] = entryProxy(key, value) end,
      __pairs = function() return next, store, nil end,
    })
  end

  local function attach(env)
    _G.color = function(...) return { ... } end
    package.loaded["utils/debugDraw"] = {
      drawTriSolid = function(...) debugDrawer:drawTriSolid(...) end,
      Sphere = function(...) debugDrawer:drawSphere(...) end,
    }
    for _, key in ipairs({ "setState", "setTemperatureProfile", "enableChanges" }) do
      wrap(core_environment, key, "core_environment." .. key, 1)
    end
    for _, key in ipairs({ "setGroundModel", "setGroundWind", "queueAllObjectLua" }) do
      wrap(be, key, "be:" .. key, 2)
    end
    for _, key in ipairs({ "drawTriSolid", "drawSphere" }) do
      wrap(debugDrawer, key, "debugDrawer:" .. key, 2)
    end
    local send = TriggerServerEvent
    _G.TriggerServerEvent = function(event, packet)
      if not clientFixtureControls[event] then
        local business = packet
        if type(packet) == "table" then
          business = {}
          for key, value in pairs(packet) do if key ~= "_cnr" then business[key] = value end end
        end
        record("TriggerServerEvent", event, business)
      end
      return send(event, packet)
    end
    local trigger = guihooks.trigger
    function guihooks.trigger(event, packet, ...)
      local business = packet
      if type(packet) == "table" and packet._cnr then
        business = {}
        for key, value in pairs(packet) do if key ~= "_cnr" then business[key] = value end end
      end
      record("guihooks.trigger", event, business, ...)
      return trigger(event, packet, ...)
    end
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
    local function label(obj) return env.sky.peekName(obj) or labels[obj] end
    function scenetree.MissionGroup:addObject(obj)
      record("MissionGroup:addObject", label(obj))
      return add(self, obj)
    end
    env.sky.onEffect = function(kind, obj, key, ...)
      record(kind, label(obj), key, ...)
    end
    if full then attachFull(env) end
  end

  local previousColor, previousDraw = color, package.loaded["utils/debugDraw"]
  local fakeGlobals = { "commands", "ui_apps_minimap_vehicles", "gameplay_parking" }
  local previousGlobals = {}
  for _, name in ipairs(fakeGlobals) do previousGlobals[name] = rawget(_G, name) end
  if not full then
    for _, name in ipairs(fakeGlobals) do rawset(_G, name, nil) end
  end
  local ok, err = pcall(function()
    local options = { engineFakes = full }
    for key, value in pairs(scenario.boot or {}) do options[key] = value end
    options.entry, options.beforeLoad = scenario.entry, attach
    package.loaded.arcadeCarPlacements = nil
    local env = bootClient(options)
    scenario.steps(env, lines)
  end)
  restoreGlobals()
  for _, name in ipairs(fakeGlobals) do rawset(_G, name, previousGlobals[name]) end
  _G.color, package.loaded["utils/debugDraw"] = previousColor, previousDraw
  if not ok then error(err, 0) end
  if failure then error(failure, 0) end
  return lines
end

local function recordableName(name)
  return name:match("^3b_[%w_.%-]+$") ~= nil and not name:find("..", 1, true)
end

local function shellQuote(text)
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

function clientTraceInterpreter()
  return (arg and arg[-1]) or "lua"
end

local function tracePath(name)
  local dir = "tests/client_traces"
  if recordableName(name) then dir = os.getenv("CLIENT_TRACE_DIR") or dir end
  return dir .. "/" .. name .. ".txt", dir
end

function clientTraceCompare(name, lines)
  local mode = os.getenv("RECORD_CLIENT_TRACES")
  if mode ~= nil and mode ~= "3b" then
    error("RECORD_CLIENT_TRACES accepts only 3b, got " .. mode, 2)
  end
  if name:sub(1, 3) == "3b_" and not recordableName(name) then
    error("a 3b trace name is a single file name: " .. name, 2)
  end
  local path, dir = tracePath(name)
  if mode == "3b" and recordableName(name) then
    assert(os.execute("mkdir -p -- " .. shellQuote(dir)))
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

function clientTraceCheck(name, scenario)
  return clientTraceCompare(name, clientTraceRun(scenario))
end
