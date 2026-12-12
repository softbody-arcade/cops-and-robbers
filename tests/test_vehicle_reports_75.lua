dofile("tests/server_boot.lua")
dofile("tests/client_stubs.lua")

local encode = serverBoot.encode
local model = "pickup"
local config = "vehicles/pickup/base.pc"
local base = { jbm = model, vcf = { partConfigFilename = config, parts = { engine = "base" } } }
local tuned = { jbm = model, vcf = { partConfigFilename = config, parts = { engine = "tuned" } } }

local function registration(env, owner, slot)
  for i = #env.wire, 1, -1 do
    local msg = env.wire[i]
    if msg.ev == "cnr_vehicleRegistration" and msg.pid == owner then
      for _, car in ipairs(decodeJson(msg.data).vehicles) do
        if car.slot == slot then return car end
      end
      break
    end
  end
  error("missing current vehicle registration for " .. owner)
end

local function withRound(name, check, options)
  test(name, function()
    local game = require("cnr.game")
    local original, instance = game.new
    game.new = function(...)
      instance = original(...)
      return instance
    end
    local env
    local ok, err = xpcall(function()
      options = options or {}
      env = serverBoot.boot({ config = encode({ headStartSeconds = options.headstart or 0, runnerCountdownSeconds = 0,
        trafficPerPlayer = 0 }), vehicles = { [1] = { [0] = encode(base) }, [2] = { [0] = encode(base) } },
        rawVehicleEvents = true })
      if options.client then
        local client = bootWireClient({ pid = 1, engineFakes = true })
        local wire = env.connectClient(client, 1)
        env.client, env.bridge = client, wire
        wire:exchange()
        env.vehicles[1] = { [client.veh.id] = encode(base) }
      end
      if options.rebuild then
        env.call("cnr_panel", 1, '{"action":"settings","values":{"carMode":"evolving"}}')
        env.call("cnr_panel", 1, '{"action":"build","op":"new","model":"pickup","name":"Gavril D-Series","parts":{"engine":"base"},"vars":{}}')
        env.panel(2, "start rein")
      elseif options.practice then
        env.panel(1, "test runner")
        env.call("cnr_vehiclePicked", 1, encode({ model = model, config = config }))
      else
        env.startRound()
      end
      env.setupReceipt = env.packet(1, '{"vid":0}', "cnr_myVehicle")
      if options.client then
        env.bridge:down()
        env.client.run(env.client.tick, 1)
        env.bridge:up()
        env.bridge:down()
        local id = env.client.manager.cars.roundCar() or env.client.veh.id
        env.client.run(env.client.engineHook, "onVehicleResetted", id)
        env.client.run(env.client.engineHook, "onVehicleResetted", id)
        env.client.run(env.client.tick, 1)
        local prompt = env.client.lastSent("cnr_myVehicle")
        assert(prompt, "client did not confirm placement")
        local vid = decodeJson(prompt).vid
        env.vehicles[1][vid] = encode(base)
        env.bridge:exchange()
      else
        env.rawCall("cnr_myVehicle", 1, env.setupReceipt)
      end
      if options.practice then
        local ai = decodeJson(assert(env.lastSent("cnr_setupAI")).data).ai[1].id
        env.vehicles[1][3] = encode(base)
        env.call("cnr_aiVehicles", 1, encode({ ai = { { id = ai, vid = 3, instance = 1 } } }))
        env.vidPositions["1-3"] = { pos = {300, 0, 0}, vel = {0, 0, 0} }
        env.aiSlot = ai
      else
        env.call("cnr_myVehicle", 2, '{"vid":0}')
      end
      if options.rebuild then
        env.originalRegistration = registration(env, 1)
        env.call("cnr_panel", 1, '{"action":"apply"}')
        env.call("cnr_setup", 1, '{"parts":{"engine":"tuned"},"vars":{},"changes":[]}')
        local rebuild = decodeJson(assert(env.lastSent("cnr_rebuild")).data).rebuild
        for pid = 1, 2 do
          env.vehicles[pid][0] = encode(tuned)
          local bytes = env.packet(pid, encode({ vid = 0, rebuild = rebuild }), "cnr_myVehicle")
          env.rawCall("cnr_myVehicle", pid, bytes)
          if pid == 1 then env.rebuildReceipt = bytes end
        end
        assertEq(instance.current.state, "ready")
      end
      if options.client then
        env.bridge:send("cnr_panel", { action = "command", text = "go" })
      else
        env.go()
      end
      env.positions[2] = 300
      env.clock = 10
      env.call("cnr_tick")
      assertEq(instance.current.state, options.headstart and "headstart" or "running")
      check(env, instance)
    end, debug.traceback)
    game.new = original
    if env then env.cleanup() end
    assert(ok, err)
  end)
end

local function report(env, pid, registration, kind, data)
  local bytes = env.packet(pid, encode({ kind = kind, vid = registration.vid, instance = registration.instance,
    slot = registration.slot, data = data }), "cnr_vehicleReport")
  env.rawCall("cnr_vehicleReport", pid, bytes)
  return bytes
end

local function notes(game, kind)
  local count = 0
  for _, note in ipairs(game.current.timeline) do
    if note.kind == kind then count = count + 1 end
  end
  return count
end

withRound("only current tagged reset observations consume permission and add illegal resets", function(env, game)
  local tracker = game.current.resetTrackers[1]
  local consume = tracker.consume
  local calls = 0
  function tracker:consume(at)
    assertEq(at, env.clock)
    calls = calls + 1
    return consume(self, at)
  end
  local car = registration(env, 1)
  tracker:grant(env.clock, 1)
  env.rawCall("onVehicleReset", 1, 0)
  assertEq(calls, 0)
  local legal = report(env, 1, car, "reset")
  env.rawCall("cnr_vehicleReport", 1, legal)
  env.rawCall("onVehicleReset", 1, 0)
  assertEq(calls, 1)
  assertEq(notes(game, "illegalReset"), 0)

  env.clock = env.clock + 4
  tracker:block(env.clock + 1)
  report(env, 2, car, "reset")
  report(env, 1, { vid = 0, instance = car.instance + 100 }, "reset")
  assertEq(calls, 1)
  env.rawCall("onVehicleReset", 1, 0)
  local illegal = report(env, 1, car, "reset")
  env.rawCall("onVehicleReset", 1, 0)
  env.rawCall("cnr_vehicleReport", 1, illegal)
  assertEq(calls, 2)
  assertEq(notes(game, "illegalReset"), 1)
end)

withRound("a verified edit updates parts once and native callbacks cannot repeat it", function(env, game)
  local car = registration(env, 1)
  report(env, 1, car, "edit", base)
  assertEq(game.partsBaseline[1].parts.engine, "base")
  env.clock = env.clock + 5
  env.rawCall("onVehicleEdited", 1, 0, encode(tuned))
  assertEq(game.partsBaseline[1].parts.engine, "base")
  env.vehicles[1][0] = encode(tuned)
  local bytes = report(env, 1, car, "edit", tuned)
  env.rawCall("cnr_vehicleReport", 1, bytes)
  env.rawCall("onVehicleEdited", 1, 0, encode(base))
  assertEq(game.partsBaseline[1].parts.engine, "tuned")
  assertEq(notes(game, "partsChanged"), 1)
end)


withRound("native admission and deletion reconcile only with committed ownership after ID reuse", function(env, game)
  local old = registration(env, 1)
  env.rawCall("onVehicleDeleted", 1, old.vid)
  assertEq(registration(env, 1).instance, old.instance)
  env.vehicles[1][0] = nil
  local spawnPacket = encode(base)
  assertEq(env.rawCall("onVehicleSpawn", 1, 0, spawnPacket), 0)
  assertEq(game.current.state, "running")
  assertEq(env.lastSent("cnr_roundCars").data:find('"1-0"', 1, true), nil)
  env.rawCall("postVehicleSpawn", true, 1, 0, spawnPacket)
  assertEq(env.lastSent("cnr_roundCars").data:find('"1-0"', 1, true), nil)
  assertEq(env.rawCall("onVehicleSpawn", 1, 0, spawnPacket), 0)
  env.vehicles[1][0] = spawnPacket
  env.rawCall("postVehicleSpawn", true, 1, 0, spawnPacket)
  local fresh = registration(env, 1)
  assert(fresh.instance ~= old.instance and fresh.vid == old.vid)

  env.vehicles[1][0] = encode(tuned)
  report(env, 1, fresh, "edit", tuned)
  local parts = game.partsBaseline[1].parts
  env.rawCall("onVehicleEdited", 1, 0, spawnPacket)
  env.rawCall("postVehicleEdited", true, 1, 0, spawnPacket)
  env.rawCall("onVehicleDeleted", 1, 0)
  env.rawCall("onVehicleSpawn", 1, 0, spawnPacket)
  env.rawCall("postVehicleSpawn", true, 1, 0, spawnPacket)
  env.rawCall("cnr_myVehicle", 1, env.setupReceipt)
  report(env, 1, old, "reset")
  report(env, 1, old, "edit", base)
  report(env, 1, old, "retired")
  env.call("cnr_tick")
  assertEq(registration(env, 1).instance, fresh.instance)
  assertEq(game.partsBaseline[1].parts, parts)
  assertEq(notes(game, "illegalReset"), 0)
  game.current.resetTrackers[1]:block(env.clock + 1)
  env.rawCall("onVehicleReset", 1, old.vid)
  report(env, 1, fresh, "reset")
  assertEq(notes(game, "illegalReset"), 1)
end)

withRound("a running driver can confirm a different owned car with the current registration", function(env, game)
  local old = registration(env, 1)
  env.vehicles[1][5] = encode(base)
  env.call("cnr_myVehicle", 1, encode({ vid = 5, instance = old.instance + 55 }))
  assertEq(registration(env, 1).instance, old.instance)
  env.call("cnr_myVehicle", 1, encode({ vid = 5, instance = old.instance }))
  local fresh = registration(env, 1)
  assert(fresh.instance ~= old.instance)
  assertEq(fresh.vid, 5)
  env.rawCall("cnr_myVehicle", 1, env.setupReceipt)
  env.rawCall("onVehicleDeleted", 1, 0)
  report(env, 1, old, "reset")
  assertEq(registration(env, 1).instance, fresh.instance)
  assertEq(game.current.state, "running")
end)

for _, reportedVid in ipairs({ 0, "0" }) do
  withRound("a same-ID replacement awaits matching native data with a " .. type(reportedVid) .. " ID", function(env, game)
    local old = registration(env, 1)
    local before = #env.wire
    env.clock = env.clock + 5
    local packet = decodeJson(env.packet(1, encode({ vid = reportedVid, instance = old.instance, data = tuned }), "cnr_myVehicle"))
    packet._cnr.vehicleController = 5
    env.rawCall("cnr_myVehicle", 1, encode(packet))
    assertEq(#env.wire, before)
    env.rawCall("onVehicleEdited", 1, 0, encode(tuned))
    assertEq(registration(env, 1).instance, old.instance)
    assertEq(game.partsBaseline[1].parts.engine, "base")
    env.vehicles[1][0] = encode(tuned)
    env.rawCall("postVehicleEdited", true, 1, 0, encode(tuned))
    local fresh = registration(env, 1)
    assert(fresh.instance ~= old.instance)
    assertEq(fresh.controller, 5)
    assertEq(game.partsBaseline[1].parts.engine, "tuned")
    assertEq(notes(game, "partsChanged"), 1)
    env.rawCall("cnr_myVehicle", 1, env.setupReceipt)
    assertEq(registration(env, 1).instance, fresh.instance)
    assertEq(notes(game, "partsChanged"), 1)
    assertEq(game.current.state, "running")
  end)
end

withRound("only the Practice controller can report the registered AI slot", function(env, game)
  local ai = registration(env, 1, env.aiSlot)
  local tracker = game.current.resetTrackers[env.aiSlot]
  tracker:block(env.clock + 10)
  report(env, 2, ai, "reset")
  report(env, 1, { vid = ai.vid, instance = ai.instance }, "reset")
  env.rawCall("onVehicleReset", 1, ai.vid)
  assertEq(notes(game, "illegalReset"), 0)
  local bytes = report(env, 1, ai, "reset")
  env.rawCall("cnr_vehicleReport", 1, bytes)
  assertEq(notes(game, "illegalReset"), 1)
  assertEq(game.current.timeline[#game.current.timeline].name, "AI cop 1")
  env.vehicles[1][3] = nil
  report(env, 1, ai, "retired")
  assertEq(game.aiCars[env.aiSlot], nil)
  assertEq(registration(env, 1).vid, 0)
end, { practice = true })

withRound("client repair waits for completion and only the native reset before correction scores", function(env, game)
  local client, bridge = env.client, env.bridge
  local car = registration(env, 1)
  bridge:down()
  local function reports()
    local count = 0
    for _, wire in ipairs(client.wire) do
      if wire.ev == "cnr_vehicleReport" then
        local packet = decodeJson(wire.data)
        if packet.kind == "reset" then
          assertEq(packet.instance, car.instance)
          count = count + 1
        end
      end
    end
    return count
  end
  assertEq(reports(), 0, "round setup")
  local function allowed(on)
    local tracker = game.current.resetTrackers[1]
    if on then
      tracker.blockedUntil = nil
      tracker:grant(env.clock, 1)
    else
      tracker:block(env.clock + 10)
    end
    client.run(function()
      local state = arcade.net.scope()
      state.seq = state.seq + 1
      client.rawFire("cnr_state", encode({ resetAllowed = on, _cnr = state }))
    end)
  end
  allowed(false)
  client.run(client.pressReset, "place")
  assertEq(reports(), 0, "denied reset input")
  allowed(true)
  local teleports = client.teleported or 0
  client.run(client.pressReset, "place")
  assertEq(client.teleported, teleports + 1, "the allowed input started a repair")
  assertEq(reports(), 0, "repair started with no reset callback")
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  assertEq(reports(), 0, "repair reset before the cluster callback")
  client.run(client.engineHook, "onSetClusterPosRelRot", client.veh.id, 0)
  assertEq(reports(), 1, "completed repair")
  bridge:up()
  assertEq(notes(game, "illegalReset"), 0)
  game.current.resetTrackers[1]:block(env.clock + 10)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.tick, 0.1)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.engineHook, "onSetClusterPosRelRot", client.veh.id, 0)
  client.run(client.tick, 0.1)
  assertEq(reports(), 2, "one native reset with its manager correction")
  bridge:up()
  assertEq(notes(game, "illegalReset"), 1)
end, { client = true })


withRound("a completed rebuild and the next native runner replacement have separate receipts", function(env, game)
  local rebuilt = registration(env, 1)
  assert(rebuilt.instance ~= env.originalRegistration.instance)
  local before = #env.wire
  env.rawCall("cnr_myVehicle", 1, env.rebuildReceipt)
  assertEq(#env.wire, before + 1)
  assertEq(registration(env, 1).instance, rebuilt.instance)
  local refreshedAck = decodeJson(env.rebuildReceipt)
  local resend = decodeJson(env.packet(1, encode({ vid = 0, rebuild = refreshedAck.rebuild }), "cnr_myVehicle"))
  resend._cnr.operation = refreshedAck._cnr.operation
  env.rawCall("cnr_myVehicle", 1, encode(resend))
  assertEq(registration(env, 1).instance, rebuilt.instance)

  env.vehicles[1][0] = nil
  env.rawCall("onVehicleDeleted", 1, 0)
  local spawnPacket = encode(tuned)
  assertEq(env.rawCall("onVehicleSpawn", 1, 0, spawnPacket), 0)
  env.vehicles[1][0] = spawnPacket
  env.rawCall("postVehicleSpawn", true, 1, 0, spawnPacket)
  local replacement = registration(env, 1)
  assert(replacement.instance ~= rebuilt.instance)
  assertEq(replacement.vid, rebuilt.vid)
  env.rawCall("cnr_myVehicle", 1, env.rebuildReceipt)
  report(env, 1, rebuilt, "reset")
  assertEq(registration(env, 1).instance, replacement.instance)
  assertEq(notes(game, "illegalReset"), 0)
  assertEq(game.current.state, "running")
end, { rebuild = true })

withRound("edit observes committed inventory and snapshot preserves the current reporting registration", function(env, game)
  local current = registration(env, 1)
  env.clock = env.clock + 5
  env.rawCall("onVehicleEdited", 1, 0, encode(tuned))
  local pending = report(env, 1, current, "edit", tuned)
  assertEq(game.partsBaseline[1].parts.engine, "base")
  env.vehicles[1][0] = encode(tuned)
  env.rawCall("postVehicleEdited", true, 1, 0, encode(tuned))
  assertEq(game.partsBaseline[1].parts.engine, "tuned")
  assertEq(notes(game, "partsChanged"), 1)
  env.attach(1)
  for i = #env.wire, 1, -1 do
    local entry = env.wire[i]
    if entry.pid == 1 and entry.ev == "cnr_sessionSnapshot" then
      assertEq(decodeJson(entry.data).view.vehicleRegistration.vehicles[1].instance, current.instance)
      break
    end
  end
  env.rawCall("cnr_vehicleReport", 1, pending)
  assertEq(notes(game, "partsChanged"), 1)
  assertEq(registration(env, 1).instance, current.instance)
end)

local function resetReports(client)
  local reports = {}
  for _, message in ipairs(client.wire) do
    if message.ev == "cnr_vehicleReport" then
      local packet = decodeJson(message.data)
      if packet.kind == "reset" then reports[#reports + 1] = packet end
    end
  end
  return reports
end

local function allowRepair(env, game)
  local tracker = game.current.resetTrackers[1]
  tracker:grant(env.clock, 60)
  env.client.run(function()
    local state = arcade.net.scope()
    state.seq = state.seq + 1
    env.client.rawFire("cnr_state", encode({ resetAllowed = true, _cnr = state }))
  end)
end

withRound("an absent corrective echo cannot swallow a later independent reset", function(env, game)
  local client = env.client
  env.bridge:down()
  game.current.resetTrackers[1]:block(env.clock + 60)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.tick, 8)
  assertEq(#resetReports(client), 1)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.tick, 0.1)
  assertEq(#resetReports(client), 2)
  env.bridge:up()
  assertEq(notes(game, "illegalReset"), 2)
end, { client = true })

withRound("an observed headstart repair keeps its origin across release", function(env, game)
  local client = env.client
  env.bridge:down()
  allowRepair(env, game)
  local origin = client.manager.net.scope()
  local tracker = game.current.resetTrackers[1]
  local consume, calls = tracker.consume, 0
  function tracker:consume(at)
    calls = calls + 1
    return consume(self, at)
  end
  local teleports = client.teleported or 0
  client.run(client.pressReset, "place")
  assertEq(client.teleported, teleports + 1, "repair started during headstart")
  assertEq(#resetReports(client), 0)
  client.run(client.tick, 0.1)
  env.clock = 30
  env.call("cnr_tick")
  env.bridge:down()
  assertEq(game.current.state, "running")
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.engineHook, "onSetClusterPosRelRot", client.veh.id, 0)
  local repairs = resetReports(client)
  assertEq(#repairs, 1)
  assertEq(repairs[1]._cnr.phaseRev, origin.phaseRev)
  env.bridge:up()
  assertEq(notes(game, "illegalReset"), 0)
  assertEq(calls, 1, "the server consumed the allowance")

  local oldPhase = decodeJson(env.packet(1, encode({ kind = "reset", vid = repairs[1].vid,
    instance = repairs[1].instance }), "cnr_vehicleReport"))
  oldPhase._cnr.phaseRev = origin.phaseRev - 1
  oldPhase._cnr.attachment = repairs[1]._cnr.attachment
  oldPhase._cnr.seq = repairs[1]._cnr.seq + 1
  env.rawCall("cnr_vehicleReport", 1, encode(oldPhase))
  assertEq(calls, 1, "a countdown report cannot score in the chase")
end, { client = true, headstart = 20 })

withRound("late placement echoes with a reset and cluster in the same frame do not score", function(env, game)
  local client = env.client
  env.bridge:down()
  game.current.resetTrackers[1]:block(env.clock + 60)
  client.run(function()
    for _ = 1, 2 do client.engineHook("onVehicleResetted", client.veh.id) end
    for _ = 1, 2 do client.engineHook("onSetClusterPosRelRot", client.veh.id, 0) end
    client.tick(0.1)
  end)
  assertEq(#resetReports(client), 0)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.tick, 0.1)
  assertEq(#resetReports(client), 1)
  env.bridge:up()
  assertEq(notes(game, "illegalReset"), 1)
end, { client = true })

withRound("the first reset takes its cluster when a direct reset follows in the same frame", function(env, game)
  local client = env.client
  env.bridge:down()
  allowRepair(env, game)
  client.run(client.pressReset, "place")
  client.run(function()
    client.engineHook("onVehicleResetted", client.veh.id)
    client.veh.pos = client.veh.pos + vec3(3, 0, 0)
    local independentPosition = client.veh.pos
    arcade.cars.ownCarStep()
    client.engineHook("onVehicleResetted", client.veh.id)
    client.engineHook("onSetClusterPosRelRot", client.veh.id, 0)
    client.veh.pos = vec3(500, 500, 0)
    client.tick(0.1)
    assertEq(client.veh.pos, independentPosition, "the correction uses the independently reset car's sampled pose")
  end)
  assertEq(#resetReports(client), 2)
  env.bridge:up()
  assertEq(notes(game, "illegalReset"), 0)
end, { client = true })

withRound("an unrelated clustered reset cannot complete a dropped repair", function(env, game)
  local client = env.client
  env.bridge:down()
  allowRepair(env, game)
  local teleports = client.teleported or 0
  client.run(client.pressReset, "place")
  assertEq(client.teleported, teleports + 1)
  client.run(client.tick, 8)
  client.run(client.engineHook, "onVehicleResetted", client.veh.id)
  client.run(client.engineHook, "onSetClusterPosRelRot", client.veh.id, 0)
  client.run(client.tick, 0.1)
  assertEq(#resetReports(client), 0)
end, { client = true })

for _, resetFirst in ipairs({ true, false }) do
  local order = resetFirst and "before" or "after"
  withRound("an independent reset " .. order .. " a repair request preserves its completion", function(env, game)
    local client = env.client
    env.bridge:down()
    allowRepair(env, game)
    local function nativeReset()
      client.run(client.engineHook, "onVehicleResetted", client.veh.id)
    end
    if resetFirst then nativeReset() end
    local teleports = client.teleported or 0
    client.run(client.pressReset, "place")
    assertEq(client.teleported, teleports + 1)
    if not resetFirst then nativeReset() end
    client.run(client.tick, 0.1)
    assertEq(#resetReports(client), 1, "the independent reset reports")
    nativeReset()
    client.run(client.engineHook, "onSetClusterPosRelRot", client.veh.id, 0)
    client.run(client.tick, 0.1)
    assertEq(#resetReports(client), 2, "the subsequent repair completion reports")
    assertEq(client.teleported, teleports + 1, "no correction overwrites the repair movement")
  end, { client = true })
end

withRound("an unrelated pre-spawn callback cannot replace the matching reservation", function(env)
  local old = registration(env, 1)
  env.vehicles[1][0] = nil
  env.rawCall("onVehicleDeleted", 1, 0)
  local currentPacket, stalePacket = encode(tuned), encode(base)
  assertEq(env.rawCall("onVehicleSpawn", 1, 0, currentPacket), 0)
  assertEq(env.rawCall("onVehicleSpawn", 1, 0, stalePacket), 0)
  env.rawCall("postVehicleSpawn", false, 1, 0, stalePacket)
  env.vehicles[1][0] = currentPacket
  env.rawCall("postVehicleSpawn", true, 1, 0, currentPacket)
  assert(registration(env, 1).instance ~= old.instance)
end)

test("Practice AI registration can confirm an admission before its native post", function()
  local env = serverBoot.boot({ maxCars = 7, rawVehicleEvents = true })
  local ok, err = xpcall(function()
    env.call("cnr_sitOut", 1, '{"on":true}')
    env.panel(1, "test runner")
    env.call("cnr_vehiclePicked", 1, encode({ model = model, config = config }))
    local setup = decodeJson(assert(env.lastSent("cnr_setupAI")).data)
    assertEq(setup.aiOnly, true)
    assertEq(#setup.ai, 3)
    local packet, ai = encode(base), {}
    for vid, row in ipairs(setup.ai) do
      assertEq(env.rawCall("onVehicleSpawn", 1, vid, packet), 0)
      env.vehicles[1][vid] = "G:guest:1-" .. vid .. ":" .. packet:gsub("^{", "{ ")
      ai[vid] = { vid = vid, id = row.id, instance = 1 }
    end
    env.call("cnr_aiVehicles", 1, encode({ ai = ai }))
    local current = registration(env, 1, ai[1].id)
    for vid in ipairs(ai) do env.rawCall("postVehicleSpawn", true, 1, vid, packet) end
    assertEq(registration(env, 1, ai[1].id).instance, current.instance)
    env.vehicles[1][1] = nil
    env.rawCall("onVehicleDeleted", 1, 1)
    assertEq(env.rawCall("onVehicleSpawn", 1, 1, packet), 1, "a completed admission uses the lifetime allowance")
  end, debug.traceback)
  env.cleanup()
  assert(ok, err)
end)

test("AI-only admission reserves at most three pending native spawns", function()
  local env = serverBoot.boot({ maxCars = 7, rawVehicleEvents = true })
  local ok, err = xpcall(function()
    env.call("cnr_sitOut", 1, '{"on":true}')
    env.panel(1, "test runner")
    env.call("cnr_vehiclePicked", 1, encode({ model = model, config = config }))
    assertEq(decodeJson(assert(env.lastSent("cnr_setupAI")).data).aiOnly, true)
    local packet = encode(base)
    assertEq(env.rawCall("onVehicleSpawn", 1, 1, packet), 0)
    assertEq(env.rawCall("onVehicleSpawn", 1, 1, packet), 0)
    assertEq(env.rawCall("onVehicleSpawn", 1, 2, packet), 0)
    assertEq(env.rawCall("onVehicleSpawn", 1, 3, packet), 0)
    assertEq(env.rawCall("onVehicleSpawn", 1, 4, packet), 1)
    env.rawCall("postVehicleSpawn", false, 1, 2, encode(tuned))
    assertEq(env.rawCall("onVehicleSpawn", 1, 4, packet), 1)
    env.rawCall("postVehicleSpawn", false, 1, 2, packet)
    assertEq(env.rawCall("onVehicleSpawn", 1, 4, packet), 0)
    env.vehicles[1][1] = packet
    env.rawCall("postVehicleSpawn", true, 1, 1, packet)
    assertEq(env.rawCall("onVehicleSpawn", 1, 5, packet), 1)
    env.panel(1, "stop")
    env.panel(1, "test runner")
    env.call("cnr_vehiclePicked", 1, encode({ model = model, config = config }))
    assertEq(env.rawCall("onVehicleSpawn", 1, 5, packet), 0, "expired Practice admissions do not use a new allowance")
  end, debug.traceback)
  env.cleanup()
  assert(ok, err)
end)
