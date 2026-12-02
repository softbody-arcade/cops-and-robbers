dofile("tests/server_boot.lua")
local encode = serverBoot.encode
local suite = dofile("probes/playtest/suites/cnr_178_practice_crash.lua")

local function panel(server, pid, msg)
  server.call("cnr_panel", pid, encode(msg))
end

local function issuer(server)
  local steps = suite({on=function(_, step) return step end})
  local prepare
  for _, step in ipairs(steps) do
    if step.name == "Prepare a one-tick chase" then prepare = step end
  end
  local listeners = {}
  local ctx = {
    role="issuer", run="crash-cleanup", launch="extra-client", state={}, t=1,
    listen=function(event, fn) listeners[event] = fn end,
    send=function(event, payload) server.call(event, 1, encode(payload)) end,
    signaled=function(role, name) return role == "you" and name == "original-ready" end,
  }
  local cursor = #server.sent
  local function deliver()
    while cursor < #server.sent do
      cursor = cursor + 1
      local m = server.sent[cursor]
      if (m.pid == 1 or m.pid == -1) and listeners[m.ev] then listeners[m.ev](decodeJson(m.data)) end
    end
  end
  prepare.enter(ctx)
  return function() deliver(); return prepare.poll(ctx) end, function() steps.cleanup(ctx) end
end

test("stopping the Practice crash suite before its picker is delivered restores the original settings", function()
  local original = {roundTimeLimitSeconds=240, runnerCountdownSeconds=3, headStartSeconds=9,
    crashPenaltySeconds=15, crashSpeedLossKmh=52, copResetMinDistanceMeters=800,
    copSpawnMinMeters=60, copSpawnMaxMeters=180, carMode="random", trafficPerPlayer=2}
  local server = serverBoot.boot({config=encode(original)})
  local poll, interrupt = issuer(server)
  assert(not poll(), "suite must wait for the settings acknowledgement")
  assertEq(decodeJson(server.lastSent("cnr_panelReply").data).ok, true)
  assertEq(decodeJson(server.lastSent("cnr_rules").data).roundTimeLimitSeconds, 0.1)
  assert(poll(), "suite must send test runner")
  assertEq(server.lastSent("cnr_pickVehicle").pid, 1, "server accepted the Practice")
  -- No more deliveries: the picker is still in flight when the runner stops.
  server.sent = {}
  interrupt()
  local reply = decodeJson(server.lastSent("cnr_panelReply").data)
  assertEq(reply.id, "178-restore")
  assertEq(reply.ok, true, reply.text)
  local ended = assert(server.lastSent("cnr_roundEnd"), "Practice was left running")
  assertEq(ended.pid, 1)
  assertEq(decodeJson(ended.data).reason, "cancelled")
  panel(server, 2, {action="open"})
  local restored = decodeJson(server.lastSent("cnr_panelState").data)
  assertEq(restored.phase, "idle")
  for key, value in pairs(original) do assertEq(restored.settings[key], value, key) end
  server.cleanup()
end)

for _, subscribed in ipairs({true, false}) do
  test("Practice crash suite cleanup preserves " .. (subscribed and "an existing" or "a closed") .. " panel subscription", function()
    local server = serverBoot.boot()
    if subscribed then panel(server, 1, {action="open"}) end
    local poll, interrupt = issuer(server)
    assert(not poll())
    assert(poll())
    interrupt()
    server.sent = {}
    panel(server, 2, {action="settings", id="after-cleanup", values={headStartSeconds=17}})
    assertEq(decodeJson(server.lastSent("cnr_panelReply").data).ok, true)
    local update = server.lastSent("cnr_panelState")
    assertEq(update ~= nil, subscribed, "subsequent panel update delivery")
    if subscribed then
      assertEq(update.pid, 1)
      assertEq(decodeJson(update.data).settings.headStartSeconds, 17)
    end
    server.cleanup()
  end)
end

test("late cleanup leaves a subsequent Practice from the same issuer running", function()
  local server = serverBoot.boot()
  local poll, interrupt = issuer(server)
  assert(not poll())
  assert(poll())
  server.panel(1, "stop")
  server.panel(1, "test runner")
  server.sent = {}
  interrupt()
  assertEq(server.lastSent("cnr_roundEnd"), nil)
  panel(server, 2, {action="open"})
  local state = decodeJson(server.lastSent("cnr_panelState").data)
  assertEq(state.test, true)
  assertEq(state.phase, "picking")
  server.cleanup()
end)
