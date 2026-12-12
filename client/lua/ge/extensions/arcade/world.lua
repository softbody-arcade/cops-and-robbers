local M = {}
local objects, unresolved, vehicles, files = {}, {}, {}, {}
local pendingNames = {}
local retired = false
local RETIRED = "world service is unloaded"

local function deleteObject(obj)
  return pcall(function() obj:delete() end)
end

local function findByName(name)
  return pcall(function() return scenetree.findObject(name) end)
end

local function objectId(obj)
  return pcall(function() return obj:getID() end)
end

local function matchesEntry(entry, obj)
  return obj ~= nil and (obj == entry.obj or obj == entry.registered)
end

local function findOwned(entry, checkName)
  local named
  if checkName and entry.name then
    named = scenetree.findObject(entry.name)
    if matchesEntry(entry, named) then return true, named end
  end
  return entry.id ~= nil and matchesEntry(entry, scenetree.findObjectById(entry.id)), named
end

local function removeUnresolved(entry)
  if unresolved[entry.obj] and (entry.deleteReturned or entry.id) then
    local checked, alive, named = pcall(findOwned, entry, true)
    if not checked then return false, nil, alive end
    if not alive then
      unresolved[entry.obj] = nil
      return true, named
    end
  end

  if not entry.id then
    local ok, id = objectId(entry.obj)
    if (not ok or not id or id == 0) and entry.registered and not rawequal(entry.registered, entry.obj) then
      ok, id = objectId(entry.registered)
    end
    if ok and id ~= 0 then entry.id = id end
  end
  local deleted, deleteErr = deleteObject(entry.obj)
  entry.deleteReturned = deleted
  local checked, alive, named = pcall(findOwned, entry, true)
  local gone = deleted and checked and not alive
  unresolved[entry.obj] = not gone and entry or nil
  if not checked then return false, nil, alive end
  if not deleted then return false, nil, deleteErr end
  return gone, named
end

local function removeRecorded(entry)
  local checked, alive = pcall(findOwned, entry)
  local deleted, deleteErr = true, nil
  if checked and alive then
    deleted, deleteErr = deleteObject(entry.obj)
    checked, alive = pcall(findOwned, entry)
  end
  if deleted and checked and not alive then
    objects[entry.obj] = nil
    return true
  end
  entry.pending = true
  objects[entry.obj] = entry
  if not checked then return false, alive end
  return false, deleteErr
end

local function register(obj, name, setup)
  setup(obj)
  obj.canSave = false
  obj:registerObject(name)
end

function M.createObject(class, name, setup, opts)
  opts = opts or {}
  if retired then return nil, RETIRED end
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
      local id = assert(obj:getID(), "missing object id")
      objects[obj] = { obj = obj, id = id, name = name, class = class }
    end)
  end
  if ok then return obj end

  removeUnresolved({ obj = original, registered = obj, name = name, class = class })
  return nil, err
end

function M.warmObject(class, name, setup)
  if retired then return end
  local ok, obj = pcall(createObject, class)
  if not ok or not obj then return end
  pcall(register, obj, name, setup)
  if not removeUnresolved({ obj = obj, name = name, class = class }) then return obj end
end

local function removeNamed(name)
  for _, entry in pairs(objects) do
    if entry.name == name then
      local gone, err = removeRecorded(entry)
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

local function entryForHandle(registry, handle)
  if registry[handle] then return registry[handle] end
  for _, entry in pairs(registry) do
    local compared, matches = pcall(matchesEntry, entry, handle)
    if compared and matches then return entry end
  end
end

function M.removeObject(handleOrName)
  if type(handleOrName) == "string" then return removeNamed(handleOrName) end
  if not handleOrName then return true end

  local pending = entryForHandle(unresolved, handleOrName)
  if pending then
    local gone, _, err = removeUnresolved(pending)
    return gone, err
  end
  local recorded = entryForHandle(objects, handleOrName)
  if recorded then return removeRecorded(recorded) end

  local ok, id = objectId(handleOrName)
  if ok and id == nil then return true end
  if ok and id ~= 0 then
    return removeRecorded({ obj = handleOrName, id = id })
  end
  local named, name = pcall(function() return handleOrName:getName() end)
  local gone, _, err = removeUnresolved({ obj = handleOrName, name = named and name or nil })
  return gone, err
end

function M.setVehicle(car, key, command, undo)
  if retired then return end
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
    folder = { patterns = {}, provisional = {}, revision = 0 }
    files[dir] = folder
  end
  local globs = folder.patterns[pattern]
  if not globs then
    globs = {}
    folder.patterns[pattern] = globs
  end
  local entry = globs[glob]
  if not entry then
    entry = {}
    globs[glob] = entry
  end
  return folder, entry
end

local function nextRevision(folder)
  folder.revision = folder.revision + 1
  return folder.revision
end

local function isKept(folder, name)
  if folder.provisional[name] then return true end
  for _, globs in pairs(folder.patterns) do
    for _, entry in pairs(globs) do
      if entry.keep == name then return true end
    end
  end
  return false
end

local function sweep(dir, glob, pattern, folder)
  if not (FS and FS.findFiles and FS.removeFile) then return end
  local entry = folder.patterns[pattern][glob]
  for _, path in ipairs(FS:findFiles(dir .. "/", glob, 0, true, false) or {}) do
    local parent, name = path:match("^(.*)/([^/]+)$")
    if parent == dir and not path:find("\\", 1, true) and name:find(pattern) then
      local provisional = folder.provisional[name]
      if provisional and entry.revision and provisional < entry.revision then
        folder.provisional[name] = nil
      end
      if not isKept(folder, name) then FS:removeFile(path) end
    end
  end
end

function M.writeFile(path, text, opts)
  opts = opts or {}
  if retired then return false end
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
    if opts.keep then entry.keep, entry.revision = name, nextRevision(folder) end
  else
    folder.provisional[name] = opts.keep and nextRevision(folder) or nil
  end
  return true
end

function M.sweepFiles(dir, glob, pattern, keep)
  local folder, entry = fileEntry(dir, pattern, glob)
  if keep then entry.keep, entry.revision = keep, nextRevision(folder) end
  pcall(sweep, dir, glob, pattern, folder)
end

function M.recoverRound()
  for _, entry in pairs(objects) do removeRecorded(entry) end
  for _, entry in pairs(unresolved) do removeUnresolved(entry) end
  for name in pairs(pendingNames) do removeNamed(name) end
  for id, entry in pairs(vehicles) do
    undoVehicle(id, entry)
    vehicles[id] = nil
  end
end

function M.leave()
  M.recoverRound()
  for dir, folder in pairs(files) do
    for pattern, globs in pairs(folder.patterns) do
      for glob in pairs(globs) do pcall(sweep, dir, glob, pattern, folder) end
    end
  end
end

M.reset = M.leave

function M.retire()
  retired = true
end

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
