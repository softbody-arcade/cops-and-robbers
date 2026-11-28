local function v3(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end

local function model(static, sliding, roughness, depth)
  local cdata = {
    staticFrictionCoefficient = static, slidingFrictionCoefficient = sliding,
    roughnessCoefficient = roughness, defaultDepth = depth or 0,
    hydrodynamicFriction = 0.1 + roughness / 10, stribeckVelocity = 4 + roughness,
    strength = 1 + roughness, fluidDensity = 100 * roughness, flowConsistencyIndex = 10 * roughness,
    flowBehaviorIndex = 1 - roughness / 2, dragAnisotropy = roughness / 4, shearStrength = 1000 * roughness,
  }
  return { cdata = cdata }
end

local function alias(parent, name)
  return { cdata = parent.cdata, isAlias = true, parent = name }
end

local TIMES = { sunrise = 0.775, morning = 0.825, noon = 0, afternoon = 0.175, sunset = 0.245, night = 0.5 }

local function installScene(fake)
  local byId, missionObjects = {}, {}
  local storage = setmetatable({}, { __mode = "k" })
  local getter = { getID = true, getName = true, getPosition = true, getField = true }
  fake.nextObjectId, fake.deadTouches = 1, 0
  fake.onEffect = function() end
  fake.peekName = function(obj)
    local data = storage[obj]
    return data and data.name
  end

  _G.createObject = function(class)
    local data = { class = class, fields = {}, writes = {} }
    local id, registeredName, deleted = 0, nil, false
    local obj = setmetatable({}, {
      __index = function(_, key)
        local value = data[key]
        if type(value) ~= "function" then return value end
        return function(self, ...)
          if deleted then fake.deadTouches = fake.deadTouches + 1; return end
          if not getter[key] then fake.onEffect("call", self, key, ...) end
          return value(self, ...)
        end
      end,
      __newindex = function(self, key, value)
        if deleted then fake.deadTouches = fake.deadTouches + 1; return end
        fake.onEffect("field", self, key, value)
        rawset(data, key, value)
      end,
    })
    storage[obj] = data
    function data:getID() return id end
    function data:getName() return data.name end
    function data:getPosition() return data.pos end
    function data:getField(name)
      if name == "numDrops" and data.numDrops then return tostring(data.numDrops) end
      return data.fields[name]
    end
    function data:setField(name, _, value)
      data.fields[name] = value
      data.writes[#data.writes + 1] = name
    end
    function data:postApply() data.writes[#data.writes + 1] = "postApply" end
    function data:play()
      rawset(data, "playing", true)
      fake.played[#fake.played + 1] = obj
    end
    function data:stop() rawset(data, "playing", false) end
    function data:setVolumePitchCT(v) rawset(data, "volume", v) end
    function data:setTransform() end
    function data:setPosition(p) rawset(data, "pos", v3(p.x, p.y, p.z)) end
    function data:setPosRot(x, y, z, qx, qy, qz, qw)
      rawset(data, "pos", v3(x, y, z))
      data.rot = { x = qx, y = qy, z = qz, w = qw }
      data.moves = (data.moves or 0) + 1
    end
    function data:setScale(v) data.scale = v3(v.x, v.y, v.z) end
    function data:registerObject(name)
      if id == 0 then
        id = fake.nextObjectId
        fake.nextObjectId = id + 1
        byId[id] = obj
      end
      if fake.objects[registeredName] == obj then fake.objects[registeredName] = nil end
      registeredName = name
      rawset(data, "name", name)
      if name then fake.objects[name] = obj end
    end
    function data:delete()
      deleted = true
      byId[id] = nil
      if registeredName then
        if fake.objects[registeredName] == obj then fake.objects[registeredName] = nil end
        fake.deleted[#fake.deleted + 1] = registeredName
      end
      if data.inMission then
        for i, member in ipairs(missionObjects) do
          if member == obj then table.remove(missionObjects, i); break end
        end
        rawset(data, "inMission", false)
      end
    end
    return obj
  end
  _G.Sim = { upcast = function(obj) return obj end }
  _G.MatrixF = function() return {} end
  local group = {}
  function group:addObject(obj)
    local data = storage[obj]
    if data.inMission then return end
    rawset(data, "inMission", true)
    missionObjects[#missionObjects + 1] = obj
  end
  function group:deleteAllObjects()
    local members = missionObjects
    missionObjects = {}
    for _, obj in ipairs(members) do obj:delete() end
  end
  _G.scenetree = {
    findObject = function(name) return fake.objects[name] end,
    findObjectById = function(id) return byId[id] end,
    MissionGroup = group,
  }
  function fake.endMission(hooks)
    for _, hook in ipairs(hooks) do hook() end
    group:deleteAllObjects()
  end
end

local function installThunderFakes(fake)
  fake.runtime, fake.triangles = 0, 0
  _G.Engine = { Platform = { getRuntime = function() return fake.runtime end } }
  _G.loadJsonMaterialsFile = function(path)
    if path == "/art/shapes/cnrLightning/main.materials.json" then fake.objects.cnrLightningBoltRod = {} end
  end
  _G.color = _G.color or function() return 0 end
  _G.debugDrawer = {
    drawTriSolid = function() fake.triangles = fake.triangles + 1 end,
    drawSphere = function() end,
  }
  package.loaded["utils/debugDraw"] = package.loaded["utils/debugDraw"] or {
    drawTriSolid = function(...) debugDrawer:drawTriSolid(...) end,
    Sphere = function(...) debugDrawer:drawSphere(...) end,
  }
end

function fakeEnvironment(opts)
  opts = opts or {}
  _G.vec3 = _G.vec3 or v3
  _G.log = _G.log or function() end
  local fake = {
    locked = opts.locked or false,
    setStates = {}, profiles = {}, modelSets = {}, queued = {}, groundWinds = {},
    objects = {}, deleted = {}, played = {}, lerps = {}, resets = 0, resetAt = {},
  }
  fake.state = {
    time = 0.1, play = true, dayLength = 1800, cloudCover = 0.3, fogDensity = 1,
    windSpeed = 1, groundWind = v3(0, 0, 0), temperatureCurveOverrideC = false,
    latitude = 37.77, year = 2025, month = 6, day = 20,
  }
  fake.init = {}
  for k, v in pairs(fake.state) do fake.init[k] = v end

  local models = {}
  models.ASPHALT = model(0.98, 0.70, 0)
  models.CONCRETE = alias(models.ASPHALT, "ASPHALT")
  models.ASPHALT_SMOOTH = alias(models.ASPHALT, "ASPHALT")
  models.ASPHALT_WET = model(0.92, 0.55, 0.2)
  models.RUMBLE_STRIP = model(0.98, 0.70, 0.5)
  models.GRAVEL = model(0.69, 0.74, 0.44)
  models.GRAVEL_WET = model(0.62, 0.60, 0.38)
  models.DIRT = model(0.70, 0.73, 0.42)
  models.DIRT_GRASS = alias(models.DIRT, "DIRT")
  models.MUD = model(0.55, 0.55, 0.5, 0.15)
  models.GRASS = model(0.61, 0.65, 0.43)
  models.SNOW = model(0.65, 0.40, 0.3)
  models.SAND = model(0.6, 0.6, 0.5)
  fake.models = models

  local env = { groundModels = models, timeOfDayKeyToTime = TIMES }
  function env.getState()
    local copy = {}
    for k, v in pairs(fake.state) do copy[k] = v end
    return copy
  end
  function env.getInitState() return fake.init end
  function env.setState(s, seconds)
    if s == nil then
      fake.resets = fake.resets + 1
      fake.resetAt[fake.resets] = #fake.setStates
      return
    end
    if fake.locked then return end
    fake.lerps[#fake.setStates + 1] = seconds
    local copy = {}
    for k, v in pairs(s) do copy[k] = v end
    if s.groundWind then
      fake.state.groundWind.x, fake.state.groundWind.y, fake.state.groundWind.z = s.groundWind.x, s.groundWind.y, s.groundWind.z
    end
    for k, v in pairs(s) do
      if k ~= "groundWind" then fake.state[k] = v end
    end
    fake.setStates[#fake.setStates + 1] = copy
  end
  function env.enableChanges(b) fake.locked = not b end
  function env.canChange() return not fake.locked end
  function env.getSolarTimeOfDayValue(key, state)
    fake.solarState = state
    return TIMES[key]
  end
  function env.setTemperatureProfile(p)
    if fake.locked then return end
    fake.profiles[#fake.profiles + 1] = p
  end
  function env.getLightState() return { isNight = fake.state.time > 0.25 and fake.state.time < 0.75 } end
  _G.core_environment = env

  fake.init.groundWind = fake.state.groundWind

  _G.be = {
    setGroundModel = function(_, name, cdata)
      fake.modelSets[#fake.modelSets + 1] = {
        name = name, static = cdata.staticFrictionCoefficient, sliding = cdata.slidingFrictionCoefficient,
      }
    end,
    queueAllObjectLua = function(_, cmd) fake.queued[#fake.queued + 1] = cmd end,
    setGroundWind = function(_, v) fake.groundWinds[#fake.groundWinds + 1] = v end,
  }

  installScene(fake)
  installThunderFakes(fake)
  return fake
end
