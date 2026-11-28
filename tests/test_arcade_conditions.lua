dofile("tests/server_boot.lua")

local elapsed = 10
local function storm()
  return { weather = "thunderstorm", lightningSeed = 7 }
end

local function fixture()
  local f = { phase = "round", players = { [1] = "Ann", [2] = "Bob" }, sent = {} }
  f.ctx = {
    roster = require("arcade.roster").new(),
    clock = { timer = function() return { GetCurrent = function() return elapsed end } end },
    messages = { send = function(pid, event, data)
      f.sent[#f.sent + 1] = { pid = pid, event = event, data = data }
    end },
    state = function() return f.phase end,
  }
  function f.ctx.roster:players() return f.players end
  f.ctx.conditions = require("arcade.conditions").new(f.ctx)
  return f, f.ctx.conditions
end

local function withStrikes(check)
  local schedule = require("arcade.strikeSchedule")
  local saved, id = schedule.between, 0
  schedule.between = function()
    id = id + 1
    return { { id = id, at = elapsed + 0.5, bearing = 90, range = 100 } }
  end
  local ok, err = pcall(check)
  schedule.between = saved
  assert(ok, err)
end

local function assertStrike(message, audience, id, x, y)
  assertEq(message.pid, audience)
  assertEq(message.event, "cnr_lightningPositions")
  assertEq(message.data.lightningSeed, 7)
  for _, p in ipairs(message.data.positions) do
    if p.id == id then
      assertEq(p.x, x)
      assertNear(p.y, y, 1e-9)
      assertEq(p.z, 0)
      assertEq(p.at, elapsed + 0.5)
      return
    end
  end
  error("missing strike " .. id)
end

test("tick uses the focus, then the last origin, then the start, then the origin", function()
  local f, c = fixture()
  local focus, start = { x = 1000, y = 0, z = 0 }, { x = 500, y = 500, z = 0 }
  withStrikes(function()
    local s = storm()
    c:startLightning(s, 1)
    c:tickLightning(s, focus, start, 1)
    assertStrike(f.sent[1], 1, 1, 1100, 0)
    c:tickLightning(s, nil, start, 1)
    assertStrike(f.sent[2], 1, 2, 1100, 0)
    s = storm()
    c:startLightning(s, -1)
    c:tickLightning(s, nil, start, -1)
    assertStrike(f.sent[3], -1, 3, 600, 500)
    c:tickLightning(s, nil, nil, -1)
    assertStrike(f.sent[4], -1, 4, 100, 0)
  end)
end)

local request = '{"seed":7,"id":3}'
local savedUtil = Util
Util = { JsonDecode = decodeJson }

test("the clock reply needs each check", function()
  local f, c = fixture()
  local function rejected(pid, data, check)
    c:onClockRequest(pid, data)
    assertEq(#f.sent, 0, check)
  end
  rejected(1, request, "timer")
  local s = storm()
  c:startLightning(s, -1)
  f.phase = "results"
  rejected(1, request, "round state")
  f.phase = "round"
  rejected(3, request, "roster")
  c:startLightning(s, 1)
  rejected(2, request, "audience")
  rejected(1, '{"seed":8,"id":3}', "seed")
  rejected(1, '{"seed":7,"id":1e999}', "finite id")
  rejected(1, '{"seed":7,"id":"3"}', "numeric id")
  rejected(1, "{", "invalid packet")
  rejected(1, "5", "non-table packet")
  c:onClockRequest(1, request)
  assertEq(#f.sent, 1)
  local reply = f.sent[1]
  assertEq(reply.pid, 1)
  assertEq(reply.event, "cnr_lightningClock")
  assertEq(reply.data.seed, 7)
  assertEq(reply.data.id, 3)
  assertEq(reply.data.elapsed, elapsed)
end)

test("finish drops the round so a late request gets no reply", function()
  local f, c = fixture()
  c:startLightning(storm(), -1)
  c:onClockRequest(2, request)
  assertEq(#f.sent, 1)
  c:finish()
  c:onClockRequest(2, request)
  assertEq(#f.sent, 1)
end)

Util = savedUtil

local function rerollSequence(choices)
  local _, c = fixture()
  local cfg = require("cnr.config").merge({ timeOfDay = "noon", weather = "random", badWeatherChancePercent = 0 })
  local draws = 0
  local function random(low, high)
    if not low then return 0.5 end
    if not high then
      draws = draws + 1
      return assert(choices[draws], "unexpected extra sky")
    end
    if low == 0 then return draws end
    return low
  end
  local s = c:reroll({ time = "noon", weather = "clear" }, cfg, { releaseAt = 10, limit = 600 }, random)
  return s, draws
end

test("reroll stops at the first different sky", function()
  local s, draws = rerollSequence({ 1, 1, 2 })
  assertEq(draws, 3)
  assertEq(s.weather, "cloudy")
end)

test("reroll returns the eleventh draw when all match", function()
  local s, draws = rerollSequence({ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 })
  assertEq(draws, 11)
  assertEq(s.weather, "clear")
  assertEq(s.windDir, 11)
end)

test("a round without a start grid falls back to the world origin", function()
  local f, c = fixture()
  local ctx = f.ctx
  ctx.dataDir = ""
  ctx.settings = { effective = function() return require("cnr.config").merge({}) end }
  ctx.traffic = { cars = function() return {} end }
  ctx.cars = { vidFor = function() end, position = function() end }
  local game = require("cnr.game").new(ctx)
  local round = game.current
  round.state, round.countdownStartedAt = "countdown", elapsed
  round.runnerId, round.players[1] = 1, {}
  round.sky = storm()
  c:startLightning(round.sky, -1)
  withStrikes(function()
    game:tick(elapsed)
    assertStrike(f.sent[1], -1, 1, 100, 0)
  end)
end)

test("pin: in practice the game's tick sends strike positions only to the issuer", function()
  local f, c = fixture()
  local ctx = f.ctx
  ctx.dataDir = ""
  ctx.settings = { effective = function() return require("cnr.config").merge({}) end }
  ctx.traffic = { cars = function() return {} end }
  ctx.cars = { vidFor = function() end, position = function() end }
  local game = require("cnr.game").new(ctx)
  local round = game.current
  round.state, round.countdownStartedAt = "countdown", elapsed
  round.runnerId, round.players[1] = 1, {}
  round.test, round.issuerId = true, 1
  round.sky = storm()
  c:startLightning(round.sky, 1)
  withStrikes(function()
    game:tick(elapsed)
    assertStrike(f.sent[1], 1, 1, 100, 0)
  end)
end)

test("the game leaves the lightning clock to the manager", function()
  for _, event in ipairs(require("cnr.game").manifest(CNR_VERSION).clientEvents) do
    assert(event ~= "cnr_lightningClock", "the game still declares the clock")
  end
end)

test("pin: a clear round never starts the lightning clock", function()
  local env = serverBoot.boot({ config = '{"weather":"clear","weatherChanges":false}' })
  env.startRound()
  local seed = decodeJson(env.lastSent("cnr_roundSetup").data).sky.lightningSeed
  env.go()
  assert(env.lastSent("cnr_countdown"))
  env.call("cnr_lightningClock", 1, serverBoot.encode({ seed = seed, id = 3 }))
  assertEq(env.lastSent("cnr_lightningClock"), nil)
  env.cleanup()
end)

test("pick and payload carry the round window, supplied year and clock", function()
  local _, c = fixture()
  local cfg = require("cnr.config").merge({ timeOfDay = "noon", weather = "clear", weatherChanges = false })
  local s = c:pick(cfg, { releaseAt = 25, limit = 600 }, 1999)
  local payload = c:payload(s, cfg, elapsed)
  assertEq(payload.year, 1999)
  assertEq(payload.releaseAt, 25)
  assertEq(payload.clockSeconds, elapsed)
end)
