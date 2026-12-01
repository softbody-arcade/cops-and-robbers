if package.config:sub(1, 1) ~= "\\" then return end

local settings = require("arcade.settings")
local store = require("arcade.store")

test("Windows config archive rename preserves a new entry at the former stage name", function()
  local temp = assert(io.popen('powershell -NoProfile -Command "[IO.Path]::GetTempFileName()"'))
  local path = assert(temp:read("*l")):gsub("\r$", "")
  assert(temp:close())
  local stage, archive = path .. ".corrupt-staging", path .. ".corrupt-20261128-101500"
  local fs, util, date, rename = FS, Util, os.date, os.rename
  local function write(name, bytes)
    local f = assert(io.open(name, "wb"))
    assert(f:write(bytes))
    return assert(f:close())
  end
  FS = {
    Exists = function(name) return store.read(name) ~= nil end,
    ListFiles = function() return {} end,
    Copy = function(from, to) return write(to, assert(store.read(from))) end,
  }
  Util = { JsonDecode = function() error("invalid config") end }
  os.date = function() return "20261128-101500" end
  os.rename = function(from, to)
    local ok, err = rename(from, to)
    if ok and from == stage and to == archive then write(stage, "{competing") end
    return ok, err
  end
  local ok, err = pcall(function()
    local bytes = "{broken\0\255\r\n"
    write(path, bytes)
    local decl = settings.combine(settings.GLOBAL, require("cnr.config").GAME)
    local service = settings.new(path, decl, function() end)
    assertEq(service:load().headStartSeconds, decl.DEFAULTS.headStartSeconds)
    assertEq(store.read(path), bytes)
    assertEq(store.read(archive), bytes)
    assertEq(store.read(stage), "{competing")
  end)
  FS, Util, os.date, os.rename = fs, util, date, rename
  os.remove(path)
  os.remove(stage)
  os.remove(archive)
  assert(ok, err)
end)
