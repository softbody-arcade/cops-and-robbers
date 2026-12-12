dofile("tests/server_boot.lua")
dofile("tests/client_stubs.lua")

local gameModule = require("cnr.game")
local cycleModule = require("arcade.cycle")
local store = require("arcade.store")
local encode = serverBoot.encode
local pick = '{"model":"pickup","config":"vehicles/pickup/base.pc"}'
local spawn = '{"jbm":"pickup"}'
local config = '{"autoNextRound":true,"autoNextDelaySeconds":5,"runnerCountdownSeconds":0,"headStartSeconds":0,"trafficPerPlayer":1}'

local function failureTest(name, check, beforeBoot, rawTransport)
  test(name, function()
    local fixture, restores, env = { games = {} }, {}
    function fixture.replace(owner, key, replacement)
      local previous = owner[key]
      restores[#restores + 1] = function() owner[key] = previous end
      owner[key] = replacement
      return previous
    end
    local ok, err = xpcall(function()
      local newCycle = cycleModule.new
      fixture.replace(cycleModule, "new", function(...)
        local cycle = newCycle(...)
        fixture.cycle, fixture.ctx = cycle, cycle:context()
        return cycle
      end)
      local newGame = gameModule.new
      fixture.replace(gameModule, "new", function(...)
        local game = newGame(...)
        fixture.games[#fixture.games + 1] = game
        return game
      end)
      if beforeBoot then beforeBoot(fixture) end
      env = serverBoot.boot({ config = config, maxCars = 4, rawTransport = rawTransport,
        vehicles = { [1] = { [0] = "runner", [9] = "personal" }, [2] = { [0] = "cop" } },
        leaderboard = '{"format":2,"runs":[{"player":"Earlier","survivedSeconds":12,"endedAt":1,"map":"west_coast_usa"}]}' })
      fixture.env = env
      check(fixture)
    end, debug.traceback)
    if env then env.cleanup() end
    for i = #restores, 1, -1 do restores[i]() end
    assert(ok, err)
  end)
end

local function fault(message)
  return function() error(message, 0) end
end

local function sent(env, event, filter)
  local matches = {}
  for _, message in ipairs(env.wire) do
    if message.ev == event then
      local data = decodeJson(message.data)
      if not filter or filter(data, message.pid) then matches[#matches + 1] = data end
    end
  end
  return matches
end

local function recovery(f)
  assertEq(f.cycle:state(), "lobby")
  assertEq(f.ctx.autoRounds:pending(), nil)
  assertEq(#sent(f.env, "cnr_sessionChanged", function(data) return data.phase == "lobby" end), 1)
  assertEq(#sent(f.env, "cnr_lobby", function(data, pid) return pid == -1 and data.active == false and data.recovering end), 1)
  assertEq(#sent(f.env, "cnr_notice", function(data, pid) return pid == -1 and data.tone == "warn" end), 1)
  assertEq(f.ctx.settings:get("autoNextDelaySeconds"), 5)
end

local function run(f, placeTraffic, runnerAck)
  local env = f.env
  env.startRound()
  env.call("cnr_myVehicle", 1, runnerAck or '{"vid":0}')
  env.call("cnr_myVehicle", 2, '{"vid":0}')
  if placeTraffic then
    assertEq(f.ctx.traffic:openCount(1), 1)
    env.vehicles[1][3] = "traffic"
    env.call("cnr_trafficCars", 1, '{"vids":[9,3,99]}')
    env.call("cnr_trafficCars", 1, '{"vids":[3,99]}')
  end
  env.go()
  env.clock = env.clock + 1
  env.call("cnr_tick")
  assertEq(f.games[#f.games].current.state, "running")
  env.wire, env.sent = {}, {}
end

local function count(f)
  return #f.ctx.leaderboard:document().runs
end

local function runsInPanel(env)
  env.call("cnr_panel", 1, '{"action":"open"}')
  for _, row in ipairs(decodeJson(assert(env.lastSent("cnr_panelState")).data).players) do
    if row.name == "Reinder" then return row.runs end
  end
end

failureTest("a failed Start unwinds the command before setup or panel continuation", function(f)
  local env, game = f.env, f.games[1]
  local called = 0
  game.start = fault("start fixture")
  game.panelState = function() called = called + 1; return {} end
  env.call("cnr_panel", 1, '{"action":"open"}')
  env.wire, env.sent = {}, {}
  env.panel(1, "start Reinder")
  assertEq(called, 1)
  assertEq(#sent(env, "cnr_roundSetup"), 0)
  assertEq(#sent(env, "cnr_roundEnd"), 1)
  assertEq(env.logHas("start fixture"), true)
  recovery(f)
  env.call("cnr_tick")
  env.attach(2)
  assertEq(called, 1)
  assertEq(count(f), 1)
end)

failureTest("a tick fault cancels pending automatic work and survives cleanup failures", function(f)
  local env, game, ctx = f.env, f.games[1], f.ctx
  run(f, true)
  ctx.autoRounds:schedule(env.clock + 10)
  local clear = ctx.cars.clearRound
  ctx.cars.clearRound = function() error("cars cleanup fixture", 0) end
  local remove = MP.RemoveVehicle
  MP.RemoveVehicle = function(pid, vid)
    if pid == 1 and vid == 0 then error("removal fixture", 0) end
    remove(pid, vid)
  end
  local calls = 0
  game.tick = function() calls = calls + 1; error("tick fixture", 0) end
  env.call("cnr_tick")
  recovery(f)
  assertEq(count(f), 1)
  assertEq(ctx.traffic:openCount(1), nil)
  assertEq(#f.cycle:operations(1), 0)
  assertEq(#sent(env, "cnr_roundCars", function(data) return next(data.keys) == nil end), 1)
  table.sort(env.removed)
  assertEq(table.concat(env.removed, ","), "1-3,2-0")
  assertEq(env.logHas("cars cleanup fixture"), true)
  assertEq(env.logHas("removal fixture"), true)
  ctx.cars.clearRound, MP.RemoveVehicle = clear, remove
  env.clock = env.clock + 20
  env.call("cnr_tick")
  assertEq(calls, 1)
  assertEq(#f.games, 1)
  env.panel(1, "start Reinder")
  assertEq(#f.games, 2)
  assertEq(env.removed[3], "1-0")
  assertEq(#env.removed, 3)
end)

failureTest("a nested board projection unwinds before the rest of the tick", function(f)
  local env, game = f.env, f.games[1]
  run(f)
  env.call("cnr_board", 1, '{"action":"open"}')
  env.call("cnr_board", 2, '{"action":"open"}')
  env.wire = {}
  local checked, continued = 0, false
  game.boardView = function() checked = checked + 1; error("nested board fixture", 0) end
  game.tick = function()
    f.ctx.leaderboard:push()
    continued = true
  end
  env.call("cnr_tick")
  assertEq(checked, 1)
  assertEq(continued, false)
  assertEq(#sent(env, "cnr_boardState"), 0)
  recovery(f)
end)

failureTest("a failed panel open still subscribes the player to the recovery view", function(f)
  local env, game = f.env, f.games[1]
  env.wire, env.sent = {}, {}
  game.panelState = fault("panel open fixture")
  env.call("cnr_panel", 1, '{"action":"open"}')
  local panel = assert(env.lastSent("cnr_panelState"))
  assertEq(panel.pid, 1)
  assertEq(decodeJson(panel.data).can.start, true)
  recovery(f)
end)

failureTest("a replacement confirmed under the same vehicle ID earns a different cleanup registration", function(f)
  local env, cars = f.env, f.ctx.cars
  local register, registrations = cars.registerCleanup, {}
  cars.registerCleanup = function(self, pid, vid)
    local record = register(self, pid, vid)
    if pid == 1 and vid == 0 then registrations[#registrations + 1] = record end
    return record
  end
  run(f)
  assertEq(cars:instance(1), nil)
  env.vehicles[1][0] = nil
  env.call("onVehicleDeleted", 1, 0)
  assertEq(env.call("onVehicleSpawn", 1, 0, spawn), 0)
  env.vehicles[1][0] = "replacement"
  env.call("cnr_myVehicle", 1, '{"vid":0}')
  assertEq(#registrations, 2)
  assert(registrations[1].id ~= registrations[2].id)
  assertEq(cars:instance(1), 1)
  cars:retireCleanup(registrations[1])
  f.games[1].tick = fault("replacement fixture")
  env.call("cnr_tick")
  table.sort(env.removed)
  assertEq(table.concat(env.removed, ","), "1-0,2-0")
  recovery(f)
end)

failureTest("practice cleanup removes registered AI and releases parked bystanders", function(f)
  local env, cars = f.env, f.ctx.cars
  env.panel(1, "test runner")
  env.call("cnr_vehiclePicked", 1, pick)
  env.call("cnr_myVehicle", 1, '{"vid":0}')
  local setup = decodeJson(assert(env.lastSent("cnr_setupAI")).data)
  local ai = assert(setup.ai[1].id)
  assertEq(f.ctx.spectators:isParked(2), true)
  local register, registrations = cars.registerCleanup, {}
  cars.registerCleanup = function(self, pid, vid)
    local record = register(self, pid, vid)
    if pid == 1 and vid == 4 then registrations[#registrations + 1] = record end
    return record
  end
  env.vehicles[1][4] = "practice AI"
  env.call("cnr_aiVehicles", 1, encode({ ai = { { id = ai, vid = 4, instance = 1 } } }))
  env.vehicles[1][4] = nil
  env.call("onVehicleDeleted", 1, 4)
  assertEq(env.call("onVehicleSpawn", 1, 4, spawn), 0)
  env.vehicles[1][4] = "replacement AI"
  env.call("cnr_aiVehicles", 1, encode({ ai = { { id = ai, vid = 4, instance = 2 } } }))
  assertEq(#registrations, 2)
  assert(registrations[1].id ~= registrations[2].id)
  env.wire = {}
  f.games[1].tick = fault("practice fixture")
  env.call("cnr_tick")
  table.sort(env.removed)
  assertEq(table.concat(env.removed, ","), "1-0,1-4")
  assertEq(f.ctx.spectators:isParked(2), false)
  assertEq(#sent(env, "cnr_parkBystanderCars", function(data, pid) return pid == 2 and data.on == false end), 1)
  recovery(f)
end)

failureTest("a failed release cannot remove a new lobby car with the integer form of the same vehicle ID", function(f)
  local env = f.env
  run(f, false, '{"vid":0.0}')
  local remove = MP.RemoveVehicle
  MP.RemoveVehicle = function(pid, vid)
    if pid == 1 then error("release fixture", 0) end
    remove(pid, vid)
  end
  f.games[1].tick = fault("cleanup fixture")
  env.call("cnr_tick")
  recovery(f)
  env.vehicles[1][0] = nil
  assertEq(env.call("onVehicleSpawn", 1, 0, spawn), 0)
  env.vehicles[1][0] = "new personal car"
  MP.RemoveVehicle = remove
  env.panel(1, "start Reinder")
  assertEq(f.cycle:state(), "round")
  assertEq(table.concat(env.removed, ","), "2-0")
end)

for _, case in ipairs({ { "onVehicleSpawn", 1 }, { "onVehicleEdited", 0 } }) do
  failureTest(case[1] .. " takes the synchronous safe fallback on a policy throw", function(f)
    local env, game = f.env, f.games[1]
    run(f)
    game.checkVehicle = fault("admission fixture")
    assertEq(env.call(case[1], 1, 9, spawn), case[2])
    recovery(f)
    for _, removed in ipairs(env.removed) do assert(removed ~= "1-9") end
  end)
end

failureTest("a failure before acceptance leaves the record and completed-run counts untouched", function(f)
  local env = f.env
  run(f)
  local record
  f.ctx.round.finish = function(_, _, _, _, settlement)
    record = settlement and settlement.record
    error("before acceptance fixture", 0)
  end
  env.panel(1, "end")
  assertEq(record and record.player, "Reinder")
  assertEq(record and record.cops[1], "name:Bob")
  assertEq(count(f), 1)
  assertEq(runsInPanel(env), 0)
  recovery(f)
end)

for _, seam in ipairs({ "roundFinished", "boardView", "cleanup", "roundEnd send", "top send" }) do
  failureTest("a " .. seam .. " throw preserves and saves the accepted result once", function(f)
    local env, game = f.env, f.games[1]
    run(f)
    env.call("cnr_board", 1, '{"action":"open"}')
    env.wire = {}
    local writes = 0
    local write = store.writeJson
    f.replace(store, "writeJson", function(path, ...)
      if path == env.dir .. "data/leaderboard.json" then writes = writes + 1 end
      return write(path, ...)
    end)
    if seam == "roundFinished" or seam == "boardView" then
      game[seam] = fault(seam .. " fixture")
    elseif seam == "cleanup" then
      f.ctx.spectators.releaseAll = fault(seam .. " fixture")
    else
      local send = MP.TriggerClientEvent
      local target = seam == "roundEnd send" and "cnr_roundEnd" or "cnr_top"
      local thrown
      MP.TriggerClientEvent = function(pid, event, data)
        local ok, err = send(pid, event, data)
        if event == target and not thrown then
          thrown = true
          error(seam .. " fixture", 0)
        end
        return ok, err
      end
    end
    env.panel(1, "end")
    assertEq(count(f), 2)
    assertEq(runsInPanel(env), 1)
    assertEq(#sent(env, "cnr_roundEnd"), 1)
    assertEq(writes, 1)
    recovery(f)
    env.attach(2)
    local snapshots = sent(env, "cnr_sessionSnapshot")
    local recovered = assert(snapshots[#snapshots]).view
    assertEq(recovered.role, "lobby")
    assertEq(recovered.result.reason, "called")
    assertEq(recovered.result.autoNextSeconds, nil)
    env.clock = env.clock + 20
    env.call("cnr_tick")
    assertEq(#f.games, 1)
    env.panel(1, "start Reinder")
    assertEq(#f.games, 2)
    assertEq(runsInPanel(env), 1)
    assertEq(writes, 1)
  end)
end

for _, failure in ipairs({ "before delivery", "after delivery", "before delivery and the first lobby send fails" }) do
  local deliver = failure == "after delivery"
  local missLobby = failure == "before delivery and the first lobby send fails"
  failureTest("recovery restores connected controls when the result send throws " .. failure, function(f)
    local env = f.env
    local client = bootWireClient()
    local wire = env.connectClient(client, 1)
    wire:exchange()
    wire:send("cnr_panel", { action = "command", text = "start Reinder" })
    wire:down(function(message) return message.ev == "cnr_sessionChanged" end)
    wire:send("cnr_vehiclePicked", decodeJson(pick))
    local plan = env.lastSent("cnr_planStart")
    if plan then
      wire:down(function(message) return message.ev == "cnr_sessionChanged" end)
      local pose = { pos = { x = 0, y = 0, z = 0 }, dir = { x = 1, y = 0, z = 0 } }
      wire:send("cnr_startGrid", { id = decodeJson(plan.data).id, slots = { pose, pose } })
    end
    wire:down()
    client.run(client.tick, 0.25)
    assertEq(client.actionFilter.cnr_locked, true)
    wire:send("cnr_panel", { action = "command", text = "go" })
    env.clock = env.clock + 1
    env.call("cnr_tick")
    wire:down()
    local send = MP.TriggerClientEvent
    local resultAttempts = 0
    local failedLobby = false
    MP.TriggerClientEvent = function(pid, event, data)
      if missLobby and not failedLobby and event == "cnr_lobby" and decodeJson(data).recovering then
        failedLobby = true
        error("first recovery view not delivered", 0)
      end
      if event ~= "cnr_roundEnd" then return send(pid, event, data) end
      resultAttempts = resultAttempts + 1
      if deliver then send(pid, event, data) end
      error("connected publication fixture", 0)
    end
    wire:send("cnr_panel", { action = "command", text = "end" })
    wire:down()
    if missLobby then
      assertEq(failedLobby, true)
      env.call("cnr_tick")
      wire:down()
    end
    client.run(client.tick, 0.25)
    assertEq(resultAttempts, 1)
    assertEq(client.actionFilter.cnr_locked, false)
    assertEq(client.run(client.manager.cars.frozen), false)
    if deliver then
      assert(client.hud().result)
      assertEq(client.hud().result.nextIn, nil)
    else
      assertEq(client.hud().result, nil)
    end
    assertEq(count(f), 2)
    assertEq(f.cycle:state(), "lobby")
  end)
end

failureTest("a throwing store keeps the result visible and reports the existing persistence error", function(f)
  local env = f.env
  run(f)
  env.call("cnr_board", 1, '{"action":"open"}')
  env.wire = {}
  local writes = 0
  local write = store.writeJson
  f.replace(store, "writeJson", function(path, ...)
    if path == env.dir .. "data/leaderboard.json" then
      writes = writes + 1
      error("write fixture", 0)
    end
    return write(path, ...)
  end)
  env.panel(1, "end")
  assertEq(count(f), 2)
  assertEq(writes, 1)
  assertEq(runsInPanel(env), 1)
  assertEq(#sent(env, "cnr_roundEnd"), 1)
  assertEq(#sent(env, "cnr_boardState"), 1)
  assertEq(#sent(env, "cnr_top"), 2)
  assertEq(env.logHas("could not save leaderboard.json: write fixture"), true)
end)

failureTest("the healthy result precedes rules, the save and derived board and top updates", function(f)
  local env = f.env
  run(f)
  env.call("cnr_board", 1, '{"action":"open"}')
  env.wire = {}
  local write = store.writeJson
  local order = {}
  f.replace(store, "writeJson", function(path, ...)
    if path == env.dir .. "data/leaderboard.json" then order[#order + 1] = "save" end
    return write(path, ...)
  end)
  local send = MP.TriggerClientEvent
  local resultEvents = { cnr_roundEnd = "end", cnr_rules = "rules", cnr_boardState = "board", cnr_top = "top" }
  MP.TriggerClientEvent = function(pid, event, data)
    if resultEvents[event] then order[#order + 1] = resultEvents[event] end
    return send(pid, event, data)
  end
  local finished = f.games[1].roundFinished
  f.games[1].roundFinished = function(game)
    finished(game)
    game:pushRules()
  end
  env.panel(1, "end")
  assertEq(table.concat(order, ","), "end,rules,save,board,top,top")
  assertEq(count(f), 2)
end)

failureTest("a results provider failure cancels an already published automatic countdown", function(f)
  local env = f.env
  run(f)
  env.panel(1, "end")
  assertEq(f.cycle:state(), "results")
  assert(f.ctx.autoRounds:pending())
  env.call("cnr_panel", 1, '{"action":"open"}')
  env.wire = {}
  f.games[1].panelState = fault("results view fixture")
  env.call("cnr_tick")
  recovery(f)
  assertEq(count(f), 2)
  assertEq(#sent(env, "cnr_roundEnd"), 0)
  assertEq(#sent(env, "cnr_autoNext"), 1)
end)

failureTest("an attachment expiry fault interrupts the same snapshot dispatch", function(f)
  local env, game = f.env, f.games[1]
  env.panel(1, "start Reinder")
  assert(f.ctx.round:pending("pick", 1))
  env.wire = {}
  game.operationExpired = fault("attachment fixture")
  env.attach(1)
  assertEq(#sent(env, "cnr_sessionSnapshot"), 0)
  recovery(f)
end)

failureTest("a scoped operation deadline fault stops the rest of that tick", function(f)
  local env, game = f.env, f.games[1]
  env.startRound()
  assert(f.ctx.round:pending("car", 1))
  assert(f.ctx.round:pending("car", 2))
  local expired = 0
  game.tick = function() end
  game.operationExpired = function()
    expired = expired + 1
    error("scoped deadline fixture", 0)
  end
  env.wire = {}
  env.clock = env.clock + 21
  env.call("cnr_tick")
  assertEq(expired, 1)
  assertEq(#f.cycle:operations(1), 0)
  assertEq(#f.cycle:operations(2), 0)
  recovery(f)
end)

for _, seam in ipairs({ "require", "manifest", "new", "loadBuild", "loadStations" }) do
  local attempts = 0
  failureTest("startup " .. seam .. " faults leave manager events and an explicit retry available", function(f)
    local env = f.env
    recovery(f)
    assertEq(attempts, 1)
    assertEq(runsInPanel(env), 0)
    assertEq(count(f), 1)
    assertEq(#sent(env, "cnr_sessionSnapshot"), 2)
    assert(env.events.cnr_panel and env.events.cnr_board and env.events.cnr_tick)
    env.call("cnr_tick")
    env.call("cnr_board", 1, '{"action":"open"}')
    env.call("cnr_startGridReady", 1, '{}')
    assertEq(attempts, 1)
    env.panel(1, "start nobody")
    assertEq(attempts, 2)
    recovery(f)
    env.panel(1, "start nobody")
    assertEq(f.cycle:state(), "lobby")
    assert(env.events.cnr_vehiclePicked)
    assertEq(#sent(env, "cnr_pickVehicle"), 0)
    env.panel(1, "start Reinder")
    assertEq(f.cycle:state(), "round")
    assertEq(#sent(env, "cnr_pickVehicle"), 1)
    env.call("cnr_vehiclePicked", 1, pick)
    assertEq(#sent(env, "cnr_planStart"), 1)
  end, function(f)
    local function fail()
      attempts = attempts + 1
      if attempts < 3 then error(seam .. " startup fixture", 0) end
    end
    if seam == "require" then
      f.replace(package.loaded, "cnr.game", nil)
      f.replace(package.preload, "cnr.game", function() fail(); return gameModule end)
    elseif seam == "manifest" then
      local manifest = gameModule.manifest
      f.replace(gameModule, "manifest", function(...) fail(); return manifest(...) end)
    else
      local new = gameModule.new
      f.replace(gameModule, "new", function(...)
        if seam == "new" then fail() end
        local game = new(...)
        if seam ~= "new" then
          local original = game[seam]
          game[seam] = function(self, ...) fail(); return original(self, ...) end
        end
        return game
      end)
    end
  end)
end

failureTest("dispatch preserves nils and all healthy hook return values", function(f)
  f.games[1].testReturns = function() return nil, "value", nil, false, nil end
  local actual = table.pack(f.cycle:dispatch("testReturns"))
  assertEq(actual.n, 5)
  assertEq(actual[2], "value")
  assertEq(actual[4], false)
end)

failureTest("a client fault removes one cop and keeps the remaining chase and connection usable", function(f)
  local env, game = f.env, f.games[1]
  run(f)
  local session = env.boundary.session
  local report = env.packet(2, '{"operation":"frame","pid":1}')
  env.rawCall("cnr_clientFault", 2, report)
  env.rawCall("cnr_clientFault", 2, report)
  env.call("cnr_clientFault", 2, '{"operation":"frame"}')
  assertEq(game.current.players[2], nil)
  assertEq(game.current.players[1], "Reinder")
  assertEq(f.ctx.roster:players()[2], "Bob")
  assertEq(env.boundary.session, session)
  assertEq(#sent(env, "cnr_roundEnd"), 0)
  env.panel(1, "end")
  assertEq(decodeJson(assert(env.lastSent("cnr_roundEnd")).data).reason, "called")
end)

for _, phase in ipairs({ "preparation", "chase" }) do
  failureTest("a runner fault in " .. phase .. " follows the current loss rule", function(f)
    local env = f.env
    if phase == "preparation" then env.startRound() else run(f) end
    env.wire, env.sent = {}, {}
    env.call("cnr_clientFault", 1, '{"operation":"frame"}')
    assertEq(#sent(env, "cnr_roundEnd"), 1)
    assertEq(decodeJson(assert(env.lastSent("cnr_roundEnd")).data).reason,
      phase == "preparation" and "cancelled" or "disconnect")
    env.call("onPlayerDisconnect", 1)
    assertEq(#sent(env, "cnr_roundEnd"), 1)
  end)
end

local function report(env, pid)
  env.call("cnr_clientFault", pid, '{"operation":"frame"}')
end

local function reloadCars(env)
  env.vehicles[1][0], env.vehicles[2][0] = "runner", "cop"
end

for _, first in ipairs({ "fault", "disconnect" }) do
  failureTest("a cop leaves once when " .. first .. " wins the disconnect race", function(f)
    local env, game = f.env, f.games[1]
    run(f)
    local calls, leave = 0, game.leave
    game.leave = function(self, pid, at)
      if pid == 2 then calls = calls + 1 end
      return leave(self, pid, at)
    end
    local bytes = env.packet(2, '{"operation":"frame"}')
    if first == "fault" then env.rawCall("cnr_clientFault", 2, bytes) end
    env.call("onPlayerDisconnect", 2)
    env.names = { "Reinder" }
    env.rawCall("cnr_clientFault", 2, bytes)
    assertEq(calls, 1)
    assertEq(game.current.players[2], nil)
    assertEq(#sent(env, "cnr_roundEnd"), 0)
  end)
end

failureTest("lobby and practice bystander reports leave the participant and strike state alone", function(f)
  local env, game = f.env, f.games[1]
  local calls, leave = 0, game.leave
  game.leave = function(...)
    calls = calls + 1
    return leave(...)
  end
  report(env, 2)
  env.panel(1, "test runner")
  env.call("cnr_vehiclePicked", 1, pick)
  assertEq(game.current.test, true)
  assertEq(game.current.players[2], nil)
  local session = env.boundary.session
  report(env, 2)
  assertEq(calls, 0)
  assertEq(env.boundary.session, session)
  assertEq(f.ctx.roster:sittingOut(2), false)
  env.panel(1, "cancel")
  reloadCars(env)
  run(f)
  report(env, 2)
  assertEq(calls, 1)
  assertEq(f.ctx.roster:sittingOut(2), false)
end)

failureTest("a connection keeps its failure sit-out through a panel remount, attachment refresh and Play", function(f)
  local env = f.env
  for i = 1, 2 do
    reloadCars(env)
    run(f)
    report(env, 2)
    assertEq(f.ctx.roster:sittingOut(2), i == 2)
    env.panel(1, "end")
  end
  env.call("cnr_panel", 2, '{"action":"open"}')
  env.call("cnr_panel", 2, '{"action":"close"}')
  env.attach(2)
  local views = sent(env, "cnr_sessionSnapshot")
  assertEq(views[#views].view.sitOut, true)
  env.call("cnr_sitOut", 2, '{"on":false}')
  assertEq(decodeJson(assert(env.lastSent("cnr_sitOut")).data).on, true)
  env.wire, env.sent = {}, {}
  env.startRound()
  assertEq(#sent(env, "cnr_roundSetup"), 0)
  env.call("onPlayerDisconnect", 2)
  env.names = { "Reinder" }
  env.names[2] = "Bob"
  env.call("onPlayerJoin", 2)
  assertEq(f.ctx.roster:sittingOut(2), false)
  env.startRound()
  assertEq(#sent(env, "cnr_roundSetup"), 2)
end)

failureTest("a completed intervening round clears a connection's first strike", function(f)
  local env = f.env
  for i = 1, 3 do
    reloadCars(env)
    run(f)
    if i ~= 2 then report(env, 2) end
    env.panel(1, "end")
  end
  assertEq(f.ctx.roster:sittingOut(2), false)
end)

failureTest("physical join during picking and ACK after the pick become a spectator without failing placement", function(f)
  local env, game = f.env, f.games[1]
  env.names = { "Reinder", "Bob", "Kim", "Dana" }
  local function event(pid, name, data)
    return env.rawCall(name, pid, env.packet(pid, data, name))
  end
  env.attach(1)
  env.rawCall("cnr_sessionHello", 4, encode({ protocol = 999, version = CNR_VERSION, request = 1 }))
  assertEq(f.ctx.roster:attached(4), false)
  event(1, "cnr_panel", '{"action":"command","text":"start Reinder"}')
  assertEq(f.cycle:state(), "lobby")
  env.attach(2)
  event(1, "cnr_panel", '{"action":"command","text":"start Reinder"}')
  env.rawCall("onPlayerJoin", 3)
  env.rawCall("cnr_sessionHello", 3, encode({ protocol = 1, version = CNR_VERSION, request = 99 }))
  local challenges = sent(env, "cnr_sessionChallenge", function(_, pid) return pid == 3 end)
  env.rawCall("cnr_sessionHello", 3, encode({
    protocol = 1, version = CNR_VERSION, challenge = challenges[#challenges].challenge, hello = 99,
  }))
  local offers = sent(env, "cnr_sessionOffer", function(_, pid) return pid == 3 end)
  local ack = assert(offers[#offers])
  ack.version = CNR_VERSION

  event(1, "cnr_vehiclePicked", pick)
  assertEq(game.current.state, "prep")
  assertEq(game.current.players[3], nil)
  assertEq(game.current.players[4], nil)
  assertEq(#sent(env, "cnr_roundSetup"), 2)
  assertEq(env.logHas("setup failed"), false)
  env.rawCall("cnr_sessionAck", 3, encode(ack))
  local views = sent(env, "cnr_sessionSnapshot", function(_, pid) return pid == 3 end)
  assertEq(views[#views].view.role, "spectator")
  assertEq(#sent(env, "cnr_spectate", function(_, pid) return pid == 3 end), 1)
  assertEq(f.ctx.roster:players()[3], "Kim")
  assertEq(f.ctx.roster:players()[4], "Dana")
  assertEq(game.current.players[3], nil)
end, nil, true)

failureTest("only the owner's pre-parking vehicle can use a current scoped permit during a chase", function(f)
  local env = f.env
  env.names = { "Reinder", "Bob", "Kim" }
  local tow = '{"jbm":"pickup","vcf":{"parts":{"frame":"tow"},"vars":{"load":1}}}'
  local trailer = '{"jbm":"cargotrailer","vcf":{"partConfigFilename":"vehicles/cargotrailer/base.pc"}}'
  env.vehicles[3] = { [8] = tow, [9] = trailer }
  env.call("cnr_sitOut", 3, '{"on":true}')
  run(f)
  local parkedSession = env.boundary.session
  env.vehicles[3][8], env.vehicles[3][9] = nil, nil
  env.call("onVehicleDeleted", 3, 8)
  env.call("onVehicleDeleted", 3, 9)
  local function permit(vid, restoredVid)
    env.call("cnr_restorePersonal", 3, encode({ parkedSession = parkedSession, slot = vid, vid = vid, restoredVid = restoredVid }))
  end
  permit(8)
  assertEq(#sent(env, "cnr_restorePersonalReady"), 0)
  report(env, 3)
  permit(99)
  assertEq(#sent(env, "cnr_restorePersonalReady"), 0)
  permit(8)
  assertEq(#sent(env, "cnr_restorePersonalReady"), 1)
  assertEq(env.call("onVehicleSpawn", 3, 28, trailer), 1)
  assertEq(env.call("onVehicleSpawn", 3, 28, tow:gsub('"tow"', '"other"')), 1)
  env.vehicles[3][8] = trailer
  assertEq(env.call("onVehicleSpawn", 3, 8, tow), 1)
  assertEq(env.call("onVehicleSpawn", 3, 28, tow), 0)
  env.vehicles[3][28] = tow
  permit(8, 28)
  permit(8)
  assertEq(#sent(env, "cnr_restorePersonalReady"), 2)
  assertEq(decodeJson(assert(env.lastSent("cnr_restorePersonalReady")).data).restoredVid, 28)
  permit(9)
  env.attach(3)
  assertEq(env.call("onVehicleSpawn", 3, 29, trailer), 1)
  permit(9)
  assertEq(env.call("onVehicleSpawn", 3, 29, trailer), 0)
  assertEq(f.ctx.cars:confirmedVid(3), nil)
  assertEq(f.ctx.cars:cleanupRegistration(3, 28), nil)
  assertEq(f.ctx.cars:cleanupRegistration(3, 29), nil)
  assertEq(f.ctx.traffic:openCount(3), nil)
  assertEq(env.boundary.session, parkedSession)
end)

failureTest("the attached client bridge reports a fault and reloads a spectator view while the runner continues", function(f)
  local env, game = f.env, f.games[1]
  local cop = bootWireClient({ pid = 2, engineFakes = true })
  local wire = env.connectClient(cop, 2)
  wire:exchange()
  cop.run(function()
    MPVehicleGE.getVehicleByGameID = function() return { serverVehicleString = "2-0" } end
  end)
  env.panel(1, "start Reinder")
  env.call("cnr_vehiclePicked", 1, pick)
  env.call("cnr_myVehicle", 1, '{"vid":0}')
  wire:down()
  cop.run(cop.tick, 1)
  wire:up()
  assertEq(f.ctx.cars:confirmedVid(2), 0)
  env.go()
  env.clock = env.clock + 1
  env.call("cnr_tick")
  wire:down()
  assertEq(game.current.state, "running")
  local scope = cop.manager.net.scope()
  cop.run(function()
    local update = arcade.conditions.update
    arcade.conditions.update = fault("cop client frame fixture")
    copsAndRobbers.onUpdate(0.1, 0.1)
    arcade.conditions.update = update
  end)
  wire:exchange()
  assertEq(game.current.players[2], nil)
  assertEq(game.current.players[1], "Reinder")
  assertEq(cop.manager.net.scope().attachment, scope.attachment)
  assertEq(cop.manager.net.scope().session, scope.session)
  cop.run(cop.tick, 0.2)
  assert(cop.hud().spectate)
  assert(cop.run(function() return copsAndRobbers ~= cop.M and copsAndRobbers.panel({ action = "open" }) end))
  wire:exchange()
  assertEq(cop.lastTrigger("CnRPanel").phase, "running")
  env.panel(1, "end")
  wire:down()
  cop.run(cop.tick, 0.2)
  assertEq(cop.hud().mode, "result")
end)

failureTest("late Practice bystander parking preserves two admitted lifetimes of the same vehicle ID", function(f)
  local env, cars = f.env, f.ctx.cars
  local tow = '{"jbm":"pickup","vcf":{"parts":{"frame":"tow"}}}'
  local editedTow = '{"jbm":"pickup","vcf":{"parts":{"frame":"edited"}}}'
  local utility = '{"jbm":"pickup","vcf":{"parts":{"frame":"utility"}}}'
  env.vehicles[2] = {}
  env.panel(1, "test runner")
  env.call("cnr_vehiclePicked", 1, pick)
  env.call("cnr_myVehicle", 1, '{"vid":0}')
  assertEq(f.ctx.spectators:isParked(2), true)
  local session = env.boundary.session
  for _, data in ipairs({ tow, utility }) do
    assertEq(env.call("onVehicleSpawn", 2, 8, data), 0)
    env.vehicles[2][8] = data
    if data == tow then
      assertEq(env.call("onVehicleEdited", 2, 8, editedTow), 0)
      env.vehicles[2][8] = editedTow
    end
    env.vehicles[2][8] = nil
    env.call("onVehicleDeleted", 2, 8)
  end
  -- A candidate that never becomes an owned parked vehicle cannot grant a restore.
  assertEq(env.call("onVehicleSpawn", 2, 9, tow), 0)
  report(env, 2)
  local function permit(slot, vid, restoredVid)
    local n = #sent(env, "cnr_restorePersonalReady")
    env.call("cnr_restorePersonal", 2, encode({ parkedSession = session, slot = slot, vid = vid, restoredVid = restoredVid }))
    return #sent(env, "cnr_restorePersonalReady") > n
  end
  assertEq(permit(99, 9), false)
  assertEq(permit(129, 8), false)
  for i, data in ipairs({ utility, editedTow }) do
    local vid = 20 + i
    assertEq(permit(i, 8), true)
    assertEq(decodeJson(assert(env.lastSent("cnr_restorePersonalReady")).data).slot, i)
    assertEq(env.call("onVehicleSpawn", 2, 19, tow), 0)
    env.vehicles[2][19] = tow
    assertEq(permit(i, 8, 19), false)
    env.vehicles[2][19] = nil
    assertEq(env.call("onVehicleSpawn", 2, vid, data), 0)
    assertEq(permit(i, 8), false, "an accepted spawn can still be entering the native inventory")
    env.vehicles[2][vid] = data
    if i == 1 then
      env.vehicles[2][vid] = nil
      env.call("onVehicleDeleted", 2, vid)
      assertEq(env.call("onVehicleSpawn", 2, vid, data), 0)
      env.vehicles[2][vid] = data
      assertEq(permit(i, 8, vid), false, "an identical personal car reused the deleted restore's ID")
      assertEq(permit(i, 8), true)
      vid = 31
      assertEq(env.call("onVehicleSpawn", 2, vid, data), 0)
      env.vehicles[2][vid] = data
    end
    assertEq(permit(i, 8, vid), true)
    assertEq(permit(i, 8, vid), true)
    assertEq(permit(i, 8), false)
    assertEq(cars:cleanupRegistration(2, vid), nil)
    assertEq(f.ctx.traffic:openCount(2), nil)
  end
  assertEq(permit(3, 8), false)
end)
