if package.config:sub(1, 1) ~= "\\" then return end

local store = require("arcade.store")
local function withStation(fn)
  local name = os.tmpname():match("[^/\\]+$")
  local path = assert(os.getenv("TEMP")) .. "\\" .. name .. "-station.json"
  local oldFS = FS
  FS = { Exists = function(p) return store.read(p) ~= nil end }
  local ok, err = pcall(fn, path)
  FS = oldFS
  for _, suffix in ipairs({ "", ".corrupt", ".station-save", ".station-save-original" }) do os.remove(path .. suffix) end
  assert(ok, err)
end

test("Windows creates and replaces ordinary station files and archives exact malformed bytes", function()
  withStation(function(path)
    local malformed = "{broken\0\255\r\n"
    assert(store.write(path, malformed, false))
    assert(store.write(path, "new stations", malformed, function(held)
      return store.copyStationArchive(held, path .. ".corrupt", malformed)
    end))
    assertEq(store.read(path), "new stations")
    assertEq(store.read(path .. ".corrupt"), malformed)
    assertEq(store.pendingConditional(path), nil)
  end)
end)

test("Windows refuses a protected DACL before writing replacement or archive bytes", function()
  withStation(function(path)
    local bytes = "protected station data"
    assert(store.write(path, bytes, false))
    local pipe = assert(io.popen([[powershell.exe -NoProfile -NonInteractive -Command "try { ]]
      .. [[$p = [Console]::ReadLine(); $acl = [IO.File]::GetAccessControl($p); ]]
      .. [[$acl.SetAccessRuleProtection($true, $true); [IO.File]::SetAccessControl($p, $acl) } catch { exit 1 }"]], "w"))
    assert(pipe:write(path, "\n"))
    assert(pipe:close())
    assertEq(store.copyStationArchive(path, path .. ".corrupt", bytes), nil)
    assertEq(store.write(path, "updated", bytes), nil)
    assertEq(store.read(path), bytes)
    assertEq(store.read(path .. ".corrupt"), nil)
    assertEq(store.pendingConditional(path), nil)
  end)
end)

test("Windows rollback retains both entries when another primary arrives", function()
  withStation(function(path)
    assert(store.write(path, "displaced", false))
    local saved = store.write(path, "replacement", "displaced", function()
      local host = assert(io.open(path, "wb"))
      assert(host:write("host file"))
      assert(host:close())
      return nil, "archive failed"
    end)
    assertEq(saved, nil)
    assertEq(store.read(path), "host file")
    assertEq(store.read(path .. ".station-save-original"), "displaced")
    assertEq(store.read(path .. ".station-save"), "replacement")
  end)
end)
