dofile("tests/client_stubs.lua")

local function set(names)
  local result = {}
  for name in names:gmatch("%S+") do result[name] = true end
  return result
end

local function tokenize(source)
  local tokens, pos, line = {}, 1, 1
  while pos <= #source do
    local first = pos
    local two = source:sub(pos, pos + 1)
    local comment = two == "--"
    local start = comment and pos + 2 or pos
    local eq, body = source:match("^%[(=*)%[()", start)
    local char = source:sub(pos, pos)
    local value, literal
    if eq then
      local last, finish = source:find("]" .. eq .. "]", body, true)
      if not comment then literal = source:sub(body, last and last - 1 or #source) end
      pos = finish and finish + 1 or #source + 1
    elseif comment then
      pos = source:find("\n", start, true) or #source + 1
    elseif char == '"' or char == "'" then
      pos = pos + 1
      while pos <= #source and source:sub(pos, pos) ~= char do
        pos = pos + (source:sub(pos, pos) == "\\" and 2 or 1)
      end
      literal = source:sub(first + 1, pos - 1)
      pos = pos + 1
    else
      local space = source:match("^%s+()", pos)
      if space then
        pos = space
      else
        value = source:match("^[%a_][%w_]*", pos)
          or (two == "==" and two) or char
        pos = pos + #value
      end
    end
    if value or literal then tokens[#tokens + 1] = { value = value, literal = literal, line = line } end
    local _, breaks = source:sub(first, pos - 1):gsub("\n", "")
    line = line + breaks
  end
  return tokens
end

local serviceNames = set("world traffic tags locks spectate cars prefs lights apps placement game conditions clock resets")
local engineNames = set([[
  createObject registerObject MissionGroup delete queueLuaCommand queueAllObjectLua
  setClusterPosRelRot setFreeCamera setGameCamera core_input_actionFilter hideNametag
  drawOtherVehicles activeVehiclesIterator gameplay_traffic setDynDataFieldbyName
  ui_appLayouts saveLayout setCurrentLayout resetLayout core_groundMarkers
  writeFile jsonWriteFile directoryCreate
]])
local globalWrites = set("resetGameplay teleportToLastRoad teleportToPoi")
local qualified = {
  FS = set("removeFile"),
  spawn = set("safeTeleport"),
  be = set("enterVehicle"),
  extensions = set("hook"),
}

local resetHooks = { spawn = "teleportToLastRoad", freeroam_bigMapMode = "teleportToPoi" }

local function worldChanges(source)
  local tokens, errors = tokenize(source), {}
  local function value(i)
    return tokens[i] and tokens[i].value
  end
  for i, token in ipairs(tokens) do
    local name = token.value
    local before, receiver = value(i - 1), value(i - 2)
    local member = before == "." or before == ":"
    local service = member and (serviceNames[receiver]
      or (value(i - 3) == "." and value(i - 4) == "arcade"))
    local effect
    if engineNames[name] and not service then
      effect = name
    elseif member and qualified[receiver] and qualified[receiver][name] then
      effect = receiver .. "." .. name
    elseif member and receiver == "core_vehicles"
        and (name:match("^spawn") or name:match("^replace") or name:match("^clone") or name:match("^remove")) then
      effect = receiver .. "." .. name
    elseif member and resetHooks[receiver] == name and value(i + 1) == "=" then
      effect = receiver .. "." .. name
    elseif globalWrites[name] and value(i + 1) == "=" and (not member or receiver == "_G") then
      effect = name
    elseif token.literal then
      local key = token.literal
      if globalWrites[key] and (
          ((receiver == "_G" or resetHooks[receiver] == key)
            and before == "[" and value(i + 1) == "]" and value(i + 2) == "=")
          or (value(i - 4) == "rawset" and value(i - 3) == "(" and receiver == "_G" and before == ",")
        ) then
        effect = key
      elseif key:sub(1, 7) == "arcade/" then
        local j = i - 1
        while value(j) == "(" or value(j) == "," do j = j - 1 end
        if value(j) == "require" then effect = "require " .. key end
      elseif (key == "MissionGroup" and receiver == "findObject" and before == "(")
        or (key == "hideNametag" and receiver == "setField" and before == "(")
        or ((key == "setCurrentLayout" or key == "resetLayout" or key == "saveLayout")
          and value(i - 4) == "guihooks" and receiver == "trigger" and before == "(") then
        effect = key
      end
    end
    if effect then errors[#errors + 1] = token.line .. ": " .. effect end
  end
  return errors
end

local rejected = {
  "createObject('TSStatic')",
  "_G.createObject('TSStatic')",
  "object:registerObject('example')",
  "scenetree.MissionGroup:addObject(object)",
  "scenetree.findObject('MissionGroup'):addObject(object)",
  "object:delete()",
  "object.delete(object)",
  "car:queueLuaCommand(command)",
  "be:queueAllObjectLua(command)",
  "core_vehicles.spawnNewVehicle(model, options)",
  "core_vehicles.spawnDefault()",
  "pcall(core_vehicles.replaceVehicle, model, options)",
  "core_vehicles.cloneCurrent()",
  "core_vehicles.removeCurrent()",
  "spawn.safeTeleport(car, pos, rot)",
  "car:setClusterPosRelRot(-1, x, y, z, 0, 0, 0, 1)",
  "be:enterVehicle(0, car)",
  "setFreeCamera()",
  "commands.setGameCamera()",
  "core_input_actionFilter.setGroup(name, actions)",
  "resetGameplay = handler",
  "rawset(_G, \"resetGameplay\", handler)",
  "spawn.teleportToLastRoad = handler",
  "spawn['teleportToLastRoad'] = handler",
  "freeroam_bigMapMode['teleportToPoi'] = handler",
  "freeroam_bigMapMode.teleportToPoi = handler",
  "_G.teleportToLastRoad = handler",
  "_G['teleportToPoi'] = handler",
  "_G[ [=[teleportToPoi]=] ] = handler",
  "car:setField('hideNametag', 0, '1')",
  "car.hideNametag = true",
  "ui_miniMap.drawOtherVehicles = handler",
  "for car in activeVehiclesIterator() do end",
  "gameplay_traffic.activate(cars)",
  "car:setDynDataFieldbyName('name', 0, value)",
  "ui_appLayouts.getCurrentLayout()",
  "saveLayout()",
  "guihooks.trigger('setCurrentLayout', name)",
  "guihooks.trigger('resetLayout')",
  "core_groundMarkers.setPath(path)",
  "extensions -- comment\n .hook('onSomething')",
  "writeFile(path, contents)",
  "jsonWriteFile(path, data)",
  "FS:removeFile(path)",
  "FS.removeFile(FS, path)",
  "pcall(FS.removeFile, FS, path)",
  "FS:directoryCreate(path)",
  "require('arcade/world')",
  "pcall(require, [[arcade/world]])",
}

local allowed = {
  "world.createObject('TSStatic')",
  "world.writeFile(path, contents)",
  "arcade.cars.queue(car, command)",
  "arcade.cars.delete(id)",
  "extensions.load('freeroam_facilities'); extensions.load('freeroam_gasStations')",
  "obj:setField('position', 0, pos); obj:setPosition(pos); obj:play()",
  "obj:setVolumePitchCT(volume, pitch); obj:setScale(scale)",
  "debugDrawer:drawLine(a, b, color); loadJsonMaterialsFile(path)",
  "guihooks.trigger('cnr_hud', data); TriggerServerEvent('cnr_ready', '')",
  "getObjectByID(id); getPlayerVehicle(0); MPVehicleGE.isOwn(id)",
  "castRayStatic(pos, dir, len); map.getMap(); core_camera.getPosition()",
  "pcall(core_vehicles.getModel, model); core_vehicles.getConfigList(true)",
  "scenetree.findObject(name); jsonReadFile(path)",
  "local original = resetGameplay; local previous = _G['teleportToPoi']",
  "local source = [=[delete(); writeFile(path, data)]=]",
  "local source = 'extensions.hook(\"onSomething\")'; -- createObject('TSStatic')",
  "--[=[\nrawset(_G, 'resetGameplay', handler)\n]=]\nworld.createObject('TSStatic')",
}

for _, source in ipairs(rejected) do
  test("rejects " .. source, function()
    assertEq(#worldChanges(source), 1)
  end)
end

for _, source in ipairs(allowed) do
  test("permits " .. source, function()
    assertEq(#worldChanges(source), 0)
  end)
end

test("the attached game omits transitional hooks", function()
  local registered
  bootClient({ beforeLoad = function()
    local game = require("arcade/game")
    local attach = game.attach
    game.attach = function(hooks)
      registered = hooks
      attach(hooks)
    end
  end })
  assert(type(registered) == "table", "game never attached")
  for _, name in ipairs({
    "vehicleModes", "vehicleSpawned", "vehicleReplaced", "vehicleResetted",
    "vehicleCycled", "scheduleCleanup", "cancelCleanup",
  }) do
    assertEq(registered[name], nil, name)
  end
end)

test("the game makes world changes through services", function()
  local game = "client/lua/ge/extensions/copsAndRobbers"
  local files = assert(io.popen("find " .. game .. " -type f -name '*.lua'"))
  local paths = { game .. ".lua" }
  for path in files:lines() do paths[#paths + 1] = path end
  assert(files:close())
  assert(#paths > 1, "no game modules found")
  table.sort(paths)
  local errors = {}
  for _, path in ipairs(paths) do
    local file = assert(io.open(path))
    local effects = worldChanges(file:read("*a"))
    file:close()
    for _, effect in ipairs(effects) do errors[#errors + 1] = path .. ":" .. effect end
  end
  assert(#errors == 0, "\n" .. table.concat(errors, "\n"))
end)
