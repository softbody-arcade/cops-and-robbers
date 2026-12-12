local pluginDir = (debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or "./")
local pluginPath = pluginDir .. "?.lua;"
if package.path:sub(1, #pluginPath) ~= pluginPath then
  package.path = pluginPath .. package.path
end

local store = require("arcade.store")
local Session = require("arcade.session")
local session
local messages = require("arcade.messages").new({
  prefix = "[CnR] ",
  channel = function() return session end,
})
local awaitingJoin, leaving = {}, {}
local roster = require("arcade.roster").new(function(pid)
  local player = session and session.players[pid]
  return player ~= nil and player.attachment ~= nil and player.ready == player.attachment and not leaving[pid]
end)
local gridClients = roster:perPlayer("gridClients", "early")

local VERSION = "2.21.0"
local serverClock = MP.CreateTimer()
local function now() return serverClock:GetCurrent() end
local clock = { now = now, timer = MP.CreateTimer, unixTime = os.time }
local settingsModule = require("arcade.settings")
local log, send = messages.log, messages.send
local process = rawget(_G, "cnrManagerProcess") or {}
_G.cnrManagerProcess = process
local previousSession = process.session
if not process.authority then
  local ok, authority, err = pcall(require("arcade.stationHost").newUUID)
  if ok and type(authority) == "string" and authority ~= "" then
    process.authority = authority
  else
    log("session authority initialization failed: " .. tostring(err or authority))
  end
end
if process.authority then session = Session.new(process.authority, previousSession) end

local function beginSession(phase)
  if not session then return end
  local startup = not session.phaseName and session.startup or nil
  process.session = session:begin(phase)
  if startup and previousSession then
    messages.sendControl(-1, "cnr_sessionRestart", {
      protocol = 1, authority = process.authority, startup = startup, version = VERSION,
    })
  end
  send(-1, "cnr_sessionChanged", { phase = phase, startup = startup, version = startup and VERSION })
end
local dataDir = pluginDir .. "data/"
local stationsDir = dataDir .. "stations/"
local declaration = settingsModule.combine(settingsModule.GLOBAL, require("cnr.settingsGame"))
local settings = settingsModule.new(pluginDir .. "config.json", declaration, log)
local trafficService = require("arcade.traffic").new(roster, messages)
local cars = require("arcade.cars").new(roster, messages, trafficService)
local spectators = require("arcade.spectators").new(roster, messages)
local playerColors = require("arcade.playerColors").new(dataDir .. "colors.json", roster, messages)
local panelService = require("arcade.panel").new(messages, roster)
local nextRound = require("arcade.autoRounds").new()
local leaderboardService = require("arcade.leaderboard").new({
  path = dataDir .. "leaderboard.json", store = store, clock = clock,
  log = log, roster = roster, send = messages.send,
})
local cycle
local installEvents
local function loadGame()
  local loaded = package.loaded["cnr.game"]
  local ok, module = pcall(require, "cnr.game")
  if ok then return module end
  package.loaded["cnr.game"] = loaded
  error(module, 0)
end
local conditions = require("arcade.conditions").new({
  messages = messages, roster = roster, clock = clock, state = function() return cycle:state() end,
})
cycle = require("arcade.cycle").new({
  conditions = conditions, session = session, beginSession = beginSession,
  messages = messages, roster = roster, store = store, clock = clock,
  settings = settings, traffic = trafficService, cars = cars, spectators = spectators,
  playerColors = playerColors, panel = panelService, autoRounds = nextRound, leaderboard = leaderboardService,
  dataDir = dataDir, map = tostring(MP.Get(MP.Settings.Map) or ""):match("levels/([^/]+)/") or "unknown",
  installEvents = function(events) if installEvents then installEvents(events) end end,
  loadGame = loadGame,
  settingsDefaults = declaration.DEFAULTS,
  progressCounts = function(checkpoint) return checkpoint or {} end,
}, { version = VERSION, commands = { exact = {}, prefixes = {} }, actions = {}, clientEvents = {} })
local ctx = cycle:context()
FS.CreateDirectory(stationsDir)
settings:load()

math.randomseed(os.time())

leaderboardService:load()
playerColors:load()

local function live(pid)
  return session and not leaving[pid] and roster:players()[pid] ~= nil
end

local function decode(data)
  if type(data) ~= "string" then return end
  local ok, packet = pcall(Util.JsonDecode, data)
  if ok and type(packet) == "table" then return packet end
end

local function ingress(pid, bytes, handler, policy)
  if not live(pid) or not roster:attached(pid) then return end
  local packet = decode(bytes)
  if not packet then return end
  local scope, reason = session:accept(pid, packet._cnr, type(policy) == "string" and cycle:policy(policy, pid, packet) or policy)
  if not scope then
    if policy == "cnr_myVehicle" and reason == "sequence" then return cycle:replayVehicleReceipt(pid, packet) end
    return
  end
  if policy == "cnr_myVehicle" then scope.vehicleController = packet._cnr.vehicleController end
  packet._cnr = nil
  return cycle:run(type(policy) == "string" and policy or "session resync", handler, packet, scope)
end

local function compatibility(pid)
  messages.sendControl(pid, "cnr_mode", { version = VERSION })
end

local function control(pid, bytes)
  if not live(pid) then return end
  local packet = decode(bytes)
  if not packet then return end
  if packet.protocol ~= 1 or packet.version ~= VERSION then
    compatibility(pid)
    return
  end
  return packet
end

local function snapshot(pid, correlation)
  correlation.phase = session.phaseName
  correlation.view = cycle:snapshot(pid)
  correlation.operations = cycle:operations(pid)
  return send(pid, "cnr_sessionSnapshot", correlation)
end

function cnrOnSessionHello(pid, bytes)
  local packet = control(pid, bytes)
  if not packet then return end
  if packet.request ~= nil then
    if not session.players[pid] then session:join(pid) end
    local challenge = session:discovery(pid, packet.request)
    if challenge then messages.sendControl(pid, "cnr_sessionChallenge", challenge) end
  else
    local offer = session:offer(pid, packet.challenge, packet.hello)
    if offer then messages.sendControl(pid, "cnr_sessionOffer", offer) end
  end
end

function cnrOnSessionAck(pid, bytes)
  local packet = control(pid, bytes)
  if not packet or packet.authority ~= process.authority then return end
  local attachment, installed = session:acknowledge(pid, packet.challenge, packet.hello, packet.attachment)
  if not attachment then return end
  return cycle:run("session attachment", function()
    if installed then cycle:attachmentChanged(pid) end
    local initial = awaitingJoin[pid] == true
    local delivered = snapshot(pid, { challenge = packet.challenge, hello = packet.hello, initial = initial })
    if delivered == false then return end
    local player = session.players[pid]
    player.ready = attachment
    if initial then
      awaitingJoin[pid] = nil
      player.joined = true
      cycle:onPlayerJoin(pid)
    end
  end)
end

function cnrOnSessionResync(pid, bytes)
  return ingress(pid, bytes, function(packet)
    local request = packet.request
    if type(request) ~= "number" or request < 1 or request > 9007199254740991 or request % 1 ~= 0 then return end
    snapshot(pid, { request = request })
  end, { resync = true })
end

function cnrOnLightningClock(pid, bytes)
  return ingress(pid, bytes, function(packet) return ctx.conditions:onClockRequest(pid, packet) end, "cnr_lightningClock")
end
function cnrOnBoard(pid, bytes)
  return ingress(pid, bytes, function(packet) return leaderboardService:onBoard(pid, packet) end, "cnr_board")
end
function cnrOnPanel(pid, bytes)
  return ingress(pid, bytes, function(packet, scope) return cycle:onPanel(pid, packet, scope) end, "cnr_panel")
end
function cnrOnClientFault(pid, bytes)
  return ingress(pid, bytes, function(packet, scope) return cycle:onClientFault(pid, packet, scope) end, "cnr_clientFault")
end
function cnrOnRestorePersonal(pid, bytes)
  return ingress(pid, bytes, function(packet, scope) return cycle:onRestorePersonal(pid, packet, scope) end, "cnr_restorePersonal")
end
function cnrOnVehicleReport(pid, bytes)
  return ingress(pid, bytes, function(packet, scope) return cycle:onVehicleReport(pid, packet, scope) end, "cnr_vehicleReport")
end
function cnrOnStartGridReady(pid, bytes)
  return ingress(pid, bytes, function() gridClients[pid] = true end, "cnr_startGridReady")
end
function cnrOnVehicleSpawn(pid, vid, data) if session then return cycle:onVehicleSpawn(pid, vid, data) end end
function cnrOnVehicleEdited(pid, vid, data) if session then return cycle:onVehicleEdited(pid, vid, data) end end
function cnrOnVehicleDeleted(pid, vid) if session then return cycle:onVehicleDeleted(pid, vid) end end
function cnrOnVehicleReset(pid, vid) if live(pid) then return cycle:onVehicleReset(pid, vid) end end
function cnrPostVehicleSpawn(allowed, pid, vid, data)
  if live(pid) then return cycle:postVehicleSpawn(allowed, pid, vid, data) end
end
function cnrPostVehicleEdited(allowed, pid, vid)
  if live(pid) then return cycle:postVehicleEdited(allowed, pid, vid) end
end

function cnrOnPlayerJoin(pid)
  if session then
    if not session.players[pid] then session:join(pid) end
    if not session.players[pid].joined then awaitingJoin[pid] = true end
  end
  compatibility(pid)
end

function cnrOnPlayerDisconnect(pid)
  if not session or not session.players[pid] or leaving[pid] then return end
  leaving[pid] = true
  local ok, err = pcall(cycle.onPlayerDisconnect, cycle, pid)
  session:leave(pid)
  awaitingJoin[pid], leaving[pid] = nil, nil
  if not ok then error(err, 0) end
end

function cnrTick() if session then cycle:tick() end end

MP.RegisterEvent("onVehicleSpawn", "cnrOnVehicleSpawn")
MP.RegisterEvent("onVehicleEdited", "cnrOnVehicleEdited")
MP.RegisterEvent("onVehicleDeleted", "cnrOnVehicleDeleted")
MP.RegisterEvent("onVehicleReset", "cnrOnVehicleReset")
MP.RegisterEvent("postVehicleSpawn", "cnrPostVehicleSpawn")
MP.RegisterEvent("postVehicleEdited", "cnrPostVehicleEdited")
MP.RegisterEvent("onPlayerJoin", "cnrOnPlayerJoin")
MP.RegisterEvent("onPlayerDisconnect", "cnrOnPlayerDisconnect")
MP.RegisterEvent("cnr_panel", "cnrOnPanel")
MP.RegisterEvent("cnr_board", "cnrOnBoard")
MP.RegisterEvent("cnr_lightningClock", "cnrOnLightningClock")
MP.RegisterEvent("cnr_sessionHello", "cnrOnSessionHello")
MP.RegisterEvent("cnr_sessionAck", "cnrOnSessionAck")
MP.RegisterEvent("cnr_sessionResync", "cnrOnSessionResync")
MP.RegisterEvent("cnr_startGridReady", "cnrOnStartGridReady")
MP.RegisterEvent("cnr_clientFault", "cnrOnClientFault")
MP.RegisterEvent("cnr_vehicleReport", "cnrOnVehicleReport")
MP.RegisterEvent("cnr_restorePersonal", "cnrOnRestorePersonal")
local installedEvents = {}
installEvents = function(events)
  for _, event in ipairs(events) do
    if not installedEvents[event] then
      local suffix = event:gsub("^cnr_", "")
      local handler = "cnrOn" .. suffix:gsub("^%l", string.upper)
      _G[handler] = function(pid, bytes)
        return ingress(pid, bytes, function(packet, scope)
          return cycle:onClientEvent(event, pid, bytes, scope, packet)
        end, event)
      end
      MP.RegisterEvent(event, handler)
      installedEvents[event] = true
    end
  end
end
if session then
  for pid in pairs(roster:players()) do session:join(pid) end
end
local initialized = cycle:initialize()
MP.RegisterEvent("cnr_tick", "cnrTick")
MP.CancelEventTimer("cnr_tick")
MP.CreateEventTimer("cnr_tick", 250)

cycle:run("startup publication", function()
  if initialized then
    beginSession("lobby")
    send(-1, "cnr_roundEnd", { reason = "cancelled" })
  end
  send(-1, "cnr_mode", { version = VERSION, startGrid = true })
  if initialized then
    cycle:dispatch("rulesChanged")
    ctx.panel:pushLobby()
  end
end)
log("Cops and Robbers " .. VERSION .. " loaded on " .. ctx.map .. " (" .. pluginDir .. ")")
