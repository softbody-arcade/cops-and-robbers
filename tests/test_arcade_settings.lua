local settings = require("arcade.settings")
local config = require("cnr.config")
local store = require("arcade.store")
dofile("tests/server_boot.lua")

local decl = settings.combine(settings.GLOBAL, config.GAME)
local defaults = {
  headStartSeconds = 7,
  runnerCountdownSeconds = 3,
  resetWaitSeconds = 7,
  catchHoldSeconds = 7,
  catchRadiusMeters = 10,
  catchMaxSpeedKmh = 3,
  stillMaxSpeedKmh = 1,
  copResetMinDistanceMeters = 1000,
  gasStationRadiusMeters = 25,
  copSpawnMinMeters = 50,
  copSpawnMaxMeters = 150,
  explodeOnCatch = false,
  includeModVehicles = false,
  crashSpeedLossKmh = 50,
  crashPenaltySeconds = 10,
  roundTimeLimitSeconds = 1800,
  helicopter = true,
  helicopterArrivalSeconds = 60,
  helicopterUpSeconds = 120,
  helicopterRefuelSeconds = 90,
  excludedModels = {},
  autoNextRound = false,
  autoNextDelaySeconds = 15,
  sightMaxMeters = 400,
  sightGraceSeconds = 1.5,
  sightLiveIntervalSeconds = 1,
  sightNoRouteSeconds = 5,
  sightNoRouteMinMeters = 50,
  assistMinSightPercent = 20,
  sirensAllowed = true,
  carMode = "random",
  timeOfDay = "random",
  nightChancePercent = 25,
  dayLength = "moderate",
  weather = "random",
  badWeatherChancePercent = 25,
  weatherDriving = true,
  weatherChanges = true,
  weatherChangeMinMinutes = 3,
  weatherChangeMaxMinutes = 8,
  lightningMinSeconds = 5,
  lightningMaxSeconds = 20,
  trafficPerPlayer = 0,
  trafficRunnerOnly = false,
}
local raw = {
  lightningMinSeconds = 30, lightningMaxSeconds = 20, copSpawnMinMeters = 200, copSpawnMaxMeters = 100,
  clockSpeed = 2, weather = "map", zzz = 1, aaa = 1,
}

local function sameValues(actual, expected)
  assertEq(serverBoot.encode(actual, true), serverBoot.encode(expected, true))
end

test("global and game declarations preserve the server defaults", function()
  sameValues(decl.DEFAULTS, defaults)
  local globalKeys = {
    "timeOfDay", "nightChancePercent", "dayLength", "weather", "badWeatherChancePercent", "weatherDriving",
    "weatherChanges", "weatherChangeMinMinutes", "weatherChangeMaxMinutes", "lightningMinSeconds",
    "lightningMaxSeconds", "trafficPerPlayer", "autoNextRound", "autoNextDelaySeconds", "includeModVehicles", "excludedModels",
  }
  local expected = {}
  for _, key in ipairs(globalKeys) do expected[key] = defaults[key] end
  sameValues(settings.GLOBAL.DEFAULTS, expected)
end)

test("global and game declarations preserve the server choices", function()
  sameValues(decl.CHOICES, {
    timeOfDay = { sunrise = true, morning = true, noon = true, afternoon = true, sunset = true, night = true, random = true },
    weather = { clear = true, cloudy = true, rain = true, storm = true, fog = true, snow = true, thunderstorm = true, random = true },
    dayLength = { off = true, fast = true, moderate = true, slow = true, realtime = true },
    carMode = { random = true, evolving = true },
  })
end)

local function rejectsDisplay(game, message)
  local ok, err = pcall(settings.combine, settings.GLOBAL, game)
  assertEq(ok, false, message)
  assert(err:find(message, 1, true), err)
end

test("display tables name declared settings", function()
  rejectsDisplay({ SHOW = { unknown = { label = "Unknown" } } }, "Unknown display setting unknown")
  rejectsDisplay({ SHOW_EXTRA = { unknown = { help = "Unknown" } } }, "Unknown display setting unknown")
  rejectsDisplay({ LAYOUT = { { title = "Round", keys = { "unknown" } } } }, "Unknown display setting unknown")
  rejectsDisplay({ OWN_CONTROLS = { unknown = "round" } }, "Unknown display setting unknown")
end)

test("display conditions name declared settings even inside nested alternatives", function()
  local condition = { any = { { key = "autoNextRound", is = true }, { any = { { key = "unknown", is = true } } } } }
  rejectsDisplay({ DEFAULTS = { delay = 15 }, SHOW = { delay = { when = condition } } }, "Unknown display setting unknown")
  rejectsDisplay({ DEFAULTS = { delay = 15 }, SHOW = { delay = { vary = { when = condition } } } }, "Unknown display setting unknown")
  rejectsDisplay({ SHOW_EXTRA = { trafficPerPlayer = { vary = { when = condition } } } }, "Unknown display setting unknown")
end)

test("display options have the same values as server choices", function()
  local function checkOptions(options)
    rejectsDisplay({
      DEFAULTS = { track = "short" },
      CHOICES = { track = { short = true, long = true } },
      SHOW = { track = { options = options } },
    }, "Choices differ for track")
  end
  checkOptions({ { "short", "Short" } })
  checkOptions({ { "short", "Short" }, { "long", "Long" }, { "extra", "Extra" } })
end)

test("display choices require options", function()
  rejectsDisplay({
    DEFAULTS = { track = "short" }, CHOICES = { track = { short = true } },
    SHOW = { track = { label = "Track" } },
  }, "Missing options for track")
end)

test("an explicit choice display requires options", function()
  rejectsDisplay({
    DEFAULTS = { track = "short" }, SHOW = { track = { kind = "choice" } },
  }, "Missing options for track")
end)

test("display options must be an array", function()
  rejectsDisplay({
    DEFAULTS = { track = "short" }, CHOICES = { track = { short = true } },
    SHOW = { track = { options = { { "short", "Short" }, extra = { "short", "Short" } } } },
  }, "Choices differ for track")
end)

test("display options cannot duplicate values", function()
  rejectsDisplay({
    DEFAULTS = { track = "short" }, CHOICES = { track = { short = true } },
    SHOW = { track = { options = { { "short", "Short" }, { "short", "Short again" } } } },
  }, "Duplicate option short for track")
end)

test("a declaration cannot replace another declaration's display entry", function()
  rejectsDisplay({ SHOW = { autoNextDelaySeconds = { label = "Delay" } } },
    "Display setting autoNextDelaySeconds belongs to another declaration")
end)

test("a display extra requires a display entry", function()
  rejectsDisplay({ SHOW_EXTRA = { autoNextRound = { help = "Rounds" } } },
    "Display extra without a setting autoNextRound")
end)

test("display extras allow wording and notes only", function()
  rejectsDisplay({ SHOW_EXTRA = { trafficPerPlayer = { label = "Traffic" } } }, "Invalid display extra label for trafficPerPlayer")
  local combined = settings.combine(settings.GLOBAL, { SHOW_EXTRA = { trafficPerPlayer = { note = "statusMessage" } } })
  assertEq(combined.DEFAULTS.trafficPerPlayer, 0)
end)

test("panel range endpoints are accepted when companion settings allow them", function()
  local fixture = assert(io.open("tests/fixtures/panel_settings_2_19.json", "r"))
  local groups = decodeJson(fixture:read("*a")).groups
  fixture:close()
  local companions = {
    copSpawnMinMeters = { copSpawnMaxMeters = 150 },
    copSpawnMaxMeters = { copSpawnMinMeters = 0 },
    weatherChangeMinMinutes = { weatherChangeMaxMinutes = 8 },
    weatherChangeMaxMinutes = { weatherChangeMinMinutes = 1 },
    lightningMinSeconds = { lightningMaxSeconds = 20 },
    lightningMaxSeconds = { lightningMinSeconds = 1 },
  }
  for _, group in ipairs(groups) do
    for _, item in ipairs(group.items) do
      for _, endpoint in ipairs({ "min", "max" }) do
        if type(item[endpoint]) == "number" then
          local updated, err = settings.setValue(companions[item.key] or {}, item.key, tostring(item[endpoint]), decl)
          assert(updated, err)
        end
      end
    end
  end
  local rejected, err = settings.setValue({ copSpawnMinMeters = 50 }, "copSpawnMaxMeters", "0", decl)
  assertEq(rejected, nil)
  assertEq(err, "Invalid value for copSpawnMaxMeters: 0")
  local accepted = assert(settings.setValue({ copSpawnMinMeters = 0 }, "copSpawnMaxMeters", "0", decl))
  assertEq(accepted.copSpawnMaxMeters, 0)
end)

test("duplicate declarations fail even when the shared default is false", function()
  local ok = pcall(settings.combine, settings.GLOBAL, { DEFAULTS = { autoNextRound = true } })
  assertEq(ok, false)
end)

test("game timing ranges require positive whole seconds at both ends", function()
  local combined = settings.combine(settings.GLOBAL, {
    DEFAULTS = { fooMinSeconds = 2, fooMaxSeconds = 4 },
    TIMING_RANGES = { fooMinSeconds = "fooMaxSeconds" },
  })
  for _, key in ipairs({ "fooMinSeconds", "fooMaxSeconds" }) do
    assertEq(combined.WHOLE[key], true, key)
    assertEq(combined.POSITIVE[key], true, key)
  end
  local cfg, warnings = settings.merge({ fooMinSeconds = 1.5 }, combined)
  assertEq(cfg.fooMinSeconds, 2)
  sameValues(warnings, { "fooMinSeconds has invalid value 1.5, using 2" })
end)

test("an override with the wrong type fails with the setting name", function()
  local ok, err = pcall(settings.combine, settings.GLOBAL, { OVERRIDES = { autoNextRound = "yes" } })
  assertEq(ok, false)
  assert(err:find("autoNextRound", 1, true), err)
end)

test("an override outside the global choices fails with the setting name", function()
  local ok, err = pcall(settings.combine, settings.GLOBAL, { OVERRIDES = { weather = "hail" } })
  assertEq(ok, false)
  assert(err:find("weather", 1, true), err)
end)

test("overrides change only the chosen global default for this game", function()
  local combined = settings.combine(settings.GLOBAL, { DEFAULTS = {}, OVERRIDES = { weather = "rain" } })
  local expected = {}
  for key, value in pairs(settings.GLOBAL.DEFAULTS) do expected[key] = value end
  expected.weather = "rain"
  sameValues(combined.DEFAULTS, expected)
  assertEq(settings.GLOBAL.DEFAULTS.weather, "random")
  local cfg, warnings = settings.merge({ weather = "map" }, combined)
  assertEq(cfg.weather, "rain")
  assertEq(warnings[1], "weather has invalid value map, using rain")
end)

test("merge preserves the corrected config, warnings and their defined order", function()
  local cfg, warnings = settings.merge(raw, decl)
  local expected = {}
  for key, value in pairs(defaults) do expected[key] = value end
  expected.copSpawnMinMeters, expected.copSpawnMaxMeters = 200, 200
  expected.lightningMinSeconds, expected.lightningMaxSeconds = 30, 30
  sameValues(cfg, expected)

  local cop = "copSpawnMaxMeters (100) is below copSpawnMinMeters, using 200"
  local timing = "lightningMaxSeconds (20) is below lightningMinSeconds, using 30"
  local expectedWarnings = {
    "weather has invalid value map, using random", "unknown setting aaa ignored",
    "unknown setting clockSpeed ignored", "unknown setting zzz ignored", cop, timing,
  }
  local index = {}
  for i, warning in ipairs(warnings) do index[warning] = i end
  table.sort(warnings)
  table.sort(expectedWarnings)
  sameValues(warnings, expectedWarnings)
  assert(index["unknown setting aaa ignored"] < index["unknown setting clockSpeed ignored"])
  assert(index["unknown setting clockSpeed ignored"] < index["unknown setting zzz ignored"])
  assert(index[cop] < index[timing])
  local corrected, ordered = settings.merge({ copSpawnMaxMeters = 10, lightningMinSeconds = 30 }, decl)
  assertEq(corrected.copSpawnMaxMeters, 50)
  sameValues(ordered, { "copSpawnMaxMeters (10) is below copSpawnMinMeters, using 50", timing })
end)

test("an invalid value keeps the original error text", function()
  local updated, err = settings.setValue(raw, "lightningMinSeconds", "0", decl)
  assertEq(updated, nil)
  assertEq(err, "Invalid value for lightningMinSeconds: 0")
end)

local copyName = "game.json.corrupt-20261128-101500"
local warning = "game.json is not valid JSON, using defaults; "
local kept = warning .. "kept a copy as " .. copyName

local function withSettings(bytes, check)
  local env = serverBoot.boot({ files = { ["game.json"] = bytes } })
  local path = env.dir .. "game.json"
  local logs = {}
  local service = settings.new(path, decl, function(line) logs[#logs + 1] = line end)
  local date, copy = os.date, FS.Copy
  os.date = function(format)
    assertEq(format, "%Y%m%d-%H%M%S")
    return "20261128-101500"
  end
  local ok, err = pcall(check, service, path, env.dir .. copyName, logs)
  os.date, FS.Copy = date, copy
  env.cleanup()
  assert(ok, err)
end

test("corrupt settings warnings use basenames with backslash paths", function()
  local env = serverBoot.boot()
  local directory = env.dir .. "settings\\"
  local path = directory .. "game.json"
  local backup = directory .. copyName
  local logs = {}
  local date = os.date
  os.date = function() return "20261128-101500" end
  local ok, err = pcall(function()
    FS.CreateDirectory(directory)
    assert(store.write(path, "{broken"))
    local service = settings.new(path, decl, function(line) logs[#logs + 1] = line end)
    sameValues(service:load(), defaults)
    sameValues(logs, { kept })
    assertEq(store.read(backup), "{broken")
  end)
  os.date = date
  env.cleanup()
  assert(ok, err)
end)

test("an unreadable settings file loads defaults and logs why", function()
  withSettings('{"headStartSeconds":3}', function(service, path, _, logs)
    local open = io.open
    io.open = function(name, mode)
      if name == path then return nil, path .. ": read denied", 13 end
      return open(name, mode)
    end
    local ok, live = pcall(service.load, service)
    io.open = open
    assert(ok, live)
    assertEq(live.headStartSeconds, defaults.headStartSeconds)
    assertEq(logs[1], "game.json could not be read, using defaults: " .. path .. ": read denied")
  end)
end)

test("broken settings keep their exact bytes and reuse the copy on reload", function()
  local bytes = "{broken\r\n"
  withSettings(bytes, function(service, path, backup, logs)
    sameValues(service:load(), defaults)
    assertEq(store.read(backup), bytes)
    assertEq(store.read(path), bytes)
    FS.Copy = function() error("identical settings were copied twice") end
    sameValues(service:load(), defaults)
    sameValues(logs, { kept, kept })
    assertEq(FS.Exists(backup .. "-2"), false)
  end)
end)

test("distinct broken settings in the same second keep separate copies", function()
  withSettings("{first", function(service, path, backup, logs)
    service:load()
    store.write(path, "{second")
    service:load()
    service:load()
    assertEq(store.read(backup), "{first")
    assertEq(store.read(backup .. "-2"), "{second")
    assertEq(store.read(path), "{second")
    assertEq(FS.Exists(backup .. "-3"), false)
    sameValues(logs, { kept, kept .. "-2", kept .. "-2" })
  end)
end)

test("settings reuse the newest numeric collision suffix and archive bytes that return", function()
  withSettings("{newest", function(service, path, backup, logs)
    local old = path .. ".corrupt-20261127-101500"
    assert(store.write(old, "{older"))
    assert(store.write(old .. "-9", "{older"))
    assert(store.write(old .. "-10", "{newest"))
    assert(store.write(old .. "-11.tmp", "{ignored"))
    sameValues(service:load(), defaults)
    sameValues(logs, { warning .. "kept a copy as game.json.corrupt-20261127-101500-10" })
    assertEq(FS.Exists(backup), false)

    assert(store.write(path, "{older"))
    sameValues(service:load(), defaults)
    assertEq(store.read(backup), "{older")
    assertEq(store.read(old .. "-10"), "{newest")
    assertEq(logs[2], kept)

    assert(store.write(path, "{newest"))
    sameValues(service:load(), defaults)
    assertEq(store.read(backup .. "-2"), "{newest")
    assertEq(store.read(backup), "{older")
    assertEq(logs[3], kept .. "-2")
  end)
end)

test("a failed archive listing still keeps a fresh copy without overwriting", function()
  withSettings("{broken", function(service, path, backup, logs)
    assert(store.write(backup, "{previous"))
    for i, list in ipairs({ function() error("listing denied") end, function() return nil end }) do
      FS.ListFiles = list
      sameValues(service:load(), defaults)
      assertEq(logs[#logs], kept .. "-" .. (i + 1))
      assertEq(store.read(backup .. "-" .. (i + 1)), "{broken")
      assertEq(store.read(path), "{broken")
      assertEq(store.read(backup), "{previous")
    end
  end)
end)

test("a corrupt archive pointing to the primary cannot stand in for a backup", function()
  withSettings("{broken", function(service, path, backup, logs)
    assert(os.execute("ln -s '" .. path .. "' '" .. backup .. "'"))
    sameValues(service:load(), defaults)
    assertEq(store.read(path), "{broken")
    assertEq(logs[#logs], kept .. "-2")
    assertEq(store.read(backup .. "-2"), "{broken")
    local primary = assert(io.open(path, "wb"))
    assert(primary:write("{}"))
    assert(primary:close())
    assertEq(store.read(backup), "{}")
    assertEq(store.read(backup .. "-2"), "{broken")
  end)
end)

test("an archive symlink to a different file cannot stand in for a backup", function()
  withSettings("{broken", function(service, path, backup, logs)
    local other = path .. ".other"
    assert(store.write(other, "{broken"))
    assert(os.execute("ln -s '" .. other .. "' '" .. backup .. "'"))
    sameValues(service:load(), defaults)
    assertEq(logs[#logs], kept .. "-2")
    assertEq(store.read(backup .. "-2"), "{broken")
    assert(store.write(other, "{}"))
    assertEq(store.read(backup), "{}")
    assertEq(store.read(backup .. "-2"), "{broken")
  end)
end)

test("an archive written during clock rollback remains newest after restart", function()
  withSettings("{new", function(service, path, backup, logs)
    local future = path .. ".corrupt-20261129-101500"
    local expected = warning .. "kept a copy as game.json.corrupt-20261129-101500-2"
    assert(store.write(future, "{previous"))
    sameValues(service:load(), defaults)
    local restarted = settings.new(path, decl, function(line) logs[#logs + 1] = line end)
    sameValues(restarted:load(), defaults)
    sameValues(restarted:load(), defaults)
    sameValues(logs, { expected, expected, expected })
    assertEq(FS.Exists(backup), false)
    assertEq(FS.Exists(future .. "-3"), false)
    assertEq(store.read(future .. "-2"), "{new")
    assertEq(store.read(future), "{previous")
  end)
end)

test("same-second archive allocation carries arbitrarily large decimal suffixes", function()
  withSettings("{new", function(service, path, backup, logs)
    local previous = "-" .. string.rep("9", 30)
    local nextSuffix = "-1" .. string.rep("0", 30)
    assert(store.write(backup .. previous, "{previous"))
    sameValues(service:load(), defaults)
    sameValues(service:load(), defaults)
    sameValues(logs, { kept .. nextSuffix, kept .. nextSuffix })
    assertEq(store.read(backup .. previous), "{previous")
    assertEq(store.read(backup .. nextSuffix), "{new")
    assertEq(store.read(path), "{new")
  end)
end)

test("a gap in same-second archives keeps their numeric order", function()
  withSettings("{new", function(service, path, backup, logs)
    assert(store.write(backup .. "-2", "{previous"))
    sameValues(service:load(), defaults)
    sameValues(service:load(), defaults)
    assertEq(store.read(backup .. "-2"), "{previous")
    assertEq(store.read(backup .. "-3"), "{new")
    sameValues(logs, { kept .. "-3", kept .. "-3" })
  end)
end)

test("settings changed before the copy leave no rejected stage", function()
  withSettings("{broken", function(service, path, backup, logs)
    local stage = path .. ".corrupt-staging"
    local exists = FS.Exists
    FS.Exists = function(name)
      if name == stage then assert(store.write(path, "{changed")) end
      return exists(name)
    end
    sameValues(service:load(), defaults)
    FS.Exists = exists
    assertEq(store.read(path), "{changed")
    assertEq(exists(stage), false)
    assertEq(exists(backup), false)
    assertEq(logs[1], warning .. "could not keep a copy: config changed before archival")
    sameValues(service:load(), defaults)
    assertEq(store.read(backup), "{changed")
  end)
end)

test("an interrupted snapshot cannot become a reusable archive after restart", function()
  withSettings("{partial extra", function(service, path, backup, logs)
    local copy = FS.Copy
    local interrupted
    FS.Copy = function(_, dst)
      interrupted = dst
      assert(store.write(dst, "{partial"))
      return false, "interrupted"
    end
    sameValues(service:load(), defaults)
    FS.Copy = copy
    assertEq(store.read(path), "{partial extra")
    assertEq(logs[1], warning .. "could not keep a copy: interrupted")
    assertEq(FS.Exists(backup), false)
    assert(interrupted and interrupted ~= backup)
    assertEq(store.read(interrupted), "{partial")

    assert(store.write(path, "{partial"))
    local restarted = settings.new(path, decl, function(line) logs[#logs + 1] = line end)
    sameValues(restarted:load(), defaults)
    assertEq(store.read(backup), "{partial")
    assertEq(logs[2], kept)
  end)
end)

test("a copy whose bytes differ from the config stays staged", function()
  withSettings("{broken", function(service, path, backup, logs)
    local stage = path .. ".corrupt-staging"
    FS.Copy = function(_, dst) return store.write(dst, "{other") end
    sameValues(service:load(), defaults)
    assertEq(store.read(path), "{broken")
    assertEq(store.read(stage), "{other")
    assertEq(FS.Exists(backup), false)
    assertEq(logs[1], warning .. "could not keep a copy: staged copy does not contain the config bytes")
  end)
end)

test("a failed publication leaves a replacement at the staging pathname", function()
  withSettings("{broken", function(service, path, backup, logs)
    local stage = path .. ".corrupt-staging"
    local execute = os.execute
    os.execute = function(command)
      if command:match("^link ") then
        assert(os.rename(stage, stage .. ".previous"))
        assert(store.write(stage, "{competing"))
        return nil, "exit", 1
      end
      return execute(command)
    end
    local ok, live = pcall(service.load, service)
    os.execute = execute
    assert(ok, live)
    sameValues(live, defaults)
    assertEq(store.read(stage), "{competing")
    assertEq(store.read(stage .. ".previous"), "{broken")
    assertEq(FS.Exists(backup), false)
    assertEq(logs[1], warning .. "could not keep a copy: could not publish the staged archive without overwriting")
  end)
end)

test("publishing an archive preserves a competing destination and tries a new suffix", function()
  withSettings("{broken", function(service, path, backup, logs)
    local execute, rename = os.execute, FS.Rename
    local raced = false
    local function compete()
      if raced then return end
      raced = true
      local competing = assert(io.open(backup, "wb"))
      assert(competing:write("{competing"))
      assert(competing:close())
    end
    os.execute = function(command)
      if command:match("^link ") then compete() end
      return execute(command)
    end
    FS.Rename = function(src, dst)
      if dst == backup then compete() end
      return rename(src, dst)
    end
    local ok, live = pcall(service.load, service)
    os.execute, FS.Rename = execute, rename
    assert(ok, live)
    sameValues(live, defaults)
    assertEq(raced, true)
    assertEq(store.read(backup), "{competing")
    assertEq(store.read(backup .. "-2"), "{broken")
    assertEq(store.read(path), "{broken")
    assertEq(logs[1], kept .. "-2")
  end)
end)

for _, failure in ipairs({ "missing", "throwing" }) do
  for _, platform in ipairs({ "POSIX", "Windows" }) do
    test(platform .. " " .. failure .. " independence checks still allow a new archive", function()
      withSettings("{broken", function(service, path, backup, logs)
        assert(store.write(backup, "{broken"))
        FS.ListFiles = function() return { copyName } end
        local popen, execute, config = io.popen, os.execute, package.config
        local unavailable
        if failure == "throwing" then unavailable = function() error("inspection unavailable") end end
        if platform == "Windows" then
          package.config = "\\"
          os.execute = unavailable
          FS.Copy = function(src, dst)
            assert(FS.Exists(dst) == false)
            return store.write(dst, assert(store.read(src)))
          end
        else
          io.popen = unavailable
        end
        local ok, live = pcall(service.load, service)
        io.popen, os.execute, package.config = popen, execute, config
        assert(ok, live)
        sameValues(live, defaults)
        assertEq(store.read(backup), "{broken")
        assertEq(store.read(backup .. "-2"), "{broken")
        assertEq(store.read(path), "{broken")
        assertEq(logs[1], kept .. "-2")
      end)
    end)
  end
end

test("copy failure logs the error and loads defaults", function()
  withSettings("{broken", function(service, path, backup, logs)
    local called = false
    FS.Copy = function(src, dst)
      assertEq(src, path)
      assert(dst ~= backup)
      assertEq(FS.Exists(dst), false)
      called = true
      return nil, "denied"
    end
    sameValues(service:load(), defaults)
    assertEq(called, true)
    sameValues(logs, { warning .. "could not keep a copy: denied" })
    assertEq(store.read(path), "{broken")
  end)
end)

test("a copy failure without an error message still loads defaults", function()
  withSettings("{broken", function(service, path, backup, logs)
    FS.Copy = function() return nil end
    sameValues(service:load(), defaults)
    sameValues(logs, { warning .. "could not keep a copy: nil" })
  end)
end)

test("an empty settings file keeps an empty copy", function()
  withSettings("", function(service, path, backup, logs)
    sameValues(service:load(), defaults)
    assertEq(store.read(backup), "")
    assertEq(store.read(path), "")
    sameValues(logs, { kept })
  end)
end)

test("missing and valid settings load without making a copy", function()
  withSettings(nil, function(service, path, backup, logs)
    sameValues(service:load(), defaults)
    assertEq(FS.Exists(backup), false)
    store.write(path, '{"headStartSeconds":3}')
    assertEq(service:load().headStartSeconds, 3)
    assertEq(FS.Exists(backup), false)
    sameValues(logs, {})
  end)
end)

local savedSettingsBytes = '{"headStartSeconds":3,"weather":"rain"}\n'

test("settings load restores an interrupted save and later edits preserve its values", function()
  withSettings(nil, function(service, path, _, logs)
    local backup = path .. ".saving-backup"
    assert(store.write(backup, savedSettingsBytes))
    sameValues(select(3, service:load()), { headStartSeconds = 3, weather = "rain" })
    assertEq(store.read(path), savedSettingsBytes)
    assertEq(FS.Exists(backup), false)
    assert(logs[1] and logs[1]:find("restored", 1, true) and logs[1]:find(backup, 1, true))
    assert(service:set("headStartSeconds", "9"))
    sameValues(store.decode(path), { headStartSeconds = 9, weather = "rain" })
  end)
end)

test("settings load keeps a primary published during recovery", function()
  withSettings(nil, function(service, path)
    local backup = path .. ".saving-backup"
    local newer = '{"headStartSeconds":11}'
    assert(store.write(backup, savedSettingsBytes))
    local function competingSave()
      local file = assert(io.open(path, "wb"))
      assert(file:write(newer))
      assert(file:close())
    end
    local rename, copy = os.rename, FS.Copy
    os.rename = function(from, to)
      if from == backup and to == path then competingSave() end
      return rename(from, to)
    end
    FS.Copy = function(from, to)
      if from == backup and to == path then competingSave() end
      return copy(from, to)
    end
    local ok, live = pcall(service.load, service)
    os.rename, FS.Copy = rename, copy
    assert(ok, live)
    assertEq(store.read(path), newer)
    assertEq(store.read(backup), savedSettingsBytes)
    assertEq(live.headStartSeconds, 11)
  end)
end)

for _, operation in ipairs({ "Exists", "IsFile" }) do
  test("settings recovery handles an exception from " .. operation, function()
    withSettings(nil, function(service, path, _, logs)
      local backup = path .. ".saving-backup"
      assert(store.write(backup, savedSettingsBytes))
      local original = FS[operation]
      FS[operation] = function(name)
        if name == backup then error("inspection failed") end
        return original(name)
      end
      local ok, live = pcall(service.load, service)
      FS[operation] = original
      assert(ok, live)
      sameValues(live, defaults)
      assertEq(store.read(backup), savedSettingsBytes)
      assert(logs[1]:find(backup, 1, true) and logs[1]:find("inspection failed", 1, true))
    end)
  end)
end

test("settings restart after a partial recovery copy keeps the intact backup", function()
  withSettings("{", function(service, path, corruptCopy)
    local backup = path .. ".saving-backup"
    assert(store.write(backup, savedSettingsBytes))
    sameValues(service:load(), defaults)
    assertEq(store.read(backup), savedSettingsBytes)
    assertEq(store.read(corruptCopy), "{")
  end)
end)

test("settings load leaves a directory at the backup path", function()
  withSettings(nil, function(service, path, _, logs)
    local backup = path .. ".saving-backup"
    FS.CreateDirectory(backup)
    assert(store.write(backup .. "/sentinel", "keep"))
    sameValues(service:load(), defaults)
    assertEq(store.read(backup .. "/sentinel"), "keep")
    assertEq(FS.Exists(path), false)
    assert(logs[1] and logs[1]:find(backup, 1, true))
    assertEq(table.concat(logs):find("restored", 1, true), nil)
  end)
end)

test("settings load reports a failed restore and keeps the backup bytes", function()
  withSettings(nil, function(service, path, _, logs)
    local backup = path .. ".saving-backup"
    assert(store.write(backup, savedSettingsBytes))
    local copy = FS.Copy
    FS.Copy = function(from, to)
      if from == backup and to == path then return nil, "restore denied" end
      return copy(from, to)
    end
    local ok, live = pcall(service.load, service)
    FS.Copy = copy
    assert(ok, live)
    sameValues(live, defaults)
    assert(logs[1] and logs[1]:find("restore denied", 1, true) and logs[1]:find(backup, 1, true))
    assertEq(FS.Exists(path), false)
    assertEq(store.read(backup), savedSettingsBytes)
    assertEq(service:set("headStartSeconds", "9"), nil)
    assertEq(store.read(backup), savedSettingsBytes)
  end)
end)

for _, primary in ipairs({ "valid", "malformed", "unreadable" }) do
  test("settings load gives a " .. primary .. " primary precedence over its backup", function()
    local bytes = primary == "malformed" and "{broken" or '{"headStartSeconds":11}'
    withSettings(bytes, function(service, path, corruptCopy, logs)
      local backup = path .. ".saving-backup"
      assert(store.write(backup, savedSettingsBytes))
      local open = io.open
      io.open = function(name, mode)
        if primary == "unreadable" and name == path then return nil, "read denied", 13 end
        return open(name, mode)
      end
      local ok, live = pcall(service.load, service)
      io.open = open
      assert(ok, live)
      assertEq(live.headStartSeconds, primary == "valid" and 11 or defaults.headStartSeconds)
      assertEq(store.read(path), bytes)
      assertEq(store.read(backup), savedSettingsBytes)
      assertEq(FS.Exists(corruptCopy), primary == "malformed")
      assertEq(#logs, primary == "valid" and 0 or 1)
    end)
  end)
end

test("saving a raw edit preserves unknowns and drops retired entries", function()
  local env = serverBoot.boot({ config = serverBoot.encode(raw) })
  local path = env.dir .. "config.json"
  local logs = {}
  local service = settings.new(path, decl, function(line) logs[#logs + 1] = line end)
  local cfg, warnings, loaded = service:load()
  sameValues(loaded, raw)
  assertEq(cfg.lightningMaxSeconds, 30)
  assertEq(#warnings, 6)
  assertEq(#logs, #warnings)
  for i, warning in ipairs(warnings) do assertEq(logs[i], "config: " .. warning) end
  service:save(assert(settings.setValue(loaded, "headStartSeconds", "9", decl)))
  local saved = store.decode(path)
  env.cleanup()
  sameValues(saved, {
    headStartSeconds = 9, lightningMinSeconds = 30, lightningMaxSeconds = 20,
    copSpawnMinMeters = 200, copSpawnMaxMeters = 100, zzz = 1, aaa = 1,
  })
end)

for _, case in ipairs({
  { "fooSeconds", { DEFAULTS = { fooSeconds = -1 }, POSITIVE = { fooSeconds = true } } },
  { "bMeters", { DEFAULTS = { aMeters = 10, bMeters = 5 }, RANGES = { aMeters = "bMeters" } } },
  { "bMeters", { DEFAULTS = { aMeters = 10, bMeters = false }, RANGES = { aMeters = "bMeters" } } },
  { "nightChancePercent", { OVERRIDES = { nightChancePercent = 150 } } },
  { "lightningMinSeconds", { OVERRIDES = { lightningMinSeconds = 0.5 } } },
  { "lightningMinSeconds", { OVERRIDES = { lightningMinSeconds = 60 } } },
  { "excludedModels", { OVERRIDES = { excludedModels = { a = 1 } } } },
  { "missingSeconds", { DEFAULTS = { endSeconds = 5 }, TIMING_RANGES = { missingSeconds = "endSeconds" } } },
  { "laps", { DEFAULTS = { laps = "one" }, WHOLE = { laps = true } } },
  { "unsupported", { DEFAULTS = { unsupported = function() end } } },
}) do
  test("combine rejects invalid defaults naming " .. case[1], function()
    local ok, err = pcall(settings.combine, settings.GLOBAL, case[2])
    assertEq(ok, false)
    assert(err:find(case[1], 1, true), err)
  end)
end

test("set reads later disk edits and drops retired entries", function()
  withSettings('{"headStartSeconds":3}', function(service, path)
    service:load()
    store.write(path, '{"headStartSeconds":3,"clockSpeed":2,"lastSeenIntervalSeconds":3,"timeOfDay":"map","weather":"map","catchRadiusMeters":18,"custom":"host"}')
    assertEq(service:set("headStartSeconds", "9"), true)
    sameValues(store.decode(path), { headStartSeconds = 9, catchRadiusMeters = 18, custom = "host" })
    assertEq(service:get("catchRadiusMeters"), 18)
    assertEq(service:effective().headStartSeconds, 9)
  end)
end)

test("apply starts from an empty object when the file is missing", function()
  withSettings(nil, function(service, path)
    service:load()
    sameValues(service:apply({ headStartSeconds = 9, weather = "rain" }), { "headStartSeconds", "weather" })
    sameValues(store.decode(path), { headStartSeconds = 9, weather = "rain" })
    assertEq(service:get("weather"), "rain")
  end)
end)

for _, action in ipairs({ "set", "apply" }) do
  for _, failure in ipairs({ "corrupt", "unreadable", "rename" }) do
    test(action .. " keeps the file and live value on " .. failure, function()
      local bytes = '{"headStartSeconds":3}'
      withSettings(bytes, function(service, path, _, logs)
        service:load()
        if failure == "corrupt" then
          bytes = "{broken"
          store.write(path, bytes)
        end
        local open, rename = io.open, FS.Rename
        if failure == "unreadable" then
          io.open = function(name, mode)
            if name == path then return nil, "read denied", 13 end
            return open(name, mode)
          end
        elseif failure == "rename" then
          FS.Rename = function() return false, "rename denied" end
        end
        local called, ok, err = pcall(function()
          if action == "set" then return service:set("headStartSeconds", "9") end
          return service:apply({ headStartSeconds = 9 })
        end)
        io.open, FS.Rename = open, rename
        assert(called, ok)
        assertEq(ok, nil)
        assertEq(type(err), "string")
        assertEq(service:get("headStartSeconds"), 3)
        assertEq(store.read(path), bytes)
        local reason = ({
          corrupt = "game.json is not valid JSON", unreadable = "read denied", rename = "rename denied",
        })[failure]
        assertEq(err, failure == "corrupt" and reason or "Could not save game.json")
        assertEq(logs[#logs], "could not save game.json: " .. reason)
      end)
    end)
  end
end

test("a snapshot owns its settings and its model list", function()
  withSettings('{"excludedModels":["pickup"]}', function(service)
    service:load()
    local snapshot = service:snapshot()
    snapshot.excludedModels[1] = "pigeon"
    snapshot.headStartSeconds = 100
    assertEq(service:get("excludedModels")[1], "pickup")
    assertEq(service:get("headStartSeconds"), 7)
  end)
end)

test("a declaration without general ranges still enforces its timing ranges", function()
  local cfg = settings.merge({ lightningMinSeconds = 30 }, settings.GLOBAL)
  assertEq(cfg.lightningMaxSeconds, 30)
end)
