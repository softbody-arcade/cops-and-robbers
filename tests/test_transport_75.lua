dofile("tests/server_boot.lua")
dofile("tests/client_stubs.lua")

local function raw(env, event, pid, packet)
  return (env.rawCall or env.call)(event, pid, type(packet) == "table" and serverBoot.encode(packet) or packet)
end

local function last(env, event)
  local sent = env.lastSent(event)
  assert(sent, event .. " was not sent")
  return decodeJson(sent.data), sent.pid
end

local function discover(env, pid, hello)
  assert(env.events.cnr_sessionHello, "manager discovery route is missing")
  raw(env, "cnr_sessionHello", pid, { protocol = 1, version = CNR_VERSION, request = hello })
  local challenge, recipient = last(env, "cnr_sessionChallenge")
  assertEq(recipient, pid)
  raw(env, "cnr_sessionHello", pid, {
    protocol = 1, version = CNR_VERSION, challenge = challenge.challenge, hello = hello,
  })
  local offer = last(env, "cnr_sessionOffer")
  offer.version = CNR_VERSION
  return offer
end

local function attach(env, pid, hello)
  local ack = discover(env, pid, hello)
  raw(env, "cnr_sessionAck", pid, ack)
  local snapshot, recipient = last(env, "cnr_sessionSnapshot")
  assertEq(recipient, pid)
  assertEq(snapshot.challenge, ack.challenge)
  assertEq(snapshot.hello, hello)
  assertEq(snapshot._cnr.attachment, ack.attachment)
  return snapshot._cnr, ack
end

local function command(env, pid, scope, text)
  return raw(env, "cnr_panel", pid, { _cnr = scope, action = "command", text = text })
end

test("bootstrap ACK precedes business output and repeats a current snapshot without joining again", function()
  local env = serverBoot.boot({ rawTransport = true })
  env.sent = {}
  raw(env, "onPlayerJoin", 1)
  env.sent = {}
  local scope, ack = attach(env, 1, 21)
  local order = {}
  for _, message in ipairs(env.sent) do order[#order + 1] = message.ev end
  assertEq(table.concat(order, ","), table.concat({
    "cnr_sessionChallenge", "cnr_sessionOffer", "cnr_sessionSnapshot", "cnr_mode",
    "cnr_myColor", "cnr_rules", "cnr_lobby", "cnr_requestStations",
  }, ","))
  env.sent = {}
  for _ = 1, 2 do
    raw(env, "cnr_sessionAck", 1, ack)
    local current = last(env, "cnr_sessionSnapshot")
    assert(current._cnr.seq > scope.seq)
    scope = current._cnr
  end
  assertEq(#env.sent, 2)
  env.cleanup()
end)

test("panel ingress rejects raw and replayed commands and board rejects a stale session", function()
  local env = serverBoot.boot({ rawTransport = true })
  attach(env, 2, 1)
  env.sent = {}
  command(env, 1, nil, "auto on")
  assertEq(env.lastSent("cnr_panelReply"), nil)
  local scope = attach(env, 1, 20)
  scope.seq = 1
  command(env, 1, scope, "auto on")
  assert(env.lastSent("cnr_panelReply"))
  env.sent = {}
  command(env, 1, scope, "auto off")
  assertEq(env.lastSent("cnr_panelReply"), nil)
  scope.seq = 2
  command(env, 1, scope, "start rein")
  local transition = last(env, "cnr_sessionChanged")
  assert(transition._cnr.session > scope.session)
  scope.seq = 3
  raw(env, "cnr_board", 1, { _cnr = scope, action = "open" })
  assertEq(env.lastSent("cnr_boardState"), nil)
  scope.session = transition._cnr.session
  scope.phaseRev = transition._cnr.phaseRev
  raw(env, "cnr_board", 1, { _cnr = scope, action = "open" })
  assert(env.lastSent("cnr_boardState"))
  env.cleanup()
end)

test("live server reload invalidates the old wire scope and attaches the existing roster", function()
  local env = serverBoot.boot({ rawTransport = true })
  local old = attach(env, 1, 4)
  env.reload()
  old.seq = 1
  env.sent = {}
  command(env, 1, old, "auto on")
  assertEq(env.lastSent("cnr_panelReply"), nil)
  local current = attach(env, 1, 5)
  assertEq(current.authority, old.authority)
  assert(current.session > old.session)
  assert(current.attachment ~= old.attachment)
  env.sent = {}
  old.seq = 2
  command(env, 1, old, "auto on")
  assertEq(env.lastSent("cnr_panelReply"), nil)
  current.seq = 1
  command(env, 1, current, "auto on")
  assert(env.lastSent("cnr_panelReply"))
  env.cleanup()
end)

test("client startup registers the bootstrap route and sends discovery", function()
  local env = bootClient({ rawTransport = true })
  assertEq(env.handlerCount("cnr_sessionSnapshot"), 1)
  assert(env.lastSent("cnr_sessionHello"))
end)

local function link(env, pid)
  local client = bootWireClient()
  return client, env.connectClient(client, pid)
end

test("bootstrap retries a lost discovery and ACK and mode immediately sends a tagged grid registration", function()
  local env = serverBoot.boot({ rawTransport = true })
  attach(env, 2, 1)
  raw(env, "onPlayerJoin", 1)
  local client, wire = link(env, 1)
  wire:up(function() return false end)
  assertEq(client.manager.net.scope(), nil)
  client.run(client.tick, 1.1)
  wire:up(); wire:down(); wire:up(); wire:down()
  wire:up(function(message) return message.ev ~= "cnr_sessionAck" end)
  assertEq(client.manager.net.scope(), nil)
  client.run(client.tick, 1.1)
  wire:exchange()
  local scope = assert(client.manager.net.scope())
  local ready = decodeJson(assert(client.lastSent("cnr_startGridReady")))
  assertEq(ready._cnr.attachment, scope.attachment)
  assertEq(ready._cnr.seq, 1)
  env.sent = {}
  assert(client.run(client.M.panel, { action = "command", text = "start rein", _cnr = scope }))
  wire:up(); wire:down()
  assert(env.lastSent("cnr_sessionChanged"))
  wire:send("cnr_vehiclePicked", { model = "pickup", config = "vehicles/pickup/base.pc" })
  assert(env.lastSent("cnr_planStart"), "the real mode's grid registration reached the game")
  env.cleanup()
end)

test("a newer frame overtaking a refresh snapshot is repaired by re-ACKing", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  local old = assert(client.manager.net.scope())
  assert(client.run(client.manager.net.reattach))
  wire:up(); wire:down(); wire:up(); wire:down(); wire:up()
  local delayed = assert(env.lastSent("cnr_sessionSnapshot"))
  local jumped = decodeJson(delayed.data)
  assert(jumped._cnr.attachment ~= old.attachment)
  env.names = { "Reinder" }
  env.rawCall("cnr_tick")
  wire:down(function(item) return item ~= delayed end)
  assert(client.manager.net.scope().seq > jumped._cnr.seq)
  client.run(client.rawFire, delayed.ev, delayed.data)
  assertEq(client.manager.net.scope().attachment, old.attachment)
  client.run(client.tick, 1.1)
  wire:exchange()
  local current = client.manager.net.scope()
  assertEq(current.attachment, jumped._cnr.attachment)
  assert(current.seq > jumped._cnr.seq)
  env.cleanup()
end)

test("live client retires old scope before the reload bootstrap finishes", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  client.run(function()
    local hudfeed = require("copsAndRobbers/hudfeed")
    hudfeed.showResult({ reason = "caught", runnerName = "Reinder", autoNextSeconds = 15 }, 0)
    client.tick(0.25)
  end)
  assert(client.hud().result.nextIn > 0)
  client.run(client.manager.ui, { action = "help", open = true })
  local old = assert(client.manager.net.scope())
  env.reload()
  wire:down()
  assertEq(client.manager.net.scope(), nil)
  assertEq(client.hud().help.open, true)
  assertEq(client.hud().result, nil)
  assertEq(client.manager.net.send("cnr_panel", { action = "open" }, old), false)
  wire:exchange()
  local new = assert(client.manager.net.scope())
  client.run(client.tick, 0.25)
  assertEq(client.hud().mode, "lobby")
  assertEq(client.hud().help.open, true)
  assertEq(client.hud().result, nil)
  assertEq(new.authority, old.authority)
  assert(new.session > old.session)
  assert(new.attachment ~= old.attachment)
  assertEq(client.manager.net.send("cnr_panel", { action = "open" }, old), false)
  wire:send("cnr_panel", { action = "open" })
  assertEq(select(2, last(env, "cnr_panelState")), 1)
  env.cleanup()
end)

test("server reload restores a parked car and trailer while the client remains connected", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  wire:send("cnr_panel", { action = "open" })
  wire:send("cnr_board", { action = "open" })
  wire:down()
  assert(client.lastTrigger("CnRPanel").phase)
  assert(client.lastTrigger("CnRBoard").filter)
  client.run(function()
    client.addObject(120, vec3(0, -4, 0)).model = "cargotrailer"
    client.ownCars = { [120] = true }
    client.manager.spectate.park()
    assertEq(client.objects[100], nil)
    assertEq(client.objects[120], nil)
  end)
  env.reload()
  wire:exchange()
  assert(client.manager.net.scope())
  assertEq(next(client.lastTrigger("CnRPanel")), nil)
  assertEq(next(client.lastTrigger("CnRBoard")), nil)
  assertEq(#client.spawned, 2)
  assertEq(client.spawned[1].model, "pickup")
  assertEq(client.spawned[2].model, "cargotrailer")
  env.cleanup()
end)

test("an advertised version stays readable without attaching an incompatible client", function()
  local env = serverBoot.boot({ rawTransport = true })
  env.sent = {}
  raw(env, "cnr_sessionHello", 1, { protocol = 1, version = CNR_VERSION .. "-other", request = 1 })
  local mode, target = last(env, "cnr_mode")
  assertEq(target, 1)
  assertEq(mode.version, CNR_VERSION)
  assertEq(mode._cnr, nil)
  assertEq(mode.startGrid, nil)
  assertEq(env.lastSent("cnr_sessionChallenge"), nil)
  local client = bootClient({ rawTransport = true })
  client.rawFire("cnr_mode", { version = CNR_VERSION .. "-other", startGrid = true })
  assertEq(client.manager.net.scope(), nil)
  assertEq(client.lastSent("cnr_startGridReady"), nil)
  client.tick(0.25)
  assert(client.hud().lobby.warnings[1]:find(CNR_VERSION .. "-other", 1, true))
  assertEq(client.M.panel({ action = "open" }), false)
  assertEq(client.lastSent("cnr_panel"), nil)
  env.cleanup()
end)

test("failed authority initialization leaves the registered gameplay routes closed", function()
  local attempts = 0
  local env = serverBoot.boot({
    rawTransport = true,
    authoritySource = function()
      attempts = attempts + 1
      return nil, "unavailable test UUID"
    end,
  })
  assertEq(attempts, 1)
  assert(env.logHas("session authority initialization failed: unavailable test UUID"))
  raw(env, "onPlayerJoin", 1)
  raw(env, "cnr_sessionHello", 1, { protocol = 1, version = CNR_VERSION, request = 1 })
  command(env, 1, nil, "auto on")
  assertEq(env.lastSent("cnr_sessionChallenge"), nil)
  assertEq(env.lastSent("cnr_panelReply"), nil)
  assertEq(env.lastSent("cnr_pickVehicle"), nil)
  env.cleanup()
end)

test("outbound stamping leaves a shared payload intact and binds each targeted recipient", function()
  local env = serverBoot.boot({ rawTransport = true })
  local session = require("arcade.session").new("message-test")
  session:begin("lobby")
  local attachments = {}
  for pid = 1, 2 do
    local challenge = session:join(pid)
    local offer = session:offer(pid, challenge, 1)
    attachments[pid] = session:acknowledge(pid, challenge, 1, offer.attachment)
  end
  local messages = require("arcade.messages").new({ prefix = "[test]", channel = function() return session end })
  local shared = { players = { "Alice", "Bob" } }
  for pid = 1, 2 do
    messages.send(pid, "cnr_panelState", shared)
    local packet, recipient = last(env, "cnr_panelState")
    assertEq(recipient, pid)
    assertEq(packet._cnr.attachment, attachments[pid])
    assertEq(packet._cnr.seq, pid)
    assertEq(table.concat(packet.players, ","), "Alice,Bob")
    assertEq(shared._cnr, nil)
  end
  env.cleanup()
end)

local function sender(env, pid, scope)
  local function event(name, packet, stale)
    scope.seq = scope.seq + 1
    if not stale then
      scope.session, scope.phaseRev = env.boundary.session, env.boundary.phaseRev
    end
    local origin = type(stale) == "table" and stale or not stale and env.operationScope(name, pid)
    if origin then origin.seq = scope.seq else origin = scope end
    local bytes = type(packet) == "table" and serverBoot.encode(packet) or packet
    raw(env, name, pid, serverBoot.tagBytes(bytes, origin))
  end
  scope.seq = 0
  return event
end

test("lightning clock replies require a current tagged request and remain targeted", function()
  local env = serverBoot.boot({
    rawTransport = true,
    config = '{"weather":"thunderstorm","helicopter":false}',
  })
  local scope = attach(env, 1, 1)
  local event = sender(env, 1, scope)
  local oldSession = scope.session
  event("cnr_panel", { action = "command", text = "test runner" })
  event("cnr_vehiclePicked", { model = "pickup", config = "vehicles/pickup/base.pc" })
  local setup = last(env, "cnr_roundSetup")
  event("cnr_myVehicle", { vid = 0 })
  event("cnr_panel", { action = "command", text = "go" })
  local packet = { id = 12, seed = setup.sky.lightningSeed }
  scope.session = oldSession
  event("cnr_lightningClock", packet, true)
  raw(env, "cnr_lightningClock", 1, packet)
  assertEq(env.lastSent("cnr_lightningClock"), nil)
  event("cnr_lightningClock", packet)
  local reply, recipient = last(env, "cnr_lightningClock")
  assertEq(recipient, 1)
  assertEq(reply.seed, packet.seed)
  assertEq(reply.id, packet.id)
  assertEq(reply._cnr.attachment, scope.attachment)
  env.cleanup()
end)

test("the sight wire preserves explicit null as distinct from an omitted AI field", function()
  local env = serverBoot.boot({
    rawTransport = true,
    config = '{"helicopter":false}',
  })
  local runner = sender(env, 1, attach(env, 1, 1))
  local cop = sender(env, 2, attach(env, 2, 1))
  cop("cnr_panel", { action = "command", text = "start rein" })
  cop("cnr_vehiclePicked", { model = "pickup", config = "vehicles/pickup/base.pc" })
  env.positions[1], env.positions[2] = 0, 300
  runner("cnr_myVehicle", { vid = 0 })
  cop("cnr_myVehicle", { vid = 0 })
  runner("cnr_panel", { action = "command", text = "go" })
  local function tick(at)
    env.clock = at
    env.rawCall("cnr_tick")
  end
  tick(3)
  tick(10)
  local originalDecode = Util.JsonDecode
  local observed
  Util.JsonDecode = function(bytes)
    local packet = originalDecode(bytes)
    if type(packet) == "table" and packet.comment then observed = packet end
    return packet
  end
  cop("cnr_sight", '{"aiId":null,"seen":true,"comment":"quoted null stays text"}')
  assertEq(type(observed.aiId), "table")
  assertEq(observed.comment, "quoted null stays text")
  tick(10.25)
  assertEq(env.lastSent("cnr_spotted"), nil)
  cop("cnr_sight", '{"instance":null,"seen":true}')
  tick(10.5)
  assertEq(env.lastSent("cnr_spotted"), nil)
  cop("cnr_sight", '{"seen":true}')
  tick(10.75)
  assertEq(last(env, "cnr_spotted").spotted, true)
  Util.JsonDecode = originalDecode
  env.cleanup()
end)

test("repeatable snapshots retain subscriptions without replaying join effects", function()
  local env = serverBoot.boot({ rawTransport = true })
  raw(env, "onPlayerJoin", 1)
  local scope, ack = attach(env, 1, 1)
  local event = sender(env, 1, scope)
  event("cnr_panel", { action = "open" })
  event("cnr_board", { action = "filter", map = "all" })
  event("cnr_sitOut", { on = true })
  env.sent = {}
  for _ = 1, 2 do
    raw(env, "cnr_sessionAck", 1, ack)
    local snapshot, recipient = last(env, "cnr_sessionSnapshot")
    assertEq(recipient, 1)
    assertEq(snapshot.view.role, "lobby")
    assertEq(snapshot.view.sitOut, true)
    assertEq(snapshot.view.board.filter, "all")
    assertEq(type(snapshot.view.panel.settings.headStartSeconds), "number")
    assertEq(snapshot.view.settings.headStartSeconds, snapshot.view.panel.settings.headStartSeconds)
  end
  assertEq(#env.sent, 2)
  env.cleanup()
end)

test("a missing round transition requests current state through the existing attachment", function()
  local env = serverBoot.boot({ rawTransport = true })
  attach(env, 2, 1)
  local client, wire = link(env, 1)
  wire:exchange()
  local old = assert(client.manager.net.scope())
  wire:send("cnr_panel", { action = "open" })
  wire:down()
  wire:send("cnr_panel", { action = "command", text = "start rein" })
  wire:down(function(message) return message.ev ~= "cnr_sessionChanged" end)
  assert(client.lastSent("cnr_sessionResync"))
  assertEq(client.manager.net.scope().session, old.session)
  wire:exchange()
  local current = client.manager.net.scope()
  assertEq(current.attachment, old.attachment)
  assert(current.session > old.session)
  local snapshot = last(env, "cnr_sessionSnapshot")
  assertEq(snapshot.phase, "picking")
  assert(snapshot.request)
  assertEq(snapshot.view.panel.phase, "picking")
  assertEq(client.lastTrigger("CnRPanel").phase, "picking")
  env.cleanup()
end)

test("an attached runner refreshes prep and reroll without replacing or thawing the car", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  local other = sender(env, 2, attach(env, 2, 1))
  other("cnr_panel", { action = "command", text = "start rein" })
  other("cnr_vehiclePicked", { model = "pickup", config = "vehicles/pickup/base.pc" })
  local request = last(env, "cnr_planStart")
  wire:down(function(message) return message.ev == "cnr_sessionChanged" end)
  local pose = { pos = { x = 0, y = 0, z = 0 }, dir = { x = 1, y = 0, z = 0 } }
  wire:send("cnr_startGrid", { id = request.id, slots = { pose, pose } })
  wire:down()
  client.run(client.tick, 0.25)
  local placements, replacements = #client.spawned, #client.replaced
  assert(placements + replacements > 0)
  for _ = 1, 2 do
    assert(client.run(client.manager.net.requestState))
    wire:exchange()
    local snapshot = last(env, "cnr_sessionSnapshot")
    assertEq(snapshot.view.role, "runner")
    assertEq(snapshot.view.round.phase, "prep")
    assertEq(#client.spawned, placements)
    assertEq(#client.replaced, replacements)
  end
  other("cnr_panel", { action = "command", text = "reroll" })
  wire:down()
  assert(client.run(client.manager.cars.frozen))
  assert(client.run(client.manager.net.requestState))
  wire:exchange()
  assertEq(last(env, "cnr_sessionSnapshot").view.round.phase, "picking")
  assert(client.run(client.manager.cars.frozen), "a reroll snapshot thawed the placed car")
  assertEq(#client.spawned, placements)
  assertEq(#client.replaced, replacements)
  env.cleanup()
end)

test("GO uses the prep occurrence rendered before the click", function()
  local env = serverBoot.boot({ rawTransport = true })
  attach(env, 2, 1)
  local scope = attach(env, 1, 1)
  local act = sender(env, 1, scope)
  local pickup = { model = "pickup", config = "vehicles/pickup/base.pc" }
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  local first = env.boundary.phaseRev
  act("cnr_panel", { action = "command", text = "reroll" })
  act("cnr_vehiclePicked", pickup)
  assert(env.boundary.phaseRev > first)
  scope.phaseRev = first
  act("cnr_panel", { action = "command", text = "go" }, true)
  assertEq(env.lastSent("cnr_countdown"), nil)
  act("cnr_panel", { action = "command", text = "go" })
  assert(env.lastSent("cnr_countdown"))
  env.cleanup()
end)

test("a snapshot delivers a missed placement once and repeats only a lost receipt", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  for _ = 1, 4 do
    wire:up(function(message) return message.ev ~= "cnr_startGridReady" end)
    wire:down()
  end
  local act = sender(env, 2, attach(env, 2, 1))
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", { model = "pickup", config = "vehicles/pickup/base.pc" })
  local start = client.manager.net.scope().session
  wire:down(function(message) return message.ev == "cnr_roundSetup" end)
  assertEq(client.manager.net.scope().session, start)
  assert(client.lastSent("cnr_sessionResync"))
  wire:exchange()
  local count = #client.spawned + #client.replaced
  assertEq(count, 1)
  client.run(client.tick, 0.6)
  local first = decodeJson(assert(client.lastSent("cnr_myVehicle")))
  assert(first._cnr.operation)
  env.vehicles[1][first.vid] = "pickup"
  wire:up(function(message) return message.ev ~= "cnr_myVehicle" end)
  assert(client.run(client.manager.net.requestState))
  wire:exchange()
  local again = decodeJson(assert(client.lastSent("cnr_myVehicle")))
  assertEq(again.vid, first.vid)
  assertEq(again._cnr.operation, first._cnr.operation)
  assert(again._cnr.seq > first._cnr.seq)
  assertEq(#client.spawned + #client.replaced, count)
  assert(env.logHas("Reinder placed the round car"))
  env.cleanup()
end)

local pickup = { model = "pickup", config = "vehicles/pickup/base.pc" }

local function advance(env, seconds)
  env.clock = env.clock + seconds
  env.rawCall("cnr_tick")
end

local function messages(env, event, pid)
  local result = {}
  for _, item in ipairs(env.sent) do
    if item.ev == event and (not pid or item.pid == pid) then
      result[#result + 1] = decodeJson(item.data)
    end
  end
  return result
end

test("a rejected Start keeps its session and a practice takeover ends before the new pick", function()
  local env = serverBoot.boot({ rawTransport = true })
  local scope = attach(env, 1, 1)
  local act = sender(env, 1, scope)
  attach(env, 2, 1)
  env.sent = {}
  act("cnr_panel", { action = "command", text = "start someone-else" })
  assertEq(#messages(env, "cnr_sessionChanged"), 0)
  assertEq(env.boundary.session, scope.session)
  act("cnr_panel", { action = "command", text = "test runner" })
  act("cnr_vehiclePicked", pickup)
  local practice = env.boundary.session
  env.sent = {}
  act("cnr_panel", { action = "command", text = "start rein" })
  local result, picking = table.unpack(messages(env, "cnr_sessionChanged"))
  assertEq(#messages(env, "cnr_sessionChanged"), 2)
  assertEq(result._cnr.session, practice + 1)
  assertEq(last(env, "cnr_roundEnd")._cnr.session, result._cnr.session)
  assertEq(picking._cnr.session, practice + 2)
  assertEq(last(env, "cnr_pickVehicle")._cnr.session, picking._cnr.session)
  env.cleanup()
end)

test("zero head start still advances runner release and cop release in effect order", function()
  local env = serverBoot.boot({ rawTransport = true, config = '{"headStartSeconds":0,"helicopter":false}' })
  local act = sender(env, 1, attach(env, 1, 1))
  attach(env, 2, 1)
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  act("cnr_panel", { action = "command", text = "go" })
  local countdown = last(env, "cnr_countdown")
  env.sent = {}
  advance(env, countdown.seconds)
  local headStart, running = table.unpack(messages(env, "cnr_sessionChanged"))
  local runner, cops = last(env, "cnr_runnerGo"), last(env, "cnr_release")
  assertEq(#messages(env, "cnr_sessionChanged"), 2)
  assertEq(headStart.phase, "headstart")
  assertEq(running.phase, "running")
  assertEq(headStart._cnr.phaseRev, countdown._cnr.phaseRev + 1)
  assertEq(runner._cnr.phaseRev, headStart._cnr.phaseRev)
  assertEq(cops._cnr.phaseRev, running._cnr.phaseRev)
  assert(headStart._cnr.seq < runner._cnr.seq and runner._cnr.seq < running._cnr.seq and running._cnr.seq < cops._cnr.seq)
  env.cleanup()
end)

test("a saved settings view cannot be replayed across lobby, prep and results", function()
  local env = serverBoot.boot({ rawTransport = true })
  local host, ack = attach(env, 1, 1)
  attach(env, 2, 1)
  local act = sender(env, 1, host)
  act("cnr_panel", { action = "open" })
  local lobby = last(env, "cnr_panelState")._cnr
  act("cnr_panel", { action = "settings", values = { headStartSeconds = 12 } }, lobby)
  assertEq(last(env, "cnr_panelReply").ok, true)
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  local settings = { action = "settings", values = { headStartSeconds = 18 } }
  env.sent = {}
  act("cnr_panel", settings, lobby)
  assertEq(env.lastSent("cnr_panelReply"), nil)
  act("cnr_panel", { action = "command", text = "stop" })
  env.sent = {}
  act("cnr_panel", settings, lobby)
  assertEq(env.lastSent("cnr_panelReply"), nil)
  raw(env, "cnr_sessionAck", 1, ack)
  local snapshot = last(env, "cnr_sessionSnapshot")
  assertEq(snapshot.view.role, "result")
  assertEq(snapshot.view.settings.headStartSeconds, 12)
  env.cleanup()
end)

test("old pick and placement IDs cannot complete reroll requests with fresh phase and sequence", function()
  local env = serverBoot.boot({ rawTransport = true })
  local host, ack = attach(env, 1, 1)
  local act = sender(env, 1, host)
  attach(env, 2, 1)
  act("cnr_panel", { action = "command", text = "start rein" })
  local pick = last(env, "cnr_pickVehicle")._cnr
  act("cnr_vehiclePicked", pickup)
  local place = messages(env, "cnr_roundSetup", 1)[1]._cnr
  act("cnr_panel", { action = "command", text = "reroll" })
  local newPick = last(env, "cnr_pickVehicle")._cnr
  assert(newPick.operation ~= pick.operation)
  pick.phaseRev = newPick.phaseRev
  env.sent = {}
  pick.seq = 1000
  raw(env, "cnr_vehiclePicked", 1, { _cnr = pick, model = pickup.model, config = pickup.config })
  assertEq(env.lastSent("cnr_roundSetup"), nil)
  act("cnr_vehiclePicked", pickup)
  local newPlace = messages(env, "cnr_roundSetup", 1)[1]._cnr
  assert(newPlace.operation ~= place.operation)
  place.phaseRev = newPlace.phaseRev
  env.sent = {}
  act("cnr_myVehicle", { vid = 0 }, place)
  assertEq(env.lastSent("cnr_roundCars"), nil)
  act("cnr_myVehicle", { vid = 0 })
  raw(env, "cnr_sessionAck", 1, ack)
  assertEq(last(env, "cnr_sessionSnapshot").view.roundCars.keys[1], "1-0")
  env.cleanup()
end)

test("grid retries reuse the issued operation and a reply cannot borrow a new request id", function()
  local env = serverBoot.boot({ rawTransport = true })
  local act = sender(env, 1, attach(env, 1, 1))
  attach(env, 2, 1)
  act("cnr_startGridReady", {})
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  local old = last(env, "cnr_planStart")
  advance(env, 1)
  local retry = last(env, "cnr_planStart")
  assertEq(retry.id, old.id)
  assertEq(retry._cnr.operation, old._cnr.operation)
  assert(retry._cnr.seq > old._cnr.seq)
  act("cnr_panel", { action = "command", text = "stop" })
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  local new = last(env, "cnr_planStart")
  old._cnr.session, old._cnr.phaseRev = new._cnr.session, new._cnr.phaseRev
  env.sent = {}
  act("cnr_startGrid", { id = new.id, slots = { false, false } }, old._cnr)
  assertEq(env.lastSent("cnr_roundSetup"), nil)
  act("cnr_startGrid", { id = new.id, slots = { false, false } })
  assert(env.lastSent("cnr_roundSetup"))
  env.cleanup()
end)

test("evolving setup timeout replaces the request and a spent receipt cannot finish a rebuild", function()
  local env = serverBoot.boot({ rawTransport = true, config = '{"carMode":"evolving"}',
    files = { ["data/build.json"] = '{"model":"pickup","name":"Pickup","parts":{"pickup_engine":"v8"},"step":0}' },
  })
  local runner = sender(env, 1, attach(env, 1, 1))
  local cop = sender(env, 2, attach(env, 2, 1))
  runner("cnr_panel", { action = "command", text = "start rein" })
  local placed = messages(env, "cnr_roundSetup", 1)[1]._cnr
  runner("cnr_myVehicle", { vid = 0 })
  cop("cnr_myVehicle", { vid = 0 })
  runner("cnr_panel", { action = "apply" })
  local setup = last(env, "cnr_requestSetup")._cnr
  advance(env, 5)
  local rebuild = messages(env, "cnr_rebuild", 1)[1]
  assert(rebuild._cnr.operation ~= setup.operation)
  runner("cnr_setup", { model = "pickup", parts = { pickup_engine = "v12" } }, setup)
  assertEq(#messages(env, "cnr_rebuild"), 2)
  placed.phaseRev = rebuild._cnr.phaseRev
  runner("cnr_myVehicle", { vid = 0, rebuild = rebuild.rebuild }, placed)
  cop("cnr_myVehicle", { vid = 0, rebuild = rebuild.rebuild })
  assertEq(env.lastSent("cnr_applied"), nil)
  runner("cnr_myVehicle", { vid = 0, rebuild = rebuild.rebuild })
  assert(env.lastSent("cnr_applied"))
  env.cleanup()
end)

test("unanswered pick cancels and unanswered placement keeps the runner and cop outcomes", function()
  for _, missing in ipairs({ "pick", "runner", "cop" }) do
    local env = serverBoot.boot({ rawTransport = true })
    local host, ack = attach(env, 1, 1)
    local runner = sender(env, 1, host)
    local cop = sender(env, 2, attach(env, 2, 1))
    runner("cnr_panel", { action = "command", text = "start rein" })
    if missing == "pick" then
      advance(env, 10)
      assertEq(last(env, "cnr_roundEnd").reason, "cancelled")
    else
      runner("cnr_vehiclePicked", pickup)
      if missing == "runner" then cop("cnr_myVehicle", { vid = 0 }) else runner("cnr_myVehicle", { vid = 0 }) end
      advance(env, 20)
      if missing == "runner" then
        assertEq(last(env, "cnr_roundEnd").reason, "cancelled")
      else
        local _, target = last(env, "cnr_spectate")
        assertEq(target, 2)
        local copView = discover(env, 2, 1)
        raw(env, "cnr_sessionAck", 2, copView)
        assertEq(last(env, "cnr_sessionSnapshot").view.role, "spectator")
        assertEq(env.lastSent("cnr_roundEnd").pid, -1)
        raw(env, "cnr_sessionAck", 1, ack)
        assertEq(last(env, "cnr_sessionSnapshot").view.role, "runner")
      end
    end
    env.cleanup()
  end
end)

test("an old station reply cannot install discovery on a replacement connection", function()
  local env = serverBoot.boot({ rawTransport = true })
  raw(env, "onPlayerJoin", 1)
  local old = attach(env, 1, 1)
  local first = last(env, "cnr_requestStations")
  raw(env, "onPlayerDisconnect", 1)
  raw(env, "onPlayerJoin", 1)
  local host = attach(env, 1, 2)
  local second = last(env, "cnr_requestStations")
  assert(second._cnr.operation ~= first._cnr.operation)
  assert(second._cnr.attachment ~= old.attachment)
  local act = sender(env, 1, host)
  local stations = { map = second.map, requestId = second.requestId, stations = {{ x = 25, y = 30, z = 0, r = 10 }} }
  local bytes = assert(Util.JsonEncode(stations))
  first._cnr.seq = 1
  raw(env, "cnr_stations", 1, serverBoot.tagBytes(bytes, first._cnr))
  assertEq(env.logHas("gas stations detected"), false)
  first._cnr.attachment = host.attachment
  act("cnr_stations", stations, first._cnr)
  assertEq(env.logHas("gas stations detected"), false)
  act("cnr_stations", stations)
  assert(env.logHas("gas stations detected"))
  env.cleanup()
end)

test("only the current Practice AI registration can confirm an owned car", function()
  local env = serverBoot.boot({ rawTransport = true })
  local scope, ack = attach(env, 1, 1)
  local act = sender(env, 1, scope)
  act("cnr_sitOut", { on = true })
  act("cnr_panel", { action = "command", text = "test runner" })
  act("cnr_vehiclePicked", pickup)
  local first = last(env, "cnr_setupAI")._cnr
  act("cnr_panel", { action = "command", text = "reroll" })
  act("cnr_vehiclePicked", pickup)
  local second = last(env, "cnr_setupAI")._cnr
  assert(second.operation ~= first.operation)
  env.vehicles[1][1] = "pickup"
  local report = { ai = {{ id = -10, vid = 1, instance = 1 }} }
  first.phaseRev = second.phaseRev
  act("cnr_aiVehicles", report, first)
  raw(env, "cnr_sessionAck", 1, ack)
  assertEq(next(last(env, "cnr_sessionSnapshot").view.ai), nil)
  act("cnr_aiVehicles", report)
  raw(env, "cnr_sessionAck", 1, ack)
  assertEq(last(env, "cnr_sessionSnapshot").view.ai["-10"].vid, 1)
  env.cleanup()
end)

test("the same connection recovers a Practice bystander and genuine rejoin becomes a spectator", function()
  local env = serverBoot.boot({ rawTransport = true, config = '{"weather":"thunderstorm","helicopter":false}' })
  local host = sender(env, 1, attach(env, 1, 1))
  local copScope, copAck = attach(env, 2, 1)
  local cop = sender(env, 2, copScope)
  cop("cnr_panel", { action = "open" })
  cop("cnr_board", { action = "filter", map = "all" })
  cop("cnr_sitOut", { on = true })
  host("cnr_panel", { action = "command", text = "test runner" })
  host("cnr_vehiclePicked", pickup)
  host("cnr_myVehicle", { vid = 0 })
  env.sent = {}
  raw(env, "cnr_sessionAck", 2, copAck)
  local practice = last(env, "cnr_sessionSnapshot")
  assertEq(#env.sent, 1)
  assertEq(practice.view.role, "bystander")
  assertEq(practice.view.panel.phase, "prep")
  assertEq(practice.view.board.filter, "all")
  assertEq(practice.view.sitOut, true)
  assertEq(practice.view.roundCars.keys[1], "1-0")
  host("cnr_panel", { action = "command", text = "stop" })
  cop("cnr_sitOut", { on = false })
  host("cnr_panel", { action = "command", text = "start rein" })
  host("cnr_vehiclePicked", pickup)
  host("cnr_myVehicle", { vid = 0 })
  cop("cnr_myVehicle", { vid = 0 })
  host("cnr_panel", { action = "command", text = "go" })
  env.sent = {}
  raw(env, "cnr_sessionAck", 2, copAck)
  local chase = last(env, "cnr_sessionSnapshot")
  assertEq(#env.sent, 1)
  assertEq(chase.view.role, "cop")
  assertEq(chase.view.round.phase, "countdown")
  assertEq(chase.view.lightning.lightningSeed, chase.view.round.sky.lightningSeed)
  assertEq(#chase.view.roundCars.keys, 2)
  raw(env, "onPlayerDisconnect", 2)
  raw(env, "onPlayerJoin", 2)
  local rejoined = attach(env, 2, 2)
  assert(rejoined.attachment ~= copScope.attachment)
  assertEq(last(env, "cnr_sessionSnapshot").view.role, "spectator")
  local _, recipient = last(env, "cnr_spectate")
  assertEq(recipient, 2)
  env.cleanup()
end)

test("an overtaken setup recovers on the original phase while the current countdown stays visible", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  for _ = 1, 4 do
    wire:up(function(message) return message.ev ~= "cnr_startGridReady" end)
    wire:down()
  end
  local act = sender(env, 2, attach(env, 2, 1))
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  local late
  wire:down(function(message)
    if message.ev == "cnr_roundSetup" then late = message return false end
    return true
  end)
  act("cnr_panel", { action = "command", text = "go" })
  wire:down()
  local current = client.manager.net.scope()
  local setup = decodeJson(late.data)
  assert(current.phaseRev > setup._cnr.phaseRev)
  client.run(client.rawFire, late.ev, late.data)
  assert(client.lastSent("cnr_sessionResync"))
  wire:exchange()
  client.run(client.tick, 0.6)
  assertEq(client.hud().center.label, "RUNNER STARTS IN")
  local placement = decodeJson(assert(client.lastSent("cnr_myVehicle")))
  assertEq(placement._cnr.operation, setup._cnr.operation)
  assertEq(placement._cnr.phaseRev, setup._cnr.phaseRev)
  env.vehicles[1][placement.vid] = "pickup"
  wire:exchange()
  assert(env.logHas("Reinder placed the round car"))
  env.cleanup()
end)

test("panel bridge sends the displayed scope after notices and refuses earlier prep on reroll", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  for _ = 1, 4 do
    wire:up(function(message) return message.ev ~= "cnr_startGridReady" end)
    wire:down()
  end
  local act = sender(env, 2, attach(env, 2, 1))
  assert(client.run(client.M.panel, { action = "open" }))
  wire:exchange()
  act("cnr_panel", { action = "command", text = "start rein" })
  act("cnr_vehiclePicked", pickup)
  advance(env, 0.25)
  wire:down()
  local first = client.lastTrigger("CnRPanel")._cnr
  act("cnr_panel", { action = "command", text = "reroll" })
  act("cnr_vehiclePicked", pickup)
  advance(env, 0.25)
  wire:down()
  local second = client.lastTrigger("CnRPanel")._cnr
  assert(second.phaseRev > first.phaseRev)
  assertEq(client.run(client.M.panel, { action = "command", text = "go", _cnr = first }), false)
  wire:exchange()
  assertEq(env.lastSent("cnr_countdown"), nil)
  act("cnr_panel", { action = "command", text = "test runner" })
  wire:down()
  assert(client.lastTrigger("CnRPanelReply") or env.lastSent("cnr_panelReply"))
  assert(client.run(client.M.panel, { action = "command", text = "go", _cnr = second }))
  wire:up()
  assert(env.lastSent("cnr_countdown"))
  env.cleanup()
end)

test("the Lua app entry points open the board and save scoped settings through the wire", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  assert(client.run(client.M.board, { action = "open" }))
  assert(client.run(client.M.panel, { action = "open" }))
  wire:exchange()
  local board = client.lastTrigger("CnRBoard")
  local panel = client.lastTrigger("CnRPanel")
  assertEq(board.filter, "west_coast_usa")
  assertEq(board._cnr.attachment, panel._cnr.attachment)
  assert(client.run(client.M.panel, { action = "settings", _cnr = panel._cnr, id = "view-settings",
    values = { headStartSeconds = 12 } }))
  wire:exchange()
  assertEq(client.lastTrigger("CnRPanelReply").id, "view-settings")
  assertEq(client.lastTrigger("CnRPanelReply").ok, true)
  assertEq(client.lastTrigger("CnRPanel").settings.headStartSeconds, 12)
  env.cleanup()
end)

test("Practice snapshot repairs any missing AI registration batch without spawning again", function()
  for _, lostBatch in ipairs({ 1, 3 }) do
    local env = serverBoot.boot({ rawTransport = true, maxCars = 6 })
    local client, wire = link(env, 1)
    for _ = 1, 4 do
      wire:up(function(message) return message.ev ~= "cnr_startGridReady" end)
      wire:down()
    end
    wire:send("cnr_sitOut", { on = true })
    wire:send("cnr_panel", { action = "command", text = "test runner" })
    wire:down(function(message) return message.ev ~= "cnr_pickVehicle" end)
    wire:send("cnr_vehiclePicked", pickup)

    local registrable = {}
    client.run(function()
      local lookup = MPVehicleGE.getVehicleByGameID
      MPVehicleGE.getVehicleByGameID = function(id)
        if registrable[id] then return lookup(id) end
      end
    end)
    wire:down()
    assertEq(#client.spawned, 3)

    local dropped, slots = nil, {}
    for batch, spawn in ipairs(client.spawned) do
      local vid = spawn.veh.id
      env.vehicles[1][vid] = "pickup"
      registrable[vid] = true
      client.run(client.tick, 0.25)
      wire:up(function(message)
        if message.ev ~= "cnr_aiVehicles" then return true end
        local packet = decodeJson(message.data)
        assertEq(#packet.ai, 1)
        slots[tostring(packet.ai[1].id)] = packet.ai[1].vid
        if batch == lostBatch then dropped = packet.ai[1] return false end
        return true
      end)
    end
    assert(dropped)
    assert(client.run(client.manager.net.requestState))
    wire:exchange()
    local snapshot = last(env, "cnr_sessionSnapshot")
    assertEq(snapshot.view.ai[tostring(dropped.id)], nil)
    if lostBatch == 1 then
      registrable[dropped.vid] = nil
      client.run(client.tick, 0.25)
      wire:up(function(message)
        assert(message.ev ~= "cnr_aiVehicles", "the missing slot has no current BeamMP vehicle ID yet")
        return true
      end)
      registrable[dropped.vid] = true
    end
    client.run(client.tick, 0.25)
    local replay = decodeJson(assert(client.lastSent("cnr_aiVehicles")))
    assertEq(#replay.ai, 1)
    assertEq(replay.ai[1].id, dropped.id)
    assertEq(replay.ai[1].instance, dropped.instance)
    wire:exchange()

    assert(client.run(client.manager.net.requestState))
    wire:exchange()
    local repaired = last(env, "cnr_sessionSnapshot")
    for id, vid in pairs(slots) do
      assert(repaired.view.ai[id], "the dropped AI slot stayed unregistered")
      assertEq(repaired.view.ai[id].vid, vid)
    end
    assertEq(repaired.view.ai[tostring(dropped.id)].instance, dropped.instance)
    assertEq(#client.spawned, 3)
    env.cleanup()
  end
end)

test("an open leaderboard can change filters on its first click after a change of phase", function()
  local env = serverBoot.boot({ rawTransport = true })
  local client, wire = link(env, 1)
  wire:exchange()
  assert(client.run(client.M.board, { action = "open" }))
  wire:exchange()
  local open = client.lastTrigger("CnRBoard")
  local host = sender(env, 2, attach(env, 2, 1))
  host("cnr_panel", { action = "command", text = "start rein" })
  wire:down()
  local refresh = decodeJson(assert(client.lastSent("cnr_board")))
  assertEq(refresh.action, "open")
  assertEq(refresh._cnr.session, env.boundary.session)
  wire:exchange()
  local picking = client.lastTrigger("CnRBoard")
  assert(picking._cnr.session > open._cnr.session, "the open board kept its lobby scope")
  assertEq(picking.filter, open.filter)
  assert(client.run(client.M.board, { action = "filter", map = "all", _cnr = picking._cnr }))
  wire:exchange()
  assertEq(client.lastTrigger("CnRBoard").filter, "all")

  host("cnr_vehiclePicked", pickup)
  local grid = last(env, "cnr_planStart")
  wire:down(function(message) return message.ev ~= "cnr_planStart" end)
  wire:send("cnr_startGrid", { id = grid.id, slots = { false, false } })
  wire:exchange()
  local prep = client.lastTrigger("CnRBoard")
  assert(prep._cnr.phaseRev > picking._cnr.phaseRev)
  assertEq(prep.filter, "all")
  assertEq(client.run(client.M.board, { action = "filter", map = "west_coast_usa", _cnr = picking._cnr }), false)
  assert(client.run(client.M.board, { action = "filter", map = "west_coast_usa", _cnr = prep._cnr }))
  wire:exchange()
  assertEq(client.lastTrigger("CnRBoard").filter, "west_coast_usa")
  assert(client.run(client.M.board, { action = "close" }))
  wire:exchange()
  local closed = client.lastSent("cnr_board")
  host("cnr_panel", { action = "command", text = "go" })
  wire:exchange()
  assertEq(client.lastSent("cnr_board"), closed)
  env.cleanup()
end)
