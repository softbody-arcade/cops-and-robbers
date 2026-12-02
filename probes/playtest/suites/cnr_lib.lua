local function flashes(on)
  copsAndRobbers.ui({action = "setting", key = "lightning", value = on})
end

local function sitOut(on)
  copsAndRobbers.ui({action = "sitOut", on = on})
end

local function originalSitOut(panel)
  local nickname = MPConfig and MPConfig.getNickname and MPConfig.getNickname()
  if type(nickname) ~= "string" or nickname == "" or type(panel.players) ~= "table" then return end
  local original
  for _, player in ipairs(panel.players) do
    if player.name == nickname then
      if original ~= nil then return end
      original = player.sitOut == true
    end
  end
  return original
end

local function originals(ctx)
  local values, rows = {}, {}
  for key in pairs(ctx.state.changed) do
    values[key] = ctx.state.saved[key]
    rows[#rows + 1] = key .. "=" .. tostring(values[key])
  end
  table.sort(rows)
  return values, table.concat(rows, ", ")
end

local function unfreezeAI(ctx)
  local frozen = ctx.state.frozenAI
  if not frozen then return end
  local runners, cops = false, false
  for id, role in pairs(frozen) do
    local obj = be:getObjectByID(id)
    if obj then
      obj:queueLuaCommand("controller.setFreeze(0)")
      if role == "runner" then runners = true elseif role == "cop" then cops = true end
    end
  end
  if runners or cops then
    local ai = require("copsAndRobbers/ai")
    if runners then ai.releaseRunner() end
    if cops then
      local player = be:getPlayerVehicle(0)
      ai.releaseCops(player and player:getID() or nil)
    end
  end
  ctx.state.frozenAI, ctx.state.freezeEntries, ctx.state.nextFreezeAt = nil, nil, nil
end

local function freezeAI(ctx, entries)
  local frozen = ctx.state.frozenAI or {}
  ctx.state.frozenAI = frozen
  ctx.state.freezeEntries = ctx.state.freezeEntries or {}
  local ai = require("copsAndRobbers/ai")
  for _, entry in ipairs(entries) do
    if entry.role == "runner" or entry.role == "cop" then
      local id = entry.obj:getID()
      frozen[id] = entry.role
      ctx.state.freezeEntries[id] = entry.id
      ai.penalty(entry.id)
      entry.obj:queueLuaCommand('ai.setMode("disabled") controller.setFreeze(1)')
    end
  end
end

local restoredRig, trailerOf

local function restoreNightHeadlights(saved)
  if not saved then return end
  for id, entry in pairs(saved) do
    local car = be:getObjectByID(id)
    if entry.lights ~= nil and car == entry.car then
      car:queueLuaCommand("electrics.setLightsState(" .. entry.lights .. ")")
    end
    saved[id] = nil
  end
end

local function setColour(hex)
  copsAndRobbers.ui({action = "color", hex = hex})
end

local function reloadConnection()
  if MPCoreNetwork and MPCoreNetwork.isMPSession and MPCoreNetwork.isMPSession()
      and MPCoreNetwork.getCurrentServer and MPConfig and MPConfig.getPlayerServerID then
    local server, pid = MPCoreNetwork.getCurrentServer(), tonumber(MPConfig.getPlayerServerID())
    if type(server) == "table" and pid and pid >= 0 and pid % 1 == 0 then return server, pid end
  end
end

local function sameReloadConnection(s)
  if s.reloadServer == nil or s.reloadPid == nil then return false end
  local server, pid = reloadConnection()
  return server == s.reloadServer and pid == s.reloadPid
end

local function originalServerAvailable(s)
  return not s.leftServer and sameReloadConnection(s)
end

local function requireOriginalServer(s)
  assert(originalServerAvailable(s), "original BeamMP server identity and player ID are required")
end

local function command(ctx, text)
  requireOriginalServer(ctx.state)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function restoreSitOut(s)
  if s.sittingOut and type(s.originalSitOut) == "boolean" and originalServerAvailable(s) then
    sitOut(s.originalSitOut)
  end
end

local function restoreLocalSetting(key, value)
  if copsAndRobbers then
    copsAndRobbers.ui({action = "setting", key = key, value = value})
    return
  end
  local playerSettings = require("copsAndRobbers/playerSettings")
  local prefs = playerSettings.load(jsonReadFile(playerSettings.FILE))
  if playerSettings.set(prefs, key, value) then
    assert(jsonWriteFile(playerSettings.FILE, prefs, true) ~= false, "could not restore " .. key)
  end
end

local HUD_SAMPLE_JS = [[
(() => {
  const visible = el => {
    if (!el || !el.getClientRects().length || getComputedStyle(el).visibility !== "visible") return false;
    for (let node = el; node; node = node.parentElement) {
      if (getComputedStyle(node).opacity === "0") return false;
    }
    return true;
  };
  const roots = [...document.querySelectorAll(".cnr-hud")].filter(visible);
  const cards = roots.flatMap(root => [...root.querySelectorAll(".hud-lobby")].filter(visible));
  const card = cards.length === 1 && cards[0];
  const text = selector => {
    const el = card && card.querySelector(selector);
    if (visible(el)) return el.textContent.trim();
  };
  const swatch = card && card.querySelector(".cnr-swatch");
  const rgb = visible(swatch) && getComputedStyle(swatch).backgroundColor.match(/^rgb\((\d+), (\d+), (\d+)\)$/);
  const colour = visible(swatch) && (swatch.classList.contains("empty") ? "" :
    rgb && "#" + rgb.slice(1).map(n => (+n).toString(16).padStart(2, "0")).join(""));
  const sample = {
    visible: roots.some(root => [...root.querySelectorAll(".hud-stack, .hud-settings")].some(visible)),
    status: text(".status"), online: text(".cnr-card-sub"), colour
  };
  window.beamng.sendEngineLua("if cnrReloadHudSample then cnrReloadHudSample(" +
    bngApi.serializeToLua(%s) + "," + %d + "," + bngApi.serializeToLua(JSON.stringify(sample)) + ") end");
})();
]]

local function sampleHud(ctx)
  local s = ctx.state
  if ctx.t >= (s.nextHudSample or 0) then
    s.nextHudSample = ctx.t + 0.25
    s.hudSampleId = (s.hudSampleId or 0) + 1
    be:executeJS(string.format(HUD_SAMPLE_JS, jsonEncode(tostring(s)), s.hudSampleId))
  end
  return s.hudSample
end

local function resetHudSample(s)
  s.hudSample, s.nextHudSample = nil, nil
  s.hudSampleAccepted = s.hudSampleId or 0
end

local function cleanup(ctx, continuing)
  local s = ctx.state
  local canSend = originalServerAvailable(s)
  local canRestoreScene = not s.leftServer and ((not s.preflightStarted and s.reloadServer == nil) or canSend)
  s.noteDarkRelease = nil
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn, s[key])
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  if canRestoreScene then
    undo("frozenAI", function() unfreezeAI(ctx) end)
    undo("throttleId", function(id)
      local car = be:getObjectByID(id)
      if car then car:queueLuaCommand('input.event("throttle", 0, 2)') end
    end)
  end
  undo("nightHeadlightReader", function(reader)
    if _G.cnrNightHeadlightReading == reader.callback then
      _G.cnrNightHeadlightReading = reader.previous
    end
  end)
  if canRestoreScene then undo("nightHeadlights", restoreNightHeadlights) end
  s.samplingNightRanges = nil
  s.nightRanges = nil
  undo("stopSightObservations", function(unsubscribe) unsubscribe() end)
  undo("restoreSightSender", function(restore) restore() end)
  undo("probeLoaded", function(name) extensions.unload(name) end)
  if canSend then
    undo("unloaded", function(name)
      if not extensions.isExtensionLoaded(name) then extensions.load(name) end
      assert(extensions.isExtensionLoaded(name), "could not reload " .. name)
    end)
    undo("reloadColorBackup", function(saved) setColour(saved.hex) end)
    undo("round", function() command(ctx, "stop") end)
    undo("sittingOut", function() restoreSitOut(s) end)
  elseif s.reloadServer ~= nil and not s.leftServer and not s.cleanupConnectionLost then
    s.cleanupConnectionLost = true
    ctx.note("Original BeamMP connection ended. Recover the recorded values on the original server.")
    if s.reloadColorBackup then ctx.note("Original saved colour: " .. (s.reloadColorBackup.hex or "none")) end
    if s.sittingOut and s.originalSitOut ~= nil then
      ctx.note("Original sit-out setting: " .. tostring(s.originalSitOut))
    end
    if s.round then ctx.note("Stop the test practice on the original server if it is still running.") end
  end
  if canRestoreScene then
    undo("spareId", function(id)
      local vehicle = be:getObjectByID(id)
      if vehicle and vehicle:getID() == id then vehicle:delete() end
    end)
  end
  undo("reloadHudCallback", function(callback)
    if _G.cnrReloadHudSample == callback then _G.cnrReloadHudSample = nil end
  end)
  undo("reloadHidden", function(saved) restoreLocalSetting("hudHidden", saved.value) end)
  undo("reloadRoute", function(value) restoreLocalSetting("route", value) end)
  undo("flashesOff", function() restoreLocalSetting("lightning", true) end)
  undo("prefChanged", function() restoreLocalSetting("lightning", s.originalFlashes) end)
  if continuing then return end
  if canRestoreScene and not s.rigComplete then
    local tracked = false
    for _, key in ipairs({"spawnedTrailerId", "spawnedTruckId"}) do
      local id = s[key]
      local vehicle = id and be:getObjectByID(id)
      if vehicle and vehicle:getID() == id then tracked = true end
      undo(key, function(vid)
        local car = be:getObjectByID(vid)
        if car and car:getID() == vid then car:delete() end
      end)
    end
    if not tracked and s.truckPose and s.trailerPose then
      local found, truck, trailer, matches = pcall(restoredRig, s)
      if not found then
        ctx.fail("clean up restored rig", tostring(truck) .. "; remove the test truck and trailer by hand")
      elseif truck then
        for _, car in ipairs({trailer, truck}) do
          local id = car:getID()
          local ok, err = pcall(car.delete, car)
          if not ok then ctx.fail("clean up restored rig", "could not delete vehicle " .. id .. " (" .. tostring(err) .. "); remove it by hand") end
        end
      elseif matches > 1 then
        ctx.fail("clean up restored rig", matches .. " hitched rigs match the test rig's position; remove the test truck and trailer by hand")
      end
    end
  end
  if s.changed and next(s.changed) then
    local values, detail = originals(ctx)
    ctx.note("Original settings for the host to verify: " .. detail)
    if canSend then
      local ok, err = pcall(ctx.send, "cnr_panel", {action = "settings", id = "step3-cleanup", values = values})
      if ok then s.changed = {} else ctx.fail("restore settings", tostring(err)) end
    end
  end
  if canSend then undo("panelOpen", function() ctx.send("cnr_panel", {action = "close"}) end) end
end

local function loaded(name)
  return extensions.isExtensionLoaded(name)
end

local function grip()
  local data = be:getGroundModel("ASPHALT").data
  return data.staticFrictionCoefficient, data.slidingFrictionCoefficient
end

local function checkDry(ctx, name)
  local a, b = grip()
  local s = ctx.state
  ctx.check(name, a == s.static and b == s.sliding,
    string.format("asphalt %.4f/%.4f, dry %.4f/%.4f", a, b, s.static, s.sliding))
end

local function checkEnvironment(ctx, name)
  local allowed = core_environment.canChange()
  ctx.check(name, allowed, "canChange=" .. tostring(allowed))
end

local function checkHandlers(ctx, active)
  local targets
  local i = 1
  while true do
    local key, value = debug.getupvalue(AddEventHandler, i)
    if key == "eventTriggers" then targets = value break end
    if not key then break end
    i = i + 1
  end
  assert(targets, "AddEventHandler has no eventTriggers table")
  local owners = {cnr_sky = "arcade", cnr_lightningPositions = "arcade", cnr_lightningClock = "arcade"}
  local gameEvents = [[planStart pickVehicle roundSetup spectate parkBystanderCars release heli countdown runnerGo
    paint penalty setupAI trafficStart roundCars runnerShown notice top autoNext mode rules lobby myColor sitOut
    lastSeen nearestCop spotted requestSetup rebuild applied queued penaltyEnd state roundEnd requestStations
    boardState panelState stationList panelReply]]
  for suffix in gameEvents:gmatch("%S+") do owners["cnr_" .. suffix] = "copsAndRobbers" end
  for event in pairs(targets) do
    if event:match("^cnr_") and not owners[event] then owners[event] = "copsAndRobbers" end
  end
  local wrong, count = {}, 0
  for event, owner in pairs(owners) do
    local sources = {}
    for _, callback in ipairs(targets[event] or {}) do
      if callback.source ~= "arcadePlaytest" then sources[#sources + 1] = tostring(callback.source) end
    end
    count = count + #sources
    if active and (#sources ~= 1 or sources[1] ~= owner) or not active and #sources ~= 0 then
      wrong[#wrong + 1] = event .. "=[" .. table.concat(sources, ",") .. "]"
    end
  end
  table.sort(wrong)
  ctx.check("cnr handler ownership", #wrong == 0, count .. " handlers " .. table.concat(wrong, " "))
end

local function stormObjects()
  local bolts, thunder = {}, {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if name:match("^cnr_lightning_bolt_") then bolts[name] = true end
    if name:match("^cnr_thunder_") then
      local emitter = scenetree.findObject(name)
      if emitter then thunder[emitter:getID()] = true end
    end
  end
  return bolts, thunder
end

local function recordNew(seen, current, baseline)
  for key in pairs(current) do
    if not baseline or not baseline[key] then seen[key] = true end
  end
end

local function boltCounts(bolts)
  local serials, segments = {}, 0
  for name in pairs(bolts) do
    segments = segments + 1
    local serial = name:match("^cnr_lightning_bolt_(%d+)_")
    if serial then serials[serial] = true end
  end
  local count = 0
  for _ in pairs(serials) do count = count + 1 end
  return count, segments
end

local function countSet(set)
  local count = 0
  for _ in pairs(set) do count = count + 1 end
  return count
end

local function remainingObjects(ctx, all)
  local left = {}
  for _, name in ipairs(scenetree.getAllObjects()) do
    if all and name:match("^cnr_") or name:match("^cnr_lightning") or name:match("^cnr_thunder") or
        name == "cnr_precipitation" or name == "cnr_rain_sound" then left[#left + 1] = name end
  end
  ctx.check("scene cleanup", #left == 0, #left .. " remaining " .. table.concat(left, ", "))
end

function trailerOf(truck)
  if not truck then return end
  local entry = core_trailerRespawn.getTrailerData()[truck:getID()]
  local id = type(entry) == "table" and entry.trailerId or entry
  if type(id) == "number" then return be:getObjectByID(id) end
end

local function pose(car)
  local d = car:getDirectionVector()
  return {model = car:getJBeamFilename(), pos = car:getPosition(), heading = math.deg((math.atan2 or math.atan)(d.x, d.y))}
end

function restoredRig(s)
  local function matches(car, saved)
    return car and saved and car:getJBeamFilename() == saved.model and car:getPosition():distance(saved.pos) <= 5
  end
  local own = MPVehicleGE and MPVehicleGE.isOwn
  local function owned(car)
    return not own or own(car:getID()) == true
  end
  local foundTruck, foundTrailer, count = nil, nil, 0
  for i = 0, be:getObjectCount() - 1 do
    local truck = be:getObject(i)
    if matches(truck, s.truckPose) and owned(truck) then
      local trailer = trailerOf(truck)
      if trailer and matches(trailer, s.trailerPose) and owned(trailer) then
        foundTruck, foundTrailer, count = truck, trailer, count + 1
      end
    end
  end
  if count == 1 then return foundTruck, foundTrailer, 1 end
  return nil, nil, count
end

local function checkPose(ctx, name, car, saved)
  if not car then ctx.fail(name, "vehicle missing") return end
  local current = pose(car)
  local distance = current.pos:distance(saved.pos)
  local angle = math.abs((current.heading - saved.heading + 180) % 360 - 180)
  ctx.check(name, current.model == saved.model and distance <= 0.5 and angle <= 2,
    string.format("%s (expected %s), %.3f m, %.2f degrees", current.model, saved.model, distance, angle))
end

local function receiveNightRange(ranges, row)
  if type(row.lamps) ~= "boolean"
      or type(row.street) ~= "number" or not (row.street >= 0 and row.street < math.huge)
      or type(row.range) ~= "number"
      or not (row.range >= 0 and row.range < math.huge) then return end
  if row.street > 0 and row.lamps then return end
  local key = row.street > 0 and "lit" or (row.lamps and "lamps" or "dark")
  local sample = ranges[key]
  if sample then
    sample.min, sample.max = math.min(sample.min, row.range), math.max(sample.max, row.range)
  else
    ranges[key] = {min = row.range, max = row.range}
  end
end

local function captureSight(ctx, probeName)
  local s = ctx.state
  local note = ctx.note
  s.sightRows = {}
  local game = require("copsAndRobbers/game")
  local send, last = game.sendServer, {}
  local function record(event, payload, ...)
    if event == "cnr_sight" and type(payload) == "table" then
      local who = payload.aiId ~= nil and tostring(payload.aiId) or "human"
      local state = payload.seen and "in" or "out"
      if last[who] ~= state then
        last[who] = state
        local line = "cnr_sight cop " .. who .. ": runner " .. (payload.seen and "in sight" or "out of sight")
        s.sightRows[#s.sightRows + 1] = line
        note(line)
      end
    end
    return send(event, payload, ...)
  end
  game.sendServer = record
  s.restoreSightSender = function()
    if game.sendServer == record then game.sendServer = send end
  end
  probeName = probeName or "cnrCopSightProbe"
  local alreadyLoaded = loaded(probeName)
  if not alreadyLoaded then pcall(extensions.load, probeName) end
  local probe = _G[probeName]
  s.sightProbeStatus = nil
  s.probeLoaded = probe ~= nil and not alreadyLoaded and probeName
  if not probe then
    s.sightProbeStatus = "Optional cnrCopSightProbe missing."
  elseif type(probe.subscribeObservations) ~= "function" then
    s.sightProbeStatus = "Optional cnrCopSightProbe needs the version with observation subscriptions."
  else
    local lastRangeAt
    local ok, err = pcall(function()
      s.stopSightObservations = probe.subscribeObservations(function(row, encoded)
        if s.samplingNightRanges then receiveNightRange(s.nightRanges, row) end
        if not lastRangeAt or ctx.t - lastRangeAt >= 2 then
          lastRangeAt = ctx.t
          note("cnrCopSightProbe observation " .. encoded)
        end
      end)
      probe.trace()
    end)
    if not ok then s.sightProbeStatus = "Optional cnrCopSightProbe could not trace: " .. tostring(err) end
  end
  if s.sightProbeStatus then note(s.sightProbeStatus) end
end

local SIGHT_MAX = 400

local SPOTS = {
  west_coast_usa = {
    lookBack = {
      player = {x = -454.4, y = -61.0, z = 108.7, dx = 0.693, dy = 0.721},
      runner = {x = -634.6, y = -248.5, z = 105.8, dx = 0.693, dy = 0.721},
    },
    side = {
      player = {x = -454.4, y = -61.0, z = 108.7, dx = -0.721, dy = 0.693},
      runner = {x = -634.6, y = -248.5, z = 105.8, dx = 0.693, dy = 0.721},
    },
    wall = {
      player = {x = -648.4, y = -262.9, z = 105.6, dx = -0.01, dy = -1.0},
      runner = {x = -649.7, y = -392.9, z = 104.9, dx = -0.96, dy = -0.29},
    },
    rainCovered = {x = -704.5, y = 750.3, z = 88.3, dx = 0.20, dy = -0.98},
    rainOpen = {x = -723.7, y = 725.2, z = 91.7, dx = 0.20, dy = -0.98},
    helicopter = {x = -483.7, y = 493.3, z = 97.5, dx = 0.71, dy = 0.70},
    nightLit = {x = -92.5, y = 665.2, z = 74.7, dx = -1.0, dy = 0.0},
    nightDark = {x = -305.4, y = 173.8, z = 90.8, dx = -0.731, dy = -0.683},
    rig = {x = -164.4, y = -128.7, z = 119.4, dx = -0.809, dy = -0.588},
  },
}

local function chooseNightDistance(darkOff, darkOn, litOff)
  local high = math.min(darkOn, litOff)
  if high > darkOff then return (darkOff + high) / 2 end
end

local function groundPose(spot, ahead, reversed)
  local length = math.sqrt(spot.dx * spot.dx + spot.dy * spot.dy)
  local hx, hy = spot.dx / length, spot.dy / length
  local x, y = spot.x + hx * (ahead or 0), spot.y + hy * (ahead or 0)
  local down = vec3(0, 0, -1)
  local origin = vec3(x, y, spot.z + 3)
  local distance = castRayStatic(origin, down, 10)
  local reach = 10
  if type(distance) ~= "number" or distance < 0 or distance >= reach then
    origin = vec3(x, y, spot.z + 30)
    reach = 80
    distance = castRayStatic(origin, down, reach)
  end
  assert(type(distance) == "number" and distance >= 0 and distance < reach, "no ground at the spot")
  local sign = reversed and -1 or 1
  return vec3(x, y, origin.z - distance + 0.5), vec3(hx * sign, hy * sign, 0)
end

local function placeCars(ctx, list)
  ctx.state.placed, ctx.state.placedTargets = {}, {}
  for _, item in ipairs(list) do
    local pos, dir = groundPose(item.spot, item.ahead, item.reversed)
    local rotation = quatFromDir(dir, vec3(0, 0, 1))
    if item.keep then
      ctx.state.placed[#ctx.state.placed + 1] = item.obj:getID()
      ctx.state.placedTargets[item.obj:getID()] = pos
      goto continue
    end
    local player = be:getPlayerVehicle(0)
    local isPlayer = player and player:getID() == item.obj:getID()
    if item.preservePhysics then
      local node = item.obj:getRefNodeId()
      local target = quat(0, 0, 1, 0) * rotation
      local delta = quat(item.obj:getClusterRotationSlow(node)):inversed() * target
      item.obj:setClusterPosRelRot(node, pos.x, pos.y, pos.z, delta.x, delta.y, delta.z, delta.w)
      item.obj:applyClusterVelocityScaleAdd(node, 0, 0, 0, 0)
    elseif spawn and spawn.safeTeleport and not isPlayer then
      spawn.safeTeleport(item.obj, pos, rotation)
    else
      item.obj:setPositionRotation(pos.x, pos.y, pos.z, rotation.x, rotation.y, rotation.z, rotation.w)
    end
    ctx.state.placed[#ctx.state.placed + 1] = item.obj:getID()
    ctx.state.placedTargets[item.obj:getID()] = pos
    ::continue::
  end
end

local function aiRunner()
  for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
    if entry.role == "runner" then return entry.obj end
  end
  error("AI runner missing", 0)
end

local function markSight(ctx)
  ctx.state.sightMark = #ctx.state.sightRows
end

local function sightSince(ctx, text, from)
  local rows = ctx.state.sightRows
  for i = (from or ctx.state.sightMark) + 1, #rows do
    if rows[i]:find(text, 1, true) then return i end
  end
end

local function lastSightState(ctx, who, upto)
  local rows = ctx.state.sightRows
  local prefix = "cnr_sight cop " .. tostring(who) .. ": runner "
  for i = math.min(upto or #rows, #rows), 1, -1 do
    local row = rows[i]
    if row:sub(1, #prefix) == prefix then
      local rest = row:sub(#prefix + 1)
      if rest:sub(1, 2) == "in" then return "in" end
      if rest:sub(1, 3) == "out" then return "out" end
    end
  end
end

local function copState(ctx, id)
  return lastSightState(ctx, id)
end

local function alignRig(truck, trailer)
  local caches = core_vehicles.vehsCouplerCache
  for towNode, ball in pairs(caches[truck:getID()]) do
    for trailerNode, socket in pairs(caches[trailer:getID()]) do
      if ball.couplerTag and socket.tag == ball.couplerTag then
        local pos = truck:getPosition() + truck:getNodePosition(towNode) - trailer:getNodePosition(trailerNode)
        trailer:setClusterPosRelRot(-1, pos.x, pos.y, pos.z, 0, 0, 0, 1)
        return
      end
    end
  end
  error("no matching coupler nodes", 0)
end

return function(helpers, areas, options)
  if type(areas) ~= "table" then
    error("cnr_lib is a library, not a suite; run cnr_all or one of the area suites (cnr_weather, cnr_reload, cnr_rig, cnr_throttle, cnr_helicopter, cnr_howtoplay, cnr_sight, cnr_night, cnr_mapchange)", 0)
  end
  local steps = {cleanup = cleanup, SPOTS = SPOTS, chooseNightDistance = chooseNightDistance, lastSightState = lastSightState}
  local group = "preflight"
  local condition

  local function when(cond, fn)
    local outer = condition
    condition = outer and function(ctx) return outer(ctx) and cond(ctx) end or cond
    fn()
    condition = outer
  end
  local spots = options and options.spots or SPOTS
  local function currentSpots()
    local file = getMissionFilename and getMissionFilename()
    local level = type(file) == "string" and file:lower():match("levels/([^/]+)/")
    return level and spots[level] or nil
  end
  local function onSpots() return currentSpots() ~= nil end
  local function noSpots() return currentSpots() == nil end
  local function onNight(ctx) return currentSpots() ~= nil and ctx.state.night ~= nil end

  local function add(step, question)
    local section = group
    local cond = condition
    step.active = function(ctx)
      if not cond then return true end
      return cond(ctx) and true or false
    end
    if not step.description then
      step.description, step.generic = "Waiting for " .. step.name .. ".", true
    end
    local enter, poll, timedOut = step.enter, step.poll, step.onTimeout
    local nextStatus, lastStatus = 0, nil
    local function connectionInterrupted(ctx)
      local s = ctx.state
      if s.leftServer or s.reloadServer == nil or originalServerAvailable(s) then return false end
      if not s.connectionFailureReported then
        s.connectionFailureReported = true
        ctx.fail(step.name, "BeamMP connection changed during the suite")
      end
      return true
    end
    local function guarded(ctx, fn)
      local ok, value = pcall(fn, ctx)
      if ok then return value end
      cleanup(ctx, true)
      ctx.fail(step.name, tostring(value))
      ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, nil
      return true
    end
    step.enter = function(ctx)
      nextStatus, lastStatus = 0, nil
      if connectionInterrupted(ctx) or not step.active(ctx) then return end
      if ctx.state.failedGroup == section then
        ctx.skip(step.name, "skipped after " .. ctx.state.failedStep .. " failed" .. (ctx.state.failedReason and ": " .. ctx.state.failedReason or ""))
      elseif ctx.state.round and ctx.state.unexpectedRoundEnd then
        cleanup(ctx, true)
        ctx.fail(step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd))
        ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd)
      elseif enter then
        return guarded(ctx, enter)
      end
    end
    step.poll = function(ctx)
      if connectionInterrupted(ctx) then return "abort" end
      if not step.active(ctx) then return true end
      if ctx.state.freezeEntries and ctx.t >= (ctx.state.nextFreezeAt or 0) then
        guarded(ctx, function(c)
          local ai = require("copsAndRobbers/ai")
          for _, id in pairs(c.state.freezeEntries) do ai.penalty(id) end
          c.state.nextFreezeAt = c.t + 0.5
        end)
      end
      if ctx.state.failedGroup == section then return step.fatal and "abort" or true end
      if ctx.state.round and ctx.state.unexpectedRoundEnd then
        cleanup(ctx, true)
        ctx.fail(step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd))
        ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, "round ended: " .. tostring(ctx.state.unexpectedRoundEnd)
        return step.fatal and "abort" or true
      end
      if not poll then return true end
      local result = guarded(ctx, function(c)
        local say = c.say
        if say then
          c.say = function(text)
            if text ~= lastStatus and c.t >= nextStatus then nextStatus, lastStatus = c.t + 5, text say(text) end
          end
        end
        local ok, value = pcall(poll, c)
        c.say = say
        if not ok then error(value, 0) end
        return value
      end)
      if step.fatal and ctx.state.failedGroup == section then return "abort" end
      return result
    end
    step.onTimeout = function(ctx)
      if question then return timedOut(ctx) end
      cleanup(ctx, true)
      ctx.state.failedGroup, ctx.state.failedStep, ctx.state.failedReason = section, step.name, nil
      if timedOut then timedOut(ctx) end
    end
    steps[#steps + 1] = step
  end

  local function run(label, description, fn)
    local step = helpers.action(group .. " / " .. label, fn)
    step.description = description
    add(step)
  end
  local function wait(seconds, label, description)
    local step = helpers.wait(group .. " / " .. (label or "wait " .. seconds .. " s"), seconds)
    step.description = description or "Waiting " .. seconds .. " seconds for the current scene to settle."
    step.generic = not description
    add(step)
  end
  local function ask(label, question, description, timeout)
    local step = helpers.ask(group .. " / " .. label, question, timeout or 300)
    step.description = description
    add(step, true)
  end
  local function poll(label, timeout, description, fn, enter, fatal)
    local step = {name = group .. " / " .. label, timeout = timeout, description = description, enter = enter, poll = fn, fatal = fatal}
    add(step)
    return step
  end
  local function idle(ctx) return ctx.state.panel.phase == "idle" end
  local function awaitIdle(label)
    poll(label, 30, "Waiting up to 30 seconds for the server to return to idle after the practice.", function(ctx) if idle(ctx) then return true end end)
  end
  local function settle(label, notePositions)
    local quietSince
    local step = poll(label, 30, "Waiting up to 30 seconds for the placed cars to stand still (under 0.3 m/s for one second).", function(ctx)
      local moving = false
      for _, id in ipairs(ctx.state.placed or {}) do
        local car = be:getObjectByID(id)
        local speed = car and car:getVelocity():length()
        if speed and speed > 100 then return end
        if not speed or speed >= 0.3 then moving = true end
      end
      if moving then
        quietSince = nil
        return
      end
      quietSince = quietSince or ctx.t
      if ctx.t - quietSince < 1 then return end
      if notePositions then notePositions(ctx, "at settle") end
      for id, target in pairs(ctx.state.placedTargets or {}) do
        local car = be:getObjectByID(id)
        local off = car and car:getPosition():distance(target)
        if not off or off > 5 then
          error(string.format("placement did not hold: car %d is %s m from its spot", id, off and string.format("%.0f", off) or "missing"), 0)
        end
      end
      return true
    end, function(ctx)
      quietSince = nil
      if notePositions then notePositions(ctx, "entering settle") end
    end)
    if notePositions then
      local timeout = step.onTimeout
      step.onTimeout = function(ctx)
        local ok, err = pcall(notePositions, ctx, "at settle timeout")
        timeout(ctx)
        if not ok then error(err, 0) end
      end
    end
  end
  local function waitSightOut(label, who)
    poll(label, 12, "Waiting up to ten seconds until the cop no longer sees the runner, so the next check starts from out of sight.", function(ctx)
      local id = who(ctx)
      if lastSightState(ctx, id) ~= "in" then return true end
      if ctx.elapsed() >= 10 then
        ctx.state.stillSeen = ctx.state.stillSeen or {}
        ctx.state.stillSeen[tostring(id)] = true
        return true
      end
    end, function(ctx) if ctx.state.stillSeen then ctx.state.stillSeen[tostring(who(ctx))] = nil end end)
  end
  local function awaitAI(role, description)
    poll("AI released", 15, description, function(ctx)
      if not ctx.state.releaseSeen or ctx.state.panel.phase ~= "running" then return end
      local found = false
      for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
        if entry.role == role then found = true end
        if (entry.role == role or role == "runner" and entry.role == "cop") and not entry.reported then return end
      end
      return found
    end)
  end
  local function placePlayer(ctx, spot)
    placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot}})
  end
  local function settings(values, restoring, fatal)
    local name = restoring and "restore host settings" or group .. " settings"
    local id = "step3-" .. name
    local sent = false
    poll(name, 30, (restoring and "Restoring" or "Saving") .. " host settings and waiting up to 30 seconds for confirmation.", function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        if restoring then values = originals(ctx) end
        if type(values) == "function" then values = values(s) end
        if not values then return true end
        requireOriginalServer(s)
        for key in pairs(values) do
          assert(s.saved[key] ~= nil, "missing original " .. key)
          s.changed[key] = true
        end
        ctx.send("cnr_panel", {action = "settings", id = id, values = values})
        sent = true
      end
      local r = s.replies[id]
      if not r then return end
      assert(r.ok == true, tostring(r.text))
      ctx.pass(name, tostring(r.text or "accepted"))
      if restoring then s.changed = {} end
      return true
    end, nil, restoring or fatal)
  end
  local function practice(role, spectator, label)
    local sent = false
    poll(label or "practice prep", 90, "Starting a " .. role .. " practice and waiting up to 90 seconds for preparation.", function(ctx)
      local s = ctx.state
      if not sent then
        if not idle(ctx) then return end
        requireOriginalServer(s)
        s.sittingOut = true
        sitOut(spectator)
        s.round = true
        s.releaseSeen = false
        s.expectedRoundEnd, s.unexpectedRoundEnd = nil, nil
        command(ctx, "test " .. role)
        sent = true
      end
      if s.panel.phase == "prep" or s.panel.phase == "ready" then
        ctx.pass(label or "practice prep", "test " .. role .. ", phase " .. s.panel.phase)
        return true
      end
    end)
  end
  local function go(after, before)
    poll("go", 60, "The suite presses GO itself as soon as the round allows it; nothing to do.", function(ctx)
      local p = ctx.state.panel
      if (p.phase == "prep" or p.phase == "ready") and p.can and p.can.go and not p.goBlocked then
        if before then before(ctx) end
        command(ctx, "go")
        if after then after(ctx) end
        return true
      end
    end)
  end
  local function finishRound(how, ready)
    run(how .. " round", "Ending the round with " .. how .. ".", function(ctx) ctx.state.expectedRoundEnd = true command(ctx, how) end)
    poll("back to idle after " .. how, 20, ready and "Waiting up to 20 seconds for the round to end and the rig to return to its original position." or "Waiting up to 20 seconds for the round to end and the server to return to idle.", function(ctx)
      if idle(ctx) and (not ready or ready(ctx)) then
        ctx.state.round = nil
        cleanup(ctx, true)
        return true
      end
    end)
  end

  poll("connected and idle", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.", function(ctx)
    local s = ctx.state
    if not s.panel then return end
    if not idle(ctx) then
      ctx.fail("preflight", "stop the round first (phase " .. tostring(s.panel.phase) .. ")")
      return "abort"
    end
    assert(type(s.panel.settings) == "table", "missing panel settings")
    s.saved, s.changed = s.panel.settings, {}
    s.originalSitOut = originalSitOut(s.panel)
    s.static, s.sliding = grip()
    local prefs = copsAndRobbers.prefs
    if not prefs and jsonReadFile then
      local ok, saved = pcall(jsonReadFile, "settings/cnr_settings.json")
      if ok and type(saved) == "table" then prefs = saved end
    end
    s.originalFlashes = not prefs or prefs.lightning ~= false
    ctx.pass("preflight", string.format("idle, dry asphalt %.4f/%.4f, flashes %s", s.static, s.sliding, tostring(s.originalFlashes)))
    return true
  end, function(ctx)
    local s = ctx.state
    s.preflightStarted = true
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    assert(loaded("arcade") and loaded("copsAndRobbers"), "arcade and copsAndRobbers must be loaded")
    local server, pid = reloadConnection()
    assert(server ~= nil and pid ~= nil, "BeamMP server identity and player ID are required before opening the panel")
    s.reloadServer, s.reloadPid = server, pid
    s.replies = {}
    ctx.listen("cnr_panelState", function(data) s.panel = data end)
    ctx.listen("cnr_panelReply", function(data) if data.id then s.replies[data.id] = data end end)
    ctx.listen("cnr_release", function()
      s.releaseSeen = true
      local note = s.noteDarkRelease
      if note then
        s.noteDarkRelease = nil
        note(ctx, "on cnr_release")
      end
    end)
    ctx.listen("cnr_roundEnd", function(data)
      if s.round and not s.expectedRoundEnd then s.unexpectedRoundEnd = tostring(data and data.reason) end
    end)
    s.panelOpen = true
    ctx.send("cnr_panel", {action = "open"})
  end, true)

  settings(function(s)
    return {catchHoldSeconds = 3600, runnerCountdownSeconds = 0, headStartSeconds = 0, carMode = s.saved.carMode == "evolving" and "random" or nil}
  end, false, true)


  local function requireStorm(ctx)
    local phase, weather = ctx.state.panel.phase, arcade.conditions.weather()
    assert(phase == "running" and weather == "thunderstorm",
      "expected an active thunderstorm chase, saw " .. tostring(phase) .. " / " .. tostring(weather))
  end
  local function awaitStormRunning()
    poll("storm chase running", 30, "Waiting up to 30 seconds for the thunderstorm chase to start.", function(ctx)
      if ctx.state.panel.phase == "running" then
        requireStorm(ctx)
        return true
      end
    end)
  end
  local function awaitStormEffects()
    local nextScan, seenBolts, seenThunder = 0, {}, {}
    poll("storm effects ready", 30, "Waiting up to 30 seconds for rain, a lightning bolt and thunder before continuing.", function(ctx)
      if ctx.t < nextScan then return end
      nextScan = ctx.t + 0.25
      local bolts, thunder = stormObjects()
      recordNew(seenBolts, bolts)
      recordNew(seenThunder, thunder)
      if scenetree.findObject("cnr_precipitation") and next(seenBolts) and next(seenThunder) then return true end
    end, function() nextScan, seenBolts, seenThunder = 0, {}, {} end)
  end

  local areas_ = {}
  areas_.weather = function()
    group = "#73 load"
    run("extensions and handlers", "Checking that the extensions and event handlers are loaded.", function(ctx)
      ctx.check("extensions loaded", loaded("arcade") and loaded("copsAndRobbers"), "arcade=" .. tostring(loaded("arcade")) .. ", copsAndRobbers=" .. tostring(loaded("copsAndRobbers")))
      checkHandlers(ctx, true)
    end)
    ask("HUD and panel", "Are the Cops and Robbers HUD and host panel showing?", "Check that the HUD and host panel are visible, then answer in the app within five minutes.")

    group = "#73 rain roof"
    settings({weather = "rain", timeOfDay = "noon", weatherChanges = false,
      runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0})
    practice("cop", false)
    local nextRainCheck = 0
    poll("wet asphalt and rain objects", 20, "Waiting up to 20 seconds for rain and wet asphalt to appear in preparation.", function(ctx)
      if ctx.t < nextRainCheck then return end
      nextRainCheck = ctx.t + 0.25
      local static = grip()
      if static < ctx.state.static and scenetree.findObject("cnr_precipitation") and scenetree.findObject("cnr_rain_sound") then
        ctx.pass("rain in prep", "precipitation and rain sound present, asphalt " .. static .. " below dry " .. ctx.state.static)
        return true
      end
    end)
    go()
    when(noSpots, function()
      ask("rain under cover", "Can you see and hear rain? Drive under a roof (canopy, bridge, tunnel): does the rain go quiet, and come back outside?", "Drive under cover and back into the rain, then answer about the sound and visuals within five minutes.")
    end)
    local function roofCheck(name, expected)
      return function(ctx)
        local roofed = arcade.conditions.roofedAt(assert(be:getPlayerVehicle(0), "player vehicle missing"):getPosition())
        ctx.check(name, roofed == expected, "roofedAt=" .. tostring(roofed))
      end
    end
    when(onSpots, function()
      poll("wait for release", 15, "Waiting up to 15 seconds for the release, so the game keeps the move.", function(ctx)
        return ctx.state.releaseSeen and ctx.state.panel.phase == "running"
      end)
      run("place at covered spot", "Placing your car on level 2 of the parking garage, under a roof.", function(ctx) placePlayer(ctx, currentSpots().rainCovered) end)
      settle("settle under cover")
      run("check roof overhead", "Checking that the game sees a roof above your car.", roofCheck("under a roof", true))
      ask("rain quiet under cover", "Is the rain quiet here?", "Listen to the rain under the garage roof, then answer within five minutes.")
    end)
    finishRound("end")

    group = "#73 rain roof open"
    when(onSpots, function()
      practice("cop", false)
      go()
      poll("wait for release", 15, "Waiting up to 15 seconds for the release, so the game keeps the move.", function(ctx)
        return ctx.state.releaseSeen and ctx.state.panel.phase == "running"
      end)
      run("place at open spot", "Placing your car outside the garage, in the open, right after GO so the game keeps the move.", function(ctx) placePlayer(ctx, currentSpots().rainOpen) end)
      settle("settle in the open")
      run("check open sky", "Checking that the game sees no roof above your car.", roofCheck("open sky", false))
      ask("rain back in the open", "Does the rain come back?", "Listen to the rain in the open, then answer within five minutes.")
      finishRound("end")
    end)

    group = "#73 rain"
    settings({weather = "rain", timeOfDay = "noon", weatherChanges = true,
      weatherChangeMinMinutes = 1, weatherChangeMaxMinutes = 1, badWeatherChancePercent = 0,
      runnerCountdownSeconds = 0, headStartSeconds = 0, roundTimeLimitSeconds = 0})
    practice("cop", false)
    go()
    poll("weather changes from rain", 120, "Waiting up to two minutes for the rain to start clearing, about 60 seconds after GO.", function(ctx)
      local weather = arcade.conditions.weather()
      if ctx.say then ctx.say("Weather: " .. tostring(weather) .. "; phase: " .. tostring(ctx.state.panel.phase)) end
      local target
      if arcade.conditions.weatherBlend then
        local from
        from, target = arcade.conditions.weatherBlend()
      end
      if ctx.state.panel.phase == "running" and ((target and target ~= "rain") or (weather and weather ~= "rain")) then
        ctx.pass("weather change", "rain -> " .. tostring(target or weather))
        return true
      end
    end)
    ask("weather notice", "Did a weather-change notice show on the HUD?", "Check whether the weather-change notice appeared, then answer within five minutes.")
    finishRound("end")
    group = "#73 rain restoration"
    poll("rain cleanup settled", 10, "Waiting up to ten seconds for dry grip, rain cleanup and environment control to return.", function(ctx)
      local a, b = grip()
      if a == ctx.state.static and b == ctx.state.sliding and not scenetree.findObject("cnr_precipitation")
          and not scenetree.findObject("cnr_rain_sound") and core_environment.canChange() then return true end
    end)
    run("dry environment", "Checking that the rain effects and road grip have reset.", function(ctx)
      checkDry(ctx, "grip after rain")
      remainingObjects(ctx, false)
      checkEnvironment(ctx, "environment after rain")
    end)

    group = "#73 thunderstorm"
    settings(function(s)
      return {weather = "thunderstorm", timeOfDay = "night", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2,
        weatherChangeMinMinutes = s.saved.weatherChangeMinMinutes, weatherChangeMaxMinutes = s.saved.weatherChangeMaxMinutes,
        badWeatherChancePercent = s.saved.badWeatherChancePercent, runnerCountdownSeconds = 0,
        headStartSeconds = 0, roundTimeLimitSeconds = s.saved.roundTimeLimitSeconds}
    end)
    run("enable flashes", "Enabling lightning flashes.", function(ctx)
      ctx.state.prefChanged = true
      flashes(true)
    end)
    practice("cop", true)
    go()
    local function stormSample(off)
      local bolts, thunder, baseBolts, baseThunder, nextScan
      local label = off and "flashes disabled for 20 s" or "lightning and thunder"
      poll(label, off and 22 or 30, off and "Watching for thunder without flashes for 20 seconds; look at the sky." or "Watching for lightning and thunder for up to 30 seconds; look at the sky.", function(ctx)
        if ctx.t < nextScan then return end
        nextScan = ctx.t + 0.25
        local b, t = stormObjects()
        recordNew(bolts, b, baseBolts)
        recordNew(thunder, t, baseThunder)
        requireStorm(ctx)
        if ctx.say then
          local count, segments = boltCounts(bolts)
          ctx.say(string.format("%d bolts (%d segments), %d thunders", count, segments, countSet(thunder)))
        end
        if off and ctx.elapsed() >= 20 or not off and next(bolts) and next(thunder) then
          local count, segments = boltCounts(bolts)
          local detail = string.format("%d bolts (%d segments), %d thunders", count, segments, countSet(thunder))
          ctx.check(label, (not off or not next(bolts)) and next(thunder) ~= nil, detail)
          return true
        end
      end, function(ctx)
        bolts, thunder, nextScan = {}, {}, ctx.t
        if off then
          baseBolts, baseThunder = stormObjects()
          nextScan = ctx.t + 0.25
          ctx.state.flashesOff = true
          flashes(false)
        end
      end)
    end
    awaitStormRunning()
    stormSample(false)
    ask("storm effects", "Did you see lightning flashes and hear thunder?", "Watch the sky and listen for thunder, then answer within five minutes.")
    stormSample(true)
    ask("thunder only", "With flashes off: thunder still, no flashes?", "Watch and listen with flashes disabled, then answer within five minutes.")
    run("enable lightning again", "Turning lightning flashes back on.", function(ctx) flashes(true) ctx.state.flashesOff = nil end)
    finishRound("stop")

    group = "#73 prep sky"
    settings({weather = "random", timeOfDay = "random", dayLength = "off"})
    practice("cop", false)
    wait(4, "wait for prep sky to settle", "Waiting four seconds for the initial sky to settle before you inspect it.")
    ask("observe original sky", "Note the sky and the HUD weather line, then press Pass.", "Observe the sky and HUD weather line, then press Pass within five minutes.")
    run("record sky", "Recording the current sky and time.", function(ctx)
      ctx.state.weather, ctx.state.time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
      assert(ctx.state.weather and ctx.state.time, "missing prep sky")
    end)
    run("request new sky", "Requesting a new sky.", function(ctx) command(ctx, "sky") end)
    wait(4, nil, "Waiting four seconds for the new sky to settle before comparing it.")
    run("compare sky", "Comparing the new sky with the original.", function(ctx)
      local s = ctx.state
      local weather, time = arcade.conditions.weather(), core_environment.getTimeOfDay().time
      local delta = math.abs((time - s.time + 0.5) % 1 - 0.5)
      ctx.check("new sky", weather and (weather ~= s.weather or delta > 0.01),
        string.format("%s at %.3f -> %s at %.3f", s.weather, s.time, tostring(weather), time))
    end)
    ask("sky and HUD", "Did the sky and the HUD line change?", "Compare the sky and HUD with the earlier view, then answer within five minutes.")
    finishRound("stop")
  end

  areas_.reload = function()
    group = "#73 reload"
    local function onSameConnection(s)
      assert(sameReloadConnection(s), "BeamMP connection changed during the reload check")
    end

    poll("save test colour", 20, "Saving a temporary colour through the HUD and checking the server reply.", function(ctx)
      local s = ctx.state
      onSameConnection(s)
      local reply = s.reloadColorReply
      if not reply then return end
      assert(reply.error == nil, tostring(reply.error))
      if not s.reloadColorBackup then
        local sample = sampleHud(ctx)
        if not sample or not sample.visible or sample.colour ~= (reply.hex or "") then return end
        if sample.status ~= "You're sitting out" and sample.status ~= "Waiting for the host to start a round" then return end
        s.reloadColorBackup = {hex = reply.hex}
        s.reloadTestColour = reply.hex == "#2fb36b" and "#304fcd" or "#2fb36b"
        ctx.note("Original saved colour: " .. (reply.hex or "none"))
        s.reloadColorReply = nil
        setColour(s.reloadTestColour)
        return
      end
      if reply.hex ~= s.reloadTestColour then return end
      ctx.pass("save test colour", "Server saved " .. reply.hex)
      return true
    end, function(ctx)
      local s = ctx.state
      onSameConnection(s)
      assert(be.executeJS, "BeamNG UI JavaScript execution is unavailable")
      assert(not _G.cnrReloadHudSample, "reload HUD observer already installed")
      s.reloadHudCallback = function(run, id, result)
        if run ~= tostring(s) or type(id) ~= "number"
            or not (id > (s.hudSampleAccepted or 0) and id <= (s.hudSampleId or 0)) then return end
        local ok, sample = pcall(jsonDecode, result)
        if ok and type(sample) == "table" then
          s.hudSample, s.hudSampleAccepted = sample, id
        end
      end
      _G.cnrReloadHudSample = s.reloadHudCallback
      local playerSettings = require("copsAndRobbers/playerSettings")
      local ok, saved = pcall(jsonReadFile, playerSettings.FILE)
      local current = playerSettings.load(ok and saved or nil)
      if current.hudHidden then
        s.reloadHidden = {value = current.hudHidden}
        copsAndRobbers.ui({action = "setting", key = "hudHidden", value = false})
      end
      ctx.listen("cnr_myColor", function(data)
        if type(data) == "table" then s.reloadColorReply = data end
      end)
      ctx.send("cnr_hudReady")
    end)
    run("enable flashes", "Enabling flashes for the reload storm check.", function(ctx) ctx.state.prefChanged = true flashes(true) end)
    settings({weather = "thunderstorm", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2})
    practice("cop", true)
    go()
    awaitStormEffects()
    run("unload arcade", "Unloading the arcade extension during the storm.", function(ctx)
      requireStorm(ctx)
      local playerSettings = require("copsAndRobbers/playerSettings")
      local ok, saved = pcall(jsonReadFile, playerSettings.FILE)
      local current = playerSettings.load(ok and saved or nil)
      ctx.state.reloadRoute = current.route
      local changed = current.route == "never" and "always" or "never"
      copsAndRobbers.ui({action = "setting", key = "route", value = changed})
      local readOk, written = pcall(jsonReadFile, playerSettings.FILE)
      assert(readOk and type(written) == "table" and written.route == changed, "could not save test route preference")
      ctx.state.reloadPreferences = playerSettings.load(written)
      ctx.state.unloaded = "arcade"
      resetHudSample(ctx.state)
      extensions.unload("arcade")
    end)
    wait(1, nil, "Waiting one second for the extensions to unload before checking cleanup.")
    run("inspect after unload", "Checking that the storm and handlers were cleaned up.", function(ctx)
      local a, c = loaded("arcade"), loaded("copsAndRobbers")
      ctx.check("extensions unloaded", not a and not c, "arcade=" .. tostring(a) .. ", copsAndRobbers=" .. tostring(c))
      remainingObjects(ctx, false)
      checkDry(ctx, "grip after unload")
      checkEnvironment(ctx, "environment after unload")
      checkHandlers(ctx, false)
    end)
    ask("storm vanished", "Did the storm vanish cleanly, without errors on screen?", "Check that the storm disappeared without errors, then answer within five minutes.")
    local refresh = {
      {"cnr_mode", function(data) return type(data.version) == "string" and data.version ~= "" end},
      {"cnr_myColor", function(data, s) return data.error == nil and data.hex == s.reloadTestColour end},
      {"cnr_rules", function(data) return type(data.carMode) == "string" end},
      {"cnr_lobby", function(data)
        return type(data.online) == "number" and data.online >= 1 and type(data.practice) == "string" and data.practice ~= ""
      end},
      {"cnr_stationList", function(data) return type(data.map) == "string" and type(data.stations) == "table" end},
    }
    local function reloadAndObserve(name, check)
      poll("reload " .. name, 20, "Waiting for the old HUD to disappear, then reloading and checking the rendered practice lobby and colour.", function(ctx)
        local s = ctx.state
        onSameConnection(s)
        assert(s.panel.phase == "running", "practice is no longer running")
        local received = s.hudRefresh
        if s.unloaded then
          local sample = sampleHud(ctx)
          if not sample or sample.visible ~= false then return end
          resetHudSample(s)
          received.loading = true
          extensions.load(name)
          assert(loaded("arcade") and loaded("copsAndRobbers"), "both extensions should be loaded")
          if name == "arcade" then
            ctx.pass("reload", "arcade and copsAndRobbers loaded")
          else
            assert(arcade == received.manager, "direct game reload replaced the arcade manager")
          end
          checkHandlers(ctx, true)
          s.unloaded = nil
          return
        end
        for _, reply in ipairs(refresh) do
          if not received[reply[1]] then
            if ctx.say then ctx.say("Waiting for " .. reply[1] .. " after " .. name .. " reload") end
            return
          end
        end
        if not received.observing then
          resetHudSample(s)
          received.observing = true
        end
        local sample = sampleHud(ctx)
        local lobby = received.cnr_lobby
        if not sample or not sample.visible or sample.status ~= "Practice round: " .. lobby.practice
            or sample.online ~= tostring(lobby.online) .. " online" or sample.colour ~= s.reloadTestColour then
          if ctx.say then ctx.say("Waiting for the rendered practice lobby and saved colour after " .. name .. " reload") end
          return
        end
        ctx.pass(check, "Practice lobby, online count and saved colour rendered after " .. name .. " reload")
        return true
      end, function(ctx)
        local s = ctx.state
        onSameConnection(s)
        local received = {manager = arcade}
        s.hudRefresh = received
        for _, reply in ipairs(refresh) do
          local event, valid = reply[1], reply[2]
          ctx.listen(event, function(data)
            if s.hudRefresh ~= received or not received.loading then return end
            local prior = received[event]
            local current = type(data) == "table" and valid(data, s) and data or nil
            received[event] = current
            if received.observing and (not current or (event == "cnr_lobby" and
                (prior.online ~= current.online or prior.practice ~= current.practice))) then
              received.observing = false
              resetHudSample(s)
            end
          end)
        end
        if name == "copsAndRobbers" then
          s.unloaded = name
          resetHudSample(s)
          extensions.unload(name)
        end
        assert(s.unloaded == name and not loaded("copsAndRobbers"), "game extension did not unload")
        assert(loaded("arcade") == (name == "copsAndRobbers"), "unexpected arcade manager state after unload")
      end)
    end
    local function checkPreferences(ctx, check)
      local loadedPrefs, i = nil, 1
      while true do
        local key, value = debug.getupvalue(copsAndRobbers.onUpdate, i)
        if not key then break end
        if key == "prefs" then loadedPrefs = value break end
        i = i + 1
      end
      assert(type(loadedPrefs) == "table", "reloaded onUpdate has no preferences upvalue")
      local expected, differences = ctx.state.reloadPreferences, {}
      for key, value in pairs(expected) do
        if loadedPrefs[key] ~= value then differences[#differences + 1] = key end
      end
      for key in pairs(loadedPrefs) do
        if expected[key] == nil then differences[#differences + 1] = key end
      end
      table.sort(differences)
      ctx.check(check, #differences == 0,
        "source: reloaded onUpdate preferences; " .. (#differences == 0 and "all keys match" or "different keys: " .. table.concat(differences, ", ")))
    end
    reloadAndObserve("arcade", "HUD state after reload")
    run("local preferences kept after reload", "Checking the preferences loaded by the arcade reload.", function(ctx)
      checkPreferences(ctx, "local preferences kept after reload")
    end)
    reloadAndObserve("copsAndRobbers", "HUD state after direct game reload")
    run("local preferences kept after direct reload", "Checking the preferences loaded by the direct game reload.", function(ctx)
      checkPreferences(ctx, "local preferences kept after direct reload")
    end)
    poll("restore saved colour", 15, "Restoring the original colour through the HUD and checking the server reply.", function(ctx)
      local s = ctx.state
      onSameConnection(s)
      local reply = s.reloadColorReply
      if not reply then return end
      assert(reply.error == nil, tostring(reply.error))
      if reply.hex ~= s.reloadColorBackup.hex then return end
      s.reloadColorBackup = nil
      ctx.pass("restore saved colour", "Server confirmed the original colour")
      return true
    end, function(ctx)
      local s = ctx.state
      s.reloadColorReply = nil
      onSameConnection(s)
      setColour(s.reloadColorBackup.hex)
    end)
    finishRound("stop")
    practice("cop", true, "practice after reload")
    run("stop reloaded practice", "Stopping the practice after the reload.", function(ctx) cleanup(ctx, true) end)
    awaitIdle("reloaded practice idle")
    run("check player car after reload", "Checking for the known missing-car issue after the reload.", function(ctx)
      if not be:getPlayerVehicle(0) then ctx.note("Player car is missing after the reload (known issue #124).") end
    end)
  end

  areas_.rig = function()
    group = "#12 spectating with a rig"
    local carPrompt = helpers.ask(group .. " / replace missing car", "Your car was removed by the reload check (known issue #124). Spawn any car and get in, then press Pass.", 300)
    carPrompt.description = "If your car is missing after reload, spawn one and get in, then press Pass within five minutes."
    local promptPoll, carPresent = carPrompt.poll, false
    carPrompt.enter = function(ctx)
      carPresent = be:getPlayerVehicle(0) ~= nil
      if carPresent then ctx.note("Player car is present after the reload; no replacement needed.") end
    end
    carPrompt.poll = function(ctx)
      if carPresent then return true end
      if promptPoll then return promptPoll(ctx) end
    end
    add(carPrompt, true)
    run("spawn rig", "Spawning a truck and a trailer lined up behind it; on a level with a rig spot you are moved there first and the truck stands 25 m ahead.", function(ctx)
      local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
      local spot = currentSpots() and currentSpots().rig
      local d, p
      if spot then
        placeCars(ctx, {{obj = car, spot = spot}})
        p, d = groundPose(spot, 25)
      else
        local direction = car:getDirectionVector()
        d = vec3(direction.x, direction.y, 0):normalized()
        p = car:getPosition() + d:cross(vec3(0, 0, 1)) * 15
      end
      local truck = assert(core_vehicles.spawnNewVehicle("us_semi", {pos = p, rot = quatFromDir(d), autoEnterVehicle = false}), "truck spawn failed")
      ctx.state.spawnedTruckId = truck:getID()
      local trailer = assert(core_vehicles.spawnNewVehicle("dryvan", {pos = p, rot = quatFromDir(d), autoEnterVehicle = false}), "trailer spawn failed")
      ctx.state.spawnedTrailerId = trailer:getID()
      local truckDirection = truck:getDirectionVector()
      local dTruck = vec3(truckDirection.x, truckDirection.y, 0):normalized()
      local truckPos = truck:getPosition()
      local trailerPos = truckPos - dTruck * 13
      trailerPos.z = truckPos.z + 1
      local q = quatFromDir(-dTruck, vec3(0, 0, 1))
      trailer:setPositionRotation(trailerPos.x, trailerPos.y, trailerPos.z, q.x, q.y, q.z, q.w)
    end)
    run("hitch rig automatically", "Moving the trailer coupler to the truck's hitch and coupling the rig.", function(ctx)
      local s = ctx.state
      local truck, trailer = be:getObjectByID(s.spawnedTruckId), be:getObjectByID(s.spawnedTrailerId)
      local ok, err = pcall(alignRig, truck, trailer)
      s.autoHitchTried = ok
      if ok then
        truck:queueLuaCommand("beamstate.activateAutoCoupling()")
      else
        ctx.note("Could not place the trailer at the hitch (" .. tostring(err) .. "); asking for a manual hitch.")
      end
    end)
    poll("rig hitched automatically", 15, "Waiting up to ten seconds for the truck and trailer to couple; if they do not, you hitch by hand.", function(ctx)
      local s = ctx.state
      if not s.autoHitchTried then return true end
      local truck = be:getObjectByID(s.spawnedTruckId)
      local trailer = trailerOf(truck)
      if trailer and trailer:getID() == s.spawnedTrailerId then
        s.autoHitched = true
        ctx.note("The spawned rig coupled by itself.")
        be:enterVehicle(0, truck)
        return true
      end
      if ctx.elapsed() >= 10 then
        ctx.note("The spawned rig did not couple within 10 s; asking for a manual hitch.")
        return true
      end
    end)
    when(function(ctx) return not ctx.state.autoHitched end, function()
      ask("hitch spawned rig", "Get in the truck and reverse onto the trailer to hitch it (or press the couple key). Then drive a little so the rig stands at an angle, and press Pass.", "Hitch the spawned rig and drive it to an angle, then press Pass within five minutes.", 300)
    end)
    when(function(ctx) return ctx.state.autoHitched == true end, function()
      ask("bend the hitched rig", "The truck and trailer are hitched and you are in the truck. Drive on into the open paddock and turn until the trailer clearly stands at an angle (15 degrees or more), then stop and press Pass.", "Drive the hitched rig into the open and turn until the trailer stands at a clear angle, then press Pass within five minutes.", 300)
    end)
    run("check spawned hitch", "Checking that the spawned truck is hitched to its trailer.", function(ctx)
      local truck = be:getPlayerVehicle(0)
      local trailer = trailerOf(truck)
      if not truck or truck:getID() ~= ctx.state.spawnedTruckId or not trailer or trailer:getID() ~= ctx.state.spawnedTrailerId then
        error("rig not hitched", 0)
      end
      ctx.pass("rig hitched", "spawned truck and trailer are coupled")
    end)
    run("record hitch and poses", "Recording the hitched rig and its position.", function(ctx)
      local truck = be:getObjectByID(ctx.state.spawnedTruckId)
      local trailer = trailerOf(truck)
      assert(trailer and trailer:getID() == ctx.state.spawnedTrailerId, "the spawned truck is no longer hitched to its trailer; skipping rig practice")
      ctx.state.truckPose, ctx.state.trailerPose = pose(truck), pose(trailer)
      local bend = math.abs((ctx.state.truckPose.heading - ctx.state.trailerPose.heading + 180) % 360 - 180)
      ctx.check("rig stands at an angle", bend >= 10, string.format("truck and trailer differ by %.0f degrees", bend))
      ctx.pass("original coupling", truck:getID() .. " -> " .. trailer:getID())
    end)
    practice("cop", true)
    go()
    wait(5, nil, "Watching the spectator chase for five seconds before ending the round.")
    finishRound("end", function(ctx)
      local truck, trailer = restoredRig(ctx.state)
      return truck ~= nil and trailer ~= nil
    end)
    poll("inspect restored rig", 15, "Waiting up to 15 seconds for the game to hitch the restored trailer again, then checking the rig's position and angle.", function(ctx)
      local truck, trailer = restoredRig(ctx.state)
      if not truck then
        ctx.state.coupledAt = nil
        return
      end
      if truck:getID() ~= ctx.state.spawnedTruckId or trailer:getID() ~= ctx.state.spawnedTrailerId then ctx.state.coupledAt = nil end
      ctx.state.spawnedTruckId, ctx.state.spawnedTrailerId = truck:getID(), trailer:getID()
      ctx.state.coupledAt = ctx.state.coupledAt or ctx.t
      if ctx.t - ctx.state.coupledAt < 1 then return end
      ctx.state.coupledAt = nil
      ctx.pass("restored coupling", truck:getID() .. " -> " .. trailer:getID())
      checkPose(ctx, "restored truck", truck, ctx.state.truckPose)
      checkPose(ctx, "restored trailer", trailer, ctx.state.trailerPose)
      return true
    end)
    ask("pull away", "Drive the truck away: does the trailer follow?", "Drive the restored truck away and answer whether the trailer follows within five minutes.")

    group = "#12 driving with a rig"
    ask("hitch rig", "Re-hitch the rig if needed, then Pass.", "Re-hitch the rig if needed, then press Pass within five minutes.")
    run("spawn spare and save IDs", "Spawning a spare vehicle and recording the vehicle IDs.", function(ctx)
      local truck = be:getPlayerVehicle(0)
      local trailer = trailerOf(truck)
      assert(trailer, "no trailer coupled to the player's truck; skipping driving practice")
      local offset = truck:getDirectionVector():cross(truck:getDirectionVectorUp()) * 10
      local spare = core_vehicles.spawnNewVehicle("covet", {
        pos = truck:getPosition() + offset + vec3(0, 0, 0.5),
        rot = quatFromDir(truck:getDirectionVector()), autoEnterVehicle = false,
      })
      local s = ctx.state
      s.truckId, s.trailerId, s.spareId = truck:getID(), trailer:getID(), spare:getID()
      ctx.note(string.format("lobby truck %d, trailer %d, spare %d", s.truckId, s.trailerId, s.spareId))
    end)
    settings({trafficPerPlayer = 3})
    practice("cop", false)
    poll("round vehicles ready", 30, "Waiting up to 30 seconds for at least two other round vehicles to spawn.", function(ctx)
      local car = be:getPlayerVehicle(0)
      local trailer, spare = be:getObjectByID(ctx.state.trailerId), be:getObjectByID(ctx.state.spareId)
      local others = be:getObjectCount() - (car and 1 or 0) - (trailer and 1 or 0) - (spare and 1 or 0)
      return car and others >= 2
    end)
    run("inspect round vehicles", "Checking the vehicles spawned for the round.", function(ctx)
      local s = ctx.state
      local car = be:getPlayerVehicle(0)
      local id = car and car:getID()
      local trailer, spare = be:getObjectByID(s.trailerId), be:getObjectByID(s.spareId)
      ctx.check("trailer and spare removed", not trailer and not spare,
        "trailer present=" .. tostring(trailer ~= nil) .. ", spare present=" .. tostring(spare ~= nil))
      ctx.check("player kept lobby id", id == s.truckId, s.truckId .. " -> " .. tostring(id))
      local others = be:getObjectCount() - (car and 1 or 0) - (trailer and 1 or 0) - (spare and 1 or 0)
      ctx.check("AI and traffic vehicles", others >= 2, others .. " other vehicles")
    end)
    go()
    wait(5, nil, "Waiting five seconds during the chase before ending the round.")
    finishRound("end")
    run("inspect player's round car", "Checking that the player kept the round car.", function(ctx)
      local car = be:getPlayerVehicle(0)
      local id = car and car:getID()
      ctx.check("kept round car", id == ctx.state.truckId, ctx.state.truckId .. " -> " .. tostring(id))
      ctx.state.rigComplete = true
    end)
  end

  areas_.throttle = function()
    group = "#12 throttle"
    local dusk = {weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopterArrivalSeconds = 0, helicopterRefuelSeconds = 0, runnerCountdownSeconds = 3, headStartSeconds = 7}
    settings(dusk)
    practice("cop", false)
    local hold = 'input.event("throttle", 1, 2) input.event("parkingbrake", 0, 2) input.event("brake", 0, 2)'
    go(function(ctx)
      local s = ctx.state
      local car = assert(be:getPlayerVehicle(0), "no player vehicle at go")
      s.throttleId, s.goAt, s.lastFrameAt = car:getID(), ctx.t, ctx.t
      s.releaseIndex = #ctx.events("cnr_release") + 1
      s.startPos = car:getPosition()
      s.lastPos, s.maxFrame, s.beforeRelease, s.firstMove = s.startPos, 0, 0, nil
      s.jump = nil
      car:queueLuaCommand(hold)
    end)
    poll("hold from go", 20, "Holding the throttle until five seconds after release or movement; do not touch the controls.", function(ctx)
      local s = ctx.state
      if ctx.say then ctx.say("Sampling throttle and vehicle position.") end
      local car = assert(be:getObjectByID(s.throttleId), "held vehicle disappeared")
      car:queueLuaCommand(hold)
      local pos = car:getPosition()
      local distance = pos:distance(s.startPos)
      local released = ctx.events("cnr_release")[s.releaseIndex]
      if not released then s.beforeRelease = math.max(s.beforeRelease, distance) end
      if distance > 0.1 and not s.firstMove then s.firstMove = ctx.t - s.goAt end
      local moved = pos:distance(s.lastPos)
      local dt = ctx.t - s.lastFrameAt
      local limit = math.max(3, car:getVelocity():length() * dt * 1.5 + 1)
      if moved > limit and not s.jump then
        s.jump = string.format("%.3f m in %.3f s, limit %.3f m", moved, dt, limit)
      end
      s.maxFrame = math.max(s.maxFrame, moved)
      s.lastPos, s.lastFrameAt = pos, ctx.t
      local sampleStart = released and released.at or (s.firstMove and s.goAt + s.firstMove)
      if s.firstMove and released then sampleStart = math.min(released.at, s.goAt + s.firstMove) end
      if not sampleStart or ctx.t - sampleStart < 5 then return end
      local release = released and released.at - s.goAt
      ctx.check("held in slot until cop release", release and s.beforeRelease <= 0.1,
        string.format("maximum displacement %.3f m before release at %s s", s.beforeRelease, tostring(release)))
      ctx.check("drives after release", release and s.firstMove and s.firstMove >= release, "first movement at " .. tostring(s.firstMove) .. " s")
      ctx.check("no second teleport", not s.jump, s.jump or string.format("largest frame %.3f m", s.maxFrame))
      ctx.note("First movement over 0.1 m after go: " .. tostring(s.firstMove) .. " s")
      cleanup(ctx, true)
      return true
    end)
    awaitIdle("idle after throttle release")
  end

  areas_.helicopter = function()
    group = "#12 helicopter at dusk"
    when(noSpots, function()
      ask("drive downtown", "Drive downtown, near a hillside, then Pass.", "Drive downtown near a hillside, then press Pass within five minutes.")
    end)
    settings({weather = "clear", timeOfDay = "sunset", dayLength = "fast", helicopter = true,
      helicopterArrivalSeconds = 0, helicopterRefuelSeconds = 0, runnerCountdownSeconds = 0, headStartSeconds = 0})
    practice("cop", false)
    go()
    when(onSpots, function()
      awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
      run("place at helicopter spot", "Placing you downtown next to the tallest tower and the AI runner 80 m ahead of you.", function(ctx)
        local spot = currentSpots().helicopter
        placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot}, {obj = aiRunner(), spot = spot, ahead = 80}})
      end)
    end)
    ask("roof and hillside clearance", "Chase toward the hillside and over roofs: does the helicopter clear roofs and slopes smoothly, then settle back?", "Chase near roofs and the hillside and answer about helicopter clearance within five minutes.")
    ask("searchlight at dusk", "At dusk, do the searchlight, glare and beam brighten together over about one second?", "Watch the helicopter searchlight at dusk and answer about its transition within five minutes.")
    ask("HUD readability", "Are the HUD and announcements readable, with no clipped text, and no invisible area swallowing clicks?", "Inspect the HUD and announcements and answer about readability and clicks within five minutes.")
    finishRound("stop")
  end

  areas_.howtoplay = function()
    group = "#12 How to play"
    ask("saved layout", "In the BeamNG layout editor, enlarge the HUD and move and resize How to play. Save, close and reopen How to play: does it return to the saved rectangle?", "Resize and save the HUD layout, reopen How to play, and answer within ten minutes.", 600)
  end

  areas_.daylight = function()
    group = "#12 daylight sight"
    settings({weather = "clear", timeOfDay = "noon", sightMaxMeters = SIGHT_MAX, dayLength = "off", weatherChanges = false})
    when(noSpots, function()
      practice("cop", false)
      run("record sight lines", "Starting the daylight sight recording before GO, so every sight change is captured.", captureSight)
      go()
      ask("stop on straight", "Drive to an open road that runs straight for at least 260 m behind your car and stop facing along it. Press Pass when stopped.", "Stop on an open road with at least 260 m of straight road behind you, then press Pass within five minutes.")
      awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
        run("freeze AI", "Placing the AI runner behind you and freezing all AI cars.", function(ctx)
          local ai = require("copsAndRobbers/ai")
          local entries = ai.objects()
          local runner
          for _, entry in ipairs(entries) do if entry.role == "runner" then runner = entry.obj break end end
          assert(runner, "AI runner missing")
          local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
          local facing = car:getDirectionVector()
          local d = vec3(facing.x, facing.y, 0):normalized()
          local p = car:getPosition() - d * 260
          local origin = vec3(p.x, p.y, p.z + 200)
          local distance = castRayStatic(origin, vec3(0, 0, -1), 400)
          assert(type(distance) == "number" and distance >= 0 and distance < 400, "no ground below AI runner")
          p.z = origin.z - distance + 0.5
          local rotation = quatFromDir(d, vec3(0, 0, 1))
          if spawn and spawn.safeTeleport then
            spawn.safeTeleport(runner, p, rotation)
          else
            runner:setPositionRotation(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w)
          end
          freezeAI(ctx, entries)
        end)
        ask("look back", "The AI runner now stands 260 m behind you. Look ahead, then directly back: does sight acquire on the look back?", "Look ahead and then back at the frozen runner, and answer within five minutes.")
        ask("side street", "The AI runner is frozen. Drive to a spot where it stands 200–400 m down an open side street, then look toward it and away: is sight acquired, then lost after grace? Put the car behind a wall and orbit the camera over it: still no sight?", "Test sight along a side street and behind a wall while the runner is frozen, then answer within five minutes.")
        run("unfreeze AI", "Returning the AI cars to normal control.", unfreezeAI)
      finishRound("stop")
    end)
    local function human() return "human" end
    local function legRound(label, key, question, description, check, extra)
      group = "#12 daylight sight " .. label
      when(onSpots, function()
        practice("cop", false)
        run("record sight lines", "Starting the sight recording before GO, so every sight change is captured.", captureSight)
        go()
        awaitAI("runner", "Waiting up to 15 seconds for release and the AI runner to be ready.")
        run("freeze all AI", "Freezing all AI cars before anything is moved.", function(ctx) freezeAI(ctx, require("copsAndRobbers/ai").objects()) end)
        run("place at " .. label .. " spot", "Placing your car and the frozen AI runner at the " .. label .. " spot, right after release so the game keeps the move.", function(ctx)
          local spot = currentSpots()[key]
          placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot.player}, {obj = aiRunner(), spot = spot.runner}})
        end)
        settle("settle at " .. label .. " spot")
        if extra then extra() end
        if label ~= "side" then waitSightOut("wait until out of sight", human) end
        run("mark " .. label .. " sight", "Starting to watch the sight lines for the " .. label .. " test.", markSight)
        ask(label .. " sight", question, description)
        run("check " .. label .. " sight", "Checking the recorded sight lines for the " .. label .. " test.", check)
        run("unfreeze AI", "Returning the AI cars to normal control.", unfreezeAI)
        finishRound("stop")
      end)
    end
    legRound("look-back", "lookBack", "The AI runner stands 260 m behind you. Look ahead, then directly back: does sight acquire on the look back?",
      "Look ahead and then back at the frozen runner, and answer within five minutes.", function(ctx)
        local facingAway = lastSightState(ctx, "human", ctx.state.sightMark) ~= "in"
        local seen = sightSince(ctx, "cop human: runner in sight") ~= nil
        ctx.check("look-back sight", facingAway and seen, not facingAway and "cop human still saw the runner while facing away from it"
          or seen and "cop human acquired the runner when looking back" or "cop human did not acquire the runner when looking back")
      end, function()
        poll("AI stays put", 10, "Watching the frozen AI cars for three seconds to see that none of them moves.", function(ctx)
          if ctx.elapsed() < 3 then return end
          local worst, count = 0, 0
          for id, start in pairs(ctx.state.aiStart) do
            local car = be:getObjectByID(id)
            worst = math.max(worst, car and car:getPosition():distance(start) or math.huge)
            count = count + 1
          end
          ctx.check("AI stays put", count > 0 and worst < 1, string.format("largest move %.2f m in 3 s, %d AI cars", worst, count))
          return true
        end, function(ctx)
          ctx.state.aiStart = {}
          for id in pairs(ctx.state.frozenAI or {}) do ctx.state.aiStart[id] = be:getObjectByID(id):getPosition() end
        end)
      end)
    legRound("side", "side", "Your car now faces across the road; the runner stands 260 m to your right. Look forward, then right at the runner, then forward again.",
      "Look forward, right at the runner and forward again, then answer within five minutes.", function(ctx)
        local seen = sightSince(ctx, "cop human: runner in sight")
        local lost = seen and sightSince(ctx, "cop human: runner out of sight", seen)
        ctx.check("side sight", lost ~= nil, lost and "cop human saw the runner when looking right and lost it when looking forward"
          or seen and "cop human saw the runner but did not lose it when looking forward" or "cop human did not see the runner when looking right")
      end)
    legRound("wall", "wall", "The runner stands 130 m away behind an embankment. Look toward it and orbit the camera over the embankment: is the runner still unseen?",
      "Look toward the runner and orbit the camera over the embankment, then answer within five minutes.", function(ctx)
        local reported = lastSightState(ctx, "human") ~= nil
        local unseen = reported and lastSightState(ctx, "human", ctx.state.sightMark) ~= "in" and sightSince(ctx, "cop human: runner in sight") == nil
        ctx.check("wall sight", unseen, not reported and "no human sight report arrived in this round"
          or unseen and "cop human did not see the runner through the embankment" or "cop human saw the runner through the embankment")
      end)
  end

  areas_.night = function()
    local darkGroup = "#12 night sight dark"
    local function noteDarkPositions(ctx, stage, runnerId, copId, targets)
      local function xyz(p) return string.format("(%.1f,%.1f,%.1f)", p.x, p.y, p.z) end
      local function position(role, id)
        if not id then return role .. " unavailable" end
        local car = be:getObjectByID(id)
        local pos = car and car:getPosition()
        local target = targets and targets[id]
        local text = role .. " " .. id .. " at " .. (pos and xyz(pos) or "missing")
        if target then
          text = text .. " target " .. xyz(target)
          if pos then text = text .. string.format(" off %.1f m", pos:distance(target)) end
        end
        return text
      end
      local rows = {position("runner", runnerId)}
      if copId then
        rows[2] = position("cop", copId)
      else
        -- Until range measurement selects a cop, any registered cop could be the one placed.
        for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
          if entry.role == "cop" then rows[#rows + 1] = position("cop", entry.obj:getID()) end
        end
        if #rows == 1 then rows[2] = "cop unavailable" end
      end
      ctx.note("Dark road " .. stage .. ": " .. table.concat(rows, "; "))
    end
    local function noteCurrentDarkPositions(ctx, stage)
      local runner = be:getPlayerVehicle(0)
      noteDarkPositions(ctx, stage, runner and runner:getID())
    end
    local function beforeDarkGo(ctx)
      noteCurrentDarkPositions(ctx, "before GO")
      ctx.state.noteDarkRelease = noteCurrentDarkPositions
    end

    group = "#12 night sight"
    settings({weather = "clear", timeOfDay = "night", sightMaxMeters = SIGHT_MAX, dayLength = "off", helicopter = false, weatherChanges = false})
    local function saveHeadlights(label)
      poll(label, 5, "Reading your vehicle's current headlight state before changing it.", function(ctx)
        local car = be:getPlayerVehicle(0)
        if not car then return true end
        local saved = ctx.state.nightHeadlights and ctx.state.nightHeadlights[car:getID()]
        return saved and saved.car == car and saved.lights ~= nil
      end, function(ctx)
        local car = be:getPlayerVehicle(0)
        if not car then return end
        local s, id = ctx.state, car:getID()
        s.nightHeadlights = s.nightHeadlights or {}
        local saved = s.nightHeadlights[id]
        if saved and saved.car == car then return end
        saved = {car = car}
        s.nightHeadlights[id] = saved
        local token = tostring(saved)
        local previous, reader = _G.cnrNightHeadlightReading, s.nightHeadlightReader
        if reader and previous == reader.callback then previous = reader.previous end
        local function receive(reply, lights)
          if reply ~= token then return end
          if lights == 0 or lights == 1 or lights == 2 then saved.lights = lights end
        end
        s.nightHeadlightReader = {callback = receive, previous = previous}
        _G.cnrNightHeadlightReading = receive
        car:queueLuaCommand(string.format(
          "local lights = electrics.values.lights_state " ..
            "if lights == 0 or lights == 1 or lights == 2 then obj:queueGameEngineLua(%q .. lights .. ') end') end",
          string.format("if cnrNightHeadlightReading then cnrNightHeadlightReading(%q, ", token)))
      end)
    end
    local function nightRound(fn)
      saveHeadlights("save headlights before practice")
      practice("runner", false)
      run("record night sight lines", "Starting the night sight recording before GO, so every sight change is captured.", function(ctx)
        captureSight(ctx, options and options.sightProbeName)
      end)
      local dark = group == darkGroup
      go(nil, dark and beforeDarkGo)
      awaitAI("cop", "Waiting up to 15 seconds for release and the AI cops to be ready.")
      run("freeze AI", "Freezing the AI cops so they will not chase you during the night test.", function(ctx)
        local cops = {}
        for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do if entry.role == "cop" then cops[#cops + 1] = entry end end
        if dark then noteCurrentDarkPositions(ctx, "AI ready, before freeze") end
        assert(#cops > 0, "AI cops missing")
        freezeAI(ctx, cops)
      end)
      saveHeadlights("save headlights")
      fn()
      run("unfreeze AI", "Returning the AI cops to normal control.", unfreezeAI)
      finishRound("stop")
    end
    when(noSpots, function()
      nightRound(function()
        local sample = helpers.ask(group .. " / sample night ranges",
          "Sample with lamps off under a streetlight, then in darkness with lamps off and with low beams on. Press Pass after sampling all three.", 300)
        sample.description = "Drive through the lit and dark areas with the requested lamp states, then press Pass within five minutes."
        sample.enter = function(ctx)
          ctx.state.nightRanges = {}
          ctx.state.samplingNightRanges = true
        end
        local skipSample = sample.onTimeout
        sample.onTimeout = function(ctx)
          ctx.state.samplingNightRanges = nil
          skipSample(ctx)
          restoreNightHeadlights(ctx.state.nightHeadlights)
        end
        add(sample, true)
        local unavailable = "Press Skip when numeric readings are unavailable."
        local nightPrompt = helpers.ask(group .. " / night ranges", unavailable, 300)
        run("show captured lines", "Showing the recorded night sight ranges.", function(ctx)
          local s = ctx.state
          local ranges = s.nightRanges or {}
          s.samplingNightRanges, s.nightRanges = nil, nil
          local function fmt(key)
            local range = ranges[key]
            if not range then return "unavailable" end
            if range.min == range.max then return string.format("%.0f m", range.min) end
            return string.format("%.0f–%.0f m", range.min, range.max)
          end
          local summary = string.format("Streetlight, lamps off: %s. Dark, lamps off: %s. Dark, lamps on: %s.",
            fmt("lit"), fmt("dark"), fmt("lamps"))
          if s.sightProbeStatus then summary = s.sightProbeStatus .. " " .. summary end
          nightPrompt.question = summary .. "\n" .. (ranges.lit and ranges.dark and ranges.lamps
            and "Did the range shrink outside the streetlight and grow with low beam on?" or unavailable)
          ctx.note(nightPrompt.question)
          ctx.toast(nightPrompt.question, 30)
        end)
        nightPrompt.description = "Compare the recorded night sight ranges and answer within five minutes, or skip if ranges are unavailable."
        add(nightPrompt, true)
      end)
    end)
    local function pickCop(ctx)
      for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
        if entry.role == "cop" then return entry end
      end
      error("AI cop missing", 0)
    end
    local function nightCop(ctx) return ctx.state.night.copId end
    local function placeNight(ctx, key, copFacesAway)
      local night, spot = ctx.state.night, currentSpots()[key]
      placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = spot},
        {obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = not copFacesAway}})
    end
    local function lamps(ctx, on)
      local car = assert(be:getPlayerVehicle(0), "player vehicle missing")
      local saved = ctx.state.nightHeadlights and ctx.state.nightHeadlights[car:getID()]
      assert(saved and saved.car == car and saved.lights ~= nil, "headlight state was not saved for this vehicle")
      car:queueLuaCommand("electrics.setLightsState(" .. (on and 1 or 0) .. ")")
    end
    local function watch(label, description, expectSeen, name)
      poll(label, 8, description, function(ctx)
        local id = ctx.state.night.copId
        if expectSeen and ctx.state.stillSeen and ctx.state.stillSeen[tostring(id)] then
          ctx.skip(name, "the cop still saw the runner before the check, so it cannot show a change")
          return true
        end
        local seen = sightSince(ctx, "cop " .. id .. ": runner in sight") ~= nil or copState(ctx, id) == "in"
        if seen or ctx.elapsed() >= 5 then
          ctx.check(name, seen == expectSeen, "cop " .. id .. (seen and " reported" or " did not report") .. " the runner in sight within 5 s")
          return true
        end
      end, markSight)
    end
    group = darkGroup
    when(onSpots, function()
      nightRound(function()
        local function placeRunner(placeAndSwitchLamps)
          run("place at dark spot, lamps off", "Placing you in the dark with your lamps off, right after release.", function(ctx)
            local runnerId = assert(be:getPlayerVehicle(0), "player vehicle missing"):getID()
            noteDarkPositions(ctx, "after freeze, before runner placement", runnerId)
            placeAndSwitchLamps(ctx)
            noteDarkPositions(ctx, "after runner placement", runnerId, nil, ctx.state.placedTargets)
          end)
        end
        placeRunner(function(ctx)
          placeCars(ctx, {{obj = assert(be:getPlayerVehicle(0), "player vehicle missing"), spot = currentSpots().nightDark, preservePhysics = true}})
          lamps(ctx, false)
        end)
        run("measure night ranges", "Computing how far a cop sees in the dark and under a streetlight, and choosing a cop distance.", function(ctx)
          local s, spots = ctx.state, currentSpots()
          s.night = nil
          local runner = assert(be:getPlayerVehicle(0), "player vehicle missing")
          local cop = pickCop(ctx)
          local day, _, fog, precipitation = require("copsAndRobbers/sightConditions").sample(runner)
          local streetLights, visibility = require("arcade/streetLights"), require("copsAndRobbers/visibility")
          streetLights.beginMissionIndex()
          for _ = 1, 2000 do streetLights.advance() end
          local function street(spot) return streetLights.strength(groundPose(spot) + vec3(0, 0, 1), castRayStatic) end
          local darkStreet, litStreet = street(spots.nightDark), street(spots.nightLit)
          local darkOff = visibility.range(SIGHT_MAX, 1, 1, day, false, darkStreet, fog, precipitation)
          local darkOn = visibility.range(SIGHT_MAX, 1, 1, day, true, darkStreet, fog, precipitation)
          local litOff = visibility.range(SIGHT_MAX, 1, 1, day, false, litStreet, fog, precipitation)
          local detail = string.format("dark %.0f m lamps off and %.0f m on, lit %.0f m lamps off", darkOff, darkOn, litOff)
          local distance = chooseNightDistance(darkOff, darkOn, litOff)
          if not distance then
            ctx.skip("night sight checks", "the night ranges leave no gap (" .. detail .. ")")
            return
          end
          for _, key in ipairs({"nightDark", "nightLit"}) do
            local from = groundPose(spots[key]) + vec3(0, 0, 1.5)
            local to = groundPose(spots[key], distance) + vec3(0, 0, 1.5)
            local length = from:distance(to)
            local hit = castRayStatic(from, (to - from):normalized(), length)
            if type(hit) ~= "number" or hit < length - 0.5 then
              ctx.skip("night sight checks", "the line of sight between runner and cop is blocked at the " .. key .. " spot")
              return
            end
          end
          s.night = {copId = cop.id, copVehicleId = cop.obj:getID(), distance = distance}
          ctx.note(string.format("Night ranges: %s; cop placed %.0f m from the runner.", detail, distance))
        end)
        when(onNight, function()
          run("place the cop", "Placing the frozen cop down the road, facing you.", function(ctx)
            local night, spot = ctx.state.night, currentSpots().nightDark
            local runner = assert(be:getPlayerVehicle(0), "player vehicle missing")
            noteDarkPositions(ctx, "before cop placement", runner:getID(), night.copVehicleId, ctx.state.placedTargets)
            placeCars(ctx, {{obj = runner, spot = spot, keep = true},
              {obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = true}})
            noteDarkPositions(ctx, "after cop placement", runner:getID(), night.copVehicleId, ctx.state.placedTargets)
          end)
          settle("settle at dark spot", function(ctx, stage)
            local placed = ctx.state.placed
            noteDarkPositions(ctx, stage, placed[1], placed[2], ctx.state.placedTargets)
          end)
          waitSightOut("wait until the cop lost sight", nightCop)
          watch("dark, lamps off: cop must not see", "Watching for five seconds that the cop does not see you in the dark with your lamps off.", false, "dark, lamps off: cop out of sight")
          run("lamps on in the dark", "Switching your lamps on.", function(ctx) lamps(ctx, true) end)
          watch("dark, lamps on: cop must see", "Waiting up to five seconds for the cop to see you with your lamps on.", true, "dark, lamps on: cop in sight")
          run("lamps off", "Switching your lamps off again.", function(ctx) lamps(ctx, false) end)
        end)
      end)
    end)
    group = "#12 night sight lit"
    when(onNight, function()
      nightRound(function()
        run("pick the cop", "Choosing the frozen cop for this round; the AI cars are new each round.", function(ctx)
          local cop = pickCop(ctx)
          ctx.state.night.copId, ctx.state.night.copVehicleId = cop.id, cop.obj:getID()
        end)
        run("place at lit spot, lamps off", "Placing you under the street lamp with your lamps off and the frozen cop facing away from you, right after release.", function(ctx)
          placeNight(ctx, "nightLit", true)
          lamps(ctx, false)
        end)
        settle("settle at lit spot")
        waitSightOut("wait until the cop lost sight", nightCop)
        run("turn the cop toward you", "Turning the frozen cop to face you; under the lamp it should now see you.", function(ctx)
          local night, spot = ctx.state.night, currentSpots().nightLit
          placeCars(ctx, {{obj = assert(be:getObjectByID(night.copVehicleId), "AI cop missing"), spot = spot, ahead = night.distance, reversed = true}})
        end)
        settle("settle after the turn")
        watch("lit, lamps off: cop must see", "Waiting up to five seconds for the cop to see you under the street lamp.", true, "lit, lamps off: cop in sight")
      end)
    end)
  end

  areas_.sight = function()
    areas_.daylight()
    areas_.night()
  end

  areas_.mapchange = function()
    group = "#73 map change"
    run("enable flashes", "Enabling flashes for the map-change storm check.", function(ctx) ctx.state.prefChanged = true flashes(true) end)
    settings(function(s)
      return {weather = "thunderstorm", timeOfDay = "night", weatherChanges = false, lightningMinSeconds = 2, lightningMaxSeconds = 2, runnerCountdownSeconds = 0, headStartSeconds = 0, catchHoldSeconds = 3600, carMode = s.saved.carMode == "evolving" and "random" or nil}
    end)
    practice("cop", true)
    go()
    awaitStormRunning()
    awaitStormEffects()
    run("leave server for Gridmap", "Leaving the server and loading Gridmap; you will be disconnected.", function(ctx)
      requireStorm(ctx)
      local s = ctx.state
      requireOriginalServer(s)
      local _, detail = originals(ctx)
      ctx.note("After leaving, check catchHoldSeconds is " .. tostring(s.saved.catchHoldSeconds) .. " and restore these original host settings: " .. detail)
      restoreSitOut(s)
      s.sittingOut = nil
      ctx.send("cnr_panel", {action = "close"})
      s.panelOpen = nil
      freeroam_freeroam.startFreeroam("/levels/gridmap_v2/info.json")
      s.leftServer = true
    end)
    local readySince
    poll("Gridmap loaded", 180, "Loading Gridmap after leaving the server and waiting up to three minutes for the map to settle.", function(ctx)
      local mission = getMissionFilename()
      local path = mission and mission:lower():gsub("^/+", ""):gsub("^levels/", "")
      if not (path and path:match("^gridmap_v2/") and scenetree.MissionGroup and be:getPlayerVehicle(0)) then
        readySince = nil
        return
      end
      readySince = readySince or ctx.t
      if ctx.t - readySince < 3 then return end
      local a, c = loaded("arcade"), loaded("copsAndRobbers")
      ctx.check("extensions after map change", a and c, "arcade=" .. tostring(a) .. ", copsAndRobbers=" .. tostring(c))
      remainingObjects(ctx, true)
      checkDry(ctx, "grip on Gridmap")
      checkEnvironment(ctx, "environment on Gridmap")
      local weather = arcade.conditions.weather()
      ctx.check("round weather cleared", weather == nil, "weather=" .. tostring(weather))
      ctx.pass("Gridmap loaded", mission)
      ctx.state.round = nil
      cleanup(ctx, true)
      return true
    end)
    ask("clean Gridmap", "Gridmap loaded cleanly: no rain, storm or errors?", "Check Gridmap for weather effects and errors, then answer within five minutes.")
  end

  for _, name in ipairs(areas) do
    assert(areas_[name], "unknown playtest area " .. tostring(name))
  end
  for _, name in ipairs(areas) do
    if name ~= "mapchange" then areas_[name]() end
  end

  group = "restore"
  run("restore local settings", "Restoring local flash and spectator preferences.", function(ctx)
    restoreSitOut(ctx.state)
    ctx.state.sittingOut = nil
    flashes(ctx.state.originalFlashes)
  end)
  settings(nil, true)

  for _, name in ipairs(areas) do
    if name == "mapchange" then areas_.mapchange() end
  end
  return steps
end
