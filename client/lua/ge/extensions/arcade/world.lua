local M = {}
local objects, unresolved, vehicles, files = {}, {}, {}, {}
local keptFiles = {}

local function deleteObject(obj)
  return pcall(function() obj:delete() end)
end

local function removeUnresolved(entry)
  local deleted = deleteObject(entry.obj)
  local found, obj = pcall(scenetree.findObject, entry.name)
  local gone = deleted and found and not obj
  unresolved[entry.obj] = not gone and entry or nil
  return gone
end

local function removeRecorded(id, entry)
  local checked, obj = pcall(scenetree.findObjectById, id)
  if checked and not obj then
    objects[id] = nil
    return true
  end
  local deleted = deleteObject(entry.obj)
  checked, obj = pcall(scenetree.findObjectById, id)
  local gone = deleted and checked and not obj
  if gone then objects[id] = nil end
  entry.pending = not gone
  return gone
end

local function register(obj, name, setup)
  setup(obj)
  obj.canSave = false
  obj:registerObject(name)
end

function M.createObject(class, name, setup, opts)
  opts = opts or {}
  local allocated, original = pcall(createObject, class)
  if not allocated then return nil, original end
  if not original then return nil, "no " .. class end

  local obj = original
  local ok, err = pcall(function()
    if opts.upcast and Sim and Sim.upcast then obj = Sim.upcast(obj) end
    register(obj, name, setup)
  end)
  if ok then
    ok, err = pcall(function()
      if not scenetree.findObject(name) then
        error(opts.checkMessage or "object did not register", 0)
      end
      scenetree.MissionGroup:addObject(obj)
      objects[obj:getID()] = { obj = obj, name = name, class = class }
    end)
  end
  if ok then return obj end

  removeUnresolved({ obj = original, name = name, class = class })
  return nil, err
end

function M.warmObject(class, name, setup)
  local ok, obj = pcall(createObject, class)
  if not ok or not obj then return end
  pcall(register, obj, name, setup)
  removeUnresolved({ obj = obj, name = name, class = class })
end

function M.removeObject(handleOrName)
  local byName = type(handleOrName) == "string"
  local field = byName and "name" or "obj"
  for id, entry in pairs(objects) do
    if entry[field] == handleOrName then return removeRecorded(id, entry) end
  end
  for _, entry in pairs(unresolved) do
    if entry[field] == handleOrName then return removeUnresolved(entry) end
  end

  if byName then
    local ok, obj = pcall(scenetree.findObject, handleOrName)
    if not ok then return false end
    if not obj then return true end
    return removeUnresolved({ obj = obj, name = handleOrName })
  end
  if not handleOrName then return true end
  local ok, id = pcall(function() return handleOrName:getID() end)
  if ok and id == nil then return true end
  if ok and id ~= 0 then
    local entry = { obj = handleOrName }
    if removeRecorded(id, entry) then return true end
    objects[id] = entry
    return false
  end
  local named, name = pcall(function() return handleOrName:getName() end)
  return removeUnresolved({ obj = handleOrName, name = named and name or nil })
end

function M.setVehicle(car, key, command, undo)
  local id = car:getID()
  car:queueLuaCommand(command)
  local entry = vehicles[id]
  if not entry or entry.car ~= car then
    entry = { car = car, undo = {} }
    vehicles[id] = entry
  end
  entry.undo[key] = undo
end

local function dropVehicleKey(id, entry, key)
  entry.undo[key] = nil
  if next(entry.undo) == nil then vehicles[id] = nil end
end

function M.clearVehicle(car, key, final)
  car:queueLuaCommand(final)
  local id = car:getID()
  local entry = vehicles[id]
  if entry and entry.car == car then dropVehicleKey(id, entry, key) end
end

local function undoVehicle(id, entry, key)
  local ok, car = pcall(getObjectByID, id)
  if not ok or car ~= entry.car then return end
  if key then
    pcall(function() car:queueLuaCommand(entry.undo[key]) end)
  else
    for _, undo in pairs(entry.undo) do
      pcall(function() car:queueLuaCommand(undo) end)
    end
  end
end

function M.undoVehicles(key)
  for id, entry in pairs(vehicles) do
    if entry.undo[key] then
      undoVehicle(id, entry, key)
      dropVehicleKey(id, entry, key)
    end
  end
end

function M.forgetVehicles(key)
  for id, entry in pairs(vehicles) do dropVehicleKey(id, entry, key) end
end

function M.vehicleGone(id)
  vehicles[id] = nil
end

local function fileEntry(dir, pattern, glob)
  files[dir] = files[dir] or {}
  local entry = files[dir][pattern]
  if not entry then
    entry = { glob = glob }
    files[dir][pattern] = entry
  end
  return entry
end

local function sweep(dir, pattern, entry)
  if not (FS and FS.findFiles and FS.removeFile) then return end
  local kept = keptFiles[dir]
  for _, path in ipairs(FS:findFiles(dir .. "/", entry.glob, 0, true, false) or {}) do
    local parent, name = path:match("^(.*)/([^/]+)$")
    if parent == dir and name ~= entry.keep and not (kept and kept[name]) and name:find(pattern) then
      FS:removeFile(path)
    end
  end
end

function M.writeFile(path, text, opts)
  opts = opts or {}
  if not writeFile then return false end
  if opts.mkdir and FS and FS.directoryCreate then pcall(FS.directoryCreate, FS, opts.mkdir) end
  local ok, written = pcall(writeFile, path, text)
  if not ok or not written then return false end
  local parent, name = path:match("^(.*)/([^/]+)$")
  if parent then
    local pattern = opts.pattern or "^" .. name:gsub("(%W)", "%%%1") .. "$"
    local dir = opts.dir or parent
    fileEntry(dir, pattern, opts.pattern and "*" or name)
    keptFiles[dir] = keptFiles[dir] or {}
    keptFiles[dir][name] = opts.keep or nil
  end
  return true
end

function M.sweepFiles(dir, glob, pattern, keep)
  local entry = fileEntry(dir, pattern, glob)
  entry.glob = glob
  entry.keep = keep
  pcall(sweep, dir, pattern, entry)
end

function M.leave()
  for id, entry in pairs(objects) do removeRecorded(id, entry) end
  for _, entry in pairs(unresolved) do removeUnresolved(entry) end
  for id, entry in pairs(vehicles) do
    undoVehicle(id, entry)
    vehicles[id] = nil
  end
  for dir, patterns in pairs(files) do
    for pattern, entry in pairs(patterns) do pcall(sweep, dir, pattern, entry) end
  end
end

M.reset = M.leave

function M.pending()
  local names = {}
  for _, entry in pairs(objects) do
    if entry.pending then names[#names + 1] = entry.name or entry.class or "scene object" end
  end
  for _, entry in pairs(unresolved) do
    names[#names + 1] = entry.name or entry.class or "scene object"
  end
  table.sort(names)
  return names
end

return M
