local Session = {}
local Receiver = {}
Receiver.__index = Receiver

local PROTOCOL = 1
local MAX_COUNTER = 9007199254740991
local SNAPSHOT = "cnr_sessionSnapshot"
local CHANGED = "cnr_sessionChanged"

local function counter(value)
  return type(value) == "number" and value >= 1 and value <= MAX_COUNTER and value % 1 == 0
end

local function text(value)
  return type(value) == "string" and value ~= ""
end

local function packet(value)
  return type(value) == "table" and getmetatable(value) == nil and value.protocol == PROTOCOL
end

local function copy(tableValue)
  local result = {}
  for key, value in pairs(tableValue) do result[key] = value end
  return result
end

function Session.new()
  return setmetatable({}, Receiver)
end

function Receiver:request(hello)
  if not counter(hello) or (self.hello and hello < self.hello) then return nil, "hello" end
  if hello ~= self.hello then
    self.hello = hello
    self.bootstrap = { hello = hello }
  elseif not self.bootstrap then
    return nil, "hello"
  end
  return { protocol = PROTOCOL, request = hello }
end

function Receiver:challenge(payload)
  local bootstrap = self.bootstrap
  if not bootstrap or not packet(payload) or payload.request ~= bootstrap.hello
    or not text(payload.authority) or not text(payload.challenge) or not counter(payload.startup) then
    return nil, "challenge"
  end
  if self.current and (payload.authority ~= self.current.authority
    or payload.startup < self.startup
    or (payload.startup == self.startup and payload.challenge ~= self.connection)) then
    return nil, "connection"
  end
  if bootstrap.challenge then
    if payload.authority ~= bootstrap.authority or payload.startup < bootstrap.startup
      or (payload.startup == bootstrap.startup and payload.challenge ~= bootstrap.challenge) then
      return nil, "challenge"
    end
    if payload.startup > bootstrap.startup then bootstrap.attachment = nil end
  end
  bootstrap.challenge = payload.challenge
  bootstrap.authority = payload.authority
  bootstrap.startup = payload.startup
  return { protocol = PROTOCOL, challenge = bootstrap.challenge, hello = bootstrap.hello }
end

function Receiver:offer(payload)
  local bootstrap = self.bootstrap
  if not bootstrap or not bootstrap.challenge or not packet(payload)
    or payload.challenge ~= bootstrap.challenge or payload.authority ~= bootstrap.authority
    or payload.hello ~= bootstrap.hello or not text(payload.attachment)
    or (bootstrap.attachment and payload.attachment ~= bootstrap.attachment) then
    return nil, "offer"
  end
  bootstrap.attachment = payload.attachment
  return {
    protocol = PROTOCOL,
    authority = bootstrap.authority,
    challenge = bootstrap.challenge,
    hello = bootstrap.hello,
    attachment = bootstrap.attachment,
  }
end

function Receiver:resync(request)
  if not self.current then return nil, "attachment" end
  if not counter(request) or (self.lastResync and request <= self.lastResync and request ~= self.pendingResync) then
    return nil, "request"
  end
  self.lastResync = request
  self.pendingResync = request
  return { request = request, _cnr = self:scope() }
end

function Receiver:receive(event, payload)
  local meta = type(payload) == "table" and payload._cnr
  if not packet(meta) or not text(meta.authority) or not counter(meta.session)
    or not counter(meta.seq) or not counter(meta.phaseRev)
    or (meta.attachment ~= nil and not text(meta.attachment))
    or (meta.operation ~= nil and not text(meta.operation) and not counter(meta.operation)) then
    return nil, "metadata"
  end

  local current = self.current
  local authoritative = event == CHANGED or event == SNAPSHOT
  local bootstrap = self.bootstrap
  local acceptsBootstrap = event == SNAPSHOT and bootstrap and bootstrap.attachment
    and payload.challenge == bootstrap.challenge and payload.hello == bootstrap.hello
    and meta.attachment == bootstrap.attachment and meta.authority == bootstrap.authority
    and meta.session >= bootstrap.startup
  if not acceptsBootstrap then
    if not current then return nil, "attachment" end
    if meta.authority ~= current.authority then return nil, "authority" end
    if meta.attachment ~= nil and meta.attachment ~= current.attachment then return nil, "attachment" end
    if event == SNAPSHOT and (not self.pendingResync or payload.request ~= self.pendingResync
      or meta.attachment ~= current.attachment or payload.challenge ~= nil or payload.hello ~= nil) then
      return nil, "snapshot"
    end
  end

  if authoritative and not text(payload.phase) then return nil, "phase" end
  if current then
    if meta.session < current.session then return nil, "session" end
    if meta.session > current.session then
      if not authoritative then return nil, "unseen-session" end
    else
      if meta.seq <= current.seq then return nil, "sequence" end
      if meta.phaseRev < current.phaseRev then return nil, "phase" end
      if not authoritative and meta.phaseRev > current.phaseRev then return nil, "unseen-phase" end
      if authoritative and meta.phaseRev == current.phaseRev and payload.phase ~= self.phase then
        return nil, "phase"
      end
    end
  end

  if acceptsBootstrap then
    self.connection = bootstrap.challenge
    self.startup = bootstrap.startup
    self.bootstrap = nil
    self.pendingResync = nil
    self.lastResync = nil
  elseif event == SNAPSHOT then
    self.pendingResync = nil
  end
  if authoritative then self.phase = payload.phase end
  self.current = {
    protocol = PROTOCOL,
    authority = meta.authority,
    session = meta.session,
    seq = meta.seq,
    phaseRev = meta.phaseRev,
    attachment = acceptsBootstrap and meta.attachment or current.attachment,
  }

  local business = copy(payload)
  business._cnr = nil
  local scope = self:scope()
  scope.operation = meta.operation
  return business, scope
end

function Receiver:scope()
  return self.current and copy(self.current)
end

function Receiver:leave()
  self.current = nil
  self.phase = nil
  self.bootstrap = nil
  self.connection = nil
  self.startup = nil
  self.pendingResync = nil
  self.lastResync = nil
end

return Session
