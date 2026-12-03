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
