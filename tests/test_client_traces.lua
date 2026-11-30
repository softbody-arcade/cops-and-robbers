dofile("tests/client_trace.lua")

local entry = "arcade"

local function setup(env, sky, phase)
  env.fire("cnr_roundSetup", {
    role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc",
    phase = phase or "prep", runnerPos = { x = 0, y = 0, z = 0 }, sky = sky,
  })
end

local function roundEnd(env)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", runnerId = 2, survivedSeconds = 30 })
end

local function rainRound(env)
  setup(env, { time = "night", weather = "rain", driving = true, windDir = 90, windSeed = 7 }, "running")
  env.tick(4, 1)
  assertEq(env.sky.locked, true)
  assert(env.sky.objects.cnr_precipitation and env.sky.objects.cnr_rain_sound)
end

local function effect(lines, fragment, after, sameLine)
  for i = (after or 0) + 1, #lines do
    if lines[i]:find(fragment, 1, true) and (not sameLine or lines[i]:find(sameLine, 1, true)) then
      return i
    end
  end
  error("missing trace effect: " .. fragment .. (sameLine and " with " .. sameLine or ""), 2)
end

local function assertNoStateWrites(lines, after)
  for i = after + 1, #lines do
    assert(not lines[i]:find("core_environment.setState ", 1, true), lines[i])
  end
end

local function rainDeletes(lines)
  local precipitation = effect(lines, 'call "cnr_precipitation" "delete"')
  return effect(lines, 'call "cnr_rain_sound" "delete"', precipitation)
end

local function check(name, steps)
  return clientTraceCheck(name, { entry = entry, steps = steps })
end

test("clear_day", function()
  local lines = check("clear_day", function(env)
    setup(env, {
      time = "noon", weather = "clear", daySeconds = 1800, year = 2026, month = 7, day = 14,
      windDir = 90, windSeed = 7, lightningSeed = 55, lightningMinSeconds = 5, lightningMaxSeconds = 20,
      clockSeconds = 0, changes = {}, gameStart = 23 / 24, releaseAt = 8,
      temps = {
        { t = -5 / 24, hour = 6, c = 20 },
        { t = 3 / 24, hour = 14, c = 31 },
        { t = 19 / 24, hour = 6, c = 21 },
      },
    })
    env.tick(4, 1)
    env.fire("cnr_countdown", { seconds = 3 })
    env.tick(3, 3)
    env.fire("cnr_runnerGo", { headStartSeconds = 5 })
    env.tick(5, 5)
    env.fire("cnr_release", {})
    env.tick(1, 1)
    roundEnd(env)
    env.tick(4, 1)
  end)
  local month = effect(lines, "core_environment.setState {", nil, '["month"]=7.0000')
  local curve = '["temperatureCurveOverrideC"]={[1.0000]={[1.0000]=0.0833,[2.0000]=31.0000},'
    .. '[2.0000]={[1.0000]=0.7500,[2.0000]=20.0000}}'
  assert(lines[month]:find(curve, 1, true), lines[month])
  local prep = effect(lines, "Noon · Clear · 14 Jul · 20 to 31 °C", month)
  local result = effect(lines, '["mode"]="result"', prep)
  effect(lines, "core_environment.enableChanges true", result)
end)

test("rain_night", function()
  local lines = check("rain_night", function(env)
    setup(env, {
      time = "night", weather = "rain", driving = true, windSeed = 7, windDir = 90,
      changes = { { at = 12, to = "clear", forecastFrom = 0 } },
    }, "running")
    env.tick(4, 1)
    env.blockAt = 3
    env.tick(1, 0.25)
    assertNear(env.sky.objects.cnr_rain_sound.volume, 0.5, 1e-6)
    env.blockAt = nil
    env.tick(1, 0.25)
    assertNear(env.sky.objects.cnr_rain_sound.volume, 1, 1e-6)
    env.tick(6, 6)
    env.tick(60, 30)
    assertEq(env.sky.objects.cnr_precipitation, nil)
    env.tick(180, 30)
  end)
  local fading = effect(lines, 'field "cnr_precipitation" "numDrops" 500.0000')
  local full = effect(lines, 'field "cnr_precipitation" "numDrops" 1500.0000', fading)
  local covered = effect(lines, '"hidden" 0.0000 "1"', full)
  local quiet = effect(lines, 'call "cnr_rain_sound" "setVolumePitchCT" 0.5000', covered)
  effect(lines, 'call "cnr_rain_sound" "setVolumePitchCT" 1.0000', quiet)
  local deleted = rainDeletes(lines)
  effect(lines, 'be:setGroundModel "ASPHALT"', deleted, '["slidingFrictionCoefficient"]=0.7000,["staticFrictionCoefficient"]=0.9800')
end)

test("thunderstorm", function()
  local lines = check("thunderstorm", function(env)
    setup(env, {
      weather = "thunderstorm", lightningSeed = 55, lightningMinSeconds = 5, lightningMaxSeconds = 5,
      lightningClockSync = true,
    })
    env.fire("cnr_countdown", { seconds = 3 })
    env.fire("cnr_lightningPositions", { lightningSeed = 55, positions = {
      { id = 1198924488, at = 5, x = 343, y = 0, z = 0 },
      { id = 91816196, at = 10, x = 343, y = 0, z = 0 },
    } })
    env.tick(0.02, 0.02)
    local request = assert(env.lastSent("cnr_lightningClock"))
    assertEq(request.seed, 55)
    assertEq(env.sky.triangles, 0)
    env.fire("cnr_lightningClock", { seed = request.seed, id = request.id, elapsed = 4.99 })
    env.tick(0.02, 0.02)
    assertEq(env.sky.objects.cnr_lightning_flash:getField("isEnabled"), "1")
    assert(env.sky.triangles > 0)
    env.M.ui({ action = "setting", key = "lightning", value = false })
    local triangles = env.sky.triangles
    env.tick(1, 1)
    env.tick(4, 4)
    env.tick(1, 1)
    assertEq(env.sky.triangles, triangles)
    roundEnd(env)
    env.tick(4, 1)
  end)
  local request = effect(lines, 'TriggerServerEvent "cnr_lightningClock"')
  local bolt = effect(lines, '"registerObject" "cnr_lightning_bolt_', request)
  local glow = effect(lines, "debugDrawer:drawTriSolid ", bolt,
    "{[1.0000]=190.0000,[2.0000]=207.0000,[3.0000]=255.0000,[4.0000]=1.0000} true")
  local off = effect(lines, '["lightning"]=false', glow)
  local first = effect(lines, 'call "cnr_thunder_1" "play"', off)
  local second = effect(lines, 'call "cnr_thunder_2" "play"', first)
  local deleted = effect(lines, 'call "cnr_thunder_1" "delete"', second)
  effect(lines, 'core_environment.setState {["cloudCover"]=0.3000', deleted)
end)

test("new_sky", function()
  local lines = check("new_sky", function(env, recorded)
    setup(env)
    env.tick(1, 1)
    assertNoStateWrites(recorded, 0)
    env.fire("cnr_sky", { time = "noon", weather = "snow", windDir = 0, windSeed = 9 })
    env.tick(4, 1)
    assertEq(env.sky.objects.cnr_precipitation:getField("dataBlock"), "Snow_menu")
  end)
  local prep = effect(lines, "YOU'RE A COP")
  local applied = effect(lines, "core_environment.setState {", prep)
  effect(lines, '"dataBlock" 0.0000 "Snow_menu"', applied)
  effect(lines, "New sky: Noon · Snow", prep)
end)

test("spectator", function()
  local lines = check("spectator", function(env)
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.fire("cnr_spectate", {
      runnerId = 2, runnerName = "Bob", phase = "running", chaseElapsed = 25,
      sky = { time = "sunset", weather = "fog", daySeconds = 1800, clockSeconds = 35 },
    })
    env.tick(4, 1)
    assertEq(env.sky.locked, true)
    roundEnd(env)
    env.tick(4, 1)
    assertEq(env.sky.state.time, 0.1)
  end)
  local watch = effect(lines, '["spectate"]={')
  local restore = effect(lines, '["cloudCover"]=0.3000', watch)
  effect(lines, '["mode"]="result"', restore)
end)

test("mission_end", function()
  local lines = check("mission_end", function(env, recorded)
    rainRound(env)
    local beforeEnd = #recorded
    env.endMission()
    assertNoStateWrites(recorded, beforeEnd)
    assertEq(env.sky.locked, false)
  end)
  rainDeletes(lines)
  effect(lines, 'guihooks.trigger "CnRPanel" {}')
end)

local function assertImmediateRestore(env, action)
  local writes = #env.sky.setStates
  action()
  assertEq(#env.sky.setStates, writes + 1)
  assertEq(env.sky.setStates[writes + 1].time, 0.1)
  assertEq(env.sky.objects.cnr_precipitation, nil)
  assertEq(env.sky.objects.cnr_rain_sound, nil)
end

test("server_leave", function()
  local lines = check("server_leave", function(env)
    rainRound(env)
    assertImmediateRestore(env, env.serverLeave)
  end)
  rainDeletes(lines)
  effect(lines, '["cloudCover"]=0.3000')
end)

local function unload(duringBlend)
  local scenario = { entry = entry }
  scenario.steps = function(env)
    rainRound(env)
    if duringBlend then
      roundEnd(env)
      env.tick(1, 1)
      local drops = tonumber(env.sky.objects.cnr_precipitation:getField("numDrops"))
      assert(drops > 0 and drops < 1500)
    end
    assertImmediateRestore(env, function() extensions.unload(scenario.entry) end)
    assertEq(extensions.isExtensionLoaded(scenario.entry), false)
  end
  local lines = clientTraceRun(scenario)
  local deleted = rainDeletes(lines)
  effect(lines, '["cloudCover"]=0.3000', deleted)
  return lines
end

test("unload", function()
  local midRound, duringBlend = unload(false), unload(true)
  for _, line in ipairs(duringBlend) do midRound[#midRound + 1] = line end
  clientTraceCompare("unload", midRound)
end)

local function commandScenario(effects)
  return {
    entry = entry,
    effects = effects,
    steps = function(env)
      env.veh:queueLuaCommand("first()")
      env.veh:queueLuaCommand("second()")
    end,
  }
end

local function count(lines, fragment)
  local n = 0
  for _, line in ipairs(lines) do
    if line:find(fragment, 1, true) then n = n + 1 end
  end
  return n
end

test("full effects record a vehicle command with a stable car label", function()
  local lines = clientTraceRun(commandScenario("full"))
  local first = effect(lines, 'veh:queueLuaCommand "car#1" "first()"')
  effect(lines, 'veh:queueLuaCommand "car#1" "second()"', first)
end)

test("conditions effects ignore vehicle commands", function()
  local lines = clientTraceRun(commandScenario())
  assertEq(count(lines, "veh:queueLuaCommand"), 0)
  assertEq(count(clientTraceRun(commandScenario("conditions")), "veh:queueLuaCommand"), 0)
end)

test("an unknown effect set is refused", function()
  local ok, err = pcall(clientTraceRun, commandScenario("everything"))
  assertEq(ok, false)
  assert(tostring(err):find("everything", 1, true), tostring(err))
end)

test("a vehicle is a car label and a quaternion shows its data fields", function()
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      local pose = { pos = vec3(1, 2, 3), rot = quatFromDir(vec3(0, 1, 0), vec3(0, 0, 1)), vehicle = env.veh }
      core_vehicles.replaceVehicle("pickup", pose)
      core_vehicles.spawnNewVehicle("pickup", { pos = vec3(0, 0, 0) })
      be:enterVehicle(0, env.veh)
      pcall(be.enterVehicle, be, 0, nil)
    end,
  })
  local replace = effect(lines, 'core_vehicles.replaceVehicle "pickup"')
  assertEq(lines[replace],
    'core_vehicles.replaceVehicle "pickup" {["pos"]={["x"]=1.0000,["y"]=2.0000,["z"]=3.0000},'
    .. '["rot"]={["dir"]={["x"]=0.0000,["y"]=1.0000,["z"]=0.0000},["up"]={["x"]=0.0000,["y"]=0.0000,["z"]=1.0000},'
    .. '["w"]=1.0000,["x"]=0.0000,["y"]=0.0000,["z"]=0.0000},["vehicle"]="car#1"}')
  effect(lines, 'core_vehicles.spawnNewVehicle "pickup"', replace)
  local seat = effect(lines, 'be:enterVehicle 0.0000 "car#1"', replace)
  effect(lines, 'be:enterVehicle 0.0000 "missing"', seat)
end)

test("the real reset hooks are recorded", function()
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      setup(env, nil, "prep")
      roundEnd(env)
    end,
  })
  local replaced = {}
  for _, path in ipairs({ "resetGameplay", "spawn.teleportToLastRoad", "freeroam_bigMapMode.teleportToPoi" }) do
    replaced[path] = effect(lines, 'replace "' .. path .. '"')
  end
  local lastReplace = math.max(replaced.resetGameplay, replaced["spawn.teleportToLastRoad"],
    replaced["freeroam_bigMapMode.teleportToPoi"])
  for path, at in pairs(replaced) do
    assert(at <= lastReplace)
    effect(lines, 'restore "' .. path .. '"', lastReplace)
    assertEq(count(lines, 'replace "' .. path .. '"'), 1)
    assertEq(count(lines, 'restore "' .. path .. '"'), 1)
  end
end)

test("the reset drivers call the hooks a round installs", function()
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      setup(env, nil, "prep")
      env.pressReset("place")
      env.pressReset("road")
      env.engineHook("onUpdate", 0.1)
    end,
  })
  effect(lines, 'core_input_actionFilter.setGroup "cnr_locked"')
  effect(lines, 'core_input_actionFilter.addAction 0.0000 "cnr_locked" true')
end)

test("the minimap iterator swap is recorded", function()
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      env.fire("cnr_roundSetup", {
        role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc",
        phase = "prep", runnerPos = { x = 0, y = 0, z = 0 },
      })
      env.mpVehicles["1-100"] = { gameVehicleID = 100, isSpawned = true }
      env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
      env.fire("cnr_roundCars", { keys = { "1-100", "2-0" } })
      env.tick(1.2)
      env.drawMinimap()
    end,
  })
  local tag = effect(lines, 'hideNametag "2-0" true')
  local swap = effect(lines, 'replace "activeVehiclesIterator"', tag)
  effect(lines, 'restore "activeVehiclesIterator"', swap)
end)

test("conditions effects leave the engine fakes off", function()
  clientTraceRun({
    entry = entry,
    steps = function(env)
      assertEq(rawget(_G, "commands"), nil)
      assertEq(rawget(_G, "freeroam_bigMapMode"), nil)
      assertEq(rawget(_G, "ui_apps_minimap_vehicles"), nil)
      assertEq(rawget(_G, "core_groundMarkers"), nil)
      assertEq(rawget(_G, "ui_appLayouts"), nil)
      assertEq(FS.findFiles, nil)
    end,
  })
end)

test("scenario.boot turns the layout fake on without the full set", function()
  local L = fakeLayouts()
  clientTraceRun({
    entry = entry,
    boot = { layouts = L },
    steps = function(env)
      assertEq(env.layouts, L)
      assertEq(ui_appLayouts, L.api)
    end,
  })
end)

test("the full set records layouts, files, traffic and the route", function()
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      assert(env.layouts and ui_appLayouts and commands and core_groundMarkers and gameplay_parking)
      assertEq(commands.isFreeCamera(), false)
      commands.setFreeCamera()
      assertEq(commands.isFreeCamera(), true)
      commands.setGameCamera()
      assertEq(commands.isFreeCamera(), false)
      core_groundMarkers.setPath(nil)
      ui_appLayouts.setCurrentLayout("x")
      ui_appLayouts.resetLayout("x")
      ui_appLayouts.saveLayout({ filename = env.layouts.name, apps = {} })
      jsonWriteFile("/a.json", { v = 1 })
      writeFile("/b.txt", "text")
      FS:directoryCreate("/dir")
      assertEq(FS:findFiles("/dir/", "*.dae", 0, true, false)[1], nil)
      FS:removeFile("/dir/x.dae")
      gameplay_traffic.spawnTraffic(1, {})
      gameplay_traffic.setTrafficVars({ a = 1 })
      gameplay_traffic.removeTraffic(1)
      gameplay_traffic.deleteVehicles()
      extensions.hook("onFilesChanged", {})
      env.cars(2)
      local own = MPVehicleGE.getOwnMap()
      local n = 0
      for _ in pairs(own) do n = n + 1 end
      assert(n >= 3, n)
      commands.setFreeCamera()
      env.unload(entry)
    end,
  })
  for _, fragment in ipairs({
    "commands.setFreeCamera", "commands.setGameCamera", "core_groundMarkers.setPath nil",
    'ui_appLayouts.setCurrentLayout "x"', 'ui_appLayouts.resetLayout "x"', "ui_appLayouts.saveLayout {",
    'jsonWriteFile "/a.json" {["v"]=1.0000}', 'writeFile "/b.txt" "text"', 'FS:directoryCreate "/dir"',
    'FS:removeFile "/dir/x.dae"', "gameplay_traffic.spawnTraffic 1.0000", "gameplay_traffic.setTrafficVars {",
    "gameplay_traffic.removeTraffic 1.0000", "gameplay_traffic.deleteVehicles", 'extensions.hook "onFilesChanged"',
  }) do
    effect(lines, fragment)
  end
end)

local function shellQuote(text)
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

local function probeRun(value, dir, body, outName)
  local path = dir .. "/probe.lua"
  local probe = assert(io.open(path, "wb"))
  probe:write('dofile("tests/client_trace.lua")\n', body, "\n")
  assert(probe:close())
  local status = os.execute("env " .. (value and ("RECORD_CLIENT_TRACES=" .. value) or "-u RECORD_CLIENT_TRACES")
    .. " CLIENT_TRACE_DIR=" .. shellQuote(dir .. "/" .. (outName or "out")) .. " "
    .. shellQuote(clientTraceInterpreter()) .. " tests/run.lua " .. shellQuote(path) .. " >/dev/null 2>&1")
  return status == true or status == 0
end

local function readAll(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

local function tempDir()
  local dir = os.tmpname()
  os.remove(dir)
  assert(os.execute("mkdir -p " .. dir .. "/out"))
  return dir
end

local WRITE_3B = 'test("w", function() clientTraceCompare("3b_probe", { "a", "b" }) end)'

test("recording refuses a value other than 3b", function()
  local dir = tempDir()
  local accepted = probeRun("1", dir, WRITE_3B)
  local written = readAll(dir .. "/out/3b_probe.txt")
  os.execute("rm -rf " .. dir)
  assertEq(accepted, false)
  assertEq(written, nil)
end)

test("recording 3b writes a 3b file into CLIENT_TRACE_DIR", function()
  local dir = tempDir()
  local accepted = probeRun("3b", dir, WRITE_3B)
  local written = readAll(dir .. "/out/3b_probe.txt")
  local stray = readAll("tests/client_traces/3b_probe.txt")
  os.execute("rm -rf " .. dir)
  assertEq(accepted, true)
  assertEq(written, "a\nb\n")
  assertEq(stray, nil)
end)

test("3b recording never rewrites an earlier file", function()
  local before = readAll("tests/client_traces/clear_day.txt")
  local dir = tempDir()
  local accepted = probeRun("3b", dir,
    'test("w", function() clientTraceCompare("clear_day", { "changed" }) end)')
  os.execute("rm -rf " .. dir)
  assertEq(accepted, false)
  assertEq(readAll("tests/client_traces/clear_day.txt"), before)
end)

test("replaying a 3b file compares against CLIENT_TRACE_DIR", function()
  local dir = tempDir()
  assertEq(probeRun("3b", dir, WRITE_3B), true)
  assertEq(probeRun(nil, dir, WRITE_3B), true)
  assertEq(probeRun(nil, dir, 'test("w", function() clientTraceCompare("3b_probe", { "a", "c" }) end)'), false)
  os.execute("rm -rf " .. dir)
end)

test("a replayed mismatch leaves the file intact while the parent records", function()
  local dir = tempDir()
  assertEq(probeRun("3b", dir, WRITE_3B), true)
  local previous = os.getenv("RECORD_CLIENT_TRACES")
  assertEq(probeRun(nil, dir, 'test("w", function() clientTraceCompare("3b_probe", { "a", "c" }) end)'), false)
  local kept = readAll(dir .. "/out/3b_probe.txt")
  os.execute("rm -rf " .. dir)
  assertEq(kept, "a\nb\n")
  assertEq(os.getenv("RECORD_CLIENT_TRACES"), previous)
end)

test("recording accepts only a single 3b_ file name", function()
  for _, name in ipairs({ "3b_../escape", "3b_sub/escape", "3b_..", "3b_a\\b" }) do
    local dir = tempDir()
    local accepted = probeRun("3b", dir,
      'test("w", function() clientTraceCompare("' .. name:gsub("\\", "\\\\") .. '", { "a" }) end)')
    local files = io.popen("find " .. shellQuote(dir) .. " -name '*.txt' 2>/dev/null"):read("*a")
    os.execute("rm -rf " .. dir)
    assertEq(accepted, false, name)
    assertEq(files, "", name)
  end
end)

test("recording works when CLIENT_TRACE_DIR contains an apostrophe", function()
  local dir = tempDir()
  local accepted = probeRun("3b", dir, WRITE_3B, "it's/out")
  local written = readAll(dir .. "/it's/out/3b_probe.txt")
  os.execute("rm -rf " .. shellQuote(dir))
  assertEq(accepted, true)
  assertEq(written, "a\nb\n")
end)

local function resolveInterpreter(command)
  local lookup = assert(io.popen("command -v " .. shellQuote(command)))
  local path = lookup:read("*l")
  lookup:close()
  if not path then return nil end
  local resolved = assert(io.popen("realpath -e -- " .. shellQuote(path)))
  local absolute = resolved:read("*l")
  resolved:close()
  return absolute
end

test("probes run on the interpreter of the parent run", function()
  local dir = tempDir()
  local link = dir .. "/luax"
  local real = resolveInterpreter(clientTraceInterpreter())
  if not real then
    os.execute("rm -rf " .. shellQuote(dir))
    return
  end
  local fixture = assert(io.popen("mktemp -d ./.client-trace-XXXXXX"))
  local relativeDir = assert(fixture:read("*l"))
  assert(fixture:close())
  local relative = relativeDir .. "/lua"
  assert(os.execute("ln -s " .. shellQuote(real) .. " " .. shellQuote(relative)))
  assert(os.execute("ln -s " .. shellQuote(assert(resolveInterpreter(relative))) .. " " .. shellQuote(link)))
  local probe = dir .. "/which.lua"
  local file = assert(io.open(probe, "wb"))
  file:write('dofile("tests/client_trace.lua")\nlocal f = io.open(arg[1], "wb"); f:write(clientTraceInterpreter()); f:close()\n')
  file:close()
  local out = dir .. "/which.txt"
  local ran = os.execute(shellQuote(link) .. " " .. shellQuote(probe) .. " " .. shellQuote(out))
  local seen = readAll(out)
  os.execute("rm -rf " .. shellQuote(dir) .. " " .. shellQuote(relativeDir))
  assert(ran, "could not launch interpreter through symlink")
  assertEq(seen, link)
end)

test("the spawn lock replaces and restores every spawn and remove function", function()
  local names = { "spawnNewVehicle", "replaceVehicle", "cloneCurrent", "spawnDefault", "removeCurrent" }
  local lines = clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      env.fire("cnr_spectate", { runnerId = -10, runnerName = "AI runner", phase = "prep", practice = true })
      env.fire("cnr_setupAI", {
        model = "pickup", config = "vehicles/pickup/base.pc", runnerId = -10, aiOnly = true,
        copSpawnMin = 50, copSpawnMax = 150,
        ai = {
          { id = -10, role = "runner", index = 1, name = "AI runner" },
          { id = -11, role = "cop", index = 2, name = "AI cop 1" },
        },
      })
      env.tick(1)
      env.fire("cnr_roundEnd", { reason = "cancelled" })
    end,
  })
  for _, name in ipairs(names) do
    local replaced = effect(lines, 'replace "core_vehicles.' .. name .. '"')
    effect(lines, 'restore "core_vehicles.' .. name .. '"', replaced)
  end
end)

test("the ownership fakes agree for fixture, respawned and removed cars", function()
  clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      local fixture = env.cars(2)
      local respawned = core_vehicles.spawnNewVehicle("pickup", { pos = fixture[1].pos })
      env.ownCars[respawned.id] = true
      local ids = { env.veh.id, fixture[1].id, fixture[2].id, respawned.id, 99999 }
      local function agree(expected)
        local own = MPVehicleGE.getOwnMap()
        for i, id in ipairs(ids) do
          assertEq(MPVehicleGE.isOwn(id), own[id] ~= nil, "id " .. i)
          if expected[i] ~= nil then assertEq(MPVehicleGE.isOwn(id), expected[i], "expected " .. i) end
        end
      end
      agree({ true, true, true, true, false })
      fixture[1]:delete()
      respawned:delete()
      agree({ true, false, true, false, false })
    end,
  })
end)

test("the file fakes share one store", function()
  clientTraceRun({
    entry = entry,
    effects = "full",
    boot = { gameFiles = { ["/vehicles/seed_1.dae"] = "seed" } },
    steps = function(env)
      local function found()
        local list = FS:findFiles("/vehicles/", "*.dae", 0, true, false)
        table.sort(list)
        return table.concat(list, ",")
      end
      assertEq(found(), "/vehicles/seed_1.dae")
      writeFile("/vehicles/new_2.dae", "data")
      assertEq(found(), "/vehicles/new_2.dae,/vehicles/seed_1.dae")
      FS:removeFile("/vehicles/seed_1.dae")
      assertEq(found(), "/vehicles/new_2.dae")
      assertEq(readFile("/vehicles/seed_1.dae"), nil)
      FS:removeFile("/vehicles/new_2.dae")
      assertEq(found(), "")
      assertEq(readFile("/vehicles/new_2.dae"), nil)
    end,
  })
end)

test("a reused vehicle ID does not confer ownership", function()
  clientTraceRun({
    entry = entry,
    effects = "full",
    steps = function(env)
      env.addObject(env.veh.id)
      assertEq(MPVehicleGE.isOwn(env.veh.id), false)
      assertEq(MPVehicleGE.getOwnMap()[env.veh.id], nil)
    end,
  })
end)

test("a scenario can reuse its game file seed", function()
  local path = "/vehicles/seed_1.dae"
  local scenario = {
    entry = entry,
    effects = "full",
    boot = { gameFiles = { [path] = "seed" } },
    steps = function()
      assertEq(readFile(path), "seed")
      FS:removeFile(path)
      assertEq(readFile(path), nil)
    end,
  }
  clientTraceRun(scenario)
  clientTraceRun(scenario)
end)
