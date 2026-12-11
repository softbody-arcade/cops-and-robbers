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

local state = Session.new()
local boot, ack, resync, resyncId, blockedAt
local elapsed, alternate, outgoing = 0, false, 0
local version, onVersion, onSnapshot
local started = false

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

function M.send(event, payload, scope)
  local current = M.scope()
  if not current or type(scope) ~= "table" or current.attachment ~= scope.attachment
    or current.session ~= scope.session or current.phaseRev ~= scope.phaseRev then return false end
  if scope.protocol ~= current.protocol or scope.authority ~= current.authority then return false end
  local tagged = {}
  for key, value in pairs(payload or {}) do tagged[key] = value end
  outgoing = outgoing + 1
  current.seq = outgoing
  current.operation = scope.operation
  tagged._cnr = current
  return transmit(event, tagged)
end

function M.requestState()
  if not M.scope() or resync then return false end
  resyncId = (resyncId or 0) + 1
  resync = state:resync(resyncId)
  elapsed = 0
  if resync then return transmit(RESYNC, resync) end
end

local function receive(event, data)
  local packet = decode(data)
  if not packet then return end
  if blockedAt and event ~= SNAPSHOT then return end
  if blockedAt and (type(packet.challenge) ~= "string" or type(packet._cnr) ~= "table" or type(packet._cnr.session) ~= "number"
    or packet._cnr.session < blockedAt) then return end
  local business, scope = state:receive(event, packet)
  if not business then
    if scope == "unseen-session" or scope == "unseen-phase" then M.requestState() end
    return
  end
  return business, scope
end

function M.on(event, handler, owner)
  AddEventHandler(event, function(data)
    local business, scope = receive(event, data)
    if business then return handler(jsonEncode(business), scope) end
    if event == MODE and onVersion then
      local packet = decode(data)
      if packet and packet._cnr == nil and type(packet.version) == "string" and packet.version ~= version then
        onVersion(packet.version)
      end
    end
  end, owner)
end

function M.start(applySnapshot, retire)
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
    if onSnapshot then onSnapshot(snapshot, scope, retired, not previous or retired) end
  end, OWNER)
  AddEventHandler(CHANGED, function(data)
    local packet = decode(data)
    if packet and packet.startup and type(packet._cnr) == "table" then
      restart({ protocol = packet._cnr.protocol, authority = packet._cnr.authority,
        startup = packet.startup, version = packet.version })
    end
    receive(CHANGED, data)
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
  outgoing = 0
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
