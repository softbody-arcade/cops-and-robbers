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
  assert(client.run(client.M.panel, { action = "command", text = "start rein" }))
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
  local old = assert(client.manager.net.scope())
  env.reload()
  wire:down()
  assertEq(client.manager.net.scope(), nil)
  assertEq(client.manager.net.send("cnr_panel", { action = "open" }, old), false)
  wire:exchange()
  local new = assert(client.manager.net.scope())
  client.run(client.tick, 0.25)
  assertEq(client.hud().mode, "lobby")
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
    local bytes = type(packet) == "table" and serverBoot.encode(packet) or packet
    raw(env, name, pid, serverBoot.tagBytes(bytes, scope))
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
