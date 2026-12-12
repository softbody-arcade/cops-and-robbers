local Session = require("arcade/session")
local M = {}

local OWNER = "arcade"
local HELLO = "cnr_sessionHello"
local CHALLENGE = "cnr_sessionChallenge"
local OFFER = "cnr_sessionOffer"
local ACK = "cnr_sessionAck"
local RESTART = "cnr_sessionRestart"
local RESYNC = "cnr_sessionResync"
local SNAPSHOT = "cnr_sessionSnapshot"
local CHANGED = "cnr_sessionChanged"
local MODE = "cnr_mode"
local RETRY_SECONDS = 1

local definitions, replies, registrations = {}, {}, {}
local operations, receipts = {}, {}

local state = Session.new()
local boot, ack, resync, resyncId, blockedAt, failedRound
local elapsed, alternate, outgoing = 0, false, 0
local version, onVersion, onSnapshot
local started = false
local resetHeadstart

local function transmit(event, packet)
  if not TriggerServerEvent then return false end
  TriggerServerEvent(event, jsonEncode(packet))
  return true
end

local function control(event, packet)
  packet.version = version
  return transmit(event, packet)
end

local function decode(data)
  local ok, packet = pcall(jsonDecode, data)
  if ok and type(packet) == "table" then return packet end
end

local function restartBootstrap()
  local serial = (rawget(_G, "arcadeNetHello") or 0) + 1
  rawset(_G, "arcadeNetHello", serial)
  boot, ack, resync = state:request(serial), nil, nil
  elapsed, alternate = 0, false
  if boot then return control(HELLO, boot) end
end

function M.reattach()
  if not started then return false end
  return restartBootstrap()
end

function M.version(clientVersion, diagnostic)
  version, onVersion = clientVersion, diagnostic
end

function M.scope()
  if not blockedAt then return state:scope() end
end

function M.matches(scope, phase)
  local current = M.scope()
  return current and type(scope) == "table" and scope.protocol == current.protocol
    and scope.authority == current.authority and scope.attachment == current.attachment
    and scope.session == current.session and (not phase or scope.phaseRev == current.phaseRev)
end

local function sendScoped(event, payload, scope, current, controller)
  local tagged = {}
  for key, value in pairs(payload or {}) do tagged[key] = value end
  outgoing = outgoing + 1
  current.seq = outgoing
  current.phaseRev = scope.phaseRev
  current.operation = scope.operation
  current.vehicleController = controller
  tagged._cnr = current
  return transmit(event, tagged)
end

function M.send(event, payload, scope, controller)
  if not M.matches(scope, true) then return false end
  return sendScoped(event, payload, scope, M.scope(), controller)
end

function M.recovering(scope)
  scope = scope or M.scope()
  return scope and failedRound and failedRound.authority == scope.authority and failedRound.session == scope.session
end

function M.recoverRound(scope, operation)
  if not scope or M.recovering(scope) then return end
  failedRound = scope
  operations, receipts = {}, {}
  if operation and M.matches(scope) then
    sendScoped("cnr_clientFault", { operation = operation:sub(1, 48) }, scope, M.scope())
  end
end

function M.pending(scope, kind)
  local record = operations[kind]
  return record and M.matches(scope) and record.id == scope.operation and record.phaseRev == scope.phaseRev
end

function M.reply(event, payload, scope, controller)
  local reply = replies[event]
  if not reply or reply.continuous or not M.pending(scope, reply.kind) then return false end
  receipts[event] = receipts[event] or {}
  receipts[event][scope.operation] = { payload = payload, controller = controller }
  return sendScoped(event, payload, scope, M.scope(), controller)
end

function M.registration(event, origin)
  local current = M.scope()
  local reply = replies[event]
  local record = reply and reply.continuous and operations[reply.kind]
  if not current or not record or M.recovering(current) then return end
  if origin and (not M.matches(origin) or origin.operation ~= record.id) then return end
  current.operation = record.id
  return current
end

function M.report(event, payload, scope)
  local current = M.registration(event)
  if not current or not M.matches(scope, true) or current.operation ~= scope.operation then return false end
  return sendScoped(event, payload, scope, current)
end

function M.observeVehicle(payload, scope)
  if not M.matches(scope) or M.recovering(scope) then return false end
  if payload.kind == "reset" then
    local fromHeadstart = state.phase == "running" and resetHeadstart and scope.phaseRev == resetHeadstart.phaseRev
    if not M.vehicleResetPhase() or (not M.matches(scope, true) and not fromHeadstart) then return false end
  end
  return sendScoped("cnr_vehicleReport", payload, scope, M.scope())
end

function M.vehicleResetPhase()
  return state.phase == "headstart" or state.phase == "running"
end

function M.view(event, payload, scope)
  if scope then
    payload._cnr = {
      protocol = scope.protocol, authority = scope.authority, attachment = scope.attachment,
      session = scope.session, phaseRev = scope.phaseRev,
    }
  end
  guihooks.trigger(event, payload)
end

local function deliver(event, business, scope, view)
  local definition = definitions[event]
  if not definition or type(scope.operation) ~= "number" then return end
  if M.recovering(scope) and definition.kind ~= "stations" then return end
  local kind = definition.kind
  local existing = operations[kind]
  if existing and existing.id > scope.operation then return end
  local alreadyScheduled = existing and existing.id == scope.operation
  operations[kind] = { id = scope.operation, phaseRev = scope.phaseRev, event = event }
  local replyEvent = definition.reply
  local receipt = receipts[replyEvent] and receipts[replyEvent][scope.operation]
  if receipt then return M.reply(replyEvent, receipt.payload, scope, receipt.controller) end
  if alreadyScheduled then return end
  local replaces = definition.replaces
  if replaces and operations[replaces] then
    operations[replaces] = { id = scope.operation, phaseRev = scope.phaseRev }
  end
  return definition.handler(jsonEncode(business), scope, view)
end

local function reconcile(pending, view)
  if type(pending) ~= "table" then return end
  local previous = operations
  operations = {}
  local delivery = {}
  for _, record in ipairs(pending) do
    if type(record) == "table" and type(record.kind) == "string"
      and type(record.id) == "number" and type(record.phaseRev) == "number" then
      local kind = record.kind
      local existing = previous[kind]
      local definition = definitions[record.event]
      if definition and definition.kind == kind then
        if existing and existing.id == record.id then operations[kind] = existing end
        delivery[#delivery + 1] = record
      elseif not record.event and registrations[kind] then
        operations[kind] = record
      end
    end
  end
  for _, record in ipairs(delivery) do
    local origin = M.scope()
    origin.operation, origin.phaseRev = record.id, record.phaseRev
    deliver(record.event, record.payload, origin, view)
  end
end

local function advance(previous, scope, phase)
  if phase == "headstart" then
    resetHeadstart = scope
  elseif phase ~= "running" or not M.matches(resetHeadstart) then
    resetHeadstart = nil
  end
  if not previous or previous.attachment ~= scope.attachment or previous.session ~= scope.session then
    operations, receipts = {}, {}
  elseif previous.phaseRev ~= scope.phaseRev then
    for kind, record in pairs(operations) do
      local definition = definitions[record.event]
      if definition and (definition.expiresOnPhase or definition.cancelPhase == phase) then
        operations[kind] = nil
      end
    end
  end
end

function M.requestState()
  if not M.scope() or resync then return false end
  resyncId = (resyncId or 0) + 1
  resync = state:resync(resyncId)
  elapsed = 0
  if resync then return transmit(RESYNC, resync) end
end

local function missedOperation(event, meta)
  local definition = definitions[event]
  if not definition or type(meta) ~= "table" or type(meta.operation) ~= "number" or not M.matches(meta) then return false end
  if M.recovering(meta) and definition.kind ~= "stations" then return false end
  local record = operations[definition.kind]
  local cached = receipts[definition.reply]
  return (not record or record.id < meta.operation) and not (cached and cached[meta.operation])
end

local function receive(event, data)
  local packet = decode(data)
  if not packet then return end
  if blockedAt and event ~= SNAPSHOT then return end
  if blockedAt and (type(packet.challenge) ~= "string" or type(packet._cnr) ~= "table" or type(packet._cnr.session) ~= "number"
    or packet._cnr.session < blockedAt) then return end
  local business, scope = state:receive(event, packet)
  if not business then
    if scope == "unseen-session" or scope == "unseen-phase"
      or (scope == "sequence" or scope == "phase") and missedOperation(event, packet._cnr) then M.requestState() end
    return
  end
  return business, scope
end

function M.on(event, handler, owner, operation)
  if operation then
    operation.handler = handler
    definitions[event] = operation
    replies[operation.reply] = operation
    if operation.continuous then registrations[operation.kind] = true end
  end
  AddEventHandler(event, function(data)
    local business, scope = receive(event, data)
    if business then
      if operation then return deliver(event, business, scope) end
      return handler(jsonEncode(business), scope)
    end
    if event == MODE and onVersion then
      local packet = decode(data)
      if packet and packet._cnr == nil and type(packet.version) == "string" and packet.version ~= version then
        onVersion(packet.version)
      end
    end
  end, owner)
end

function M.start(applySnapshot, retire, scopeChanged)
  if started or not AddEventHandler then return end
  started = true
  onSnapshot = applySnapshot
  AddEventHandler(CHALLENGE, function(data)
    local packet = decode(data)
    local previousStartup = state.bootstrap and state.bootstrap.startup
    local hello = state:challenge(packet)
    if hello then
      if previousStartup and packet.startup > previousStartup then ack = nil end
      control(HELLO, hello)
    end
  end, OWNER)
  AddEventHandler(OFFER, function(data)
    local offered = state:offer(decode(data))
    if offered then
      ack = offered
      control(ACK, ack)
    end
  end, OWNER)
  local function restart(packet)
    if not packet or packet.protocol ~= 1 then return end
    if type(packet.version) == "string" and version ~= packet.version then
      if onVersion then onVersion(packet.version) end
      return
    end
    local scope = state:scope()
    if not scope or scope.authority ~= packet.authority then return end
    local startup = packet.startup
    if type(startup) ~= "number" or startup % 1 ~= 0 or startup > 9007199254740991
      or startup <= math.max(state.startup or 0, blockedAt or 0) then return end
    blockedAt = startup
    if retire then retire() end
    restartBootstrap()
  end
  AddEventHandler(RESTART, function(data) restart(decode(data)) end, OWNER)
  AddEventHandler(SNAPSHOT, function(data)
    local previous = state:scope()
    local retired = blockedAt ~= nil
    local snapshot, scope = receive(SNAPSHOT, data)
    if not snapshot then return end
    if snapshot.challenge then
      if not previous or scope.attachment ~= previous.attachment then outgoing = 0 end
      blockedAt, boot, ack, resync, resyncId = nil, nil, nil, nil, nil
    else
      resync = nil
    end
    advance(previous, scope, snapshot.phase)
    local finish = onSnapshot and onSnapshot(snapshot, scope, retired, not previous or retired)
    if finish == false then return end
    reconcile(snapshot.operations, snapshot.view)
    if finish then finish() end
  end, OWNER)
  AddEventHandler(CHANGED, function(data)
    local packet = decode(data)
    if packet and packet.startup and type(packet._cnr) == "table" then
      restart({ protocol = packet._cnr.protocol, authority = packet._cnr.authority,
        startup = packet.startup, version = packet.version })
    end
    local previous = state:scope()
    local transition, scope = receive(CHANGED, data)
    if transition then
      advance(previous, scope, transition.phase)
      if scopeChanged then scopeChanged(scope) end
    end
  end, OWNER)
  restartBootstrap()
end

function M.update(dt)
  if not started or not (boot or resync) then return end
  elapsed = elapsed + math.max(dt or 0, 0)
  if elapsed < RETRY_SECONDS then return end
  elapsed = 0
  if boot then
    if ack then control(ACK, ack) end
    if boot and (not ack or alternate) then control(HELLO, boot) end
    alternate = not alternate
  elseif resync then
    transmit(RESYNC, resync)
  end
end

function M.leave()
  state:leave()
  boot, ack, resync, resyncId, blockedAt = nil, nil, nil, nil, nil
  outgoing, failedRound, resetHeadstart = 0, nil, nil
  operations, receipts = {}, {}
  if started then restartBootstrap() end
end

function M.stop()
  if not started then return end
  started = false
  M.leave()
  if RemoveEventHandler then
    for _, event in ipairs({ CHALLENGE, OFFER, RESTART, SNAPSHOT, CHANGED }) do
      RemoveEventHandler(event, OWNER)
    end
  end
end

return M
