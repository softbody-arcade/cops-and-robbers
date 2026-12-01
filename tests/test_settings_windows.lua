if package.config:sub(1, 1) ~= "\\" then return end

local settings = require("arcade.settings")
local config = require("cnr.config")
local store = require("arcade.store")
dofile("tests/server_boot.lua")
local decl = settings.combine(settings.GLOBAL, config.GAME)

test("native Windows reload archives ordinary settings and writes no protected config bytes", function()
  local temp = assert(io.popen('powershell -NoProfile -Command "[IO.Path]::GetTempFileName()"'))
  local path = assert(temp:read("*l")):gsub("\r$", "")
  assert(temp:close())
  local archive, stage = path .. ".corrupt-20261128-101500", path .. ".corrupt-staging"
  local fs, util, date, remove = FS, Util, os.date, os.remove
  FS = { Exists = function(name) return store.read(name) ~= nil end, ListFiles = function() return {} end }
  Util = { JsonDecode = function() error("invalid config") end }
  os.date = function() return "20261128-101500" end
  local ok, err = pcall(function()
    local file = assert(io.open(path, "wb"))
    local binary = "{broken\0\255\r\n"
    assert(file:write(binary))
    assert(file:close())
    local service = settings.new(path, decl, function() end)
    local function loadDefaults()
      assertEq(serverBoot.encode(service:load(), true), serverBoot.encode(decl.DEFAULTS, true))
    end
    loadDefaults()
    assertEq(store.read(archive), binary)
    assertEq(store.read(stage), nil)
    assert(remove(archive))

    assert(os.execute('attrib +R "' .. path .. '"'))
    loadDefaults()
    assertEq(store.read(archive), nil)
    assertEq(store.read(stage), nil)
    assert(os.execute('attrib -R "' .. path .. '"'))

    assert(os.execute('icacls "' .. path .. '" /setintegritylevel L >nul'))
    loadDefaults()
    assertEq(store.read(archive), nil)
    assertEq(store.read(stage), "")
    assert(remove(stage))
    assert(remove(path))
    local ordinary = assert(io.open(path, "wb"))
    assert(ordinary:write("{broken"))
    assert(ordinary:close())

    assert(os.execute('icacls "' .. path .. '" /inheritance:r /grant:r "%USERDOMAIN%\\%USERNAME%:(F)" >nul'))
    loadDefaults()
    assertEq(store.read(path), "{broken")
    assertEq(store.read(archive), nil)
    assertEq(store.read(stage), "")
  end)
  FS, Util, os.date = fs, util, date
  os.execute('attrib -R "' .. path .. '"')
  remove(path)
  remove(archive)
  remove(stage)
  assert(ok, err)
end)
