dofile("tests/server_boot.lua")
local encode = serverBoot.encode
local FREE = "Free reset (cop crashed into you)"

local function motion(env, key, x, kmh)
  env.vidPositions[key] = {pos={x,0,0}, vel={kmh/3.6,0,0}}
end

local function tick(env, n)
  for _ = 1, n or 1 do
    env.clock = env.clock + 0.25
    env.call("cnr_tick")
  end
end

local function received(env, pid, event)
  local list = {}
  for _, m in ipairs(env.sent) do
    if m.ev == event and (m.pid == pid or m.pid == -1) then list[#list + 1] = decodeJson(m.data) end
  end
  return list
end

local function state(env)
  local states = received(env, 1, "cnr_state")
  return assert(states[#states], "runner HUD missing")
end

local function confirm(env, pid)
  env.call("cnr_myVehicle", pid, '{"vid":0}')
end

local function chase(cfg)
  cfg = cfg or {}
  cfg.catchHoldSeconds = 10
  local env = serverBoot.boot({config=encode(cfg), vehicles={[1]={[0]="car"}, [2]={[0]="car"}, [3]={[0]="car"}}})
  env.names = {"Reinder", "Bob", "Ann"}
  env.startRound()
  for pid = 1, 3 do confirm(env, pid) end
  motion(env, "1-0", 0, 60)
  motion(env, "2-0", 100, 0)
  motion(env, "3-0", 500, 0)
  env.go()
  tick(env, 44)
  return env
end

local function ram(env, cop)
  local key = cop .. "-0"
  motion(env, key, 8, -100)
  tick(env)
  motion(env, key, 3, 0)
  tick(env)
  assertEq(#received(env, cop, "cnr_penalty"), 1)
  assertEq(state(env).resetAllowed, true)
  assertEq(state(env).resetHint, FREE)
end

test("a separating runner receives no reset for a nearby solo crash", function()
  local env = chase()
  motion(env, "1-0", 10, 120)
  motion(env, "2-0", 0, 100)
  tick(env)
  motion(env, "1-0", 18, 120)
  motion(env, "2-0", 4, 0)
  tick(env)
  assertEq(#received(env, 2, "cnr_penalty"), 1)
  assertEq(state(env).resetAllowed, false)
  env.cleanup()
end)

test("only the offending cop's disconnect removes the runner's opportunity", function()
  for _, leaving in ipairs({2, 3}) do
    local env = chase()
    ram(env, 2)
    env.call("onPlayerDisconnect", leaving)
    env.names[leaving] = nil
    tick(env)
    assertEq(state(env).resetAllowed, leaving == 3)
    env.cleanup()
  end
end)

test("a later ram replaces the first opportunity during overlapping penalties", function()
  for _, leaving in ipairs({2, 3}) do
    local env = chase()
    ram(env, 2)
    motion(env, "2-0", 200, 0)
    ram(env, 3)
    env.call("onPlayerDisconnect", leaving)
    env.names[leaving] = nil
    tick(env)
    assertEq(state(env).resetAllowed, leaving == 2)
    env.cleanup()
  end
end)

test("illegal cop reset drops crash speed history and retains teleport enforcement", function()
  local env = chase()
  motion(env, "2-0", 100, 100)
  tick(env)
  env.call("onVehicleReset", 2, 0, "")
  assertEq(env.noticeHas("Bob reset illegally", "warn"), true)
  motion(env, "2-0", 200, 0)
  tick(env)
  assertEq(env.noticeHas("Bob teleported", "warn"), true)
  assertEq(#received(env, 2, "cnr_penalty"), 0)
  env.cleanup()
end)

test("an illegal runner reset consumes its opportunity even after catch pressure drains", function()
  local env = chase()
  ram(env, 2)
  motion(env, "1-0", 0, 0)
  motion(env, "3-0", 5, 0)
  tick(env, 8)
  assertEq(state(env).resetHint, "Can't reset while being caught")
  env.call("onVehicleReset", 1, 0, "")
  assertEq(env.noticeHas("Reinder reset illegally", "warn"), true)
  motion(env, "3-0", 100, 0)
  motion(env, "1-0", 0, 60)
  tick(env, 5)
  assertEq(state(env).catchProgress, 0)
  assertEq(#received(env, 2, "cnr_penaltyEnd"), 0)
  assertEq(state(env).resetAllowed, false)
  env.cleanup()
end)

test("a human car reclaimed with the same VID starts fresh, a repeat confirmation keeps history", function()
  for _, replace in ipairs({false, true}) do
    local env = chase()
    motion(env, "2-0", 100, 100)
    tick(env)
    if replace then
      env.call("onVehicleDeleted", 2, 0)
      env.vehicles[2][0] = nil
      assertEq(env.call("onVehicleSpawn", 2, 0, '2-0:{"jbm":"pickup","vcf":{"partConfigFilename":"vehicles/pickup/base.pc"}}'), 0)
      env.vehicles[2][0] = "replacement"
    end
    confirm(env, 2)
    motion(env, "2-0", 100, 0)
    tick(env)
    assertEq(#received(env, 2, "cnr_penalty"), replace and 0 or 1)
    env.cleanup()
  end
end)

local function registerAI(env, instance)
  env.call("cnr_aiVehicles", 1, encode({ai={{id=-10, vid=2, instance=instance}}}))
end

local function practice(limit)
  local env = serverBoot.boot({maxCars=5, config=encode({roundTimeLimitSeconds=limit, runnerCountdownSeconds=0, headStartSeconds=0})})
  env.panel(1, "test runner")
  env.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
  confirm(env, 1)
  env.vehicles[1][2] = "cop"
  registerAI(env, 7)
  motion(env, "1-0", 0, 0)
  motion(env, "1-2", 100, 100)
  env.go()
  tick(env)
  assertEq(env.lastSent("cnr_release").pid, 1)
  return env
end

test("only an accepted newer Practice AI instance drops the same VID's crash history", function()
  for _, instance in ipairs({6, 7, 8}) do
    local env = practice(30)
    registerAI(env, instance)
    motion(env, "1-2", 100, 0)
    tick(env)
    assertEq(#received(env, 1, "cnr_penalty"), instance == 8 and 0 or 1)
    env.cleanup()
  end
end)

test("Practice expiry tick sends the AI crash and result to the issuer and unparks the bystander", function()
  local env = practice(0.25)
  assertEq(received(env, 2, "cnr_parkBystanderCars")[1].on, true)
  env.sent = {}
  motion(env, "1-2", 100, 0)
  tick(env)
  local notices, freezes, results = received(env, 1, "cnr_notice"), received(env, 1, "cnr_penalty"), received(env, 1, "cnr_roundEnd")
  assertEq(#notices, 1)
  assertEq(notices[1].msg, "AI cop 1: crash penalty 10s")
  assertEq(notices[1].about, -10)
  assertEq(#received(env, 2, "cnr_notice"), 0)
  assertEq(#freezes, 1)
  assertEq(freezes[1].aiId, -10)
  assertEq(freezes[1].seconds, 10)
  assertEq(#results, 1)
  assertEq(results[1].reason, "escaped")
  assertEq(received(env, 2, "cnr_parkBystanderCars")[1].on, false)
  assertEq(#received(env, 2, "cnr_penalty"), 0)
  assertEq(#received(env, 2, "cnr_roundEnd"), 0)
  env.cleanup()
end)

test("catch participation resumes on the expiry tick, including a zero-duration crash", function()
  for _, seconds in ipairs({1, 0}) do
    local env = chase({crashPenaltySeconds=seconds})
    motion(env, "1-0", 0, 0)
    motion(env, "2-0", 16, -100)
    tick(env)
    motion(env, "2-0", 5, 0)
    tick(env)
    assertEq(#received(env, 2, "cnr_penalty"), seconds)
    assertEq(state(env).catchProgress > 0, seconds == 0)
    tick(env, 3)
    assertEq(#received(env, 2, "cnr_penaltyEnd"), 0)
    tick(env)
    assertEq(#received(env, 2, "cnr_penaltyEnd"), seconds)
    assertEq(state(env).catchProgress > 0, true)
    env.cleanup()
  end
end)

test("both exact configured speed losses count, with a just-below negative control", function()
  for _, sample in ipairs({{100, 50, 1}, {110, 60, 1}, {110, 60.000001, 0}}) do
    local env = chase()
    motion(env, "2-0", 100, sample[1])
    tick(env)
    motion(env, "2-0", 105, sample[2])
    tick(env)
    assertEq(#received(env, 2, "cnr_penalty"), sample[3])
    env.cleanup()
  end
end)
