local store = {}
local backupSuffix = ".saving-backup"

function store.read(path)
  local f, err, code = io.open(path, "rb")
  if not f then return nil, err, code end
  local s, readErr = f:read("*a")
  local closed, closeErr = f:close()
  if not s then return nil, readErr end
  if not closed then return nil, closeErr end
  return s
end

local function writeAndClose(f, bytes)
  local written, writeErr = f:write(bytes)
  local closed, closeErr = f:close()
  if not written then return nil, writeErr end
  if not closed then return nil, closeErr end
  return true
end

local function writeBytes(path, bytes)
  local f, err = io.open(path, "wb")
  if not f then return nil, err end
  return writeAndClose(f, bytes)
end

function store.copy(src, dst)
  if src == dst then return nil, "source and destination are the same" end
  local bytes, readErr = store.read(src)
  if not bytes then return nil, readErr end
  if FS.Exists(dst) then return nil, "destination exists" end
  local tmp = dst .. ".tmp"
  local f, openErr = io.open(tmp, "wb")
  if not f then return nil, openErr end
  local written, err = writeAndClose(f, bytes)
  if not written then
    os.remove(tmp)
    return nil, err
  end
  if FS.Exists(dst) then
    os.remove(tmp)
    return nil, "destination exists"
  end
  local moved, moveErr = FS.Rename(tmp, dst)
  if not moved then
    os.remove(tmp)
    return nil, moveErr or "rename failed"
  end
  return true
end

function store.write(path, content)
  local tmp, backup = path .. ".tmp", path .. backupSuffix
  local function failed(err)
    os.remove(tmp)
    return nil, err
  end
  local written, err = writeBytes(tmp, content)
  if not written then return failed(err) end

  local original, readErr, code = store.read(path)
  if not original and code ~= 2 then return failed(readErr) end
  if original then
    local copied, copyErr = writeBytes(backup, original)
    if not copied then
      os.remove(backup)
      return failed(copyErr)
    end
  else
    local previous, backupErr, backupCode = io.open(backup, "rb")
    if previous then
      previous:close()
      return failed("recovery file exists: " .. backup)
    end
    if backupCode ~= 2 then return failed(backupErr) end
  end

  local removed, removeErr = FS.Remove(path)
  if original and (removed == false or (removed == nil and removeErr ~= nil)) then
    os.remove(backup)
    return failed(removeErr or "remove failed")
  end
  local moved, moveErr = FS.Rename(tmp, path)
  if not moved then
    if original then
      local restored, restoreErr = os.rename(backup, path)
      if not restored then
        return failed(string.format("%s; restore failed (%s), original kept at %s", moveErr or "rename failed", tostring(restoreErr), backup))
      end
    end
    return failed(moveErr or "rename failed")
  end
  if original then os.remove(backup) end
  return true
end

function store.writeJson(path, value)
  local ok, saved, err = pcall(function()
    return store.write(path, Util.JsonPrettify(Util.JsonEncode(value)))
  end)
  if not ok then return nil, tostring(saved) end
  return saved, err
end

local function readBackup(path)
  local backup = path .. backupSuffix
  local ok, exists = pcall(FS.Exists, backup)
  if not ok then return nil, tostring(exists) end
  if not exists then return nil, nil, 2 end
  local inspected, regular = pcall(FS.IsFile, backup)
  if not inspected then return nil, tostring(regular) end
  if not regular then return nil, "not a regular file" end
  return store.read(backup)
end

local function copyBackup(backup, dest, bytes)
  local inspected, exists = pcall(FS.Exists, dest)
  if not inspected then return nil, tostring(exists) end
  if exists then return nil, "destination exists" end
  local ok, copied, err = pcall(FS.Copy, backup, dest)
  if not ok then return nil, tostring(copied) end
  if not copied then return nil, err or "copy failed" end
  if store.read(dest) ~= bytes then return nil, "destination does not contain the backup bytes" end
  return true
end

function store.archiveSavingBackup(path, aside)
  local backup = path .. backupSuffix
  local bytes, err, code = readBackup(path)
  if code == 2 then return true end
  if not bytes then return nil, backup .. ": " .. tostring(err) end
  local archive = aside .. backupSuffix
  if store.read(archive) ~= bytes then
    local copied, copyErr = copyBackup(backup, archive, bytes)
    if not copied then return nil, backup .. ": " .. tostring(copyErr) end
  end
  local removed, removeErr = os.remove(backup)
  if not removed then return nil, backup .. ": " .. tostring(removeErr) end
  return true, archive
end

local function decodeBytes(bytes)
  local ok, value = pcall(Util.JsonDecode, bytes)
  if ok and type(value) == "table" then return value end
end

local function restoreMissing(path, log)
  local backup = path .. backupSuffix
  local bytes, err, code = readBackup(path)
  if code == 2 then return end
  if bytes then
    if not decodeBytes(bytes) then
      err = "backup is not valid JSON"
    else
      local copied
      copied, err = copyBackup(backup, path, bytes)
      if copied then
        log("restored " .. path .. " from " .. backup)
        local removed, removeErr = os.remove(backup)
        if not removed then log("could not remove " .. backup .. ": " .. tostring(removeErr)) end
        return
      end
      local primary = store.read(path)
      if primary and decodeBytes(primary) then return end
    end
  end
  return "could not restore from " .. backup .. ": " .. tostring(err)
end

function store.decode(path, recoveryLog)
  local s, err, code = store.read(path)
  if recoveryLog and code == 2 then
    local restoreErr = restoreMissing(path, recoveryLog)
    if restoreErr then return nil, false, nil, restoreErr end
    s, err, code = store.read(path)
  end
  if not s or s == "" then return nil, false, s, err, code end
  local value = decodeBytes(s)
  if not value then return nil, true, s end
  return value, false
end

return store
