local NOTICE = "AI cop 1: crash penalty 10s"
local ISSUER_CHECK = "Issuer sees the AI crash and ESCAPED"
local OBSERVER_CHECK = "Bystander returns to the lobby with the original car"
local DRIVE_FPS = 60
local STOPPED_MPS = 2

local function command(ctx, text, practiceRequest, practiceFixture)
  ctx.send("cnr_panel", {action="command", text=text, practiceRequest=practiceRequest, practiceFixture=practiceFixture})
end

local function listen(ctx)
  local s = ctx.state
  s.crashes, s.freezes, s.ends = {}, {}, {}
  ctx.listen("cnr_notice", function(d)
    if d.msg and d.msg:find("crash penalty", 1, true) then s.crashes[#s.crashes+1] = d end
  end)
  ctx.listen("cnr_penalty", function(d) s.freezes[#s.freezes+1] = d end)
  ctx.listen("cnr_roundEnd", function(d)
    if s.brakeTimer then s.endMs = s.brakeTimer:stop() end
    s.ends[#s.ends+1] = d
  end)
  ctx.listen("cnr_parkBystanderCars", function(d)
    if d.on then s.parked = true else s.unparkedAt = ctx.t end
  end)
  assert(not _G.cnr178Hud, "HUD reader already installed")
  s.hudToken = ctx.launch or tostring({})
  s.hudReader = function(token, sampledAt, waiting, escaped, crash, hud, announce, hidden, sittingOut)
    if token ~= s.hudToken then return end
    s.lastHudAt, s.lobby, s.sittingOut = sampledAt, waiting or sittingOut, sittingOut
    s.hud, s.announce, s.hidden = hud, announce, hidden
    s.escaped = s.escaped or escaped
    s.crashVisible = s.crashVisible or crash
  end
  _G.cnr178Hud = s.hudReader
  copsAndRobbers.ui({action="hello"})
end

local function readHud(ctx)
  local s = ctx.state
  if ctx.t < (s.nextRead or 0) then return end
  s.nextRead = ctx.t + 0.1
  local prefix = string.format("if cnr178Hud then cnr178Hud(%q, %.6f, ", s.hudToken, ctx.t)
  be:queueJS(string.format([[(() => {
    const visible = (selector, text) => Array.from(document.querySelectorAll(selector)).some(el =>
      el.getClientRects().length && getComputedStyle(el).visibility === "visible" &&
      (!text || el.innerText.trim() === text))
    const waiting = visible(".hud-lobby .status", "Waiting for the host to start a round")
    const sittingOut = visible(".hud-lobby .status", "You're sitting out")
    const escaped = visible(".hud-result .cnr-hud-title", "ESCAPED")
    const crash = visible(".hud-notices .notice span", %s)
    window.bngApi.engineLua(%s + [waiting, escaped, crash, visible(".cnr-hud"),
      visible(".cnr-fit-box .announce"), visible(".hud-tab"), sittingOut].join(",") + ") end")
  })()]], jsonEncode(NOTICE), jsonEncode(prefix)))
end

local function hudReady(ctx)
  local s = ctx.state
  readHud(ctx)
  if s.hidden and not s.unhid then
    s.unhid = true
    copsAndRobbers.ui({action="setting", key="hudHidden", value=false})
  end
  return s.lobby and s.hud and s.announce
end

local function readiness(ctx, detail)
  local s = ctx.state
  local msg = string.format("%s UI reply=%s HUD=%s announcements=%s lobby=%s hidden=%s", detail,
    tostring(s.lastHudAt ~= nil), tostring(s.hud), tostring(s.announce), tostring(s.lobby), tostring(s.hidden))
  if s.lastDiagnostic ~= msg then ctx.note(msg); s.lastDiagnostic = msg end
end

-- Compare the installed parts and tuning independently of a regenerated object ID
-- or the internal parts-tree representation used by the vehicle manager.
local function configuration(car)
  local data = core_vehicle_manager.getVehicleData(car:getID())
  local cfg = data and data.config
  if not cfg then return end
  local parts = cfg.partsTree and core_vehicle_partmgmt.partsTreeToPartsMap(cfg.partsTree) or cfg.parts
  if not parts or not next(parts) then return end
  local paints = MPHelpers and MPHelpers.getColorsFromVehObj and MPHelpers.getColorsFromVehObj(car)
  return {model=car:getJBeamFilename(), parts=parts, vars=cfg.vars or {}, paints=paints or cfg.paints or {}}
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function ownsMatchingCar(saved)
  for id in pairs(MPVehicleGE.getOwnMap()) do
    local car = be:getObjectByID(tonumber(id))
    if car and MPVehicleGE.isOwn(car:getID()) and same(saved, configuration(car)) then return true end
  end
  return false
end

local function velocity(car, z)
  car:applyClusterVelocityScaleAdd(car:getRefNodeId(), 0, 0, 0, z)
end

local function prepareIssuer(s)
  local cap = CppSettings and CppSettings.fpsLimitBackground
  if cap and cap > 0 and cap < DRIVE_FPS and CppSettings.fpsLimitBackgroundEnabled then
    s.previousFps = cap
    CppSettings.fpsLimitBackground = DRIVE_FPS
  end
  local preferences = require("copsAndRobbers/playerSettings")
  if preferences.load(jsonReadFile(preferences.FILE)).model then
    s.restoreModel = true
    copsAndRobbers.ui({action="setting", key="model", value=false})
  end
end

local function stopCop(s)
  if be:getObjectByID(s.copId) ~= s.cop then return end
  velocity(s.cop, 0)
  if not s.packetSpeed or s.packetSpeed > STOPPED_MPS then
    s.cop:queueLuaCommand("positionVE.getVehicleRotation()")
  end
end

-- BeamMP sends a smoothed, simulation-speed-scaled velocity from vehicle Lua.
-- The GE velocity immediately after applying an impulse can already be high
-- while the packets used by GetPositionRaw still show a stationary car.
local function watchPositionPackets(ctx, id)
  local s = ctx.state
  local send = positionGE.sendVehiclePosRot
  s.positionSender = send
  s.observePosition = function(data, gameId)
    send(data, gameId)
    if gameId ~= id or not MPGameNetwork.launcherConnected() or not MPVehicleGE.isOwn(id)
      or not MPVehicleGE.getServerVehicleID(id) then return end
    local packet = jsonDecode(data)
    local v = packet and packet.vel
    if not v then return end
    s.packetSpeed = math.sqrt(v[1]^2 + v[2]^2 + v[3]^2)
    if s.released then
      if #s.ends == 0 then
        s.lowestAfterRelease = math.min(s.lowestAfterRelease or math.huge, s.packetSpeed)
        if s.packetSpeed <= STOPPED_MPS and not s.stoppedMs then s.stoppedMs = s.brakeTimer:stop() end
      end
    elseif v[3] < 18 then
      s.movingSince = nil
    elseif not s.movingSince or ctx.t - s.lastPacketAt > 0.2 then
      s.movingSince = ctx.t
    end
    s.lastPacketAt = ctx.t
  end
  positionGE.sendVehiclePosRot = s.observePosition
end

local function speedText(speed)
  return speed and string.format("%.1f m/s", speed) or "missing"
end

local function observerCar(s)
  if s.fixtureId then
    local fixture = be:getObjectByID(s.fixtureId)
    if fixture == s.fixture then return fixture end
    return
  end
  local personal = require("copsAndRobbers/spectator").personalCar()
  if personal then return personal end
  -- A seated car is absent from personalCar() until BeamMP acknowledges its spawn.
  local seated = getPlayerVehicle(0)
  if seated and seated:getJBeamFilename() ~= "unicycle" and not MPVehicleGE.getVehicleByGameID(seated:getID()) then
    return seated
  end
  local config, found = core_vehicle_partmgmt.buildConfigFromString("/vehicles/covet/", "/vehicles/covet/DXi_M.pc", true)
  assert(found and config, "observer fixture configuration unavailable")
  config.cnr178Fixture = s.hudToken
  local car = assert(core_vehicles.spawnNewVehicle("covet", {autoEnterVehicle=false, config=config}), "observer fixture spawn failed")
  s.fixtureId, s.fixture = car:getID(), car
  return car
end

local function removeFixture(s)
  -- Registration can complete after cleanup starts. A player can also replace
  -- a vehicle's configuration while retaining the original BeamNG object.
  for key in pairs(MPVehicleGE.getOwnMap()) do
    local id = tonumber(key)
    local car = be:getObjectByID(id)
    local data = core_vehicle_manager.getVehicleData(id)
    if car and MPVehicleGE.isOwn(id) and data and data.config and data.config.cnr178Fixture == s.hudToken then
      car:delete()
      return true
    end
  end
end

local function cleanup(ctx)
  local s = ctx.state
  if s.previousFps and CppSettings.fpsLimitBackground == DRIVE_FPS then CppSettings.fpsLimitBackground = s.previousFps end
  if s.restoreModel then copsAndRobbers.ui({action="setting", key="model", value=true}) end
  if s.observePosition and positionGE and positionGE.sendVehiclePosRot == s.observePosition then
    positionGE.sendVehiclePosRot = s.positionSender
  end
  if _G.cnr178Hud == s.hudReader then _G.cnr178Hud = nil end
  if s.unhid then copsAndRobbers.ui({action="setting", key="hudHidden", value=true}) end
  if s.fixtureId and not removeFixture(s) then
    -- Runner results close when this callback returns. Record the uncertainty
    -- now, then report the eventual outcome in the engine log.
    ctx.fail("observer fixture cleanup", "No registered car with marker " .. s.hudToken .. " yet; waiting for restoration or registration")
    core_jobsystem.create(function(job)
      -- Allow the issuer its 120-second parking timeout, then time to stop and restore.
      for _ = 1, 180 do
        job.sleep(1)
        if removeFixture(s) then
          log("I", "cnr178", "Removed delayed observer fixture " .. s.hudToken)
          return
        end
      end
      log("E", "cnr178", "Observer fixture cleanup unresolved after 180 seconds for marker " .. s.hudToken)
    end)
  end
  if s.practiceRequest then command(ctx, "stop", s.practiceRequest) end
end

return function(h)
  local steps = {cleanup=cleanup, required={issuer={ISSUER_CHECK}, you={OBSERVER_CHECK}}}
  local function step(role, name, description, timeout, enter, poll)
    steps[#steps+1] = h.on(role, {name=name, description=description, timeout=timeout, fatal=true, enter=enter, poll=poll})
  end

  step("you", "Record the original car", "Reading the bystander's owned car and checking the visible lobby.", 60,
    listen, function(ctx)
      local s = ctx.state
      local visible = hudReady(ctx)
      local car = observerCar(s)
      local owned = car and MPVehicleGE.isOwn(car:getID())
      local registered = car and MPVehicleGE.getVehicleByGameID(car:getID()) ~= nil
      local cfg = owned and registered and configuration(car)
      readiness(ctx, string.format("car=%s id=%s owned=%s registered=%s config=%s",
        car and car:getJBeamFilename() or "missing", tostring(car and car:getID()), tostring(owned),
        tostring(registered), tostring(type(cfg) == "table")))
      if not cfg or not visible then return end
      if s.fixtureId then
        assert(core_vehicle_manager.getVehicleData(car:getID()).config.cnr178Fixture == s.hudToken,
          "observer fixture configuration changed before registration")
      end
      assert(not s.escaped and not s.crashVisible, "previous result or crash notice still visible")
      s.original, s.originalId = deepcopy(cfg), car:getID()
      ctx.signal("original-ready")
      return true
    end)

  step("issuer", "Prepare a one-tick chase", "Starting Practice with a private time limit shorter than the 250 ms server tick.", 90,
    function(ctx)
      listen(ctx)
      local s = ctx.state
      ctx.listen("cnr_panelState", function(d) s.panel = d end)
      ctx.send("cnr_panel", {action="snapshot"})
    end, function(ctx)
      local s = ctx.state
      local visible = hudReady(ctx)
      local ready = ctx.signaled("you", "original-ready")
      local participating = false
      local nickname = MPConfig.getNickname()
      for _, player in ipairs(s.panel and s.panel.players or {}) do
        if player.name == nickname then
          participating = not player.sitOut
          break
        end
      end
      readiness(ctx, "panel=" .. tostring(s.panel and s.panel.phase) .. " original-ready=" .. tostring(ready)
        .. " issuer participating=" .. tostring(participating) .. " HUD sitting out=" .. tostring(s.sittingOut))
      if not participating or not ready or not visible or s.sittingOut then return end
      assert(not s.escaped and not s.crashVisible, "previous issuer result or crash notice still visible")
      assert(s.panel.phase == "idle", "issuer must start in the idle lobby")
      s.practiceRequest = ctx.launch
      command(ctx, "test runner", s.practiceRequest, "crash-expiry")
      return true
    end)

  step("you", "Observe parking", "Waiting for the park command and the disappearance of the original owned car.", 120,
    nil, function(ctx)
      local s = ctx.state
      readHud(ctx)
      if s.parked and not be:getObjectByID(s.originalId) and not ownsMatchingCar(s.original) then
        assert(not s.unparkedAt, "car never observed parked during Practice")
        ctx.signal("car-parked")
        return true
      end
    end)

  step("issuer", "Crash AI cop 1 on expiry", "Sending a moving sample before GO and stopping that same AI car on release.", 120,
    function(ctx)
      local s = ctx.state
      ctx.listen("cnr_release", function(data)
        s.releaseTick = data.practiceTick
        if s.go then
          s.releaseSpeed = s.packetSpeed
          s.released = true
          s.brakeTimer = hptimer()
          stopCop(s)
        end
      end)
    end, function(ctx)
      local s = ctx.state
      if s.released then
        if #s.ends == 0 then stopCop(s) end
        return true
      end
      if not ctx.signaled("you", "car-parked") then return end
      if not s.cop then
        if not s.requestedPrep then
          s.requestedPrep = true
          ctx.send("cnr_panel", {action="snapshot"})
        end
        if s.panel.phase ~= "prep" or not s.panel.can.go or s.panel.goBlocked then return end
        for _, entry in ipairs(require("copsAndRobbers/ai").objects()) do
          if entry.id == -10 and entry.reported then s.cop = entry.obj end
        end
        if not s.cop then return end
        s.copId = s.cop:getID()
        prepareIssuer(s)
        watchPositionPackets(ctx, s.copId)
      end
      if not s.nextSpeedNote or ctx.t >= s.nextSpeedNote then
        ctx.note(string.format("AI cop 1 before drive: local z=%.1f m/s, BeamMP speed=%s",
          s.cop:getVelocity().z, speedText(s.packetSpeed)))
        s.nextSpeedNote = ctx.t + 2
      end
      velocity(s.cop, 22)
      if not s.go and s.movingSince and s.lastPacketAt - s.movingSince >= 0.5 and ctx.t - s.lastPacketAt <= 0.2 then
        s.go = true
        command(ctx, "go", s.practiceRequest)
      end
    end)

  step("issuer", ISSUER_CHECK, "Checking the freeze target, exact crash notice, escaped result and both rendered HUD messages.", 15,
    nil, function(ctx)
      local s = ctx.state
      readHud(ctx)
      if #s.ends == 0 and s.released then stopCop(s) end
      local notice, freeze, ended = s.crashes[1] or {}, s.freezes[1] or {}, s.ends[1] or {}
      local evidence = string.format("release tick=%s sent speed=%s, lowest sent before end=%s, stopped packet=%s, end receipt=%s, " ..
        "notices=%d (%s about=%s tick=%s) freezes=%d (AI=%s seconds=%s tick=%s) ends=%d (%s tick=%s) rendered crash=%s ESCAPED=%s",
        tostring(s.releaseTick), speedText(s.releaseSpeed), speedText(s.lowestAfterRelease),
        s.stoppedMs and string.format("%.0f ms after release receipt", s.stoppedMs) or "missing",
        s.endMs and string.format("%.0f ms after release receipt", s.endMs) or "missing",
        #s.crashes, tostring(notice.msg), tostring(notice.about), tostring(notice.practiceTick),
        #s.freezes, tostring(freeze.aiId), tostring(freeze.seconds), tostring(freeze.practiceTick),
        #s.ends, tostring(ended.reason), tostring(ended.practiceTick), tostring(s.crashVisible), tostring(s.escaped))
      if evidence ~= s.lastEvidence then ctx.note(evidence); s.lastEvidence = evidence end
      if not (s.escaped and s.crashVisible and #s.ends > 0) then return end
      assert(#s.ends == 1 and s.ends[1].reason == "escaped", "expected one escaped result")
      assert(#s.crashes == 1 and s.crashes[1].msg == NOTICE and s.crashes[1].about == -10, "wrong crash notice")
      assert(#s.freezes == 1 and s.freezes[1].aiId == -10 and s.freezes[1].seconds == 10, "wrong AI freeze")
      assert(type(s.releaseTick) == "number", "missing server release tick")
      local expiryTick = s.releaseTick + 1
      assert(s.crashes[1].practiceTick == expiryTick and s.freezes[1].practiceTick == expiryTick
        and s.ends[1].practiceTick == expiryTick, "crash and escape must occur together on the first released tick")
      ctx.pass(ISSUER_CHECK)
      return true
    end)

  step("you", OBSERVER_CHECK, "Watching the lobby and restored car for five seconds after unpark, including late crash messages.", 150,
    nil, function(ctx)
      local s = ctx.state
      readHud(ctx)
      assert(#s.crashes == 0 and #s.freezes == 0 and #s.ends == 0, "bystander received a Practice effect")
      assert(not s.crashVisible and not s.escaped, "Practice HUD leaked to the bystander")
      if not s.unparkedAt or (s.lastHudAt or 0) < s.unparkedAt + 5 then return end
      if s.lobby and s.hud and s.announce and ownsMatchingCar(s.original) then
        ctx.pass(OBSERVER_CHECK)
        return true
      end
    end)

  return steps
end
