local M = {}

local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

function M.sendServer(event, payload, scope)
  local manager = rawget(_G, "arcade")
  local net = manager and manager.net
  if not net then return false end
  return net.send(event, payload, scope == nil and net.scope() or scope)
end

function M.ownVehicle()
  local veh = getPlayerVehicle(0)
  if veh and MPVehicleGE and MPVehicleGE.isOwn(veh:getID()) then return veh end
  return nil
end

function M.serverVid(veh)
  local v = MPVehicleGE and MPVehicleGE.getVehicleByGameID and MPVehicleGE.getVehicleByGameID(veh:getID())
  local s = v and v.serverVehicleString
  return s and tonumber(s:match("%-(%d+)$"))
end

function M.uprightRotation(veh)
  local dir = veh:getDirectionVector()
  dir = vec3(dir.x, dir.y, 0)
  if dir:length() < 1e-3 then dir = vec3(0, 1, 0) end
  return quatFromDir(dir:normalized(), vec3(0, 0, 1))
end

function M.compass(from, to)
  local angle = math.deg(math.atan2(to.x - from.x, to.y - from.y)) % 360
  return COMPASS[math.floor((angle + 22.5) / 45) % 8 + 1]
end

function M.directionTo(target, label)
  local vehicle = M.ownVehicle()
  local here = vehicle and vehicle:getPosition()
  if not here then return nil end
  return { before = label, meters = math.floor(here:distance(target) + 0.5), after = M.compass(here, target) }
end

function M.carName(model)
  local ok, m = pcall(core_vehicles.getModel, model)
  local info = ok and type(m) == "table" and m.model
  if type(info) == "table" and type(info.Name) == "string" and info.Name ~= "" then
    local brand = type(info.Brand) == "string" and info.Brand ~= "" and (info.Brand .. " ") or ""
    return brand .. info.Name
  end
  return tostring(model)
end

function M.mapTitle(id)
  local title
  if core_levels and core_levels.getLevelTitle then
    local ok, t = pcall(core_levels.getLevelTitle, id)
    if ok and type(t) == "string" and t ~= "" then title = t end
  end
  local words = {}
  for word in tostring(id):gmatch("[^_]+") do
    words[#words + 1] = (word == "usa" or word == "uk") and word:upper() or (word:sub(1, 1):upper() .. word:sub(2))
  end
  return { id = id, title = title, pretty = table.concat(words, " ") }
end

return M
