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

local triedLevels, lastSites, areas

local function clearAreaCache(sites)
  lastSites = sites
  areas = setmetatable({}, { __mode = "k" })
end

function M.reset()
  triedLevels = {}
  clearAreaCache(nil)
end

M.reset()

local function polygonArea(vertices)
  local twiceArea = 0
  for i, vertex in ipairs(vertices) do
    local point = vertex.pos
    local nextPoint = vertices[i % #vertices + 1].pos
    twiceArea = twiceArea + point.x * nextPoint.y - nextPoint.x * point.y
  end
  return math.abs(twiceArea) / 2
end

local function zoneName(key)
  if type(key) ~= "string" or key == "" then return nil end
  local translated
  if _tr then
    translated = _tr(key)
  elseif translateLanguage then
    translated = translateLanguage(key, key, true)
  end
  if type(translated) == "string" and translated ~= "" and translated ~= key then return translated end
  if not key:match("^levels%..+%.zones%.") then return key end
end

local function lookup(pos)
  if pos == nil or not gameplay_city then return nil end
  local level = getCurrentLevelIdentifier()
  local levelKey = level or false
  local sites = gameplay_city.getSites()
  if sites == nil and not triedLevels[levelKey] then
    triedLevels[levelKey] = true
    gameplay_city.loadSites()
    sites = gameplay_city.getSites()
  end
  if not rawequal(sites, lastSites) then clearAreaCache(sites) end
  if sites == nil then return nil end

  local zones = {}
  for _, zone in ipairs(sites:getZonesForPosition(pos)) do
    local key = zone.name
    local name = zoneName(key)
    if name then
      local priority = zone.customFields:get("priority")
      local area = areas[zone]
      if area == nil then
        area = polygonArea(zone.vertices)
        areas[zone] = area
      end
      zones[#zones + 1] = { key = key, name = name, priority = priority, area = area }
    end
  end
  return M.pick(zones, level)
end

function M.at(pos)
  local ok, result = pcall(lookup, pos)
  if ok then return result end
  return nil
end

return M
