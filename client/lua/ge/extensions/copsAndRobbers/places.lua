local M = {}

local function betterPlace(candidate, current)
  if not current then return true end
  if candidate.priority ~= current.priority then return candidate.priority > current.priority end
  if candidate.area ~= current.area then return candidate.area < current.area end
  return candidate.name < current.name
end

local function betterDistrict(candidate, current)
  if not current then return true end
  if candidate.priority ~= current.priority then return candidate.priority < current.priority end
  if candidate.area ~= current.area then return candidate.area > current.area end
  return candidate.name < current.name
end

function M.pick(zones, levelId)
  if not zones then return nil end

  local mapKey
  if type(levelId) == "string" then
    local level = levelId:lower()
    mapKey = "levels." .. level .. ".zones." .. level
  end

  local place, district
  for _, zone in ipairs(zones) do
    if type(zone.name) == "string" and zone.name ~= "" then
      local candidate = {
        name = zone.name,
        priority = type(zone.priority) == "number" and zone.priority == zone.priority and zone.priority or 0,
        area = type(zone.area) == "number" and zone.area == zone.area and zone.area or math.huge,
      }
      if betterPlace(candidate, place) then place = candidate end
      if candidate.priority < 0 and (not mapKey or type(zone.key) ~= "string" or zone.key:lower() ~= mapKey)
          and betterDistrict(candidate, district) then
        district = candidate
      end
    end
  end

  if not place then return nil end
  local result = { place = place.name }
  if place.priority >= 0 and district and district.name ~= place.name then
    result.district = district.name
  end
  return result
end

function M.text(result)
  if not result then return nil end
  if result.district then return result.place .. ", " .. result.district end
  return result.place
end

return M
