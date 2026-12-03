local colors = require("arcade.colors")
local store = require("arcade.store")

local playerColors = {}

function playerColors.new(path, r, m)
  local c = {}
  local entries = {}
  local basename = path:match("[^/\\]+$")

  local function readColors()
    local bytes, err, code = store.read(path)
    if not bytes then return {}, false, false, code ~= 2 and err or nil end
    local decoded = not bytes:find("\0", 1, true) and store.decodeBytes(bytes)
    if not decoded then return {}, bytes, true end
    return colors.load(decoded), bytes, false
  end

  local function persist(pid, hex)
    local pending = store.pendingConditional(path)
    if pending then return nil, pending end
    local updated, expected, broken, err = readColors()
    if err then return nil, err end
    for key in pairs(updated) do
      if not key:match("^beammp:") and not key:match("^name:") then updated[key] = nil end
    end
    updated[r:key(pid)] = hex
    local function archive(source)
      local name, archiveErr = store.archiveCorrupt(path, source, expected, os.time())
      if not name then return nil, archiveErr end
      m.log("kept a copy of colour data as " .. name)
      return true
    end
    local saved, saveErr, published = store.writeJson(path, updated, expected, broken and archive)
    if not saved and not published then return nil, saveErr end
    return updated, saveErr
  end

  local function save(pid, hex)
    local called, updated, err = pcall(persist, pid, hex)
    if not called or not updated then
      m.log("could not save " .. basename .. ": " .. tostring(err or updated))
      return false, "Could not save " .. basename
    end
    entries = updated
    if err then m.log("saved " .. basename .. " with a cleanup warning: " .. err) end
    return true
  end

  function c:load()
    entries = readColors()
  end

  function c:get(pid)
    return colors.get(entries, r:key(pid))
  end

  function c:set(pid, hex)
    local color, err = colors.parseHex(hex)
    if not color then return false, err end
    return save(pid, color.hex)
  end

  function c:clear(pid)
    return save(pid, nil)
  end

  function c:sendMine(pid, err)
    local color = self:get(pid)
    m.send(pid, "cnr_myColor", { hex = color and color.hex, error = err })
  end

  return c
end

return playerColors
