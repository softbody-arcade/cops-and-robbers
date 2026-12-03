local stationHost = require("arcade.stationHost")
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

local function conditionalPaths(path)
  return path .. ".station-save", path .. ".station-save-original"
end

local function recoveryMessage(path, staged, held, verified)
  local status = verified and "verified before publication" or "unverified; it may be incomplete"
  return "pending file save: stop other writers and inspect " .. path .. " and " .. held
    .. " (the displaced original, if present); the staged data in " .. staged .. " is " .. status
    .. "; keep copies before clearing recovery files, including " .. staged .. "-publish"
end

local function recoveryEntry(path)
  local exists, _, code = os.rename(path, path)
  return exists or code ~= 2
end

function store.pendingConditional(path)
  local staged, held = conditionalPaths(path)
  if recoveryEntry(staged) or recoveryEntry(held) or recoveryEntry(staged .. "-publish") then
    return recoveryMessage(path, staged, held)
  end
end

local windowsHelper = (debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or "./") .. "StationFile.cs"

local function windowsStationFile(source, destination, content)
  local command = [[powershell.exe -NoProfile -NonInteractive -Command "try { ]]
    .. [[$r = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.Encoding]::UTF8); ]]
    .. [[Add-Type -LiteralPath $r.ReadLine() -ErrorAction Stop; [StationFile]::Run($r) } catch { exit 1 }"]]
  local pipe, err = io.popen(command, "w")
  if not pipe then return nil, err end
  local sent, writeErr = pipe:write(windowsHelper, "\n", source or "", "\n", destination, "\n")
  if sent then
    sent, writeErr = pipe:write((content:gsub(".", function(c) return ("%02x"):format(c:byte()) end)), "\n")
  end
  local ok = pipe:close()
  if not sent or not ok then return nil, writeErr or "could not verify station file access or create " .. destination end
  if store.read(destination) ~= content then return nil, "station file verification failed: " .. destination end
  return true
end

local function publishConditional(path, staged, held, content, copyPrimary)
  local workspace = staged .. "-publish"
  if FS.Exists(workspace) then return nil, "pending station file: " .. workspace end
  if not stationHost.claimDirectory(workspace) then return nil, "could not claim " .. workspace end
  local candidate = workspace .. "/stations"
  local owned = false
  local called, published, err = pcall(function()
    local copied, copyErr, partial = stationHost.copyExclusive(staged, candidate, held or false)
    owned = copied or partial
    if not copied then return nil, copyErr end
    if store.read(candidate) ~= content then return nil, "staged station data changed" end
    return store.copyVerified(candidate, path, content, copyPrimary)
  end)
  local cleaned, cleared, clearErr = pcall(function()
    if owned then
      local removed, removeErr = os.remove(candidate)
      if not removed then return nil, removeErr end
    end
    return os.remove(workspace)
  end)
  if not cleaned or not cleared then return called and published, tostring(clearErr or cleared) end
  if not called or not published then return nil, tostring(err or published) end
  return true
end

local function writeConditional(path, content, expected, archive)
  local staged, held = conditionalPaths(path)
  local pending = store.pendingConditional(path)
  if pending then return nil, pending end
  if expected == false and recoveryEntry(path .. backupSuffix) then
    return nil, "check recovery file " .. path .. backupSuffix
  end

  local windows = package.config:sub(1, 1) == "\\"
  local source = expected ~= false and path
  if not windows then
    local temp = os.tmpname()
    local stagedCall, claimed, claimErr = pcall(function()
      local written, err = writeBytes(temp, content)
      if not written then return nil, err end
      return store.copyVerified(temp, staged, content, stationHost.copyExclusive)
    end)
    os.remove(temp)
    if not stagedCall or not claimed then
      return nil, tostring(claimErr or claimed) .. "; " .. recoveryMessage(path, staged, held)
    end
    local safe, accessErr = stationHost.checkAccess(path, source, staged)
    if not safe then
      local cleared, clearErr = os.remove(staged)
      if not cleared then return nil, tostring(accessErr) .. "; " .. tostring(clearErr) end
      return nil, accessErr
    end
  end

  local stagedVerified = not windows
  local moveAttempted, publicationAttempted = false, false
  local function abort(err)
    local recoveryCall, restored, restoreErr = pcall(function()
      if not moveAttempted then
        if source then
          if recoveryEntry(path) then return true end
          return nil, "the primary disappeared before displacement could be confirmed"
        end
        if publicationAttempted or not recoveryEntry(path) then return true end
        return nil, "check the primary against the complete staged station file"
      end
      if not recoveryEntry(held) then return true end
      return stationHost.moveExclusive(held, path)
    end)
    if not recoveryCall or not restored then
      return nil, tostring(err) .. "; recovery incomplete (" .. tostring(restoreErr or restored)
        .. "); " .. recoveryMessage(path, staged, held, stagedVerified)
    end
    if publicationAttempted then
      return nil, tostring(err) .. "; " .. recoveryMessage(path, staged, held, stagedVerified)
    end
    if not stagedVerified then
      if recoveryEntry(staged) then return nil, tostring(err) .. "; " .. recoveryMessage(path, staged, held) end
      return nil, tostring(err)
    end
    local cleared, clearErr = os.remove(staged)
    if not cleared then
      return nil, tostring(err) .. "; " .. tostring(clearErr) .. "; " .. recoveryMessage(path, staged, held, stagedVerified)
    end
    return nil, tostring(err)
  end

  local called, published, err = pcall(function()
    if source then
      moveAttempted = true
      local moved, moveErr = stationHost.moveExclusive(path, held)
      if not moved then
        moveAttempted = false
        return nil, moveErr
      end
      if not windows then
        local allowed, err = stationHost.checkAccess(path, held, staged)
        if not allowed then return nil, err end
      end
      local bytes, readErr = store.read(held)
      if not bytes then return nil, readErr or "could not read the displaced file" end
      if bytes ~= expected then return nil, "station file changed before replacement" end
    elseif recoveryEntry(held) then
      return nil, recoveryMessage(path, staged, held, stagedVerified)
    end
    if windows then
      local saved, err = windowsStationFile(source and held, staged, content)
      if not saved then return nil, err end
      stagedVerified = true
    end
    if source and archive then
      local copied, archiveErr = archive(held)
      if not copied then return nil, archiveErr end
      if store.read(held) ~= expected then return nil, "station file changed during backup" end
    end
    if windows then
      if source then return os.rename(staged, path) end
      -- A first save has no displaced original. Keep its verified stage until
      -- the primary passes readback, so an uncertain save blocks later writes.
      publicationAttempted = true
      return windowsStationFile(nil, path, content)
    end
    local function copyPrimary(from, to)
      publicationAttempted = true
      return stationHost.copyExclusive(from, to)
    end
    return publishConditional(path, staged, expected ~= false and held, content, copyPrimary)
  end)
  if not called or not published then
    return abort(err or published)
  end

  local function recoveryError(reason, confirmed)
    if windows and source then
      return nil, tostring(reason) .. "; pending file save: stop other writers and inspect " .. path
        .. " and the displaced original at " .. held .. "; keep copies before clearing recovery files", confirmed
    end
    return nil, tostring(reason) .. "; " .. recoveryMessage(path, staged, held, stagedVerified), confirmed
  end
  local function verificationError(file, wanted, mismatch)
    local inspected, bytes, readErr = pcall(store.read, file)
    if not inspected then return tostring(bytes) end
    if bytes ~= wanted then return readErr or mismatch end
  end
  if windows then
    local problem = verificationError(path, content, "published file differs from the intended bytes")
    if problem then return recoveryError(problem) end
  end
  if source then
    local problem = verificationError(held, expected, "displaced station file changed during replacement")
    if problem then return recoveryError(problem) end
  end

  if err then return recoveryError(err, true) end
  local cleaned, ok, cleanErr = pcall(function()
    if source then
      local removed, err = os.remove(held)
      if not removed then return nil, err end
    end
    if windows and source then return true end
    return os.remove(staged)
  end)
  if not cleaned or not ok then
    return recoveryError(cleanErr or ok, true)
  end
  return true
end

function store.write(path, content, expected, archive)
  if expected ~= nil then return writeConditional(path, content, expected, archive) end
  local tmp, backup = path .. ".tmp", path .. backupSuffix
  local function failed(err)
    os.remove(tmp)
    return nil, err
  end
  local written, err = writeBytes(tmp, content)
  if not written then return failed(err) end

  local read, original, readErr, code = pcall(store.read, path)
  if not read then return failed(tostring(original)) end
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

  local function replaceFailed(err)
    if not original then return failed(err) end
    local inspected, current, inspectErr, inspectCode = pcall(store.read, path)
    if inspected and current == original then
      os.remove(backup)
      return failed(err)
    end
    if inspected and inspectCode == 2 then
      local called, restored, restoreErr = pcall(os.rename, backup, path)
      if called and restored then return failed(err) end
      inspectErr = called and restoreErr or restored
    elseif not inspected then
      inspectErr = current
    elseif current then
      inspectErr = "path now contains different bytes"
    end
    return failed(string.format("%s; restore failed (%s), original kept at %s", err, tostring(inspectErr), backup))
  end

  local removedCall, removed, removeErr = pcall(FS.Remove, path)
  if not removedCall then return replaceFailed(tostring(removed)) end
  if original and (removed == false or (removed == nil and removeErr ~= nil)) then
    return replaceFailed(removeErr or "remove failed")
  end
  local movedCall, moved, moveErr = pcall(FS.Rename, tmp, path)
  if not movedCall then return replaceFailed(tostring(moved)) end
  if not moved then return replaceFailed(moveErr or "rename failed") end
  if original then os.remove(backup) end
  return true
end

function store.writeJson(path, value, expected, archive)
  local ok, saved, err, published = pcall(function()
    return store.write(path, Util.JsonPrettify(Util.JsonEncode(value)), expected, archive)
  end)
  if not ok then return nil, tostring(saved) end
  return saved, err, published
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

function store.copyVerified(source, dest, bytes, copy)
  local inspected, exists = pcall(FS.Exists, dest)
  if not inspected then return nil, tostring(exists) end
  if exists then return nil, "destination exists" end
  local ok, copied, err = pcall(copy or FS.Copy, source, dest)
  if not ok then return nil, tostring(copied) end
  if not copied then return nil, err or "copy failed" end
  if store.read(dest) ~= bytes then return nil, "destination does not contain the backup bytes" end
  return true
end

function store.copyStationArchive(source, destination, bytes)
  if package.config:sub(1, 1) == "\\" then return windowsStationFile(source, destination, bytes) end
  return store.copyVerified(source, destination, bytes, stationHost.copyExclusive)
end

function store.archiveCorrupt(path, source, bytes, timestamp)
  local prefix = path .. ".corrupt-" .. timestamp
  local dest, index = prefix, 1
  while FS.Exists(dest) do
    index = index + 1
    dest = prefix .. "-" .. index
  end
  local ok, err = store.copyStationArchive(source, dest, bytes)
  if not ok then return nil, err end
  return dest:match("[^/\\]+$")
end

function store.archiveSavingBackup(path, aside)
  local backup = path .. backupSuffix
  local bytes, err, code = readBackup(path)
  if code == 2 then return true end
  if not bytes then return nil, backup .. ": " .. tostring(err) end
  local archive = aside .. backupSuffix
  if store.read(archive) ~= bytes then
    local copied, copyErr = store.copyVerified(backup, archive, bytes)
    if not copied then return nil, backup .. ": " .. tostring(copyErr) end
  end
  local removed, removeErr = os.remove(backup)
  if not removed then return nil, backup .. ": " .. tostring(removeErr) end
  return true, archive
end

function store.decodeBytes(bytes)
  local ok, value = pcall(Util.JsonDecode, bytes)
  if ok and type(value) == "table" then return value end
end

local function restoreMissing(path, log)
  local backup = path .. backupSuffix
  local bytes, err, code = readBackup(path)
  if code == 2 then return end
  if bytes then
    if not store.decodeBytes(bytes) then
      err = "backup is not valid JSON"
    else
      local copied
      copied, err = store.copyVerified(backup, path, bytes)
      if copied then
        log("restored " .. path .. " from " .. backup)
        local removed, removeErr = os.remove(backup)
        if not removed then log("could not remove " .. backup .. ": " .. tostring(removeErr)) end
        return
      end
    end
  end
  return "could not restore from " .. backup .. ": " .. tostring(err)
end

function store.decode(path, recoveryLog)
  local s, err, code = store.read(path)
  local restoreErr
  if recoveryLog and code == 2 then
    restoreErr = restoreMissing(path, recoveryLog)
    s, err, code = store.read(path)
  end
  local value = s and s ~= "" and store.decodeBytes(s)
  if restoreErr and not value then return nil, false, nil, restoreErr end
  if not s or s == "" then return nil, false, s, err, code end
  if not value then return nil, true, s end
  return value, false
end

return store
