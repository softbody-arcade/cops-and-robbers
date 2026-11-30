local M = {}

local function roofService()
  local manager = rawget(_G, "arcade")
  return manager and manager.conditions and manager.conditions.roof
end

function M.new()
  local roof = roofService()
  if roof then return roof.new() end
  return { covered = false, count = 0 }
end

function M.step(state, now)
  local roof = roofService()
  if roof then return roof.step(state, now) end
  return false
end

local SIGHT_REACH = 2
local SIGHT_SLACK = 0.5

function M.inSight(from, carPos, height, dirX, dirY, castRay, maxRange)
  local z = carPos.z + height
  local xs, ys = { carPos.x }, { carPos.y }
  local len = math.sqrt(dirX * dirX + dirY * dirY)
  if len >= 1e-6 then
    local ux, uy = dirX / len, dirY / len
    xs[2], ys[2] = carPos.x + ux * SIGHT_REACH, carPos.y + uy * SIGHT_REACH
    xs[3], ys[3] = carPos.x - ux * SIGHT_REACH, carPos.y - uy * SIGHT_REACH
  end
  for i = 1, #xs do
    local dx, dy, dz = xs[i] - from.x, ys[i] - from.y, z - from.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if not (maxRange and d > maxRange) then
      if d <= SIGHT_SLACK then return true end
      local hit = tonumber(castRay(from, vec3(dx / d, dy / d, dz / d), d))
      if not (hit and hit < d - SIGHT_SLACK) then return true end
    end
  end
  return false
end

return M
