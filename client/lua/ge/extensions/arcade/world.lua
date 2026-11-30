local M = {}
local objects, unresolved, vehicles, files = {}, {}, {}, {}
local pendingNames = {}

local function deleteObject(obj)
  return pcall(function() obj:delete() end)
end

local function findByName(name)
  return pcall(function() return scenetree.findObject(name) end)
end

local function findById(id)
  return pcall(function() return scenetree.findObjectById(id) end)
end

local function lookupUnresolved(entry)
  if not entry.name then return true, nil end
  return findByName(entry.name)
end

local function same(a, b)
  local ok, equal = pcall(function() return a == b end)
  return not ok or equal
end

local function isUnresolvedObject(entry, obj)
  return same(obj, entry.obj) or (obj ~= nil and same(obj, entry.registered))
end

local function removeUnresolved(entry)
  if entry.deleted then
    local checked, obj = lookupUnresolved(entry)
    if not checked then return false, nil, obj end
    if not isUnresolvedObject(entry, obj) then
      unresolved[entry.obj] = nil
      return true, obj
    end
  end

  local deleted, deleteErr = deleteObject(entry.obj)
  entry.deleted = deleted
  local checked, obj = lookupUnresolved(entry)
  local gone = entry.deleted and checked and not isUnresolvedObject(entry, obj)
  unresolved[entry.obj] = not gone and entry or nil
  if not checked then return false, nil, obj end
  if not deleted then return false, nil, deleteErr end
  return gone, obj
end

local function removeRecorded(id, entry)
  local checked, obj = findById(id)
  if checked and not same(obj, entry.obj) then
    objects[id] = nil
    return true
  end
  local deleted, deleteErr
  if checked then
    deleted, deleteErr = deleteObject(entry.obj)
    checked, obj = findById(id)
    if deleted and checked and not same(obj, entry.obj) then
      objects[id] = nil
      return true
    end
  end
  entry.pending = true
  if not checked then return false, obj end
  return false, deleteErr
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

  removeUnresolved({ obj = original, registered = obj, name = name, class = class })
  return nil, err
end

function M.warmObject(class, name, setup)
  local ok, obj = pcall(createObject, class)
  if not ok or not obj then return end
  pcall(register, obj, name, setup)
  removeUnresolved({ obj = obj, name = name, class = class })
end

local function removeNamed(name)
  for id, entry in pairs(objects) do
    if entry.name == name then
      local gone, err = removeRecorded(id, entry)
      if not gone then return false, err end
    end
  end
  for _, entry in pairs(unresolved) do
    if entry.name == name then
      local gone, _, err = removeUnresolved(entry)
      if not gone then return false, err end
    end
  end

  local checked, obj = findByName(name)
  if not checked then
    pendingNames[name] = true
    return false, obj
  end
  pendingNames[name] = nil
  if not obj then return true end
  local gone, remaining, err = removeUnresolved({ obj = obj, name = name })
  if gone and remaining then pendingNames[name] = true end
  return gone and not remaining, err
end

function M.removeObject(handleOrName)
  if type(handleOrName) == "string" then return removeNamed(handleOrName) end
  if not handleOrName then return true end

  local pending = unresolved[handleOrName]
  if pending then
    local gone, _, err = removeUnresolved(pending)
    return gone, err
  end
  for id, entry in pairs(objects) do
    if entry.obj == handleOrName then return removeRecorded(id, entry) end
  end

  local ok, id = pcall(function() return handleOrName:getID() end)
  if ok and id == nil then return true end
  if ok and id ~= 0 then
    local recorded = objects[id]
    if recorded then
      local checked, obj = findById(id)
      if not checked then return false, obj end
      if obj ~= handleOrName then return true end
    end
    local entry = { obj = handleOrName }
    local gone, err = removeRecorded(id, entry)
    if not gone then objects[id] = entry end
    return gone, err
  end
  local named, name = pcall(function() return handleOrName:getName() end)
  local gone, _, err = removeUnresolved({ obj = handleOrName, name = named and name or nil })
  return gone, err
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
  local folder = files[dir]
  if not folder then
    folder = { patterns = {}, provisional = {} }
    files[dir] = folder
  end
  local entry = folder.patterns[pattern]
  if not entry then
    entry = { globs = {} }
    folder.patterns[pattern] = entry
  end
  entry.globs[glob] = true
  return folder, entry
end

local function keepCurrent(folder, entry, pattern, keep)
  entry.keep = keep
  for name in pairs(folder.provisional) do
    if name:find(pattern) then folder.provisional[name] = nil end
  end
end

local function isKept(folder, name)
  if folder.provisional[name] then return true end
  for _, entry in pairs(folder.patterns) do
    if entry.keep == name then return true end
  end
  return false
end

local function sweep(dir, glob, pattern, folder)
  if not (FS and FS.findFiles and FS.removeFile) then return end
  for _, path in ipairs(FS:findFiles(dir .. "/", glob, 0, true, false) or {}) do
    local parent, name = path:match("^(.*)/([^/]+)$")
    if parent == dir and not path:find("\\", 1, true) and name:find(pattern) and not isKept(folder, name) then
      FS:removeFile(path)
    end
  end
end

function M.writeFile(path, text, opts)
  opts = opts or {}
  local dir, name = path:match("^(.*)/([^/]+)$")
  if not dir or path:find("\\", 1, true) or (opts.dir ~= nil and opts.dir ~= dir) or (opts.mkdir ~= nil and opts.mkdir ~= dir) then
    return false
  end
  if opts.pattern ~= nil then
    local valid, matches = pcall(string.find, name, opts.pattern)
    if not valid or not matches then return false end
  end

  if not writeFile then return false end
  if opts.mkdir and FS and FS.directoryCreate then pcall(FS.directoryCreate, FS, opts.mkdir) end
  local ok, written = pcall(writeFile, path, text)
  if not ok or not written then return false end

  local pattern = opts.pattern or "^" .. name:gsub("(%W)", "%%%1") .. "$"
  local folder, entry = fileEntry(dir, pattern, opts.pattern and "*" or name)
  if opts.pattern then
    if opts.keep then keepCurrent(folder, entry, pattern, name) end
  else
    folder.provisional[name] = opts.keep or nil
  end
  return true
end

function M.sweepFiles(dir, glob, pattern, keep)
  local folder, entry = fileEntry(dir, pattern, glob)
  if keep then keepCurrent(folder, entry, pattern, keep) end
  pcall(sweep, dir, glob, pattern, folder)
end

function M.leave()
  for id, entry in pairs(objects) do removeRecorded(id, entry) end
  for _, entry in pairs(unresolved) do removeUnresolved(entry) end
  for name in pairs(pendingNames) do removeNamed(name) end
  for id, entry in pairs(vehicles) do
    undoVehicle(id, entry)
    vehicles[id] = nil
  end
  for dir, folder in pairs(files) do
    for pattern, entry in pairs(folder.patterns) do
      for glob in pairs(entry.globs) do pcall(sweep, dir, glob, pattern, folder) end
    end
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
  for name in pairs(pendingNames) do names[#names + 1] = name end
  table.sort(names)
  return names
end

return M
