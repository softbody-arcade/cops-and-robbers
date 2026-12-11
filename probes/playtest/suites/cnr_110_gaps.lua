local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local PRESS_SECONDS = 5
local BASELINE_SECONDS = 5
local PATCH_SECONDS = 25
local HOLD_SECONDS = 8
local AFTER_SECONDS = 2
local READING_TOLERANCE = 0.5
local FRESH_SECONDS = 1
local END_SECONDS = 40
local SWITCH_EVERY = 2
local LATE_TRAFFIC_CLEANUP_SECONDS = 15
local REJOIN_SECONDS = 480
local REJOIN_WAIT_SECONDS = 720
local SEAT_SECONDS = 300
local NEW_CAR_SECONDS = 60
local REPLACE_SETTLE = 2

local EXPRESSIONS = {signal = "electrics.values.lightbar", orig = "cnrOrig ~= nil"}

local LIGHT_BAR_UNMET = "light-bar keys locked for the runner (main:325) and forced off (main:879-880)"
local REPICK = "a cnr_spectate in phase prep after the entry, with the seat read in the runner's current car when traffic.removeOwn ran"

local REQUIRED = {
  first = {"check 1 light bar after the round", "check 3a round car survives traffic",
    "check 4 recovery patch after the round", "check 4 light bar after the round"},
  second = {"check 2 seat after the round", "check 3b removeTraffic targets"},
}

local RELEASE_REQUIRED = {
  first = {"release / cop tags hidden", "release / cop minimap marks hidden", "release / cop tags cleared"},
  second = {"release / runner tag hidden", "release / runner minimap mark hidden", "release / runner tag cleared",
    "release / late spectator cycling and return", "check 12 gap 2 seat after the round", "check 12 gap 3b removeTraffic targets"},
}

local function service(key, legacy)
  local manager = arcade
  if manager and manager[key] then return manager[key] end
  return require(legacy)
end

local function minimapCleared()
  local minimap = ui_apps_minimap_vehicles
  local draw = minimap and minimap.drawOtherVehicles
  if type(draw) ~= "function" then return nil end
  local index = 1
  while true do
    local name, value = debug.getupvalue(draw, index)
    if not name then return nil end
    if name == "target" then return value == nil end
    index = index + 1
  end
end

local function role(ctx)
  return ctx.role == "second" and "second" or "first"
end

local function gap(ctx)
  local s = ctx.state
  if not s.gap then
    s.gap = {restore = {}, reads = {}, changed = {}, c1 = {}, c3a = {}, c4 = {}, normal = {}, watch = {}}
  end
  return s.gap
end

local function say(ctx, text)
  if ctx.say then ctx.say(text) end
end

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function signal(ctx, name)
  if ctx.signal then ctx.signal(name) end
end

local function press(ctx, step)
  local quiet = setmetatable({pass = function() end}, {__index = ctx})
  local ok, err = pcall(step.enter, quiet)
  if ok then return true end
  return false, tostring(err)
end

local function phase(ctx)
  local panel = ctx.state.panel
  return panel and panel.phase
end

local function try(fn, ...)
  local ok, value = pcall(fn, ...)
  if ok then return value end
  return nil
end

local function seatedId()
  local veh = be:getPlayerVehicle(0)
  return veh and veh:getID() or nil
end

local function exists(id)
  return id ~= nil and be:getObjectByID(id) ~= nil
end

local function isOwn(id)
  local mp = MPVehicleGE
  if id == nil or type(mp) ~= "table" or type(mp.isOwn) ~= "function" then return nil end
  local own = mp.isOwn(id)
  if type(own) == "boolean" then return own end
  return nil
end

local function ownCount()
  local mp = MPVehicleGE
  if type(mp) ~= "table" or type(mp.getOwnMap) ~= "function" then return nil end
  local map = mp.getOwnMap()
  if type(map) ~= "table" then return nil end
  local n = 0
  for _ in pairs(map) do n = n + 1 end
  return n
end

local function freeCamera()
  local cmds = commands
  if type(cmds) ~= "table" or type(cmds.isFreeCamera) ~= "function" then return nil end
  local free = cmds.isFreeCamera()
  if type(free) == "boolean" then return free end
  return nil
end

local function spectatorState()
  local state = {}
  local ok, module = pcall(service, "spectate", "copsAndRobbers/spectator")
  if not ok or type(module) ~= "table" then return state end
  if type(module.spot) == "function" then
    local read, pos = pcall(module.spot)
    if read then state.spot = pos ~= nil end
  end
  if type(module.parked) == "function" then
    local read, parked = pcall(module.parked)
    if read and type(parked) == "boolean" then state.parked = parked end
  end
  return state
end

local function roundCarOf(id)
  if id == nil then return nil, nil end
  local ok, owner, current, key = pcall(function()
    local owners = service("traffic", "copsAndRobbers/traffic").roundCarOwners()
    for key, vehicle in pairs(MPVehicleGE.getVehicles()) do
      if tonumber(vehicle.gameVehicleID) == id then
        local who = tostring(key):match("^(%d+)%-")
        if who == nil then return nil, nil end
        return who, owners[who] == key, key
      end
    end
    return nil, nil
  end)
  if not ok then return nil, nil end
  return owner, current, key
end

local function myPid()
  local pid = try(function() return MPConfig.getPlayerServerID() end)
  if pid == nil then return nil end
  return tostring(pid)
end

local function publishedKey(data, pid)
  if type(data) ~= "table" or type(data.keys) ~= "table" or not pid then return nil end
  for _, key in ipairs(data.keys) do
    if type(key) == "string" and key:match("^(%d+)%-") == pid then return key end
  end
end

local function vehicleId(key)
  return try(function()
    local vehicle = key and MPVehicleGE.getVehicles()[key]
    return vehicle and tonumber(vehicle.gameVehicleID) or nil
  end)
end

local function noteRegistration(c, key)
  if c.registrationClosed or not key then return end
  if c.registeredKey and c.registeredKey ~= key then c.registeredOther = key end
  c.registeredKey = key
  local id = vehicleId(key)
  if not id then return end
  if c.registeredCar and id ~= c.registeredCar then c.registeredOther = id end
  c.registeredCar = id
  return id
end

local function currentRegistration(ctx, c)
  local key = try(function() return service("traffic", "copsAndRobbers/traffic").roundCarOwners()[myPid()] end)
  if noteRegistration(c, key) then c.registeredAt = ctx.t end
end

local function trackPracticeCars(ctx, g, key)
  local c = g[key]
  ctx.listen("cnr_roundCars", function(data)
    if g.activeKey ~= key or c.registrationClosed then return end
    local published = publishedKey(data, myPid())
    if not published and c.registeredKey then c.registeredOther = "unregistered" end
    c.publishedKey = published
    noteRegistration(c, published)
  end)
  ctx.listen("cnr_roundEnd", function()
    if g.activeKey == key and not c.registrationClosed then c.registrationClosed = ctx.t end
  end)
end

local function sample(ctx)
  local id = seatedId()
  local owner, current, key = roundCarOf(id)
  local spectating = spectatorState()
  return {id = id, own = isOwn(id), free = freeCamera(), spot = spectating.spot, parked = spectating.parked,
    owner = owner, round = current, key = key, t = ctx.t}
end

local function inRunnerCar(s, runnerId)
  return type(s) == "table" and runnerId ~= nil and s.id ~= nil and s.own == false and s.free == false and s.round == true and
    s.owner == tostring(runnerId)
end

local function describeSeat(s)
  return string.format("seated %s, own %s, free camera %s", tostring(s.id), tostring(s.own), tostring(s.free))
end

local function request(ctx, id, key, what)
  local g = gap(ctx)
  g.reads[key] = nil
  local veh = be:getObjectByID(id)
  if not veh then
    g.reads[key] = {id = id, gone = true}
    return
  end
  veh:queueLuaCommand("obj:queueGameEngineLua('cnr110Reply(' .. obj:getID() .. ', \"" .. key .. "\", ' .. tostring(" ..
    EXPRESSIONS[what] .. ") .. ')')")
end

local function reading(ctx, key, id)
  local r = gap(ctx).reads[key]
  if not r then return nil end
  if r.gone or r.id ~= id then return {unusable = true} end
  return r
end

local function valueOf(r, kind)
  if r and not r.unusable and type(r.value) == kind then return r.value end
  return nil
end

local function addRestore(g, what, fn)
  g.restore[#g.restore + 1] = {what = what, fn = fn}
end

local function recordLobbyTraffic(c, takeover, seated, data)
  for _, vehicle in ipairs(getAllVehicles()) do
    if vehicle:getDynDataFieldbyName("spawnMeta", 0) == c.trafficTag then
      local id = vehicle:getID()
      c.spawned[id] = true
      if takeover and id ~= seated then
        c.beforeTakeover = c.beforeTakeover or {}
        local entry = type(data) == "table" and data[id]
        local unregistered = type(data) == "table" and entry == nil
        local sample = takeover.pickup(id, try(isOwn, id), entry, vehicle, unregistered)
        for key, value in pairs(c.beforeTakeover[id] or {}) do
          if sample[key] == nil then sample[key] = value end
        end
        c.beforeTakeover[id] = sample
      end
    end
  end
end

local function cleanup(ctx)
  local g = ctx.state.gap
  if not g then return end
  local function undo(what, fn)
    local ok, err = pcall(fn)
    if not ok then ctx.fail("cleanup " .. what, tostring(err)) end
  end
  if g.round then
    g.round = nil
    undo("round", function() command(ctx, "stop") end)
  end
  for i = #g.restore, 1, -1 do
    local entry = g.restore[i]
    g.restore[i] = nil
    undo(entry.what, entry.fn)
  end
  if g.saved and next(g.changed) then
    local values = {}
    for key in pairs(g.changed) do values[key] = g.saved[key] end
    g.changed = {}
    undo("host settings", function()
      cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "gaps-cleanup", values = values})
    end)
  end
  if g.panelOpen then
    g.panelOpen = nil
    undo("panel", function() cnr_lib.send(ctx, "cnr_panel", {action = "close"}) end)
  end
end

local function report(ctx, name, label, kind, text)
  if kind == "pass" then
    ctx.check(name, true, text)
  elseif kind == "fail" then
    ctx.check(name, false, text)
  else
    ctx.note(label .. " inconclusive: " .. text)
  end
end

local function endReasons(c, reasons)
  if c.ran ~= true then
    reasons[#reasons + 1] = "the round was not seen running"
  elseif c.endEntry ~= "running" then
    reasons[#reasons + 1] = "the round was not running when its end step started (phase " .. tostring(c.endEntry) ..
      "), so no round-end event can be tied to it"
  elseif not c.roundEndSeq or type(c.endAt) ~= "number" then
    reasons[#reasons + 1] = "cnr_roundEnd was not received before the panel reported idle, so the moment of cleanup is unknown"
  elseif c.endAfterIdle ~= false then
    reasons[#reasons + 1] = "the panel's idle state arrived before cnr_roundEnd, so the order is ambiguous"
  elseif c.ended ~= true then
    reasons[#reasons + 1] = "the round end was not confirmed"
  end
end

local function timedSignal(read, at)
  if read and type(read.at) == "number" and math.abs(read.at - at) <= READING_TOLERANCE then
    return valueOf(read, "number")
  end
end

local function verdict1(c, atEvent, late)
  local reasons = {}
  if c.car == nil then reasons[#reasons + 1] = "no placed round car was observed" end
  if c.registeredCar ~= c.car or c.registeredOther then
    reasons[#reasons + 1] = "the placed car was not confirmed as the player's registered round car throughout the readings"
  end
  if c.baseline ~= 0 or c.met ~= true then reasons[#reasons + 1] = c.unmet or LIGHT_BAR_UNMET end
  endReasons(c, reasons)
  if #reasons == 0 then
    atEvent, late = timedSignal(atEvent, c.endAt), timedSignal(late, c.endAt + AFTER_SECONDS)
    if atEvent == nil then
      reasons[#reasons + 1] = "the round car " .. tostring(c.car) .. " gave no light-bar reading at the cnr_roundEnd event"
    end
    if late == nil then
      reasons[#reasons + 1] = "the round car " .. tostring(c.car) .. " gave no light-bar reading within " .. READING_TOLERANCE .. " s of the two-second target"
    end
  end
  if #reasons > 0 then return "inconclusive", table.concat(reasons, "; ") end
  local detail = "precondition: signal 0 then " .. tostring(c.pressSignal) .. " on car " .. tostring(c.car) .. " within " .. PRESS_SECONDS ..
    " s; observation: signal " .. tostring(atEvent) .. " at the cnr_roundEnd event, " .. tostring(late) .. " " .. AFTER_SECONDS .. " s later"
  if late > 0 then return "fail", detail end
  if atEvent > 0 then return "pass", detail end
  return "inconclusive", detail .. "; the signal was already 0 when the round ended, so nothing shows that the round end switched it off"
end

local function verdict3a(c, aliveAfter)
  local lobby = c.lobbyCar
  if lobby == nil then return "inconclusive", "no lobby traffic car was entered, so the protection could not be exercised" end
  local car = c.registeredCar
  local reuse = car == lobby and "yes" or "no"
  local reasons = {}
  local function need(ok, text)
    if not ok then reasons[#reasons + 1] = text end
  end
  local start, stop = c.trafficStart, c.trafficStop
  need(c.ran == true, "the round did not reach the running phase")
  need(car ~= nil and c.car == car and c.publishedKey ~= nil and c.publishedKey == c.registeredKey and c.registeredAt ~= nil,
    "the placed car " .. tostring(c.car) .. " was not confirmed as your registered round car")
  need(c.registeredOther == nil, "another car (" .. tostring(c.registeredOther) .. ") was registered as your round car during the round")
  if type(start) ~= "table" then
    need(false, "traffic start was not observed on this client")
  else
    need(car ~= nil and start.seat == car, "the seat when traffic started was " .. tostring(start.seat) ..
      ", expected registered round car " .. tostring(car))
    need(start.existed == true, "the registered round car was not read as existing when traffic started")
    need(start.deleteVehicles == true and start.spawnTraffic == true and start.returned == true,
      "traffic.start did not really start traffic (deleteVehicles ran " .. tostring(start.deleteVehicles) .. ", spawnTraffic ran " ..
      tostring(start.spawnTraffic) .. ", returned " .. tostring(start.returned) .. ")")
  end
  if type(stop) ~= "table" then
    need(false, "traffic stop was not observed on this client")
  else
    need(type(stop.existed) == "boolean", "whether the registered round car existed when traffic stopped was not read")
    need(stop.deleteVehicles == true and stop.returned == true,
      "traffic.stop did not run its cleanup (deleteVehicles ran " .. tostring(stop.deleteVehicles) .. ", returned " .. tostring(stop.returned) .. ")")
  end
  need(c.ended == true, "the round end was not confirmed")
  need(type(aliveAfter) == "boolean", "the registered round car was not read " .. AFTER_SECONDS .. " s after traffic stopped")
  if #reasons > 0 then return "inconclusive", table.concat(reasons, "; ") end
  local detail = "registered round car " .. tostring(car) .. " (reused lobby traffic car " .. tostring(lobby) .. ": " .. reuse ..
    "), seated in it when traffic.start ran deleteVehicles and spawnTraffic, exists when traffic.stop ran deleteVehicles: " ..
    tostring(stop.existed) .. ", exists " .. AFTER_SECONDS .. " s later: " .. tostring(aliveAfter)
  if not stop.existed or not aliveAfter then return "fail", detail end
  return "pass", detail
end

local function check4Reasons(c)
  local reasons = {}
  if c.first == nil then reasons[#reasons + 1] = "no first car was recorded" end
  if c.patchSeen ~= true then
    reasons[#reasons + 1] = c.unmet or "no cnrOrig reading was taken on the first car before the seat change"
  elseif c.switched ~= true then
    reasons[#reasons + 1] = c.unmet or "the seat never changed away from the first car"
  end
  endReasons(c, reasons)
  if #reasons == 0 and (c.endSeat == nil or c.endSeat == c.first) then
    reasons[#reasons + 1] = "the seat at the cnr_roundEnd event was " .. tostring(c.endSeat) .. ", not a different car than " .. tostring(c.first)
  end
  return reasons
end

local function lightVerdict4(atEvent, after)
  if after == nil then return "inconclusive", "the first car gave no light-bar reading after the round" end
  local seen = "signal " .. tostring(atEvent) .. " at the cnr_roundEnd event, " .. tostring(after) .. " after the round"
  if after > 0 then return "fail", seen end
  if atEvent == nil then return "inconclusive", "the first car gave no light-bar reading at the cnr_roundEnd event (" .. seen .. ")" end
  if atEvent > 0 then return "pass", seen end
  return "inconclusive", seen .. "; the light bar was already off when the round ended, so nothing shows that the round end switched it off"
end

local function findRepicks(w)
  local list = {}
  if type(w.events) ~= "table" then return list end
  for i = 2, #w.events do
    local event = w.events[i]
    if type(event) == "table" and event.seq and (not w.endSeq or event.seq < w.endSeq) and
      event.phase == "prep" and type(event.cleanup) == "table" and inRunnerCar(event.cleanup.seat, event.runnerId) then
      list[#list + 1] = event
    end
  end
  return list
end

local function watchProblem(w)
  if w.timedOut then return "the round watch timed out" end
  if not w.goSeq then return "no GO was observed before the round ended" end
  if not w.endSeq or type(w.endReason) ~= "string" or w.endReason == "" then return "the round end and its reason were not observed" end
  if w.endReason == "cancelled" then return "the round was cancelled" end
end

local function verdict2(w)
  local problem = watchProblem(w)
  if problem then return "inconclusive", problem end
  local reasons = {}
  local function need(ok, text)
    if not ok then reasons[#reasons + 1] = text end
  end
  local start = w.start
  local first = type(w.events) == "table" and w.events[1] or nil
  need(type(start) == "table" and start.parked == false and (start.id == nil or start.own == true),
    "this client was not read as outside spectating when the suite started, so the spectator entry may have been missed")
  if type(first) ~= "table" then
    need(false, "no cnr_spectate was seen, so spectator entry is unobserved")
  elseif type(first.cleanup) ~= "table" then
    need(false, "the own-car map at spectator entry was not captured by a traffic.removeOwn call")
  else
    need(first.cleanup.parked == false, "the parked-car record was not read as absent before the first spectator entry (read " ..
      tostring(first.cleanup.parked) .. ")")
    if type(first.cleanup.own) ~= "number" then
      need(false, "MPVehicleGE.getOwnMap() could not be read at spectator entry, so whether the late joiner had a car to park is unknown")
    else
      need(first.cleanup.own == 0, "getOwnMap() held " .. tostring(first.cleanup.own) .. " car(s) at spectator entry, so the late joiner has a car to park")
    end
  end
  local repicks = findRepicks(w)
  need(#repicks > 0, "no New car re-pick was confirmed (" .. REPICK .. ")")
  local before, after = w.beforeEnd, w.after
  if type(w.endAt) ~= "number" then
    need(false, "the round end was not observed on this client")
  else
    local earlier = false
    for _, event in ipairs(repicks) do
      if type(event.at) == "number" and event.at <= w.endAt then earlier = true end
    end
    need(#repicks == 0 or earlier, "no confirmed re-pick was received before the round end event")
    if type(before) ~= "table" or type(before.t) ~= "number" or w.endAt - before.t > FRESH_SECONDS then
      need(false, "no seat sample was taken within " .. FRESH_SECONDS .. " s before the round end event")
    else
      need(before.spot == false, "spectator.spot() was not read as unset right before the round end (read " .. tostring(before.spot) ..
        "), so a parked car could re-seat the player")
      need(inRunnerCar(before, w.runnerId), "the seat right before the round end was not read as the runner's current round car (" ..
        describeSeat(before) .. ", runner " .. tostring(w.runnerId) .. ", owner " .. tostring(before.owner) .. ", current round car " ..
        tostring(before.round) .. ")")
    end
    need(type(after) == "table", "no seat sample was taken after the round end")
  end
  if #reasons > 0 then return "inconclusive", table.concat(reasons, "; ") end
  local detail = "precondition: no own car at the observed entry, re-pick confirmed, no parked car, seated in runner's current car " ..
    tostring(before.id) .. " right before the round end event; observation at the first sample after the round end: " .. describeSeat(after)
  if after.free == true or (after.id ~= nil and after.own == true) then return "pass", detail end
  if after.id ~= nil and after.own == false and after.free == false then return "fail", detail end
  return "inconclusive", detail .. "; neither a returned seat nor a seat in another player's car was read"
end

local function verdict3b(w, release)
  local repicks = findRepicks(w)
  if #repicks == 0 then return "inconclusive", "no confirmed New car re-pick (" .. REPICK .. ")" end
  local targets, seats, foreign, reasons = {}, {}, {}, {}
  for _, event in ipairs(repicks) do
    local record = event.cleanup
    seats[#seats + 1] = tostring(record.seat.id)
    if record.returned ~= true then
      reasons[#reasons + 1] = "a re-pick's traffic.removeOwn call did not return, so its removals may be incomplete"
    end
    if record.removeAvailable ~= true then
      reasons[#reasons + 1] = "gameplay_traffic.removeTraffic was unavailable"
    elseif type(record.calls) ~= "table" then
      reasons[#reasons + 1] = "the removals of a re-pick's traffic.removeOwn call were not recorded"
    else
      for _, call in ipairs(record.calls) do
        targets[#targets + 1] = tostring(call.id) .. " own=" .. tostring(call.own)
        if call.own == false then
          foreign[#foreign + 1] = call
        elseif call.own ~= true then
          reasons[#reasons + 1] = "MPVehicleGE.isOwn gave no answer for target " .. tostring(call.id)
        elseif call.done ~= true then
          reasons[#reasons + 1] = "removeTraffic did not return for target " .. tostring(call.id)
        end
      end
    end
  end
  local detail = "precondition: " .. #repicks .. " confirmed re-pick(s) while seated in the runner's car (" .. table.concat(seats, ", ") ..
    ") when traffic.removeOwn ran; observation, removals made by those calls: " ..
    (#targets > 0 and table.concat(targets, ", ") or "no removeTraffic call")
  if #foreign > 0 then
    local survivors = {}
    for _, call in ipairs(foreign) do
      survivors[#survivors + 1] = tostring(call.id) .. " exists " .. AFTER_SECONDS .. " s later=" .. tostring(call.exists2)
    end
    return "fail", detail .. "; another player's car was targeted (" .. table.concat(survivors, ", ") .. ")"
  end
  if #reasons > 0 then return "inconclusive", detail .. "; " .. table.concat(reasons, "; ") end
  local problem = watchProblem(w)
  if problem then return "inconclusive", problem end
  if #targets == 0 and not release then return "inconclusive", detail .. ", so nothing shows which cars the cleanup targets" end
  return "pass", detail
end

local function pairCleanup(g, ctx)
  local events = g.watch and g.watch.events
  if g.watch.endSeq or g.watch.timedOut or type(events) ~= "table" or type(g.cleanups) ~= "table" then return end
  for _, event in ipairs(events) do
    if event.at == ctx.t and not event.cleanup then
      for _, record in ipairs(g.cleanups) do
        if record.at == ctx.t and not record.claimed then
          record.claimed, event.cleanup = true, record
          break
        end
      end
    end
  end
end

local function onSide(side, step)
  local enter, poll, timedOut = step.enter, step.poll, step.onTimeout
  local function other(ctx) return role(ctx) ~= side end
  step.enter = function(ctx)
    if other(ctx) then return end
    if enter then return enter(ctx) end
  end
  step.poll = function(ctx)
    if other(ctx) or not poll then return true end
    return poll(ctx)
  end
  step.onTimeout = function(ctx)
    if other(ctx) then return end
    if timedOut then timedOut(ctx) end
  end
end

return function(helpers, release, takeover)
  if release == nil then
    local manager = rawget(_G, "arcade")
    release = manager and manager.traffic and manager.spectate and manager.locks and manager.cars
  end
  local steps = {cleanup = cleanup}
  if not takeover then steps.required = release and RELEASE_REQUIRED or REQUIRED end
  local switchStep = helpers.input("vehicle switch", "switch_next_vehicle")
  local lightBarStep = helpers.input("light-bar key", "toggle_lightbar_signal")

  local function add(side, step, description)
    step.side, step.description = side, description
    if side then onSide(side, step) end
    steps[#steps + 1] = step
    return step
  end
  local function act(side, name, description, fn)
    return add(side, helpers.action(name, fn), description)
  end
  local function poll(side, name, timeout, description, fn, enter, onDeadline)
    local function body(ctx)
      local done = fn(ctx)
      if done then return done end
      if onDeadline and ctx.elapsed() >= timeout then
        onDeadline(ctx)
        return true
      end
    end
    return add(side, {name = name, timeout = timeout, poll = body, enter = enter}, description)
  end

  local function settingsStep(name, description, valuesFn)
    local sent = false
    local id = "gaps-" .. name
    poll("first", name, 30, description, function(ctx)
      local g = gap(ctx)
      if not sent then
        if phase(ctx) ~= "idle" then return end
        local values = valuesFn(g.saved)
        for key in pairs(values) do
          if g.saved[key] == nil then
            ctx.fail(name, "missing original " .. key)
            return "abort"
          end
          g.changed[key] = true
        end
        cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = id, values = values})
        sent = true
      end
      local r = ctx.state.replies[id]
      if not r then return end
      if r.ok ~= true then
        ctx.fail(name, tostring(r.text))
        return "abort"
      end
      if not takeover then ctx.pass(name, tostring(r.text or "accepted")) end
      return true
    end, function() sent = false end)
  end

  local function practiceStep(name, description, role, key, ready, each)
    local sent, setupAt
    poll("first", name, 90, description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      if ready and not ready(g) then return true end
      if not sent then
        if phase(ctx) ~= "idle" then return end
        g.round = true
        g.activeKey = key
        if key == "c1" or key == "c3a" then trackPracticeCars(ctx, g, key) end
        sent = true
        command(ctx, "test " .. role)
        return
      end
      if each then each(ctx, g) end
      local p = phase(ctx)
      local id = seatedId()
      if (p == "prep" or p == "ready") and id and setupAt and ctx.t - setupAt >= REPLACE_SETTLE then
        c.car = id
        return true
      end
    end, function(ctx)
      sent, setupAt = false, nil
      ctx.listen("cnr_roundSetup", function()
        if sent and gap(ctx).activeKey == key then setupAt = ctx.t end
      end)
    end, function(ctx)
      gap(ctx)[key].unplaced = true
      ctx.note(name .. ": the round car was not placed within 90 seconds")
    end)
  end

  local function goStep(name, description, key, settle, ready, each)
    local sent, since = false, nil
    poll("first", name, 60 + settle, description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      if not g.round or c.unplaced then return true end
      if ready and not ready(ctx, g) then return true end
      if each then each(ctx, g) end
      local p, panel = phase(ctx), ctx.state.panel
      if (p == "prep" or p == "ready") and panel.can and panel.can.go and not panel.goBlocked and not sent then
        command(ctx, "go")
        sent = true
      end
      if p == "running" then
        since = since or ctx.t
        if ctx.t - since >= settle then
          c.running, c.ran = seatedId(), true
          if c.running then c.runningAlive = exists(c.running) end
          return true
        end
      end
    end, function() sent, since = false, nil end)
  end

  local function endStep(label, description, key, atEvent, each)
    local sent, idleAt = false, nil
    poll("first", label .. " / end round", END_SECONDS, description, function(ctx)
      local g = gap(ctx)
      local c = g[key]
      local p = phase(ctx)
      if each then each(ctx, g) end
      if p == nil then return end
      if p ~= "idle" then
        if not sent then
          if p == "running" then
            command(ctx, "end")
            sent = true
          elseif not c.ran then
            command(ctx, "stop")
            sent = true
          end
        end
        return
      end
      if not idleAt then
        idleAt = ctx.t
        g.round, g.activeKey = nil, nil
        if not c.idleSeq then
          c.seq = c.seq + 1
          c.idleSeq = c.seq
        end
        c.ended = c.ran == true and c.endEntry == "running"
      end
      return true
    end, function(ctx)
      sent, idleAt = false, nil
      local g = gap(ctx)
      local c = g[key]
      g.endKey = key
      c.endEntry = c.registrationClosed and "ended" or phase(ctx)
      c.seq, c.roundEndSeq, c.idleSeq, c.endSeat, c.endAfterIdle, c.endAt, c.ended = 0, nil, nil, nil, nil, nil, nil
      ctx.listen("cnr_roundEnd", function()
        if g.endKey ~= key or c.roundEndSeq then return end
        c.seq = c.seq + 1
        c.roundEndSeq, c.endSeat, c.endAfterIdle, c.endAt = c.seq, seatedId(), c.idleSeq ~= nil, ctx.t
        if atEvent then atEvent(ctx, c) end
      end)
      ctx.listen("cnr_panelState", function(data)
        if g.endKey ~= key or c.idleSeq or type(data) ~= "table" or data.phase ~= "idle" then return end
        c.seq = c.seq + 1
        c.idleSeq = c.seq
      end)
    end)
  end

  local function addCheck3a()
    act("first", "check 3a / record traffic start and stop", "Recording what traffic.start and traffic.stop really do on this client: the seat, whether your placed round car exists, and whether deleteVehicles and spawnTraffic ran.", function(ctx)
      local g = gap(ctx)
      local module = service("traffic", "copsAndRobbers/traffic")
      local originalStart, originalStop = module.start, module.stop
      local function observed(record, names, original, ...)
        local gt = gameplay_traffic
        local originals = {}
        if type(gt) == "table" then
          for _, name in ipairs(names) do
            local fn = gt[name]
            if type(fn) == "function" then
              originals[name] = fn
              gt[name] = function(...)
                local function ran(...)
                  record[name] = true
                  return ...
                end
                return ran(fn(...))
              end
            end
          end
        end
        local function finish(ok, ...)
          for name, fn in pairs(originals) do gt[name] = fn end
          if not ok then error((...), 0) end
          record.returned = true
          if takeover and record == g.c3a.trafficStart then
            local c = g.c3a
            record.roundId = c.registeredCar
            if c.lobbyCar then record.pickupAfter = try(exists, c.lobbyCar) end
            if record.roundId then record.roundAfter = try(exists, record.roundId) end
          end
          return ...
        end
        return finish(pcall(original, ...))
      end
      local function before(c)
        local record = {at = ctx.t, seat = try(seatedId)}
        if c.car ~= nil then record.existed = try(exists, c.car) end
        try(currentRegistration, ctx, c)
        return record
      end
      module.start = function(...)
        local c = g.c3a
        if g.activeKey ~= "c3a" or c.registrationClosed or (c.trafficStart and c.trafficStart.spawnTraffic) then return originalStart(...) end
        c.trafficStart = before(c)
        return observed(c.trafficStart, {"deleteVehicles", "spawnTraffic"}, originalStart, ...)
      end
      module.stop = function(...)
        local c = g.c3a
        if g.activeKey ~= "c3a" or not c.trafficStart or c.trafficStop or
          (c.registrationClosed and c.registrationClosed ~= ctx.t) then return originalStop(...) end
        c.trafficStop = before(c)
        return observed(c.trafficStop, {"deleteVehicles"}, originalStop, ...)
      end
      addRestore(g, "traffic start", function() module.start = originalStart end)
      addRestore(g, "traffic stop", function() module.stop = originalStop end)
    end)

    settingsStep("check 3a / traffic settings", "Saving the traffic setting for the practice and waiting up to 30 seconds for confirmation.", function()
      return {trafficPerPlayer = 3}
    end)

    poll("first", "check 3a / switch into a traffic car", 120, "Turn on lobby traffic switching in the game settings yourself. The suite then spawns three lobby traffic cars and uses the vehicle switch input. It waits up to two minutes.", function(ctx)
      local g = gap(ctx)
      local id = seatedId()
      local gt = gameplay_traffic
      local switching = settings.getValue("trafficEnableSwitching") == true
      local c = g.c3a
      if c.guestMissing then return true end
      if switching and not c.spawnAttempted then
        local previousEnd = g.c1.endAt or g.c1.registrationClosed
        if previousEnd and ctx.t - previousEnd < LATE_TRAFFIC_CLEANUP_SECONDS then return end
        c.spawnAttempted = true
        local ok, result = false, "gameplay_traffic.spawnTraffic is unavailable"
        if type(gt) == "table" and type(gt.spawnTraffic) == "function" then
          c.spawned = {}
          c.trafficTag = "cnr_110_gaps:" .. tostring(c.spawned)
          local group = {}
          for i = 1, 3 do group[i] = {model = "pickup", spawnMeta = c.trafficTag} end
          addRestore(g, "lobby traffic", function()
            recordLobbyTraffic(c)
            local seated = seatedId()
            for vid in pairs(c.spawned) do
              local vehicle = be:getObjectByID(vid)
              if vid ~= seated and vehicle and vehicle:getDynDataFieldbyName("spawnMeta", 0) == c.trafficTag then
                local deleted, err = pcall(vehicle.delete, vehicle)
                if not deleted then ctx.fail("cleanup lobby traffic", tostring(err)) end
              end
            end
          end)
          ok, result = pcall(gt.spawnTraffic, #group, group)
        end
        if not ok then
          c.spawnFailed = true
          ctx.note("check 3a inconclusive: the suite could not spawn lobby traffic: " .. tostring(result))
        else
          ctx.note("check 3a: lobby traffic spawn requested (group " .. tostring(result) .. ")")
        end
      end
      if c.spawnFailed or not c.spawned then return end
      local pool = c.aiPool
      local data = type(gt) == "table" and type(gt.getTrafficData) == "function" and gt.getTrafficData() or nil
      recordLobbyTraffic(c, takeover, id, data)
      local entry = type(data) == "table" and data[id]
      local registered = type(entry) == "table" and type(entry.isAi) == "boolean"
      local seat = id and be:getObjectByID(id)
      if switching and id ~= c.startSeat and seat and (pool[id] or registered) and
          seat:getDynDataFieldbyName("spawnMeta", 0) == c.trafficTag and isOwn(id) == true then
        c.lobbyCar = id
        if takeover then c.afterTakeover = takeover.pickup(id, try(isOwn, id), entry, seat) end
        ctx.note("check 3a precondition met: switched from car " .. tostring(c.startSeat) .. " into suite traffic car " .. id ..
          " with trafficEnableSwitching on")
        return true
      end
      if type(data) == "table" then
        for vid, vehicle in pairs(data) do
          if vid ~= id and c.spawned[vid] and type(vehicle) == "table" and vehicle.isAi == true then
            pool[vid] = true
          end
        end
      end
      if switching and (g.nextSwitch == nil or ctx.t >= g.nextSwitch) then
        g.nextSwitch = ctx.t + SWITCH_EVERY
        local ok, err = press(ctx, switchStep)
        if not ok and err ~= g.switchError then
          g.switchError = err
          ctx.note("check 3a: the vehicle switch input failed: " .. err)
        end
      end
    end, function(ctx)
      local g = gap(ctx)
      g.c3a.startSeat, g.c3a.aiPool = seatedId(), {}
      if g.switchSaved == nil then
        local saved = settings.getValue("trafficEnableSwitching")
        g.switchSaved = {value = saved}
        addRestore(g, "trafficEnableSwitching reminder", function()
          if settings.getValue("trafficEnableSwitching") ~= saved then
            ctx.note("trafficEnableSwitching is now " .. tostring(settings.getValue("trafficEnableSwitching")) .. " (it was " ..
              tostring(saved) .. " before check 3a); change it back in the game settings if you want, the suite never writes your settings")
          end
        end)
      end
      g.nextSwitch = nil
      say(ctx, "Turn on traffic switching in the game settings. The suite then spawns lobby traffic and switches into a traffic car.")
    end, function(ctx)
      ctx.note("check 3a inconclusive: no lobby traffic car was entered with traffic switching on within two minutes")
    end)

    local function lobbyCar(g) return g.c3a.lobbyCar ~= nil end
    local function registration(ctx, g)
      if phase(ctx) ~= "idle" then currentRegistration(ctx, g.c3a) end
    end
    practiceStep("check 3a / practice with traffic", "Starting a cop practice with traffic and waiting up to 90 seconds for preparation.", "cop", "c3a", lobbyCar, registration)
    goStep("check 3a / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c3a", 3, nil, registration)
    endStep("check 3a", "Ending the round and noting whether the round car survived traffic start.", "c3a", nil, registration)

    poll("first", "check 3a / observe", 15, "Checking that the round car still exists two seconds after traffic stopped.", function(ctx)
      local c = gap(ctx).c3a
      local stop = c.trafficStop
      local aliveAfter
      local pickupAfterStop
      if type(stop) == "table" and type(stop.at) == "number" then
        local cleaned = stop.returned and stop.deleteVehicles
        if c.registeredCar ~= nil or (takeover and cleaned) then
          if ctx.t - stop.at < AFTER_SECONDS then return end
          if c.registeredCar then aliveAfter = try(exists, c.registeredCar) end
          if takeover and cleaned and c.lobbyCar then pickupAfterStop = try(exists, c.lobbyCar) end
        end
      end
      if takeover then
        if not (stop and stop.returned and stop.deleteVehicles) then aliveAfter = nil end
        local kind, detail = verdict3a(c, aliveAfter)
        takeover.report(ctx, c, pickupAfterStop, aliveAfter, kind, detail)
        return true
      end
      if c.lobbyCar and c.registeredCar and not c.registeredOther then
        ctx.note("check 3a: the round car " .. c.registeredCar .. " reused the lobby traffic car: " ..
          (c.registeredCar == c.lobbyCar and "yes" or "no"))
      end
      report(ctx, "check 3a round car survives traffic", "check 3a", verdict3a(c, aliveAfter))
      return true
    end)
  end

  if not takeover then
    act(nil, "setup / client", "Reading which client this is and installing the reply hook for vehicle queries.", function(ctx)
      local g = gap(ctx)
      ctx.note("gap suite running on the " .. role(ctx) .. " client")
      local original = rawget(_G, "cnr110Reply")
      _G.cnr110Reply = function(id, key, value)
        local r = {id = id, value = value, at = ctx.t}
        if key == "base" or key == "press" then
          r.unusable = vehicleId(g.c1.registeredKey) ~= id
        elseif key == "c4patch" then
          r.seat, r.own = try(seatedId), try(isOwn, id)
        end
        g.reads[key] = r
      end
      addRestore(g, "reply hook", function() _G.cnr110Reply = original end)
    end)
  end

  local guestPanelAt, worldReadyAt, nextPanelOpen
  poll("second", "setup / second client in game", 180, "Waiting for this client to load the world and receive the Cops and Robbers panel state.", function(ctx)
    if worldReadyState ~= 2 then
      worldReadyAt = nil
      return
    end
    worldReadyAt = worldReadyAt or ctx.t
    if not guestPanelAt and (not nextPanelOpen or ctx.t >= nextPanelOpen) then
      nextPanelOpen = ctx.t + 5
      gap(ctx).panelOpen = true
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    end
    if phase(ctx) ~= nil and ctx.t - worldReadyAt >= 3 and (seatedId() or guestPanelAt and ctx.t - guestPanelAt >= 3) then
      signal(ctx, "in-game")
      return true
    end
  end, function(ctx)
    guestPanelAt, worldReadyAt, nextPanelOpen = nil, nil, nil
    ctx.listen("cnr_panelState", function(data)
      ctx.state.panel = data
      if phase(ctx) ~= nil and not guestPanelAt then guestPanelAt = ctx.t end
    end)
  end, function(ctx)
    ctx.note("The second client did not confirm it was in game within 180 seconds")
  end)

  poll("first", "setup / panel", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.", function(ctx)
    local s = ctx.state
    if not s.panel then return end
    if s.panel.phase ~= "idle" then
      ctx.fail("preflight", "stop the round first (phase " .. tostring(s.panel.phase) .. ")")
      return "abort"
    end
    gap(ctx).saved = s.panel.settings
    if not takeover then ctx.pass("preflight", "idle, host settings read") end
    return true
  end, function(ctx)
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    local s, g = ctx.state, gap(ctx)
    s.replies = {}
    ctx.listen("cnr_panelState", function(data) s.panel = data end)
    ctx.listen("cnr_panelReply", function(data) if data.id then s.replies[data.id] = data end end)
    g.panelOpen = true
    cnr_lib.send(ctx, "cnr_panel", {action = "open"})
  end)

  settingsStep("setup / settings", "Saving host settings for the gap checks and waiting up to 30 seconds for confirmation.", function(saved)
    return {catchHoldSeconds = 3600, runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0,
      carMode = saved.carMode == "evolving" and "random" or nil}
  end)

  if takeover then
    poll("first", "setup / wait for second client", 185, "Waiting for the guest to confirm it has joined before starting the takeover.", function(ctx)
      return ctx.signaled("second", "in-game")
    end, nil, function(ctx)
      gap(ctx).c3a.guestMissing = true
    end)
    addCheck3a()
    steps.cleanup = function(ctx)
      local c = gap(ctx).c3a
      if role(ctx) == "first" and not c.reported then
        takeover.report(ctx, c, nil, nil, "inconclusive", "the observation step did not finish")
      end
      cleanup(ctx)
    end
    return steps
  end

  local function recordRemovals(ctx, g)
    local traffic = gameplay_traffic
    local originalRemove = traffic and traffic.removeTraffic
    local module = service("traffic", "copsAndRobbers/traffic")
    local originalOwn = module.removeOwn
    local current
    g.removeCalls, g.cleanups = {}, {}
    if type(originalRemove) == "function" then
      traffic.removeTraffic = function(id, ...)
        local call = {id = id, own = try(isOwn, id), at = ctx.t}
        g.removeCalls[#g.removeCalls + 1] = call
        if current then current.calls[#current.calls + 1] = call end
        local function ran(...)
          call.done = true
          return ...
        end
        return ran(originalRemove(id, ...))
      end
      addRestore(g, "removeTraffic", function() traffic.removeTraffic = originalRemove end)
    end
    module.removeOwn = function(...)
      local record = {at = ctx.t, calls = {}, removeAvailable = type(originalRemove) == "function"}
      local seat = try(sample, ctx)
      if type(seat) == "table" then record.seat, record.parked = seat, seat.parked end
      record.own = try(ownCount)
      g.cleanups[#g.cleanups + 1] = record
      try(pairCleanup, g, ctx)
      local previous = current
      current = record
      local function finish(ok, ...)
        current = previous
        if not ok then error((...), 0) end
        record.returned = true
        return ...
      end
      return finish(pcall(originalOwn, ...))
    end
    addRestore(g, "removeOwn", function() module.removeOwn = originalOwn end)
  end

  local function watchRound(ctx, g)
    local w = {events = {}}
    g.watch = w
    w.start = sample(ctx)
    local seq = 0
    local function listen(event, fn)
      ctx.listen(event, function(data)
        if w.endSeq or w.timedOut then return end
        seq = seq + 1
        fn(data, seq)
      end)
    end
    listen("cnr_spectate", function(data, order)
      if type(data) ~= "table" then data = {} end
      w.events[#w.events + 1] = {seq = order, at = ctx.t, phase = data.phase, runnerId = data.runnerId}
      w.cur = nil
      if data.runnerId ~= nil then w.runnerId = data.runnerId end
      pairCleanup(g, ctx)
    end)
    listen("cnr_roundCars", function(data)
      if not w.runnerId then return end
      local key = publishedKey(data, tostring(w.runnerId))
      if key ~= (w.cur and w.cur.key) then w.cur = nil end
      w.registrationSeen, w.runnerKey = true, key
    end)
    listen("cnr_runnerGo", function(_, order)
      if #w.events > 0 then w.goSeq = order end
    end)
    listen("cnr_roundEnd", function(data, order)
      w.endSeq, w.endAt, w.beforeEnd = order, ctx.t, w.cur
      w.endReason = type(data) == "table" and data.reason or nil
    end)
  end

  local function steer(ctx, w, seat)
    local target
    if not w.seatedRunner then
      if #w.events >= 1 then target = "seated-runner-car" end
    elseif not w.seatedNew and #w.events > w.seatedEvents and w.events[#w.events].phase == "prep" then
      target = "seated-new-car"
    elseif w.seatedNew then
      target = "follow"
    end
    if not target then return end
    local current = not w.registrationSeen or seat.key == w.runnerKey
    local inCar = inRunnerCar(seat, w.runnerId) and current
    if inCar and target == "follow" then return end
    local settled = target ~= "seated-new-car" or ctx.t - w.events[#w.events].at >= REPLACE_SETTLE
    if inCar and not settled then return end
    if inCar then
      if target == "seated-runner-car" then
        w.seatedRunner, w.seatedEvents = true, #w.events
      else
        w.seatedNew = true
      end
      ctx.note("seated in the runner's current round car " .. tostring(seat.id) .. " (" .. target .. ")")
      signal(ctx, target)
      return
    end
    if w.nextSwitch and ctx.t < w.nextSwitch then return end
    w.nextSwitch = ctx.t + SWITCH_EVERY
    local ok, err = press(ctx, switchStep)
    if not ok and err ~= w.switchError then
      w.switchError = err
      ctx.note("the vehicle switch input failed: " .. err)
    end
  end

  local function startNormal(name, label)
    poll("first", name, 120, "Waiting for the second client to load, then starting a normal round with you as the runner. The suite waits up to two minutes for preparation.", function(ctx)
      local g = gap(ctx)
      if not g.roundSent then
        if phase(ctx) ~= "idle" or not (ctx.signaled and ctx.signaled("second", "in-game")) then return end
        g.round = true
        g.roundSent = true
        command(ctx, "start " .. MPConfig.getNickname())
        return
      end
      local p = phase(ctx)
      if p == "prep" or p == "ready" then
        g.normalRound = true
        g.normalFrom = seatedId()
        ctx.pass("normal round start", "phase " .. p)
        return true
      end
    end, function(ctx) gap(ctx).roundSent = false end, function(ctx)
      local g = gap(ctx)
      g.normal.unplaced = true
      if ctx.signaled and ctx.signaled("second", "in-game") then
        ctx.note(label .. " inconclusive: the normal round did not reach preparation")
      else
        ctx.note(label .. " inconclusive: the second client's in-game signal did not arrive within two minutes")
      end
    end)
  end

  if release then
    local function tagRound()
      settingsStep("release / tag settings", "Setting a short sight range so the cop starts out of sight of the runner.", function()
        return {sightMaxMeters = 1, trafficPerPlayer = 0}
      end)
      for _, side in ipairs({"first", "second"}) do
        act(side, "release / listen for tags on " .. side, "Listening for runner visibility and round end before the name tag round.", function(ctx)
          local g = gap(ctx)
          g.tags = {}
          ctx.listen("cnr_roundSetup", function(data)
            if not g.tags.ended then g.tags.runner = data.runnerId or data.runner end
          end)
          ctx.listen("cnr_runnerShown", function(data)
            if not g.tags.ended then g.tags.runnerHidden = data.shown == false end
          end)
          ctx.listen("cnr_roundEnd", function() g.tags.ended = true end)
        end)
      end
      startNormal("release / start name tag round", "check 4")
      goStep("release / go for tags", "Starting the name tag round while both clients are still participants.", "normal", 0)
      local function tagCheck(side, hidden, prompt, cleared, isRunner)
        poll(side, hidden, 32, "Waiting up to 30 seconds for the other participant's tag to be hidden.", function(ctx)
          local g = gap(ctx)
          local traffic = arcade.traffic
          local owners = try(traffic.roundCarOwners)
          local vehicles = try(MPVehicleGE and MPVehicleGE.getVehicles)
          local localPid = myPid()
          local ready = isRunner and phase(ctx) == "running" or not isRunner and g.tags.runnerHidden
          if ready and not g.tags.ended and type(owners) == "table" and type(vehicles) == "table" and localPid ~= nil then
            local keys, allHidden = {}, true
            for pid, key in pairs(owners) do
              if tostring(pid) ~= tostring(localPid) and (isRunner or tostring(pid) == tostring(g.tags.runner)) then
                local entry = vehicles[key]
                if type(entry) == "table" then
                  keys[key] = true
                  if entry.hideNametag ~= true then allHidden = false end
                end
              end
            end
            if next(keys) then
              g.tags.keys = keys
              if allHidden then g.tags.hidden = true ctx.pass(hidden) return true end
            end
          end
          if ctx.elapsed() >= 30 or g.tags.ended then
            if g.tags.keys and not g.tags.ended then ctx.fail(hidden, "registered round vehicle still has a visible tag")
            else ctx.skip(hidden, "the round vehicle or hidden-runner precondition was unavailable") end
            return true
          end
        end)
        local question = helpers.ask(prompt, isRunner and "Is the cop's minimap mark hidden?" or "Is the runner's minimap mark hidden?", 300)
        local askPoll = question.poll
        question.poll = function(ctx)
          if not gap(ctx).tags.hidden or gap(ctx).tags.ended then
            ctx.skip(prompt, "the name tag precondition was unavailable")
            return true
          end
          if askPoll then return askPoll(ctx) end
          return ctx.answer ~= nil
        end
        add(side, question, "Check the minimap on this client while the name tag is hidden and answer within five minutes.")
        act(side, "release / tag inspection done on " .. side, "Signalling that this client finished the name tag inspection.", function(ctx)
          signal(ctx, "inspected-tags")
        end)
        if isRunner then
          poll("first", "release / wait for cop inspection", 340, "Giving the cop up to five minutes to inspect the minimap before ending the round.", function(ctx)
            return ctx.signaled("second", "inspected-tags") or gap(ctx).tags.ended
          end)
          endStep("release tags", "Ending the name tag round before starting the late joiner round.", "normal")
        end
        poll(side, cleared, 42, "Waiting for round end, then checking that the previously hidden tags and minimap filtering have cleared.", function(ctx)
          local tags = gap(ctx).tags
          if tags.ended then
            local vehicles = try(MPVehicleGE and MPVehicleGE.getVehicles)
            if type(vehicles) == "table" and tags.hidden then
              local checked = false
              for key in pairs(tags.keys) do
                local entry = vehicles[key]
                if entry then
                  checked = true
                  if entry.hideNametag then
                    if ctx.elapsed() >= 40 then ctx.fail(cleared, "the prior round car's tag stayed hidden") return true end
                    return
                  end
                end
              end
              if checked then
                local mapCleared = minimapCleared()
                if mapCleared == true then ctx.pass(cleared) return true end
                if ctx.elapsed() >= 40 then
                  if mapCleared == false then ctx.fail(cleared, "the minimap still filters vehicles")
                  else ctx.skip(cleared, "the minimap filter state was unavailable") end
                  return true
                end
              end
            end
          end
          if ctx.elapsed() >= 40 then ctx.skip(cleared, "no previously hidden round car was readable after round end") return true end
        end)
      end
      tagCheck("first", "release / cop tags hidden", "release / cop minimap marks hidden", "release / cop tags cleared", true)
      tagCheck("second", "release / runner tag hidden", "release / runner minimap mark hidden", "release / runner tag cleared", false)
      act("second", "release / tag round cleared", "Signalling that the cop finished checking tag cleanup.", function(ctx)
        signal(ctx, "tag-round-cleared")
      end)
      poll("first", "release / wait for tag cleanup", 50, "Waiting for the cop to finish reading the tags after round end.", function(ctx)
        return ctx.signaled("second", "tag-round-cleared")
      end)
      act("first", "release / reset round evidence", "Preparing a fresh normal round for the late joiner.", function(ctx)
        local g = gap(ctx)
        g.normal, g.normalRound = {}, nil
      end)
    end
    tagRound()
  end

  startNormal("round / start", "check 2 and 3b")

  local rejoin = helpers.request("round / rejoin the second client", "rejoin", "second",
    {resumeAt = "check 2 / install the watch"}, REJOIN_SECONDS)
  local rejoinEnter, rejoinPoll = rejoin.enter, rejoin.poll
  rejoin.enter = function(ctx)
    if not gap(ctx).normalRound then
      signal(ctx, "no-normal-round")
      return
    end
    return rejoinEnter(ctx)
  end
  rejoin.poll = function(ctx)
    local g = gap(ctx)
    if not g.normalRound then return true end
    if rejoinPoll(ctx) then
      g.normal.rejoined = true
      return true
    end
  end
  add("first", rejoin, "Asking the conductor to restart the second client and rejoin it while the round is in preparation, so it joins as a late joiner; up to eight minutes.")

  poll("second", "check 2 / wait for the rejoin", REJOIN_WAIT_SECONDS, "Waiting for the conductor to restart this client as a late joiner; nothing to do.", function(ctx)
    if ctx.signaled and ctx.signaled("first", "no-normal-round") then
      gap(ctx).noRejoin = true
      ctx.note("check 2 and 3b inconclusive: the normal round did not reach preparation, so this client was not rejoined")
      return true
    end
  end, nil, function(ctx)
    gap(ctx).noRejoin = true
    ctx.note("check 2 and 3b inconclusive: this client was not restarted within " .. REJOIN_WAIT_SECONDS / 60 .. " minutes")
  end)

  act("second", "check 2 / install the watch", "On the rejoin, before the spectator entry: recording each cleanup that traffic.removeOwn runs (the seat, the own cars and every gameplay_traffic.removeTraffic target it makes) and listening to the round's events.", function(ctx)
    local g = gap(ctx)
    if g.noRejoin then return end
    recordRemovals(ctx, g)
    watchRound(ctx, g)
  end)

  poll("second", "check 2 / watch the round", 900, "Cycling to the runner's car as a late joiner with the vehicle switch input, again after the runner's New car, and following the runner's current car until the round ends. This client samples its seat every frame.", function(ctx)
    local g = gap(ctx)
    local w = g.watch
    if g.noRejoin or type(w.events) ~= "table" then return true end
    local seat = sample(ctx)
    if not w.endSeq then
      w.cur = seat
      if w.registrationSeen and seat.key ~= w.runnerKey then w.cur = nil end
      steer(ctx, w, seat)
    end
    for _, call in ipairs(g.removeCalls) do
      if call.own ~= true and call.exists2 == nil and ctx.t - call.at >= AFTER_SECONDS then
        call.exists2 = exists(call.id)
      end
    end
    if w.endAt and not w.after and ctx.t > w.endAt then w.after = seat end
    if not w.after then return end
    for _, call in ipairs(g.removeCalls) do
      if call.own ~= true and call.exists2 == nil then return end
    end
    return true
  end, nil, function(ctx)
    gap(ctx).watch.timedOut = true
    ctx.note("the 15-minute watch ended before all round observations arrived")
  end)

  local function seatWait(name, signalName, description, ready, done, missing)
    local step = helpers.waitFor(name, "second", signalName, SEAT_SECONDS)
    local inner = step.poll
    step.poll = function(ctx)
      local g = gap(ctx)
      if not ready(g) then return true end
      if inner(ctx) then
        done(g)
        return true
      end
    end
    step.onTimeout = function(ctx)
      ctx.note("check 2 and 3b: " .. missing .. " within " .. SEAT_SECONDS / 60 .. " minutes; GO is not sent and the round is stopped")
    end
    add("first", step, description)
  end

  seatWait("round / second client in your car", "seated-runner-car",
    "Waiting up to five minutes for the second client to sit in your round car as a late joiner.",
    function(g) return g.normal.rejoined end, function(g) g.normal.seated = true end,
    "the second client did not report sitting in your round car")

  poll("first", "round / new car", NEW_CAR_SECONDS, "Pressing New car while the second client sits in your round car, and waiting up to a minute for the new car.", function(ctx)
    local g = gap(ctx)
    local n = g.normal
    if not n.seated then return true end
    local p, panel = phase(ctx), ctx.state.panel
    if not n.rerollSent then
      if p ~= "prep" or not (panel.can and panel.can.reroll) then return end
      n.rerollFrom = seatedId()
      command(ctx, "reroll")
      n.rerollSent = true
      return
    end
    local id = seatedId()
    if p == "prep" and id and n.setupAt and ctx.t - n.setupAt >= REPLACE_SETTLE then
      n.rerolled = true
      ctx.note("New car placed: round setup received after New car; seated " .. tostring(n.rerollFrom) .. " before, " .. tostring(id) .. " now")
      return true
    end
  end, function(ctx)
    local n = gap(ctx).normal
    n.rerollSent, n.setupAt = false, nil
    ctx.listen("cnr_roundSetup", function()
      if n.rerollSent and not n.rerolled then n.setupAt = ctx.t end
    end)
  end, function(ctx)
    ctx.note("check 2 and 3b: the new car was not placed within a minute; GO is not sent and the round is stopped")
  end)

  seatWait("round / second client in your new car", "seated-new-car",
    "Waiting up to five minutes for the second client to finish the re-pick and sit in your new car.",
    function(g) return g.normal.rerolled end, function(g) g.normal.confirmed = true end,
    "the second client did not report sitting in your new car")

  goStep("round / go", "The suite presses GO once the second client sits in your new car; nothing to do.", "normal", 0, function(ctx, g)
    if g.normal.confirmed == true then return true end
    ctx.note("check 2 and 3b: GO was not sent, because the second client's re-pick was not confirmed; the round is stopped")
    return false
  end)
  poll("first", "round / hold", HOLD_SECONDS + 10, "Holding the round for a few seconds so the second client samples its seat before the end.", function(ctx)
    if not gap(ctx).normal.ran then return true end
    return ctx.elapsed() >= HOLD_SECONDS
  end)
  endStep("round", "Ending the round and waiting up to 40 seconds for the server to return to idle.", "normal")

  act("second", "check 2 / observe", "Checking where the late joiner sits after the round.", function(ctx)
    local w = gap(ctx).watch
    if type(w.events) ~= "table" then return ctx.note("check 2 inconclusive: this client never watched the round") end
    report(ctx, release and "check 12 gap 2 seat after the round" or "check 2 seat after the round", "check 2", verdict2(w))
  end)

  act("second", "check 3b / observe", "Checking whether removeTraffic was called on another player's car in any confirmed re-pick.", function(ctx)
    local w = gap(ctx).watch
    if type(w.events) ~= "table" then return ctx.note("check 3b inconclusive: this client never watched the round") end
    report(ctx, release and "check 12 gap 3b removeTraffic targets" or "check 3b removeTraffic targets", "check 3b", verdict3b(w, release))
  end)

  if release then
    local question = helpers.ask("release / late spectator cycling and return",
      "On the late-joining client, did vehicle cycling take you to the runner and did the game return your seat or free camera after the round?", 300)
    local askPoll = question.poll
    question.poll = function(ctx)
      local w = gap(ctx).watch
      if not (w.seatedRunner and w.after) then
        ctx.skip(question.name, "the client did not establish the spectator setup and round end")
        return true
      end
      if askPoll then return askPoll(ctx) end
      return ctx.answer ~= nil
    end
    add("second", question, "Confirm what the second client showed during cycling and after round end.")
    return steps
  end

  practiceStep("check 1 / practice as runner", "Starting a runner practice and waiting up to 90 seconds for your placed round car.", "runner", "c1")
  goStep("check 1 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c1", 0)

  poll("first", "check 1 / baseline", BASELINE_SECONDS, "Reading the light-bar signal on your placed car before asking you to press anything; it must be 0.", function(ctx)
    local c = gap(ctx).c1
    if not c.car or not c.ran then return true end
    noteRegistration(c, c.registeredKey)
    if c.registeredCar ~= c.car or c.registeredOther then return end
    local r = reading(ctx, "base", c.car)
    local signal = valueOf(r, "number")
    if signal ~= nil then
      if signal == 0 then
        c.baseline = 0
      else
        c.unmet = "the signal already read " .. tostring(signal) .. " on car " .. c.car .. " before the key was pressed"
      end
      return true
    end
    if r and not r.unusable then c.noValue = true end
    if c.nextAt == nil or ctx.t >= c.nextAt then
      c.nextAt = ctx.t + 0.5
      request(ctx, c.car, "base", "signal")
    end
  end, function(ctx)
    gap(ctx).c1.nextAt = nil
  end, function(ctx)
    local c = gap(ctx).c1
    c.unmet = "no baseline light-bar reading arrived from car " .. tostring(c.car) ..
      (c.noValue and " (the car reported no light-bar value)" or "")
  end)

  poll("first", "check 1 / press the light-bar key", PRESS_SECONDS, "Pressing your light-bar key once with the game's own input and reading the signal for five seconds.", function(ctx)
    local c = gap(ctx).c1
    if c.baseline ~= 0 then return true end
    if c.pressError then
      c.unmet = LIGHT_BAR_UNMET .. "; the light-bar input failed: " .. c.pressError
      return true
    end
    local r = reading(ctx, "press", c.car)
    local signal = valueOf(r, "number")
    if signal ~= nil and type(r.at) == "number" and r.at - c.pressAt < PRESS_SECONDS then
      c.lastSignal = signal
      if signal > 0 then
        c.met, c.pressSignal = true, signal
        ctx.note("check 1 precondition met: signal " .. tostring(signal) .. " on car " .. c.car .. " after a baseline of 0")
        return true
      end
    end
    if c.nextAt == nil or ctx.t >= c.nextAt then
      c.nextAt = ctx.t + 0.5
      request(ctx, c.car, "press", "signal")
    end
  end, function(ctx)
    local c = gap(ctx).c1
    c.nextAt, c.pressAt = nil, ctx.t
    if c.baseline == 0 then
      local ok, err = press(ctx, lightBarStep)
      if not ok then c.pressError = err end
    end
  end, function(ctx)
    local c = gap(ctx).c1
    c.unmet = LIGHT_BAR_UNMET .. (c.lastSignal and "; last signal " .. tostring(c.lastSignal) or "")
  end)

  local function sampleLate(ctx, g)
    local c = g.c1
    if not c.endAt or not c.car or not c.met or c.askedLate then return end
    local age = ctx.t - c.endAt
    if age < AFTER_SECONDS then return end
    c.askedLate = true
    if age <= AFTER_SECONDS + READING_TOLERANCE then request(ctx, c.car, "c1late", "signal") end
  end
  endStep("check 1", "Ending the round and reading the light-bar signal on the same car when the round-end event arrives.", "c1", function(ctx, c)
    if c.car ~= nil and c.met == true and vehicleId(c.registeredKey) == c.car then
      request(ctx, c.car, "c1event", "signal")
    end
  end, sampleLate)

  poll("first", "check 1 / observe", 20, "Checking the light-bar reading from two seconds after the round ended.", function(ctx)
    local g = gap(ctx)
    local c = g.c1
    sampleLate(ctx, g)
    local late = reading(ctx, "c1late", c.car)
    if c.car and c.met and c.endAt and not late and ctx.t - c.endAt <= AFTER_SECONDS + READING_TOLERANCE then return end
    report(ctx, "check 1 light bar after the round", "check 1", verdict1(c,
      reading(ctx, "c1event", c.car), late))
    return true
  end)

  addCheck3a()

  practiceStep("check 4 / practice as cop", "Starting a cop practice and waiting up to 90 seconds for preparation.", "cop", "c4")
  goStep("check 4 / go", "The suite presses GO itself as soon as the round allows it; nothing to do.", "c4", 0)

  poll("first", "check 4 / patch reading", PATCH_SECONDS, "Waiting for the recovery patch on your car to show up, up to 25 seconds. Do not switch cars yet.", function(ctx)
    local g = gap(ctx)
    local c = g.c4
    if not g.round or not c.ran then return true end
    c.first = c.first or c.car
    local patch = reading(ctx, "c4patch", c.first)
    if valueOf(patch, "boolean") == true then
      if patch.seat ~= c.first then
        c.unmet = "the first car was not seated when its patch reading arrived"
        return true
      end
      local own = patch.own
      if own ~= true then
        c.unmet = own == false and "car " .. tostring(c.first) .. " is not an own car" or
          "whether car " .. tostring(c.first) .. " is an own car could not be read"
        return true
      end
      c.patchSeen = true
      ctx.note("check 4 precondition met: cnrOrig set on own car " .. c.first .. " before any seat change")
      return true
    end
    if c.first and seatedId() == c.first and (c.nextAt == nil or ctx.t >= c.nextAt) then
      c.nextAt = ctx.t + 1
      request(ctx, c.first, "c4patch", "orig")
    end
  end, function(ctx) gap(ctx).c4.nextAt = nil end, function(ctx)
    gap(ctx).c4.unmet = "no cnrOrig reading was taken on the first car before the seat change"
  end)

  poll("first", "check 4 / switch cars", 90, "Switching to another car with the game's vehicle switch input, pressed every two seconds for up to 90 seconds; the round's locks apply as for a player.", function(ctx)
    local c = gap(ctx).c4
    if not c.patchSeen then return true end
    local id = seatedId()
    if id and id ~= c.first and exists(c.first) then
      c.switched, c.second = true, id
      ctx.note("check 4 precondition met: seat changed " .. c.first .. " -> " .. id)
      return true
    end
    if c.nextSwitch == nil or ctx.t >= c.nextSwitch then
      c.nextSwitch = ctx.t + SWITCH_EVERY
      local ok, err = press(ctx, switchStep)
      if not ok then c.switchError = err end
    end
  end, function(ctx)
    gap(ctx).c4.nextSwitch = nil
  end, function(ctx)
    local c = gap(ctx).c4
    c.unmet = "the seat never changed away from car " .. tostring(c.first) ..
      (c.switchError and " (the vehicle switch input failed: " .. c.switchError .. ")" or " (the locks may block the switch)")
  end)

  endStep("check 4", "Ending the round and reading the light-bar signal on the first car when the round-end event arrives.", "c4", function(ctx, c)
    if c.first ~= nil and c.switched == true then request(ctx, c.first, "c4event", "signal") end
  end)

  poll("first", "check 4 / observe", 15, "Reading the recovery patch and the light-bar signal on the first car after the round.", function(ctx)
    local c = gap(ctx).c4
    local reasons = check4Reasons(c)
    if #reasons > 0 then
      ctx.note("check 4 inconclusive: " .. table.concat(reasons, "; "))
      return true
    end
    if not c.asked then
      c.asked = true
      request(ctx, c.first, "c4orig", "orig")
      request(ctx, c.first, "c4light", "signal")
    end
    local orig, light = reading(ctx, "c4orig", c.first), reading(ctx, "c4light", c.first)
    if not (orig and light) then return end
    local detail = "precondition: cnrOrig set on own car " .. tostring(c.first) .. " before the seat change to " .. tostring(c.second) ..
      ", seated in car " .. tostring(c.endSeat) .. " at the cnr_roundEnd event, before the panel went idle; observation: "
    local patched = valueOf(orig, "boolean")
    if patched == nil then
      ctx.note("check 4 recovery patch inconclusive: the first car " .. tostring(c.first) ..
        " is gone, answered for another car or gave no cnrOrig value after the round")
    else
      ctx.check("check 4 recovery patch after the round", patched == false, detail .. "cnrOrig ~= nil is " .. tostring(patched))
    end
    local kind, seen = lightVerdict4(valueOf(reading(ctx, "c4event", c.first), "number"), valueOf(light, "number"))
    report(ctx, "check 4 light bar after the round", "check 4 light bar", kind, kind == "inconclusive" and seen or detail .. seen)
    return true
  end, nil, function(ctx)
    ctx.note("check 4 inconclusive: no reply from the first car after round end")
  end)

  return steps
end
