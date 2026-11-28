local sky = require("arcade.sky")
local weather = require("arcade.weather")
local config = require("cnr.config")

local defaultWindow = { releaseAt = 10, limit = 1800 }

local function rng(roll, index)
  return function(m, n)
    if m == nil then return roll end
    if n == nil then return math.min(index, m) end
    return m
  end
end
local function cfg(o) return (config.merge(o)) end

test("arcade sky picks the same sky as before", function()
  local deepEqual = require("cnr.tables").deepEqual
  local rain = cfg({ timeOfDay = "noon", weather = "rain", weatherChanges = true, roundTimeLimitSeconds = 600 })
  assertEq(rain.timeOfDay, "noon")
  local night = cfg({ timeOfDay = "night", weather = "clear", weatherChanges = false, roundTimeLimitSeconds = 0 })
  local expectedRain = {
    time = "noon", weather = "rain", year = 2026, month = 3, day = 1,
    windDir = 0, windSeed = 1, weatherSeed = 1, lightningSeed = 1,
    lightningMinSeconds = 5, lightningMaxSeconds = 20, gameStart = 0.95833333333333337, releaseAt = 10,
    changes = {
      { at = 416.68159665850999, to = "cloudy", forecastFrom = 390.40649429913913 },
    },
    temps = {
      { t = -0.20833333333333337, hour = 6, c = 2.0000626109540756 },
      { t = 0.12499999999999994, hour = 14, c = 5.0000626109540756 },
      { t = 0.79166666666666652, hour = 6, c = 0 },
    },
  }
  local expectedNight = {
    time = "night", weather = "clear", year = 2026, month = 1, day = 1,
    windDir = 0, windSeed = 1, weatherSeed = 1, lightningSeed = 1,
    lightningMinSeconds = 5, lightningMaxSeconds = 20, gameStart = 0.45833333333333331, releaseAt = 10,
    changes = {},
    temps = {
      { t = -0.375, hour = 14, c = 4.0000626109540756 },
      { t = 0.29166666666666663, hour = 6, c = -3.9999373890459244 },
      { t = 0.625, hour = 14, c = 4.0000626109540756 },
      { t = 1.2916666666666665, hour = 6, c = -6 },
      { t = 1.6249999999999998, hour = 14, c = 2 },
      { t = 2.2916666666666665, hour = 6, c = -4.4663680668298014 },
      { t = 2.625, hour = 14, c = 3.5336319331701986 },
      { t = 3.2916666666666665, hour = 6, c = -4.7144672752891061 },
      { t = 3.625, hour = 14, c = 3.2855327247108939 },
      { t = 4.291666666666667, hour = 6, c = -4.5178638508160907 },
      { t = 4.625, hour = 14, c = 3.4821361491839093 },
      { t = 5.291666666666667, hour = 6, c = -6 },
      { t = 5.625, hour = 14, c = 2 },
      { t = 6.291666666666667, hour = 6, c = -6 },
    },
  }
  assertEq(deepEqual(sky.pick(rain, rng(0.5, 2), { releaseAt = 10, limit = 600 }, 2026), expectedRain), true, "rain")
  assertEq(deepEqual(sky.pick(night, rng(0.5, 2), { releaseAt = 10, limit = 0 }, 2026), expectedNight), true, "night")
end)

test("pick rolls a weather seed and a schedule", function()
  local s = sky.pick(cfg(nil), rng(0.5, 1), defaultWindow, 2026)
  assertEq(s.weatherSeed, 1)
  assertEq(type(s.changes), "table"); assertEq(type(s.temps), "table")
  assertEq(#s.temps >= 2, true)
  assertEq(s.releaseAt, 10)
  assertEq(type(s.gameStart), "number")
  local again = weather.build({ time = s.time, weather = s.weather, month = s.month, weatherSeed = 1 }, cfg(nil), nil, defaultWindow)
  assertEq(#s.changes, #again.changes)
  assertEq(s.changes[1].at, again.changes[1].at)
end)

test("strike seed belongs to the picked sky", function()
  local c = cfg({ timeOfDay = "noon", weather = "clear" })
  local rolls = {
    { 1, 365, 184 },
    { 0, 359, 42 },
    { 1, 2147483646, 123 },
    { 1, 2147483646, 456 },
    { 1, 2147483646, 789 },
  }
  local draws = 0
  local function random(min, max)
    draws = draws + 1
    local roll = rolls[draws]
    assertEq(roll ~= nil, true)
    assertEq(min, roll[1]); assertEq(max, roll[2])
    return roll[3]
  end

  local s = sky.pick(c, random, defaultWindow, 2026)
  assertEq(s.windSeed, 123); assertEq(s.weatherSeed, 456)
  assertEq(s.lightningSeed, 789)
  assertEq(draws, #rolls)
  assertEq(sky.payload(s, c, nil).lightningSeed, 789)
  assertEq(sky.payload(s, c, 123.5).lightningSeed, 789)
  assertEq(sky.record(s, c, 123.5).lightningSeed, nil)
end)

test("lightning timing is shared by the original round and late joiners after a host edit", function()
  local c = cfg({ lightningMinSeconds = 5, lightningMaxSeconds = 7 })
  local s = sky.pick(c, rng(0.5, 1), defaultWindow)
  local start = sky.payload(s, c, nil)
  assertEq(start.lightningMinSeconds, 5)
  assertEq(start.lightningMaxSeconds, 7)
  c.lightningMinSeconds, c.lightningMaxSeconds = 2, 3
  local join = sky.payload(s, c, 123.5)
  assertEq(join.lightningMinSeconds, 5)
  assertEq(join.lightningMaxSeconds, 7)
  local nextSky = sky.payload(sky.pick(c, rng(0.5, 1), defaultWindow), c, nil)
  assertEq(nextSky.lightningMinSeconds, 2)
  assertEq(nextSky.lightningMaxSeconds, 3)
end)

test("an older sky sends the default strike intervals regardless of current settings", function()
  local c = cfg({ lightningMinSeconds = 5, lightningMaxSeconds = 5 })
  local p = sky.payload({ weather = "thunderstorm", lightningSeed = 1 }, c, 12)
  assertEq(p.lightningMinSeconds, 5)
  assertEq(p.lightningMaxSeconds, 20)
end)

test("payload carries the schedule", function()
  local changes = { { at = 100, to = "cloudy", forecastFrom = 50 } }
  local temps = { { t = -0.2, hour = 6, c = 3 }, { t = 0.1, hour = 14, c = 9 } }
  local s = { time = "noon", weather = "rain", windDir = 1, windSeed = 1, weatherSeed = 5, changes = changes, temps = temps, gameStart = 0.95, releaseAt = 10 }
  local p = sky.payload(s, cfg(nil), nil)
  assertEq(p.changes, changes); assertEq(p.temps, temps)
  assertEq(p.gameStart, 0.95); assertEq(p.releaseAt, 10)
  assertEq(p.weatherSeed, nil)
  p = sky.payload({ time = "noon", windDir = 1, windSeed = 1 }, cfg(nil), nil)
  assertEq(p.changes, nil); assertEq(p.temps, nil); assertEq(p.gameStart, nil); assertEq(p.releaseAt, nil)
end)

test("random choices are the default and still pick wind", function()
  local s = sky.pick(cfg(nil), rng(0.5, 1), defaultWindow, 2026)
  assertEq(s.time, "sunrise"); assertEq(s.weather, "clear"); assertEq(s.windDir, 0); assertEq(s.windSeed, 1)
  assertEq(s.year, 2026); assertEq(s.month, 1); assertEq(s.day, 1)
end)

test("the date follows the weather", function()
  local s = sky.pick(cfg({ weather = "snow" }), rng(0.5, 1), defaultWindow, 2026)
  assertEq(s.month, 12); assertEq(s.day, 1)
  assertEq(sky.pick(cfg({ weather = "fog" }), rng(0.5, 1), defaultWindow, 2026).month, 10)
  assertEq(sky.pick(cfg({ weather = "rain" }), rng(0.5, 1), defaultWindow, 2026).month, 3)
end)

local DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local WINDOWS = {
  snow = { 62, { [12] = true, [1] = true }, { 12, 1 }, { 1, 31 } },
  fog = { 61, { [10] = true, [11] = true }, { 10, 1 }, { 11, 30 } },
  rain = { 122, { [3] = true, [4] = true, [10] = true, [11] = true }, { 3, 1 }, { 11, 30 } },
  storm = { 122, { [3] = true, [4] = true, [10] = true, [11] = true }, { 3, 1 }, { 11, 30 } },
  thunderstorm = { 153, { [5] = true, [6] = true, [7] = true, [8] = true, [9] = true }, { 5, 1 }, { 9, 30 } },
  clear = { 365, nil, { 1, 1 }, { 12, 31 } },
  cloudy = { 365, nil, { 1, 1 }, { 12, 31 } },
}

test("every date in a window exists and each day comes up once", function()
  for weather, w in pairs(WINDOWS) do
    local total, months, first, last = w[1], w[2], w[3], w[4]
    local seen, count = {}, 0
    for n = 1, total do
      local month, day = sky.date(weather, function(a, b) assertEq(a, 1); assertEq(b, total); return n end)
      assertEq(months == nil or months[month] == true, true)
      assertEq(day >= 1 and day <= DAYS[month], true)
      local key = month * 100 + day
      if not seen[key] then seen[key], count = true, count + 1 end
    end
    assertEq(count, total)
    local m1, d1 = sky.date(weather, function() return 1 end)
    assertEq(m1, first[1]); assertEq(d1, first[2])
    local m2, d2 = sky.date(weather, function() return total end)
    assertEq(m2, last[1]); assertEq(d2, last[2])
  end
  local m, d = sky.date("clear", function() return 60 end)
  assertEq(m, 3); assertEq(d, 1)
end)

test("the year defaults to the server's current year", function()
  assertEq(sky.pick(cfg(nil), rng(0.5, 1), defaultWindow).year, tonumber(os.date("%Y")))
end)

test("fixed choices are kept", function()
  local s = sky.pick(cfg({ timeOfDay = "sunset", weather = "fog" }), rng(0.5, 1), defaultWindow)
  assertEq(s.time, "sunset"); assertEq(s.weather, "fog")
end)

test("random time follows the night chance", function()
  assertEq(sky.pick(cfg({ timeOfDay = "random", nightChancePercent = 100 }), rng(0.99, 1), defaultWindow).time, "night")
  assertEq(sky.pick(cfg({ timeOfDay = "random", nightChancePercent = 0 }), rng(0, 3), defaultWindow).time, "noon")
  assertEq(sky.pick(cfg({ timeOfDay = "random", nightChancePercent = 25 }), rng(0.2499, 1), defaultWindow).time, "night")
  assertEq(sky.pick(cfg({ timeOfDay = "random", nightChancePercent = 25 }), rng(0.25, 1), defaultWindow).time, "sunrise")
end)

test("random weather follows the bad weather chance", function()
  assertEq(sky.pick(cfg({ weather = "random", badWeatherChancePercent = 100 }), rng(0.5, 4), defaultWindow).weather, "snow")
  assertEq(sky.pick(cfg({ weather = "random", badWeatherChancePercent = 0 }), rng(0.5, 2), defaultWindow).weather, "cloudy")
end)

test("thunderstorm is the fifth random bad weather and can be picked directly", function()
  local random = sky.pick(cfg({ weather = "random", badWeatherChancePercent = 25 }), rng(0.2499, 5), defaultWindow)
  assertEq(random.weather, "thunderstorm")
  local fixed = sky.pick(cfg({ weather = "thunderstorm", badWeatherChancePercent = 0 }), rng(0.5, 1), defaultWindow)
  assertEq(fixed.weather, "thunderstorm")
end)

test("hasRandom sees a random time or weather", function()
  assertEq(sky.hasRandom(cfg({ timeOfDay = "noon", weather = "clear" })), false)
  assertEq(sky.hasRandom(cfg(nil)), true)
  assertEq(sky.hasRandom(cfg({ timeOfDay = "noon" })), true)
  assertEq(sky.hasRandom(cfg({ weather = "clear" })), true)
end)

test("payload carries the date and the day length in seconds", function()
  local s = { time = "noon", weather = "snow", year = 2026, month = 12, day = 14, windDir = 1, windSeed = 2 }
  local p = sky.payload(s, cfg(nil), nil)
  assertEq(p.year, 2026); assertEq(p.month, 12); assertEq(p.day, 14); assertEq(p.daySeconds, 1800)
  assertEq(sky.payload(s, cfg({ dayLength = "fast" }), nil).daySeconds, 900)
  assertEq(sky.payload(s, cfg({ dayLength = "slow" }), nil).daySeconds, 7200)
  assertEq(sky.payload(s, cfg({ dayLength = "realtime" }), nil).daySeconds, 86400)
  assertEq(sky.payload(s, cfg({ dayLength = "off" }), nil).daySeconds, nil)
end)

test("payload sends driving only with a weather and the switch on", function()
  local s = { weather = "rain", windDir = 10, windSeed = 5 }
  assertEq(sky.payload(s, cfg({ weather = "rain" }), nil).driving, true)
  assertEq(sky.payload(s, cfg({ weather = "rain", weatherDriving = false }), nil).driving, nil)
  assertEq(sky.payload({ time = "night", windDir = 1, windSeed = 1 }, cfg(nil), nil).driving, nil)
  assertEq(sky.payload(s, cfg({ dayLength = "off" }), nil).daySeconds, nil)
end)

test("a missing sky has no payload", function()
  local c = cfg({ dayLength = "fast", weather = "rain" })
  assertEq(sky.payload(nil, c, nil), nil)
end)

test("payload passes clockSeconds", function()
  assertEq(sky.payload({ time = "noon", windDir = 1, windSeed = 1 }, cfg(nil), 12.5).clockSeconds, 12.5)
end)

test("record keeps the conditions without the wind", function()
  local s = { time = "night", weather = "rain", year = 2026, month = 3, day = 9, windDir = 3, windSeed = 9 }
  local r = sky.record(s, cfg({ weather = "rain", dayLength = "fast" }))
  assertEq(r.time, "night"); assertEq(r.weather, "rain"); assertEq(r.dayLength, "fast"); assertEq(r.driving, true)
  assertEq(r.year, 2026); assertEq(r.month, 3); assertEq(r.day, 9)
  assertEq(r.windSeed, nil); assertEq(r.windDir, nil); assertEq(r.daySeconds, nil)
  assertEq(sky.record({}, cfg(nil)), nil)
end)

test("record gives the worst weather and the start weather", function()
  local s = { weather = "cloudy", changes = { { at = 10, to = "rain" }, { at = 20, to = "storm" }, { at = 30, to = "cloudy" } } }
  local r = sky.record(s, cfg(nil), 35)
  assertEq(r.weather, "storm"); assertEq(r.weatherStart, "cloudy")
  assertEq(sky.record(s, cfg(nil), 15).weather, "rain")
  assertEq(sky.record(s, cfg(nil), 5).weather, "cloudy")
  assertEq(sky.record({ weather = "snow", changes = { { at = 1, to = "fog" } } }, cfg(nil), 5).weather, "snow")
  assertEq(sky.record({ weather = "fog", changes = { { at = 1, to = "snow" } } }, cfg(nil), 5).weather, "fog")
  assertEq(sky.record({ weather = "storm", changes = { { at = 1, to = "clear" } } }, cfg(nil), 5).weather, "storm")
end)

test("record prefers a thunderstorm to snow and keeps the first of equally severe storms", function()
  local s = { weather = "snow", changes = { { at = 1, to = "thunderstorm" }, { at = 2, to = "storm" } } }
  assertEq(sky.record(s, cfg(nil), 1).weather, "thunderstorm")
  assertEq(sky.record(s, cfg(nil), 2).weather, "thunderstorm")
  assertEq(sky.record({ weather = "storm", changes = { { at = 1, to = "thunderstorm" } } }, cfg(nil), 1).weather, "storm")
end)

test("pin: sky.pick keeps the supplied year", function()
  assertEq(sky.pick(cfg(nil), rng(0.5, 1), defaultWindow, 1999).year, 1999)
end)
