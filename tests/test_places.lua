local places = require("copsAndRobbers/places")
local fx = dofile("tests/zone_fixture.lua")

local function assertPlace(zones, level, place, district)
  local result = places.pick(zones, level)
  assert(result, "pick returned nil")
  assertEq(result.place, place, "place")
  assertEq(result.district, district, "district")
end

local function testPoint(name, key, place, district)
  test(name, function()
    local point = fx.points[key]
    assertPlace(point.zones, point.level, place, district)
  end)
end

testPoint("pick: landmark with its district", "apex_fuel_sunray", "Apex Fuel", "Sunray Logistics Park")
testPoint("pick: district is the lowest priority area", "apex_fuel_east", "Apex Fuel", "East Belasco")
testPoint("pick: highest priority wins over a larger landmark", "garage_in_park", "Apex Fuel", "Sunray Logistics Park")
testPoint("pick: chinatown", "chinatown", "Chinatown", "North Belasco")
testPoint("pick: pit lane", "pit_lane", "Pit Lane", "Belasco Motorsports Park")
testPoint("pick: equal priority goes to the smaller zone", "pit_lane_paddock", "Pit Lane", "Belasco Motorsports Park")
testPoint("pick: an area gets no district", "oceancrest", "Oceancrest", nil)
testPoint("pick: district border shows one district", "north_east_border", "East Belasco", nil)
testPoint("pick: crossing roads show the smaller road only", "road_crossing", "US Route 110 North", nil)
testPoint("pick: road inside a district", "route_in_district", "US Route 110 South", "East Belasco")
testPoint("pick: the map's own zone is never a district", "italy_town", "Lucera", "Island Center")

test("pick: equal priority and area falls back to name order", function()
  assertPlace({
    { key = "B", name = "B", priority = 0, area = 10 },
    { key = "A", name = "A", priority = 0, area = 10 },
  }, nil, "A", nil)
end)

test("pick: duplicate names are one zone", function()
  assertPlace({
    { key = "levels.west_coast_usa.zones.us_route_110_north", name = "US Route 110 North", priority = 0, area = 649 },
    { key = "levels.west_coast_usa.zones.us_route_110_north", name = "US Route 110 North", priority = 0, area = 11895 },
    { key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 },
  }, "west_coast_usa", "US Route 110 North", "East Belasco")
end)

test("pick: a district equal to the place is dropped", function()
  assertPlace({
    { key = "Harbor", name = "Harbor", priority = 0, area = 5 },
    { key = "Harbor", name = "Harbor", priority = -10, area = 500 },
  }, nil, "Harbor", nil)
end)

test("pick: the district is ranked first, then dropped if it repeats the place", function()
  assertPlace({
    { key = "Harbor", name = "Harbor", priority = 0, area = 5 },
    { key = "HarborArea", name = "Harbor", priority = -10, area = 500 },
    { key = "County", name = "County", priority = -5, area = 900 },
  }, nil, "Harbor", nil)
end)

test("pick: the map-wide zone is matched by key, in any language and case", function()
  local names = {
    ["levels.italy.zones.italy"] = "意大利",
    ["levels.italy.zones.lucera"] = "卢切拉",
    ["levels.italy.zones.island_center"] = "岛中心",
  }
  local zones = {}
  for i, zone in ipairs(fx.points.italy_town.zones) do
    zones[i] = { key = zone.key, name = names[zone.key], priority = zone.priority, area = zone.area }
  end
  assertPlace(zones, "ITALY", "卢切拉", "岛中心")
end)

test("pick: a lone map-wide zone is still a place", function()
  assertPlace({
    { key = "levels.italy.zones.italy", name = "Italy", priority = -100, area = 16190598 },
  }, "italy", "Italy", nil)
end)

test("pick: empty and nil give nil", function()
  assertEq(places.pick({}, nil), nil)
  assertEq(places.pick(nil, nil), nil)
end)

test("text joins place and district", function()
  assertEq(places.text({ place = "Apex Fuel", district = "Sunray Logistics Park" }), "Apex Fuel, Sunray Logistics Park")
  assertEq(places.text({ place = "Oceancrest" }), "Oceancrest")
  assertEq(places.text(nil), nil)
end)

test("pick: equal district priority goes to the larger area", function()
  assertPlace({
    { key = "L", name = "Landmark", priority = 0, area = 10 },
    { key = "S", name = "Small District", priority = -200, area = 1000 },
    { key = "B", name = "Big District", priority = -200, area = 5000 },
  }, nil, "Landmark", "Big District")
end)

test("pick: equal district priority and area goes to name order", function()
  assertPlace({
    { key = "L", name = "Landmark", priority = 0, area = 10 },
    { key = "Z", name = "Zeta", priority = -200, area = 5000 },
    { key = "A", name = "Alpha", priority = -200, area = 5000 },
  }, nil, "Landmark", "Alpha")
end)

test("pick: the map-wide key is matched without case", function()
  assertPlace({
    { key = "levels.italy.zones.lucera", name = "Lucera", priority = 0, area = 87790 },
    { key = "LEVELS.Italy.ZONES.italy", name = "Italy", priority = -100, area = 16190598 },
  }, "italy", "Lucera", nil)
end)

test("pick: unnamed zones are skipped and missing numbers default", function()
  assertPlace({
    { key = "x", name = "", priority = 50, area = 1 },
    { key = "y", priority = 50, area = 1 },
    { key = "P", name = "Plain", area = 10 },
    { key = "Q", name = "Quarry", priority = 0 },
    { key = "D", name = "District", priority = -5, area = 0 / 0 },
  }, nil, "Plain", "District")
end)

test("pick: a zone without a key or a non-string level does not raise", function()
  assertPlace({
    { name = "Plain", priority = 0, area = 10 },
    { name = "Shire", priority = -10, area = 100 },
  }, "italy", "Plain", "Shire")
  assertPlace({ { key = "P", name = "Plain", priority = 0, area = 10 } }, 7, "Plain", nil)
end)

local function engineTest(name, run)
  test(name, function()
    if places.reset then places.reset() end
    local oldCity, oldTr = gameplay_city, _tr
    local oldTranslate, oldLevel = translateLanguage, getCurrentLevelIdentifier
    gameplay_city, _tr, translateLanguage = nil, nil, nil
    getCurrentLevelIdentifier = function() return "west_coast_usa" end
    local ok, err = pcall(run)
    gameplay_city, _tr = oldCity, oldTr
    translateLanguage, getCurrentLevelIdentifier = oldTranslate, oldLevel
    if not ok then error(err, 0) end
  end)
end

local function vertices(area)
  return {
    { pos = { x = 0, y = 0, z = 0 } },
    { pos = { x = area, y = 0, z = 0 } },
    { pos = { x = area, y = 1, z = 0 } },
    { pos = { x = 0, y = 1, z = 0 } },
  }
end

local function engineZone(name, priority, area)
  return {
    name = name,
    vertices = vertices(area),
    customFields = { get = function(_, key) if key == "priority" then return priority end end },
  }
end

local function sitesFor(zones)
  return { getZonesForPosition = function() return zones end }
end

local function useSites(sites)
  gameplay_city = { getSites = function() return sites end }
end

local apex, sunray = table.unpack(fx.points.apex_fuel_sunray.zones)

local function westCoastZones()
  return engineZone(apex.key, apex.priority, apex.area), engineZone(sunray.key, sunray.priority, sunray.area)
end

local function westCoastTranslation(key)
  if key == apex.key then return apex.name end
  if key == sunray.key then return sunray.name end
  return key
end

local function assertAt(pos, place, district)
  local result = places.at(pos)
  assert(result, "at returned nil")
  assertEq(result.place, place, "place")
  assertEq(result.district, district, "district")
end

local high = { x = -211, y = -67.1, z = 121.3 }

engineTest("at names a West Coast point through the engine", function()
  useSites(sitesFor({ westCoastZones() }))
  _tr = westCoastTranslation
  assertAt(high, "Apex Fuel", "Sunray Logistics Park")
end)

engineTest("at passes the position through unchanged", function()
  local received
  useSites({ getZonesForPosition = function(_, pos)
    received = pos
    return {}
  end })
  places.at(high)
  assertEq(rawequal(received, high), true)
end)

engineTest("at loads sites once when the module has none", function()
  local loads = 0
  local sites = sitesFor({ engineZone("Depot", 0, 100) })
  gameplay_city = {
    getSites = function() if loads > 0 then return sites end end,
    loadSites = function() loads = loads + 1 end,
  }
  assertAt(high, "Depot")
  assertAt(high, "Depot")
  assertEq(loads, 1)
end)

engineTest("at tries a throwing loader once per level", function()
  local loads = 0
  gameplay_city = {
    getSites = function() return nil end,
    loadSites = function()
      loads = loads + 1
      error("boom")
    end,
  }
  assertEq(places.at(high), nil)
  assertEq(places.at(high), nil)
  assertEq(loads, 1)
end)

engineTest("at returns nil when sites can't be loaded", function()
  local loads = 0
  gameplay_city = {
    getSites = function() return nil end,
    loadSites = function() loads = loads + 1 end,
  }
  assertEq(places.at(high), nil)
  assertEq(places.at(high), nil)
  assertEq(loads, 1)
end)

engineTest("at retries loadSites on a new level and drops the old cache", function()
  local depot = engineZone("Depot", 0, 100)
  local yard = engineZone("Yard", 0, 200)
  local sitesByLevel = { a = sitesFor({ depot, yard }), b = sitesFor({ depot, yard }) }
  local level, loadedLevel, loads = "a", nil, 0
  getCurrentLevelIdentifier = function() return level end
  gameplay_city = {
    getSites = function() if loadedLevel == level then return sitesByLevel[level] end end,
    loadSites = function()
      loads = loads + 1
      loadedLevel = level
    end,
  }
  assertAt(high, "Depot")
  level = "b"
  depot.vertices = vertices(300)
  assertAt(high, "Yard")
  assertEq(loads, 2)
end)

engineTest("at returns nil when getZonesForPosition throws", function()
  useSites({ getZonesForPosition = function() error("boom") end })
  assertEq(places.at(high), nil)
end)

engineTest("at returns nil when a priority lookup throws", function()
  local depot = engineZone("Depot", 0, 100)
  depot.customFields.get = function() error("boom") end
  useSites(sitesFor({ depot }))
  assertEq(places.at(high), nil)
end)

engineTest("at treats a missing priority as 0", function()
  useSites(sitesFor({ engineZone("Old Mill", nil, 100), engineZone("Shire", -10, 200) }))
  assertAt(high, "Old Mill", "Shire")
end)

engineTest("at returns nil without gameplay_city", function()
  assertEq(places.at(high), nil)
end)

engineTest("at uses translateLanguage when _tr is missing", function()
  useSites(sitesFor({ westCoastZones() }))
  translateLanguage = function(key, fallback, force)
    assertEq(fallback, key)
    assertEq(force, true)
    return westCoastTranslation(key)
  end
  assertAt(high, "Apex Fuel", "Sunray Logistics Park")
end)

engineTest("at skips untranslated zone keys but keeps literal names", function()
  useSites(sitesFor({
    engineZone("levels.west_coast_usa.zones.unknown_spot", 5, 100),
    engineZone("levels.custom.region.zones.depot", 4, 100),
    engineZone("Old Mill", 0, 100),
  }))
  _tr = function(key) return key end
  assertAt(high, "Old Mill")
end)

engineTest("at with neither translator keeps literals only", function()
  useSites(sitesFor({ westCoastZones() }))
  assertEq(places.at(high), nil)
  useSites(sitesFor({ engineZone("Old Mill", 0, 100) }))
  assertAt(high, "Old Mill")
end)

engineTest("at passes heights through to the lookup", function()
  local fuel, park = westCoastZones()
  _tr = westCoastTranslation
  useSites({ getZonesForPosition = function(_, pos)
    if math.abs(pos.z - 121.3) < 1 then return { fuel, park } end
    if math.abs(pos.z - 100) < 1 then return { fuel } end
    return {}
  end })
  assertAt(high, "Apex Fuel", "Sunray Logistics Park")
  assertAt({ x = -211, y = -67.1, z = 100 }, "Apex Fuel")
end)

engineTest("at ranks each polygon by its own area", function()
  local small = engineZone(apex.key, 0, 481)
  local large = engineZone(apex.key, 0, 1362)
  local garage = engineZone("Commercial Garage", 0, 900)
  local pointA, pointB = { x = 0, y = 0, z = 0 }, { x = 1, y = 0, z = 0 }
  _tr = westCoastTranslation
  useSites({ getZonesForPosition = function(_, pos)
    if pos == pointA then return { small, garage } end
    return { large, garage }
  end })
  assertAt(pointA, "Apex Fuel")
  assertAt(pointB, "Commercial Garage")
  assertAt(pointA, "Apex Fuel")
end)

engineTest("at keeps raw keys and the level so the map-wide zone is skipped", function()
  local zones, names = {}, {}
  for _, zone in ipairs(fx.points.italy_town.zones) do
    zones[#zones + 1] = engineZone(zone.key, zone.priority, zone.area)
    names[zone.key] = zone.key == "levels.italy.zones.italy" and "意大利" or zone.name
  end
  getCurrentLevelIdentifier = function() return "italy" end
  _tr = function(key) return names[key] or key end
  useSites(sitesFor(zones))
  assertAt(high, "Lucera", "Island Center")
end)

engineTest("at prefers _tr over translateLanguage", function()
  useSites(sitesFor({ westCoastZones() }))
  _tr = westCoastTranslation
  translateLanguage = function() return "Wrong" end
  assertAt(high, "Apex Fuel", "Sunray Logistics Park")
end)

engineTest("at skips a zone key translated to an empty string", function()
  useSites(sitesFor({ engineZone(apex.key, 5, 100), engineZone("Old Mill", 0, 100) }))
  _tr = function(key) if key == apex.key then return "" end return key end
  assertAt(high, "Old Mill")
end)
