local host = {}

local function shellPath(path)
  return "'" .. path:gsub("'", "'\\''") .. "'"
end

function host.newUUID()
  local stream, err
  if package.config:sub(1, 1) == "\\" then
    stream, err = io.popen('powershell.exe -NoProfile -NonInteractive -Command "[guid]::NewGuid().ToString()"')
  else
    stream, err = io.open("/proc/sys/kernel/random/uuid", "r")
  end
  if not stream then return nil, err end
  local id = stream:read("*l")
  local closed, closeErr = stream:close()
  if not closed then return nil, closeErr end
  if not id or #id ~= 36 or not id:match("^[%x%-]+$") then return nil, "invalid host UUID" end
  return id
end

function host.requestEpoch()
  return host.newUUID()
end

local function accessReport(path, regularFile)
  local quoted = shellPath(path)
  local guard = regularFile and ("test -f " .. quoted .. " && test ! -L " .. quoted .. " && ") or ""
  local opened, pipe, err = pcall(io.popen, "unset POSIXLY_CORRECT; " .. guard .. "LC_ALL=C getfacl -nEp -- " .. quoted)
  if not opened or not pipe then return nil, tostring(err or pipe) end
  local report = pipe:read("*a")
  local ok = pipe:close()
  local ownership = report and report:match("\n# owner: (%d+\n# group: %d+)\n")
  if not ok or not ownership then return nil, "could not verify Linux access permissions on " .. path end
  return report, ownership
end

function host.checkAccess(path, source, staged)
  local parent = path:match("^(.*)/") or "."
  local directory, err = accessReport(parent == "" and "/" or parent)
  if not directory then return nil, err end
  if directory:find("\ndefault:", 1, true) then return nil, "station directory has an inherited ACL" end
  if not source then return true end
  local original, owner = accessReport(source, true)
  if not original then return nil, owner end
  if original:find("\nmask::", 1, true) or original:find("\n# flags:", 1, true) then
    return nil, "station file has access permissions that BeamMP cannot copy"
  end
  local created, newOwner = accessReport(staged)
  if not created then return nil, newOwner end
  if owner ~= newOwner then return nil, "station file ownership would change" end
  return true
end

local helperDir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or "./"

function host.moveExclusive(from, to)
  if package.config:sub(1, 1) == "\\" then return os.rename(from, to) end
  local moved, _, code = os.execute("python3 -I " .. shellPath(helperDir .. "renameStation.py") .. " " .. shellPath(from) .. " " .. shellPath(to))
  if moved then return true end
  return nil, "could not move " .. from .. " to " .. to .. " without replacing it", code
end

function host.copyExclusive(source, destination, modeSource)
  if modeSource == nil then modeSource = source end
  local copied, why, code = os.execute("python3 -I " .. shellPath(helperDir .. "copyExclusive.py")
    .. " " .. shellPath(source) .. " " .. shellPath(destination) .. " " .. shellPath(modeSource or ""))
  if copied then return true end
  return nil, "could not copy to " .. destination, why == "exit" and code == 3
end

function host.claimDirectory(path)
  return os.execute("mkdir -m 700 -- " .. shellPath(path))
end

return host
