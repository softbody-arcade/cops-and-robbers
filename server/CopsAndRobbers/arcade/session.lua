local Session = {}
local State = {}
State.__index = State

local PROTOCOL = 1
local MAX_COUNTER = 9007199254740991

local function counter(value, minimum)
  return type(value) == "number" and value >= (minimum or 1)
    and value <= MAX_COUNTER and value % 1 == 0
end

local function text(value)
  return type(value) == "string" and value ~= ""
end

local function operation(value)
  return value == nil or text(value) or counter(value)
end

local function nextCounter(value)
  assert(value < MAX_COUNTER, "session counter exhausted")
  return value + 1
end

function Session.new(authority, previousSession)
  previousSession = previousSession == nil and 0 or previousSession
  assert(text(authority), "invalid session authority")
  assert(counter(previousSession, 0), "invalid previous session")
  return setmetatable({
    authority = authority,
    startup = nextCounter(previousSession),
    session = previousSession,
    seq = 0,
    phaseRev = 0,
    ordinal = 0,
    nextOperation = 0,
    operations = {},
    players = {},
  }, State)
end

function State:begin(phase)
  assert(text(phase), "invalid phase")
  self.session = nextCounter(self.session)
  self.seq = 0
  self.phaseRev = 1
  self.phaseName = phase
  self.operations = {}
  return self.session
end

function State:phase(phase)
  assert(self.phaseName and text(phase), "invalid phase")
  self.phaseRev = nextCounter(self.phaseRev)
  self.phaseName = phase
  return self.phaseRev
end

function State:operation(kind, pid, shared)
  local player = self.players[pid]
  local slots = self.operations[pid] or {}
  self.operations[pid] = slots
  if not shared then self.nextOperation = nextCounter(self.nextOperation) end
  local record = {
    id = shared or self.nextOperation, kind = kind, pid = pid,
    attachment = player and player.attachment, phaseRev = self.phaseRev,
  }
  slots[kind] = record
  return record
end

function State:pending(kind, pid)
  local slots = self.operations[pid]
  return slots and slots[kind]
end

function State:forget(kind, pid, id)
  local record = self:pending(kind, pid)
  if record and (id == nil or record.id == id) then
    self.operations[pid][kind] = nil
    return record
  end
end

function State:tag(payload, scope)
  assert(self.phaseName, "session has not begun")
  scope = scope or {}
  assert(scope.attachment == nil or text(scope.attachment), "invalid attachment")
  assert(operation(scope.operation), "invalid operation")
  local tagged = {}
  for key, value in pairs(payload or {}) do tagged[key] = value end
  self.seq = nextCounter(self.seq)
  tagged._cnr = {
    protocol = PROTOCOL,
    authority = self.authority,
    session = self.session,
    seq = self.seq,
    phaseRev = self.phaseRev,
    attachment = scope.attachment,
    operation = scope.operation,
  }
  return tagged
end

function State:join(pid)
  self.ordinal = nextCounter(self.ordinal)
  local challenge = string.format("%s:%.0f:%.0f", self.authority, self.startup, self.ordinal)
  self.players[pid] = { challenge = challenge }
  return challenge
end

function State:discovery(pid, request)
  local player = self.players[pid]
  if not player then return nil, "connection" end
  if not counter(request) then return nil, "request" end
  return {
    protocol = PROTOCOL,
    authority = self.authority,
    startup = self.startup,
    request = request,
    challenge = player.challenge,
  }
end

function State:offer(pid, challenge, hello)
  local player = self.players[pid]
  if not player or challenge ~= player.challenge then return nil, "challenge" end
  if not counter(hello) or (player.hello and hello < player.hello) then return nil, "hello" end
  if hello ~= player.hello then
    player.hello = hello
    player.offer = string.format("%s:%.0f", challenge, hello)
  end
  return {
    protocol = PROTOCOL,
    authority = self.authority,
    challenge = challenge,
    hello = hello,
    attachment = player.offer,
  }
end

function State:acknowledge(pid, challenge, hello, attachment)
  local player = self.players[pid]
  if not player or challenge ~= player.challenge then return nil, "challenge" end
  if not player.offer or hello ~= player.hello or attachment ~= player.offer then return nil, "offer" end
  local installed = player.attachment ~= attachment
  if installed then
    player.attachment = attachment
    player.seq = 0
  end
  return attachment, installed
end

function State:accept(pid, meta, policy)
  local player = self.players[pid]
  if not player or not player.attachment then return nil, "attachment" end
  if type(meta) ~= "table" or getmetatable(meta) or meta.protocol ~= PROTOCOL
    or not counter(meta.session) or not counter(meta.seq) or not counter(meta.phaseRev)
    or not operation(meta.operation) then
    return nil, "metadata"
  end
  if meta.attachment ~= player.attachment then return nil, "attachment" end
  if meta.authority ~= self.authority then return nil, "authority" end
  if not self.phaseName or meta.session > self.session then return nil, "session" end
  if meta.session == self.session and meta.phaseRev > self.phaseRev then return nil, "phase" end
  policy = policy or {}
  if not policy.resync then
    if meta.session ~= self.session then return nil, "session" end
    if policy.phase and meta.phaseRev ~= self.phaseRev then return nil, "phase" end
    if policy.operation ~= nil then
      local expected = policy.operation
      if type(expected) ~= "table" then
        if expected == false or meta.operation ~= expected then return nil, "operation" end
      elseif expected.id ~= meta.operation or expected.attachment ~= meta.attachment
        or (not expected.continuous and meta.phaseRev ~= expected.phaseRev) then return nil, "operation" end
    end
    if meta.seq <= player.seq then return nil, "sequence" end
    player.seq = meta.seq
  end
  return {
    protocol = PROTOCOL,
    authority = self.authority,
    session = meta.session,
    seq = meta.seq,
    phaseRev = meta.phaseRev,
    attachment = player.attachment,
    operation = meta.operation,
  }
end

function State:leave(pid)
  self.players[pid], self.operations[pid] = nil, nil
end

return Session
