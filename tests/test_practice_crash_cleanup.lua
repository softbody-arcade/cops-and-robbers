dofile("tests/server_boot.lua")
local encode = serverBoot.encode

local function panel(server, pid, msg)
  server.call("cnr_panel", pid, encode(msg))
end

local function practiceSuite(ge)
  ge.require = function(name)
    if name == "arcadePlaytest/suites/cnr_lib" then
      return assert(loadfile("probes/playtest/suites/cnr_lib.lua", "t", ge))()
    end
    return require(name)
  end
  return assert(loadfile("probes/playtest/suites/cnr_178_practice_crash.lua", "t", ge))()
end

local function issuer(server)
  local ge = setmetatable({}, {__index=_G})
  ge._G = ge
  ge.arcade = {ui=function(msg) assertEq(msg.action, "hello") end}
  ge.MPConfig = {getNickname=function() return "Reinder" end}
  ge.be = {queueJS=function() end}
  ge.jsonEncode = function(value) return string.format("%q", value) end
  local suite = practiceSuite(ge)
  local steps = suite({on=function(_, step) return step end})
  local prepare
  for _, step in ipairs(steps) do
    if step.name == "Prepare a one-tick chase" then prepare = step end
  end
  local listeners = {}
  local ctx = {
    note=function() end, role="issuer", run="crash-cleanup", launch="extra-client", state={}, t=1,
    listen=function(event, fn) listeners[event] = fn end,
    send=function(event, payload) server.call(event, 1, encode(payload)) end,
    signaled=function(role, name) return role == "you" and name == "original-ready" end,
  }
  local cursor = #server.sent
  prepare.enter(ctx)
  local function start()
    for i = cursor + 1, #server.sent do
      local m = server.sent[i]
      if (m.pid == 1 or m.pid == -1) and listeners[m.ev] then listeners[m.ev](decodeJson(m.data)) end
    end
    assert(not prepare.poll(ctx), "issuer waits for the rendered apps")
    ge.cnr178Hud(ctx.state.hudToken, ctx.t, false, false, false, true, true, false, true)
    assert(not prepare.poll(ctx), "sitting-out issuer HUD cannot start Practice")
    ge.cnr178Hud(ctx.state.hudToken, ctx.t, true, false, false, true, true, false, false)
    local players = ctx.state.panel.players
    ctx.state.panel.players = {{name="Reinder", sitOut=true}, {name="Bob"}}
    assert(not prepare.poll(ctx), "issuer must be participating in the server roster")
    assert(not ctx.state.practiceRequest, "a refused issuer must not send test runner")
    ctx.state.panel.players = players
    assert(prepare.poll(ctx), "suite must send its Practice request from the idle snapshot")
  end
  return start, function() steps.cleanup(ctx) end
end

local function configBytes(server)
  local file = assert(io.open(server.dir .. "config.json", "rb"))
  local bytes = file:read("*a")
  file:close()
  return bytes
end

test("stopping the Practice crash suite before its picker is delivered preserves the original settings", function()
  local original = {roundTimeLimitSeconds=240, runnerCountdownSeconds=3, headStartSeconds=9,
    crashPenaltySeconds=15, crashSpeedLossKmh=52, copResetMinDistanceMeters=800,
    copSpawnMinMeters=60, copSpawnMaxMeters=180, carMode="evolving", trafficPerPlayer=2}
  local server = serverBoot.boot({config=encode(original)})
  local bytes = configBytes(server)
  local start, interrupt = issuer(server)
  start()
  assertEq(server.lastSent("cnr_pickVehicle").pid, 1, "server accepted the Practice")
  local rules = server.lastSent("cnr_rules")
  assertEq(rules.pid, 1, "the issuer receives the Practice rules")
  assertEq(decodeJson(rules.data).roundTimeLimitSeconds, 0.1)
  server.call("onPlayerJoin", 2)
  rules = server.lastSent("cnr_rules")
  assertEq(rules.pid, 2)
  assertEq(decodeJson(rules.data).roundTimeLimitSeconds, 240, "the bystander receives the host rules")
  panel(server, 2, {action="snapshot"})
  local settings = decodeJson(server.lastSent("cnr_panelState").data).settings
  assertEq(settings.roundTimeLimitSeconds, 0.1)
  assertEq(settings.carMode, "random")
  assertEq(configBytes(server), bytes, "suite wrote Practice settings to the host config")
  -- No more deliveries: the picker is still in flight when the runner stops.
  server.sent = {}
  interrupt()
  local ended = assert(server.lastSent("cnr_roundEnd"), "Practice was left running")
  assertEq(ended.pid, 1)
  assertEq(decodeJson(ended.data).reason, "cancelled")
  panel(server, 2, {action="open"})
  local restored = decodeJson(server.lastSent("cnr_panelState").data)
  assertEq(restored.phase, "idle")
  assertEq(configBytes(server), bytes)
  for key, value in pairs(original) do assertEq(restored.settings[key], value, key) end
  server.cleanup()
end)

for _, subscribed in ipairs({true, false}) do
  test("Practice crash suite cleanup preserves " .. (subscribed and "an existing" or "a closed") .. " panel subscription", function()
    local server = serverBoot.boot()
    if subscribed then panel(server, 1, {action="open"}) end
    local start, interrupt = issuer(server)
    start()
    interrupt()
    server.sent = {}
    panel(server, 2, {action="settings", id="after-cleanup", values={headStartSeconds=17}})
    assertEq(decodeJson(server.lastSent("cnr_panelReply").data).ok, true)
    local update = server.lastSent("cnr_panelState")
    assertEq(update ~= nil, subscribed, "subsequent panel update delivery")
    if subscribed then
      assertEq(update.pid, 1)
      assertEq(decodeJson(update.data).settings.headStartSeconds, 17)
    end
    server.cleanup()
  end)
end

test("late cleanup leaves a subsequent Practice from the same issuer running", function()
  local server = serverBoot.boot({maxCars=5, config='{"roundTimeLimitSeconds":240,"runnerCountdownSeconds":0,"headStartSeconds":0}'})
  local start, interrupt = issuer(server)
  start()
  local function runTwoTicks()
    server.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
    server.call("cnr_myVehicle", 1, '{"vid":0}')
    server.go()
    for _ = 1, 2 do
      server.clock = server.clock + 0.25
      server.call("cnr_tick")
    end
  end
  runTwoTicks()
  assertEq(decodeJson(server.lastSent("cnr_roundEnd").data).reason, "escaped")
  panel(server, 2, {action="snapshot"})
  assertEq(decodeJson(server.lastSent("cnr_panelState").data).settings.roundTimeLimitSeconds, 240, "host limit before a new start")
  server.panel(1, "test runner")
  server.sent = {}
  interrupt()
  assertEq(server.lastSent("cnr_roundEnd"), nil)
  panel(server, 2, {action="open"})
  local state = decodeJson(server.lastSent("cnr_panelState").data)
  assertEq(state.test, true)
  assertEq(state.phase, "picking")
  assertEq(state.settings.roundTimeLimitSeconds, 240, "subsequent Practice uses the host limit")
  runTwoTicks()
  assertEq(server.lastSent("cnr_roundEnd"), nil, "later chase survives the suite's expiry tick")
  panel(server, 2, {action="snapshot"})
  assertEq(decodeJson(server.lastSent("cnr_panelState").data).phase, "running")
  server.panel(1, "stop")
  panel(server, 2, {action="snapshot"})
  assertEq(decodeJson(server.lastSent("cnr_panelState").data).settings.roundTimeLimitSeconds, 240)
  server.cleanup()
end)

test("invalid Practice settings are refused before the picker or a config write", function()
  local server = serverBoot.boot()
  local bytes = configBytes(server)
  for _, settings in ipairs({{roundTimeLimitSeconds=-1}, {copSpawnMinMeters=300, copSpawnMaxMeters=20}, "bad"}) do
    server.sent = {}
    panel(server, 1, {action="command", text="test runner", practiceRequest="bad", practiceSettings=settings})
    assertEq(server.lastSent("cnr_pickVehicle"), nil)
    assert(decodeJson(server.lastSent("cnr_panelReply").data).text:find("Practice settings", 1, true))
    assertEq(configBytes(server), bytes)
  end
  server.cleanup()
end)

test("the crash fixture refuses client-supplied host settings", function()
  local server = serverBoot.boot()
  panel(server,1,{action="command",text="test runner",practiceRequest="fixture",
    practiceFixture="crash-expiry",practiceSettings={includeModVehicles=true}})
  assertEq(server.lastSent("cnr_pickVehicle"),nil)
  server.cleanup()
end)

local function driveCrashFixture(stalled)
  local server = serverBoot.boot()
  local start = issuer(server)
  start()
  server.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
  server.call("cnr_myVehicle", 1, '{"vid":0}')
  server.vehicles[1][1] = "AI cop 1"
  server.call("cnr_aiVehicles", 1, '{"ai":[{"id":-10,"vid":1,"instance":1}]}')
  local function tick()
    server.clock = server.clock + 0.25
    server.call("cnr_tick")
  end
  local sent = 0
  local function transmit(data, gameId)
    sent = sent + 1
    if gameId == 7 then server.vidPositions["1-1"] = {pos={50,0,0}, vel=decodeJson(data).vel} end
  end
  local ge = setmetatable({arcade=false, positionGE={sendVehiclePosRot=transmit}, jsonDecode=decodeJson}, {__index=_G})
  ge._G = ge
  ge.MPGameNetwork = {launcherConnected=function() return true end}
  ge.MPVehicleGE = {isOwn=function(id) return id == 7 end, getServerVehicleID=function() return "1-1" end}
  local suite = practiceSuite(ge)
  local captured, release, physicalSpeed, smoothedSpeed = nil, nil, 0, 0
  local pendingSample, outgoing = false, nil
  local elapsed = 0
  ge.hptimer = function()
    local started = elapsed
    return {stop=function() return (elapsed - started) * 1000 end}
  end
  local function physics(dt)
    elapsed = elapsed + dt
    for _ = 1, math.floor(dt * 2000 + 0.5) do
      smoothedSpeed = smoothedSpeed + (physicalSpeed - smoothedSpeed) * (50 / 2000)
    end
  end
  local function vehicleFrame()
    if pendingSample then outgoing = encode({vel={0,0,smoothedSpeed}}) end
    pendingSample = false
  end
  local function gameEngineFrame()
    if outgoing then ge.positionGE.sendVehiclePosRot(outgoing,7); outgoing=nil end
  end
  local cop = {getID=function() return 7 end, getRefNodeId=function() return 3 end,
    applyClusterVelocityScaleAdd=function(_, node, scale, x, y, z)
      assertEq(node,3); assertEq(x,0); assertEq(y,0)
      physicalSpeed = physicalSpeed * scale + z
    end,
    getVelocity=function() return {z=2428.3} end,
    queueLuaCommand=function(_, cmd)
      assertEq(cmd,"positionVE.getVehicleRotation()")
      pendingSample = true
    end}
  ge.be = {getObjectByID=function(_, id) return id == 7 and cop end}
  local originalModel, originalCap = not stalled, stalled and 90 or 20
  local modelEnabled = originalModel
  ge.CppSettings = {fpsLimitBackgroundEnabled=true, fpsLimitBackground=originalCap}
  ge.arcade = {prefs={values=function() return {model=modelEnabled} end}, ui=function(msg)
    assertEq(msg.action,"setting"); assertEq(msg.key,"model")
    modelEnabled = msg.value
  end}
  ge.require = function(name)
    assertEq(name,"copsAndRobbers/ai")
    return {objects=function() return {{id=-10, reported=true, obj=cop}} end}
  end
  local ctx = {role="issuer", t=0, state={practiceRequest="extra-client", requestedPrep=true,
    panel={phase="prep", can={go=true}}, ends={}}, signaled=function() return true end,
    listen=function(event, fn) assertEq(event,"cnr_release"); release=fn end, note=function() end,
    send=function(event, payload) assertEq(event,"cnr_panel"); captured=payload end}
  local steps = suite({on=function(_,step) return step end})
  local step
  for _, candidate in ipairs(steps) do
    if candidate.name == "Crash AI cop 1 on expiry" then step = candidate end
  end
  assert(step, "missing crash step")
  step.enter(ctx)
  step.poll(ctx)
  for i=1,10 do
    ctx.t=i / 10
    ge.positionGE.sendVehiclePosRot('{"vel":[0,0,22]}',8)
    ge.positionGE.sendVehiclePosRot('{"vel":[0,0,1]}',7)
    step.poll(ctx)
  end
  assertEq(captured,nil,"local speed and another car's packets cannot arm GO")
  for i=11,20 do
    ctx.t=i / 10
    physics(0.1)
    pendingSample = true
    vehicleFrame()
    gameEngineFrame()
    step.poll(ctx)
  end
  assert(not server.logHas("Crash fixture sample"), "no prep diagnostics")
  assertEq(sent,30,"forward every original position packet")
  panel(server,1,captured)
  local rawPosition, copReads = MP.GetPositionRaw, 0
  MP.GetPositionRaw = function(pid, vid)
    if pid == 1 and vid == 1 then copReads = copReads + 1 end
    return rawPosition(pid, vid)
  end
  tick()
  local releaseData = decodeJson(assert(server.lastSent("cnr_release")).data)
  assert(server.logHas("Crash fixture sample: release tick=" .. releaseData.practiceTick .. " AI cop 1 speed=79.2 km/h"))
  pendingSample = true
  vehicleFrame()
  release(releaseData)
  assertEq(physicalSpeed,0,"stop on the release callback")
  gameEngineFrame()
  assertNear(ctx.state.lowestAfterRelease,22,0.01,"a queued moving packet can arrive after the stop")
  assert(pendingSample,"request a genuine measurement of the stopped cop at release")
  assert(not modelEnabled,"keep the synchronous helicopter mesh load outside the publication window")
  assert(ge.CppSettings.fpsLimitBackground >= 60,"allow the background issuer to service the VE and GE queues")
  physics(0.02)
  vehicleFrame()
  if not stalled then
    gameEngineFrame()
    assert(ctx.state.lowestAfterRelease > 7 and ctx.state.lowestAfterRelease < 9,
      "the first new BeamMP sample still includes the smoother's moving history")
    assert(step.poll(ctx), "advance to the verdict while the car is stopped")
    assert(pendingSample, "keep requesting the vehicle's measurement while its published speed is settling")
    physics(0.08)
    vehicleFrame()
    gameEngineFrame()
    assertNear(ctx.state.stoppedMs,100,0.01)
  end
  tick()
  local result = decodeJson(assert(server.lastSent("cnr_roundEnd")).data)
  assertEq(result.practiceTick,releaseData.practiceTick+1)
  assertEq(result.reason,"escaped")
  local speed
  if stalled then
    assertEq(server.lastSent("cnr_penalty"),nil,"an undelivered stop cannot pass the crash check")
    speed = "79.2"
    gameEngineFrame()
    assertEq(server.lastSent("cnr_penalty"),nil)
  else
    local freeze = decodeJson(assert(server.lastSent("cnr_penalty")).data)
    assertEq(freeze.aiId,-10)
    assertEq(result.practiceTick,freeze.practiceTick)
    speed = "0.5"
  end
  assert(server.logHas("Crash fixture sample: first post-release tick=" .. result.practiceTick .. " AI cop 1 speed=" .. speed .. " km/h"))
  assertEq(copReads,2,"read the cop once per detector tick, including diagnostics")
  steps.cleanup(ctx)
  assertEq(ge.CppSettings.fpsLimitBackground,originalCap,"restore the issuer frame limit")
  assertEq(modelEnabled,originalModel,"restore the issuer helicopter preference")
  assertEq(ge.positionGE.sendVehiclePosRot,transmit,"restore normal BeamMP sender")
  server.cleanup()
end

test("the one-tick crash waits for published movement and samples physical braking through the VE and GE queues", function()
  driveCrashFixture(false)
end)

test("a stopped car with its new packet queued past expiry reproduces identical detector samples", function()
  driveCrashFixture(true)
end)

test("missing crash-fixture samples are explicit and ordinary Practice emits no sample diagnostics", function()
  for _, tagged in ipairs({true,false}) do
    local server = serverBoot.boot({config=encode({runnerCountdownSeconds=0, headStartSeconds=0})})
    if tagged then
      local start = issuer(server)
      start()
    else
      server.panel(1, "test runner")
    end
    server.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
    server.go()
    for _=1,3 do
      server.clock = server.clock + 0.25
      server.call("cnr_tick")
    end
    local lines = {}
    for _, line in ipairs(server.logs) do
      if line:find("Crash fixture sample",1,true) then lines[#lines+1] = line end
    end
    assert(server.lastSent("cnr_release"), "both Practices must reach release")
    assertEq(#lines,tagged and 2 or 0)
    if tagged then
      assert(lines[1]:find("release tick=1 AI cop 1 speed=missing",1,true))
      assert(lines[2]:find("first post-release tick=2 AI cop 1 speed=missing",1,true))
    end
    server.cleanup()
  end
end)

test("the crash suite's delayed GO cannot release a replacement normal round", function()
  local server = serverBoot.boot()
  local start, stop = issuer(server)
  start()
  local suite = practiceSuite(setmetatable({arcade=false}, {__index=_G}))
  local captured
  local ctx = {role="issuer", t=1, note=function() end, state={practiceRequest="extra-client", movingSince=0, lastPacketAt=1, packetSpeed=22,
    cop={getRefNodeId=function() return 0 end, applyClusterVelocityScaleAdd=function() end,
      getVelocity=function() return {z=22} end}}, signaled=function() return true end,
    send=function(event, payload) assertEq(event,"cnr_panel"); captured=payload end}
  for _,step in ipairs(suite({on=function(_,step) return step end})) do
    if step.name == "Crash AI cop 1 on expiry" then step.poll(ctx) end
  end
  assertEq(captured.text,"go")
  server.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
  panel(server,1,captured)
  assert(server.lastSent("cnr_countdown"),"the captured GO must start its original Practice")
  stop()
  server.sent = {}
  panel(server,1,{action="command",text="test runner",practiceRequest="extra-client"})
  assertEq(server.lastSent("cnr_pickVehicle"),nil,"an accepted tag cannot start a second Practice")
  panel(server,1,{action="command",text="test runner",practiceRequest="new-practice"})
  server.call("cnr_vehiclePicked", 1, '{"model":"pickup","config":"vehicles/pickup/base.pc"}')
  server.sent = {}
  panel(server,1,captured)
  stop()
  assertEq(server.lastSent("cnr_countdown"),nil)
  assertEq(server.lastSent("cnr_roundEnd"),nil)
  server.panel(1,"stop")
  server.startRound()
  server.sent = {}
  panel(server,1,captured)
  assertEq(server.lastSent("cnr_countdown"),nil)
  server.go()
  assert(server.lastSent("cnr_countdown"),"ordinary GO should release the replacement")
  server.cleanup()
end)
