dofile("tests/env_stubs.lua")
local vecMeta = {}
vecMeta.__index = vecMeta
local function v3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vecMeta) end
vecMeta.__add = function(a, b) return v3(a.x + b.x, a.y + b.y, a.z + b.z) end
vecMeta.__sub = function(a, b) return v3(a.x - b.x, a.y - b.y, a.z - b.z) end
vecMeta.__mul = function(a, b)
  if type(a) == "number" then a, b = b, a end
  return v3(a.x * b, a.y * b, a.z * b)
end
vecMeta.__div = function(a, b) return v3(a.x / b, a.y / b, a.z / b) end
function vecMeta:length() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function vecMeta:distance(o) return (self - o):length() end
function vecMeta:normalized()
  local l = self:length()
  return l > 0 and self / l or v3(0, 0, 0)
end

local function fakeVehicle(env, id, pos)
  local veh = { id = id, pos = pos or v3(0, 0, 0), commands = {} }
  function veh:getID() return self.id end
  function veh:getPosition() return self.pos end
  function veh:getVelocity() return v3(0, 0, 0) end
  function veh:getDirectionVector() return self.direction or v3(0, 1, 0) end
  function veh:getJBeamFilename() return self.model or "pickup" end
  function veh:queueLuaCommand(cmd) self.commands[#self.commands + 1] = cmd end
  function veh:delete() env.objects[self.id] = nil end
  env.objects[id] = veh
  if env.onVehicle then env.onVehicle(veh) end
  return veh
end

function fakeLayouts()
  local name = "/settings/ui_apps/layouts/beammp.uilayout.json"
  local other = "/settings/ui_apps/layouts/alternate.uilayout.json"
  local L = { disk = { [name] = { apps = {} }, [other] = { apps = {} } }, added = {}, current = name, userCopies = {}, stock = {}, archives = {} }
  L.api = {
    getCurrentLayout = function()
      return { filename = L.current, apps = L.disk[L.current].apps,
        userFileExists = L.userCopies[L.current] == true or L.archives[L.current] == true }
    end,
    setCurrentLayout = function() end,
    getAvailableLayouts = function()
      return { { filename = name, apps = L.disk[name].apps }, { filename = other, apps = L.disk[other].apps } }
    end,
    saveLayout = function(layout)
      L.userCopies[layout.filename] = true
      local persisted = deepcopy(layout)
      persisted.filename = nil
      L.disk[layout.filename] = persisted
      local last = layout.apps[#layout.apps]
      if last then L.added[#L.added + 1] = last.placement end
      return true
    end,
    removeApp = function(file, idx0) table.remove(L.disk[file].apps, idx0 + 1); return true end,
  }
  L.name, L.other = name, other
  return L
end

local clientControls = {
  cnr_sessionHello = true, cnr_sessionAck = true, cnr_sessionResync = true,
}

local function installHandlers(env)
  local handlers = {}
  env.dispatchErrors = {}
  _G.AddEventHandler = function(event, fn, source)
    if type(event) ~= "string" or event == "" or type(fn) ~= "function" or fn == nop then return end
    source = source or debug.getinfo(2).source
    if source == "" then return end
    local calls = handlers[event] or {}
    handlers[event] = calls
    for i, call in ipairs(calls) do
      if call.source == source then
        calls[i] = calls[#calls]
        if #calls > 1 then calls[#calls] = nil end
        break
      end
    end
    calls[#calls + 1] = { source = source, func = fn }
  end
  _G.RemoveEventHandler = function(event, source)
    source = source or debug.getinfo(2).source
    local calls = handlers[event]
    if not calls then return end
    for i, call in ipairs(calls) do
      if call.source == source then
        calls[i] = calls[#calls]
        calls[#calls] = nil
        return
      end
    end
  end
  function env.handlerCount(event) return #(handlers[event] or {}) end
  function env.handlerSources(event)
    local sources = {}
    for i, call in ipairs(handlers[event] or {}) do sources[i] = call.source end
    return sources
  end
  function env.dispatch(event, data, firstFailure)
    local count = 0
    for _, call in ipairs(handlers[event] or {}) do
      count = count + 1
      local ok, err = pcall(call.func, data)
      if not ok then
        env.dispatchErrors[#env.dispatchErrors + 1] = err == nil and "handler raised nil" or err
        if firstFailure and not firstFailure.caught then
          firstFailure.caught, firstFailure.error = true, err
        end
      end
    end
    return count
  end
  function env.rawFire(event, data)
    local firstFailure = {}
    local count = env.dispatch(event, data, firstFailure)
    assert(count == 1, event .. ": expected one handler, dispatched " .. count)
    if firstFailure.caught then error(firstFailure.error, 0) end
  end
end

local function installFixtureTransport(env)
  local Session = assert(loadfile("server/CopsAndRobbers/arcade/session.lua"))()
  local server = Session.new("client-fixture")
  local pid = 1
  server:begin("lobby")
  server:join(pid)
  local attachment

  function env.attach()
    local request = env.lastWire("cnr_sessionHello")
    if not request or not request.request or env.handlerCount("cnr_sessionSnapshot") == 0 then return end
    env.rawFire("cnr_sessionChallenge", server:discovery(pid, request.request))
    local hello = env.lastWire("cnr_sessionHello")
    env.rawFire("cnr_sessionOffer", server:offer(pid, hello.challenge, hello.hello))
    local ack = env.lastWire("cnr_sessionAck")
    attachment = assert(server:acknowledge(pid, ack.challenge, ack.hello, ack.attachment))
    env.rawFire("cnr_sessionSnapshot", server:tag({
      phase = server.phaseName, challenge = ack.challenge, hello = ack.hello, initial = true,
    }, { attachment = attachment }))
  end

  local operation = 0
  local operationEvents = {
    cnr_pickVehicle = true, cnr_planStart = true, cnr_requestSetup = true,
    cnr_roundSetup = true, cnr_rebuild = true, cnr_paint = true, cnr_requestStations = true,
    cnr_setupAI = true, cnr_trafficStart = true,
  }
  function env.fire(event, data)
    local manager = rawget(_G, "arcade")
    if manager and manager.net and not manager.net.scope() then env.attach() end
    local packet = type(data) == "table" and data or jsonDecode(data) or {}
    local id
    if operationEvents[event] then
      operation = operation + 1
      id = operation
    end
    return env.rawFire(event, server:tag(packet, { attachment = attachment, operation = id }))
  end
end

local function removeValue(list, value)
  for i, item in ipairs(list) do
    if item == value then table.remove(list, i) return end
  end
end

local function installExtensions(env)
  for name, instance in pairs(_G.extensions or {}) do
    if type(instance) == "table" and _G[name] == instance then _G[name] = nil end
  end
  local api = { hook = function() end }
  _G.extensions = api
  local order, unloading = {}, {}
  env.extensionFiles, env.loadHookCalls, env.manualExtensions = {}, {}, {}
  function api.isExtensionLoaded(name) return type(api[name]) == "table" end
  function api.load(name)
    if api.isExtensionLoaded(name) then return end
    local instance
    if env.extensionFiles[name] then
      instance = env.extensionFiles[name]()
    else
      local path = package.searchpath(name, "client/lua/ge/extensions/?.lua", "/", "/")
      if not path then return end
      instance = package.loaded[name] or assert(loadfile(path))()
      package.loaded[name] = instance
    end
    api[name], _G[name] = instance, instance
    order[#order + 1] = name
    if instance.onExtensionLoaded then
      env.loadHookCalls[name] = (env.loadHookCalls[name] or 0) + 1
      if instance.onExtensionLoaded() == false then api.unload(name) end
    end
  end
  function api.unload(name)
    local instance = api[name]
    if not instance then return end
    if not unloading[name] then
      unloading[name] = true
      if instance.onExtensionUnloaded then instance.onExtensionUnloaded() end
    end
    if package.loaded[name] == instance then package.loaded[name] = nil end
    unloading[name], api[name], _G[name] = nil, nil, nil
    removeValue(order, name)
  end
  _G.setExtensionUnloadMode = function(name, mode)
    if mode == "manual" then
      for _, value in ipairs(env.manualExtensions) do
        if value == name then return end
      end
      table.insert(env.manualExtensions, name)
    elseif mode == "auto" then
      removeValue(env.manualExtensions, name)
    end
  end
  local function runHooks(hook, ...)
    for _, name in ipairs({ table.unpack(order) }) do
      local instance = api[name]
      if instance and instance[hook] then instance[hook](...) end
    end
  end
  env.engineHook = runHooks
  function env.unload(name) api.unload(name) end
  function env.tick(seconds, step)
    step = step or 0.1
    for _ = 1, math.max(1, math.floor(seconds / step + 0.5)) do
      env.sky.runtime = env.sky.runtime + step
      runHooks("onUpdate", step)
    end
  end
  function env.endMission()
    env.sky.endMission({ function() runHooks("onClientEndMission") end })
  end
  function env.serverLeave() runHooks("onBeamMPServerLeave") end
end

clientFixtureControls = clientControls

function bootClient(opts)
  opts = opts or {}
  local pid = opts.pid or 1
  if opts.engineFakes and not opts.layouts then opts.layouts = fakeLayouts() end
  if opts.layouts then
    local layouts = opts.layouts
    for _, name in ipairs({ layouts.name, layouts.other }) do
      local original = name:gsub("^/settings/ui_apps/layouts/", "/settings/ui_apps/originalLayouts/")
      local stock = (opts.files or {})[original]
      local origin = (opts.origins or {})[name]
      layouts.stock[name] = stock or { apps = {} }
      layouts.archives[name] = type(origin) == "string" and origin ~= ""
      if layouts.userCopies[name] == nil then
        layouts.userCopies[name] = not stock and not layouts.archives[name]
      end
    end
  end
  local env = { actionFilter = {}, sent = {}, triggers = {}, toasts = {}, objects = {}, replaced = {}, spawned = {}, nextId = 200, removedFiles = {} }
  for name in pairs(package.loaded) do
    if name == "copsAndRobbers" or name:match("^copsAndRobbers/") or name == "arcade" or name:match("^arcade/") then
      package.loaded[name] = nil
    end
  end
  math.atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
  _G.arcadeNetHello = opts.previousHello
  _G.vec3 = v3
  env.cameraPos = v3(0, 0, 0)
  _G.core_camera = opts.camera or { getPosition = function() return env.cameraPos end }
  _G.quatFromDir = function(dir, up)
    local q = { dir = dir, up = up, x = 0, y = 0, z = 0, w = 1 }
    function q:setFromDir(d, u) self.dir, self.up = d, u end
    return q
  end
  _G.jsonEncode = function(t) return t end
  _G.jsonDecode = function(d)
    if type(d) == "table" then return d end
    if d == "{}" then return {} end
    return nil
  end
  env.gameSettings = opts.gameSettings or {}
  _G.settings = { getValue = function(k) return env.gameSettings[k] end }
  env.reads = {}
  env.written = {}
  _G.jsonWriteFile = function(path, data) env.written[path] = deepcopy(data) return true end
  _G.jsonReadFile = function(path)
    env.reads[path] = (env.reads[path] or 0) + 1
    local layouts = opts.layouts
    if layouts and (path == layouts.name or path == layouts.other) then
      if layouts.userCopies[path] or layouts.archives[path] then return deepcopy(layouts.disk[path]) end
      return nil
    end
    return (opts.files or {})[path]
  end
  _G.deepcopy = function(t)
    local function cp(x)
      if type(x) ~= "table" then return x end
      local c = {}
      for k, v in pairs(x) do c[k] = cp(v) end
      return c
    end
    return cp(t)
  end
  _G.guihooks = { trigger = function(name, data, extra) env.triggers[#env.triggers + 1] = { name = name, data = data, extra = extra } end }
  _G.ui_message = function(msg) env.toasts[#env.toasts + 1] = msg end
  env.veh = fakeVehicle(env, 100, v3(0, 0, 0))
  _G.getPlayerVehicle = function()
    if env.player then return env.player end
    if env.veh and env.objects[env.veh.id] == env.veh then return env.veh end
    return nil
  end
  _G.getObjectByID = function(id) return env.objects[id] end
  env.mpVehicles = {}
  env.mpPlayers = {}
  _G.castRayStatic = function(origin, dir, len)
    if env.blockFrom and origin:distance(env.blockFrom) < 5 then return 1 end
    return env.blockAt or (len + 100)
  end
  _G.log = function() end
  local function ownMap()
    local own = {}
    if env.veh and env.objects[env.veh.id] == env.veh then own[env.veh.id] = { gameVehicleID = env.veh.id } end
    for id in pairs(env.gameTraffic) do own[id] = { gameVehicleID = id } end
    for id in pairs(env.ownCars or {}) do
      if env.objects[id] then own[id] = { gameVehicleID = id } end
    end
    return own
  end
  _G.MPVehicleGE = {
    getVehicles = function() return env.mpVehicles end,
    getPlayers = function() return env.mpPlayers end,
    isOwn = function(id) return ownMap()[id] ~= nil end,
    getVehicleByGameID = function(id) return { serverVehicleString = pid .. "-" .. tostring(id) } end,
    getOwnMap = ownMap,
  }
  _G.MPConfig = { getPlayerServerID = function() return pid end }
  _G.core_vehicles = {
    getModel = function() return { model = { Name = "Pickup", Brand = "Gavril", Type = "Car" }, configs = {} } end,
    replaceVehicle = function(model, opt) env.replaced[#env.replaced + 1] = { model = model, opt = opt }; return env.veh end,
    spawnNewVehicle = function(model, opt)
      env.nextId = env.nextId + 1
      local veh = fakeVehicle(env, env.nextId, opt and opt.pos)
      env.spawned[#env.spawned + 1] = { model = model, opt = opt, veh = veh }
      local autoEnter = opt and opt.autoEnterVehicle
      if autoEnter == nil then autoEnter = getPlayerVehicle(0) == nil end
      if autoEnter == true then be:enterVehicle(0, veh) end
      return veh
    end,
    getConfigList = function() return { configs = opts.configs or {
      { model_key = "pickup", key = "d15_4wd_A", Source = "BeamNG - Official", ["Config Type"] = "Factory", Name = "D15 4WD" },
      { model_key = "fullsize", key = "police", Source = "BeamNG - Official", ["Config Type"] = "Police", Name = "Police" },
    } } end,
  }
  env.actionGroups = {}
  _G.core_input_actionFilter = {
    getActionTemplates = function() return { competitive = { "toggleCamera", "dropCameraAtPlayer", "dropPlayerAtCamera" } } end,
    setGroup = function(group, list) env.actionGroups[group] = list end,
    addAction = function(_, group, blocked) env.actionFilter[group] = blocked end,
  }
  _G.core_input_bindings = { bindings = { { contents = { bindings = { { action = "reset_physics" } } } } } }
  local nodes = {
    a = { pos = v3(0, 60, 0), links = { b = true } },
    b = { pos = v3(0, 200, 0), links = { a = true } },
  }
  local link = { inNode = "a", outNode = "b", oneWay = false, gated = 0, len = 1 }
  local graph = { a = { b = link }, b = { a = link } }
  _G.map = {
    getMap = function() return { nodes = nodes } end,
    getGraphpath = function() return { graph = graph } end,
    findClosestRoad = function() return "a", "b" end,
  }
  _G.spawn = {
    safeTeleport = function(veh, pos) veh.pos = pos; env.teleported = (env.teleported or 0) + 1 end,
    teleportToLastRoad = function() end,
  }
  _G.createVehiclePaint = function(c) return c end
  env.liveConfig = { partsTree = { tree = true }, vars = { gear1 = 3.1 } }
  env.liveParts = { pickup_engine = "v8", pickup_paint_design = "stripes" }
  env.liveVars = nil
  local function vehicleData()
    local data = { model = "pickup", config = env.liveConfig }
    if env.liveVars then
      local variables = {}
      for name, v in pairs(env.liveVars) do variables[name] = { name = name, val = v.val, step = v.step, title = v.title } end
      data.vdata = { variables = variables }
    end
    return data
  end
  _G.core_vehicle_manager = { getPlayerVehicleData = vehicleData, getVehicleData = function(id) return id == env.veh.id and vehicleData() or nil end }
  env.edits = {}
  local function edit(name) return function() env.edits[#env.edits + 1] = name end end
  _G.core_vehicle_partmgmt = {
    partsTreeToPartsMap = function() return deepcopy(env.liveParts) end,
    setNewParts = edit("setNewParts"), setConfig = edit("setConfig"), setConfigOfVehicle = edit("setConfigOfVehicle"),
    setConfigPaints = edit("setConfigPaints"), setConfigVars = edit("setConfigVars"), setPartsConfig = edit("setPartsConfig"),
    setPartsTreeConfig = edit("setPartsTreeConfig"), resetConfig = edit("resetConfig"), reset = edit("reset"), loadLocal = edit("loadLocal"),
  }
  _G.core_vehicle_colors = { setVehicleColor = edit("setVehicleColor"), setVehiclePaint = edit("setVehiclePaint") }
  env.jbeamParts = opts.jbeamParts or { v8 = { information = { name = "4.5L V8" } }, v8_60 = { information = { name = "6.0L V8" } } }
  package.loaded["jbeam/io"] = {
    startLoading = function() return {} end,
    getAvailableSlotNameMap = function() return {} end,
    getPart = function(_, name) return env.jbeamParts[name] end,
    getCompatiblePartNamesForSlot = function() return {} end,
  }
  installExtensions(env)
  _G.FS = {
    fileExists = function(_, path)
      local layouts = opts.layouts
      if layouts and (path == layouts.name or path == layouts.other) then
        return layouts.userCopies[path] == true or layouts.archives[path] == true
      end
      return true
    end,
    removeFile = function(_, path)
      env.removedFiles[#env.removedFiles + 1] = path
      env.files[path] = nil
      if opts.layouts and (path == opts.layouts.name or path == opts.layouts.other) then
        opts.layouts.userCopies[path] = false
      end
      return 0
    end,
    getFileOriginInfo = function(_, path)
      if opts.layouts and opts.layouts.userCopies[path] then return {} end
      return { archivePath = (opts.origins or {})[path] }
    end,
  }
  env.files = deepcopy(opts.gameFiles or {})
  env.materials = {}
  _G.readFile = function(path) return env.files[path] end
  _G.writeFile = function(path, data)
    env.files[path] = data
    return true
  end
  if opts.wireCodec then
    _G.jsonEncode, _G.jsonDecode = opts.wireCodec.encode, opts.wireCodec.decode
  end
  env.wire = {}
  _G.TriggerServerEvent = function(ev, data)
    local sent = { ev = ev, data = data }
    env.wire[#env.wire + 1] = sent
    if opts.rawTransport or not clientControls[ev] then
      env.sent[#env.sent + 1] = sent
    end
  end
  installHandlers(env)
  if opts.rawTransport then env.fire = env.rawFire else installFixtureTransport(env) end
  function env.lastWire(ev)
    for i = #env.wire, 1, -1 do
      if env.wire[i].ev == ev then return env.wire[i].data end
    end
  end
  _G.getCurrentLevelIdentifier = function() return "west_coast_usa" end
  _G.ui_appLayouts = opts.layouts and opts.layouts.api or nil
  _G.freeroam_facilities, _G.freeroam_gasStations, _G.freeroam_bigMapMode = nil, nil, nil
  _G.core_groundMarkers = nil
  _G.resetGameplay = function() end

  function env.addObject(id, pos) return fakeVehicle(env, id, pos) end
  env.gameTraffic, env.trafficSpawns, env.trafficDeletes, env.pendingTraffic = {}, {}, 0, 0
  local function addTraffic(amount)
    for _ = 1, amount do
      env.nextId = env.nextId + 1
      fakeVehicle(env, env.nextId, v3(0, 50, 0))
      env.gameTraffic[env.nextId] = { isAi = true }
    end
  end
  function env.finishTraffic()
    addTraffic(env.pendingTraffic)
    env.pendingTraffic = 0
  end
  _G.gameplay_traffic = {
    spawnTraffic = function(amount, group)
      env.trafficSpawns[#env.trafficSpawns + 1] = { amount = amount, group = group }
      if env.deferTraffic then env.pendingTraffic = env.pendingTraffic + amount else addTraffic(amount) end
      return true
    end,
    deleteVehicles = function()
      env.trafficDeletes = env.trafficDeletes + 1
      for id in pairs(env.gameTraffic) do env.objects[id] = nil end
      env.gameTraffic = {}
    end,
    getTrafficData = function() return env.gameTraffic end,
    removeTraffic = function(id) env.gameTraffic[id] = nil end,
    setTrafficVars = function(v) env.trafficVars = v end,
  }
  _G.gameplay_traffic_trafficUtils = {
    createTrafficGroup = function(n)
      local group = {}
      for i = 1, n do
        group[i] = i % 2 == 1 and { model = "pickup", config = "d15_4wd_A" } or { model = "fullsize", config = "police" }
      end
      return group
    end,
  }
  env.sky = fakeEnvironment()
  local loadMaterials = loadJsonMaterialsFile
  _G.loadJsonMaterialsFile = function(path)
    env.materials[#env.materials + 1] = path
    loadMaterials(path)
  end
  env.entered = {}
  _G.be.enterVehicle = function(_, _, veh)
    env.player = veh
    env.entered[#env.entered + 1] = veh:getID()
  end
  function env.lastTrigger(name)
    for i = #env.triggers, 1, -1 do
      if env.triggers[i].name == name then return env.triggers[i].data, env.triggers[i].extra end
    end
  end
  function env.lastSent(ev)
    for i = #env.sent, 1, -1 do
      if env.sent[i].ev == ev then return env.sent[i].data end
    end
  end
  function env.hud() return env.lastTrigger("CnRHud") end
  env.layouts = opts.layouts
  function env.cars(n)
    env.ownCars = env.ownCars or {}
    local cars = {}
    for i = 1, n do
      env.nextId = env.nextId + 1
      local veh = fakeVehicle(env, env.nextId, v3(10 * i, 0, 0))
      env.ownCars[veh.id] = true
      env.mpVehicles[pid .. "-" .. veh.id] = { gameVehicleID = veh.id, isSpawned = true }
      cars[i] = veh
    end
    if cars[1] then env.mpPlayers[pid] = { name = "Me", activeVehicleID = pid .. "-" .. cars[1].id } end
    return cars
  end
  function env.drawMinimap() ui_apps_minimap_vehicles.drawOtherVehicles() end
  function env.pressReset(kind)
    if kind == "place" then _G.resetGameplay() else spawn.teleportToLastRoad() end
  end
  if opts.engineFakes then
    env.freeCamera = false
    _G.commands = {
      setFreeCamera = function() env.freeCamera = true end,
      setGameCamera = function() env.freeCamera = false end,
      isFreeCamera = function() return env.freeCamera end,
    }
    _G.freeroam_bigMapMode = { teleportToPoi = function() end }
    _G.core_groundMarkers = { setPath = function(path) env.route = path end }
    _G.ui_apps_minimap_vehicles = { drawOtherVehicles = function() end }
    if opts.layouts then
      opts.layouts.api.resetLayout = opts.layouts.api.resetLayout or function(name)
        local layouts = opts.layouts
        if name == layouts.name or name == layouts.other then
          layouts.userCopies[name] = false
          layouts.disk[name] = deepcopy(layouts.stock[name])
        end
        return name
      end
    end
    env.directories = {}
    function FS.findFiles(_, dir, pattern)
      local lua = "^" .. pattern:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*") .. "$"
      local found = {}
      for path in pairs(env.files) do
        local parent, name = path:match("^(.*)/([^/]+)$")
        if parent and parent .. "/" == dir and name:find(lua) then found[#found + 1] = path end
      end
      table.sort(found)
      return found
    end
    function FS.directoryCreate(_, dir) env.directories[#env.directories + 1] = dir end
    for _, key in ipairs({ "cloneCurrent", "spawnDefault", "removeCurrent" }) do
      core_vehicles[key] = function() end
    end
    core_vehicles.attachedCouplers, core_vehicles.vehsCouplerCache = {}, {}
    core_vehicles.vehsCouplerTags, core_vehicles.vehsCouplerOffset, core_vehicles.couplerTagsOptions = {}, {}, {}
    _G.gameplay_parking = { getParkedCarsData = function() return {} end }
  end
  if opts.beforeLoad then opts.beforeLoad(env) end
  extensions.load(opts.entry or "arcade")
  if env.attach then env.attach() end
  env.M = _G.copsAndRobbers
  env.manager = _G.arcade
  return env
end

local function copyNamespace(namespace, include)
  local values = {}
  for key, value in pairs(namespace) do
    if include(key) then values[key] = value end
  end
  return values
end

local function restoreNamespace(namespace, values, include)
  for key in pairs(namespace) do
    if include(key) and values[key] == nil then namespace[key] = nil end
  end
  for key, value in pairs(values) do namespace[key] = value end
end

function bootWireClient(opts)
  opts = opts or {}
  opts.rawTransport = true
  opts.wireCodec = { encode = serverBoot.encode, decode = decodeJson }
  local function all() return true end
  local function modules(name)
    return name == "arcade" or name == "copsAndRobbers" or name:match("^arcade/") or name:match("^copsAndRobbers/")
  end
  local clientGlobals, clientModules
  local function inClient(fn, ...)
    local previousGlobals = copyNamespace(_G, all)
    local previousModules = copyNamespace(package.loaded, modules)
    if clientGlobals then
      restoreNamespace(_G, clientGlobals, all)
      restoreNamespace(package.loaded, clientModules, modules)
    end
    local outcome = table.pack(xpcall(fn, debug.traceback, ...))
    clientGlobals = copyNamespace(_G, all)
    clientModules = copyNamespace(package.loaded, modules)
    restoreNamespace(_G, previousGlobals, all)
    restoreNamespace(package.loaded, previousModules, modules)
    if not outcome[1] then error(outcome[2], 0) end
    return table.unpack(outcome, 2, outcome.n)
  end
  local client = inClient(bootClient, opts)
  client.run = inClient
  return client
end
