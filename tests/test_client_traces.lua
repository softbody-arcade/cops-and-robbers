dofile("tests/client_trace.lua")

local entry = "copsAndRobbers"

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
