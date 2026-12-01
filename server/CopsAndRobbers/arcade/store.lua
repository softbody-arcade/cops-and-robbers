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
  return "pending station save: stop other writers and inspect " .. path .. " and " .. held
    .. " (the displaced original, if present); the staged data in " .. staged .. " is " .. status
    .. "; keep copies before clearing recovery files, including " .. staged .. "-publish"
end

function store.pendingConditional(path)
  local staged, held = conditionalPaths(path)
  if FS.Exists(staged) or FS.Exists(held) or FS.Exists(staged .. "-publish") then
    return recoveryMessage(path, staged, held)
  end
end

local function shellPath(path)
  return "'" .. path:gsub("'", "'\\''") .. "'"
end

local function accessReport(path)
  local opened, pipe, err = pcall(io.popen, "unset POSIXLY_CORRECT; LC_ALL=C getfacl -nEp -- " .. shellPath(path))
  if not opened or not pipe then return nil, tostring(err or pipe) end
  local report = pipe:read("*a")
  local ok = pipe:close()
  local ownership = report and report:match("\n# owner: (%d+\n# group: %d+)\n")
  if not ok or not ownership then return nil, "could not verify Linux access permissions on " .. path end
  return report, ownership
end

local function checkStationAccess(path, source, staged)
  if package.config:sub(1, 1) == "\\" then return true end
  local parent = path:match("^(.*)/") or "."
  local directory, err = accessReport(parent == "" and "/" or parent)
  if not directory then return nil, err end
  if directory:find("\ndefault:", 1, true) then return nil, "station directory has an inherited ACL" end
  if not source then return true end
  local original, owner = accessReport(source)
  if not original then return nil, owner end
  if original:find("\nmask::", 1, true) or original:find("\n# flags:", 1, true) then
    return nil, "station file has access permissions that BeamMP cannot copy"
  end
  local created, newOwner = accessReport(staged)
  if not created then return nil, newOwner end
  if owner ~= newOwner then return nil, "station file ownership would change" end
  return true
end

local function claimDirectory(path)
  if package.config:sub(1, 1) == "\\" then
    local command = [[powershell.exe -NoProfile -NonInteractive -Command "]]
      .. [[try { $reader = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.Encoding]::UTF8); ]]
      .. [[$null = (New-Object -ComObject Scripting.FileSystemObject).CreateFolder($reader.ReadToEnd()) } ]]
      .. [[catch { exit 1 }"]]
    local pipe, err = io.popen(command, "w")
    if not pipe then return nil, err end
    local sent, writeErr = pipe:write((path:gsub("/", "\\")))
    local created = pipe:close()
    if not sent or not created then return nil, writeErr or "could not claim " .. path end
    return true
  end
  if not os.execute("mkdir -m 700 -- " .. shellPath(path)) then return nil, "could not claim " .. path end
  return true
end

local function publishConditional(path, workspace, held, content)
  if FS.Exists(workspace) then return nil, "pending station file: " .. workspace end
  local claimed, claimErr = claimDirectory(workspace)
  if not claimed then return nil, claimErr end
  local candidate = workspace .. "/stations"
  local called, published, err = pcall(function()
    if held then
      local copied, copyErr = FS.Copy(held, candidate)
      if not copied then return nil, copyErr or "could not copy the displaced station file" end
    end
    local written, writeErr = writeBytes(candidate, content)
    if not written then return nil, writeErr end
    return store.copyVerified(candidate, path, content)
  end)
  local removed, removeErr, code = os.remove(candidate)
  if not removed and code ~= 2 then return nil, removeErr end
  local cleared, clearErr = FS.Remove(workspace)
  if cleared == false or (not cleared and clearErr) then
    return nil, clearErr or "could not remove " .. workspace
  end
  if not called or not published then return nil, tostring(err or published) end
  return true
end

local function writeConditional(path, content, expected, archive)
  local staged, held = conditionalPaths(path)
  local pending = store.pendingConditional(path)
  if pending then return nil, pending end
  if expected == false then
    local _, err, code = store.read(path .. backupSuffix)
    if code ~= 2 then return nil, "check recovery file " .. path .. backupSuffix .. ": " .. (err or "file exists") end
  end

  local temp = os.tmpname()
  local stagedCall, claimed, claimErr = pcall(function()
    local written, err = writeBytes(temp, content)
    if not written then return nil, err end
    return store.copyVerified(temp, staged, content)
  end)
  os.remove(temp)
  if not stagedCall or not claimed then
    return nil, tostring(claimErr or claimed) .. "; " .. recoveryMessage(path, staged, held)
  end

  local safe, accessErr = checkStationAccess(path, expected ~= false and path, staged)
  if not safe then
    local cleared, clearErr = os.remove(staged)
    if not cleared then return nil, tostring(accessErr) .. "; " .. tostring(clearErr) end
    return nil, accessErr
  end

  local moveAttempted = false
  local function abort(err)
    local recoveryCall, restored, restoreErr = pcall(function()
      if not moveAttempted then
        local _, readErr, code = store.read(path)
        if code == 2 then return true end
        return nil, readErr or "check the primary against the complete staged station file"
      end
      local moved, readErr, code = store.read(held)
      if code == 2 then return true end
      if not moved then return nil, readErr end
      local ok, copyErr
      if checkStationAccess(path, held, staged) then
        ok, copyErr = store.copyVerified(held, path, moved)
      else
        ok = os.execute("ln -T -- " .. shellPath(held) .. " " .. shellPath(path))
        copyErr = "could not restore the displaced inode at " .. path
        if ok and store.read(path) ~= moved then return nil, "restored station file changed during recovery" end
      end
      if not ok then return nil, copyErr end
      if store.read(held) ~= moved then return nil, "displaced station file changed during recovery" end
      return os.remove(held)
    end)
    if not recoveryCall or not restored then
      return nil, tostring(err) .. "; recovery incomplete (" .. tostring(restoreErr or restored)
        .. "); " .. recoveryMessage(path, staged, held, true)
    end
    local cleared, clearErr = os.remove(staged)
    if not cleared then
      return nil, tostring(err) .. "; " .. tostring(clearErr) .. "; " .. recoveryMessage(path, staged, held, true)
    end
    return nil, tostring(err)
  end

  local called, published, err = pcall(function()
    if FS.Exists(held) then return nil, recoveryMessage(path, staged, held, true) end
    if expected ~= false then
      moveAttempted = true
      local moved, moveErr = FS.Rename(path, held)
      if not moved then return nil, moveErr or "could not move the station file" end
      local bytes, readErr = store.read(held)
      if not bytes then return nil, readErr or "could not read the displaced file" end
      if bytes ~= expected then return nil, "station file changed before replacement" end
      local allowed, err = checkStationAccess(path, held, staged)
      if not allowed then return nil, err end
      if archive then
        local copied, archiveErr = archive(held)
        if not copied then return nil, archiveErr end
        if store.read(held) ~= expected then return nil, "station file changed during backup" end
      end
    end
    return publishConditional(path, staged .. "-publish", expected ~= false and held, content)
  end)
  if not called or not published then return abort(err or published) end

  local cleaned, ok, cleanErr = pcall(function()
    if expected ~= false then
      if store.read(held) ~= expected then return nil, "displaced station file changed during replacement" end
      local removed, err = os.remove(held)
      if not removed then return nil, err end
    end
    return os.remove(staged)
  end)
  if not cleaned or not ok then
    return nil, tostring(cleanErr or ok) .. "; " .. recoveryMessage(path, staged, held, true)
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

function store.writeJson(path, value, expected)
  local ok, saved, err = pcall(function()
    return store.write(path, Util.JsonPrettify(Util.JsonEncode(value)), expected)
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

function store.copyVerified(source, dest, bytes)
  local inspected, exists = pcall(FS.Exists, dest)
  if not inspected then return nil, tostring(exists) end
  if exists then return nil, "destination exists" end
  local ok, copied, err = pcall(FS.Copy, source, dest)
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
    local copied, copyErr = store.copyVerified(backup, archive, bytes)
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
  local value = s and s ~= "" and decodeBytes(s)
  if restoreErr and not value then return nil, false, nil, restoreErr end
  if not s or s == "" then return nil, false, s, err, code end
  if not value then return nil, true, s end
  return value, false
end

return store
