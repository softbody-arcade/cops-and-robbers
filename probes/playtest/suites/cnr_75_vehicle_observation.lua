local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local CONFIG = "/vehicles/covet/DXi_M.pc"
local ROLE = "you"
local HOOK_PROBE = "onCnr75VehicleObserverCheck"
local SETTLE = 3
local NAMES = {
  placement = "default practice placement",
  denied = "denied frozen reset button",
  repair = "allowed repair",
  native = "deliberate native reset",
  correction = "corrective teleport after native reset",
  ai = "registered practice AI reset",
  teardown = "practice teardown",
  edit = "allowed lobby edit",
  replacement = "lobby vehicle replacement",
  destroy = "lobby vehicle destruction",
  rebuild = "evolving preparation rebuild",
  cleanup = "vehicle observer removed",
}
local CALLBACKS = {
  onVehicleResetted = true, onBeforeVehicleReplaced = true, onVehicleReplaced = true, onVehicleSpawned = true,
  onVehicleDestroyed = true, onSetClusterPosRelRot = true, trackVehReset = true,
}
local PACKETS = {Or=true, Oc=true, Od=true}
local SCENARIO = {
  autoNextRound=false, carMode="random", trafficPerPlayer=1, helicopter=false, weather="clear",
  weatherChanges=false, runnerCountdownSeconds=0, headStartSeconds=0, catchHoldSeconds=3600,
  roundTimeLimitSeconds=0, resetWaitSeconds=0, stillMaxSpeedKmh=20,
}

local function panelAction(ctx, msg)
  if ctx.state.viewHook then return copsAndRobbers.panel(msg) end
  return cnr_lib.send(ctx, "cnr_panel", msg)
end

local function command(ctx, text)
  panelAction(ctx, {action="command", text=text})
end

local function owned(id)
  if not id then return end
  local entry = MPVehicleGE.getVehicleByGameID(id)
  if not entry or entry.isDeleted or not MPVehicleGE.isOwn(id) then return end
  local key = MPVehicleGE.getServerVehicleID(id)
  if type(key) == "string" and key:match("^%d+%-%d+$") then return key end
end

local function assertOnlyOwnedFixture(fixture)
  for id in pairs(MPVehicleGE.getOwnMap()) do
    local vehicle = getObjectByID(tonumber(id))
    assert(not vehicle or vehicle == fixture or vehicle:getJBeamFilename() == "unicycle",
      "managed profile contains an unrelated owned vehicle")
  end
end

local function target(id, key)
  return string.format("local=%s key=%s", tostring(id), tostring(key))
end

local function record(ctx, event, id, key, detail)
  local s = ctx.state
  s.order = s.order + 1
  local action = s.action
  if action then
    action.events[#action.events+1] = {event=event, id=id, key=key, order=s.order, at=ctx.t}
    action.last = ctx.t
  end
  ctx.note(string.format("#%04d t=%.3f action=%s %s %s%s", s.order, ctx.t,
    action and action.name or "(between actions)", event, target(id, key), detail and " " .. detail or ""))
end

local function begin(ctx, name, id)
  local s = ctx.state
  assert(not s.action, "previous action did not finish")
  local key = owned(id)
  assert(not id or key, "action lacks BeamMP ownership: " .. tostring(id))
  s.action = {name=name, id=id, key=key, events={}, started=ctx.t}
  record(ctx, "begin", id, key)
end

local function count(action, event, id, key)
  local total = 0
  for _, row in ipairs(action.events) do
    if row.event == event and (not id or row.id == id) and (not key or row.key == key) then total = total + 1 end
  end
  return total
end

local function checkInstalled(s)
  for _, hook in ipairs(s.hooks or {}) do
    assert(hook.owner[hook.name] == hook.wrapper, "observation hook unregistered: " .. hook.name)
  end
end

local function noteFailure(ctx, ...)
  local ok, err = pcall(record, ctx, ...)
  if not ok then ctx.state.observerError = err end
end

local function install(ctx)
  local s = ctx.state
  s.order, s.hooks = 0, {}
  local function wrap(owner, name, observe, forward)
    local prior = assert(owner[name], "native entry point unavailable: " .. name)
    assert(type(prior) == "function", "native entry point is not callable: " .. name)
    local wrapper = function(...)
      local ok, err = pcall(observe, ...)
      if not ok then s.observerError = err end
      if forward then return forward(prior, ...) end
      return prior(...)
    end
    s.hooks[#s.hooks+1] = {owner=owner, name=name, prior=prior, wrapper=wrapper}
    owner[name] = wrapper
  end
  wrap(extensions, "hook", function(name, id)
    if name == HOOK_PROBE then
      s.heartbeat = (s.heartbeat or 0) + 1
    elseif s.action and CALLBACKS[name] then
      noteFailure(ctx, name, id, owned(id))
    end
  end, function(prior, ...)
    local event, id = ...
    if not s.action or event ~= "onVehicleResetted" then return prior(...) end
    local previous = s.dispatchReset
    s.dispatchReset = id
    local function restoreDispatch(ok, ...)
      s.dispatchReset = previous
      if not ok then error((...), 0) end
      return ...
    end
    return restoreDispatch(pcall(prior, ...))
  end)
  wrap(require("arcade/game"), "call", function(method, kind)
    if s.action and method == "requestReset" then
      local id = arcade.cars.roundCar()
      noteFailure(ctx, "requestReset", id, owned(id), tostring(kind))
    end
  end)
  wrap(arcade.cars, "teleport", function(veh, _, _, reason)
    if s.action then
      local id = veh:getID()
      local correction = reason == "correction" or s.dispatchReset == id
      local event = correction and "corrective teleport" or "cars.teleport"
      noteFailure(ctx, event, id, owned(id))
    end
  end)
  wrap(MPNetworkHelpers, "generatePacketBuffer", function(packet, key)
    if s.action and PACKETS[packet] then
      local entry = MPVehicleGE.getVehicles()[key]
      local id = entry and tonumber(entry.gameVehicleID)
      noteFailure(ctx, packet, id or (key == s.action.key and s.action.id or nil), key)
    end
  end)
  s.scopedVehicleReports = arcade.net and type(arcade.net.observeVehicle) == "function"
  if s.scopedVehicleReports then
    s.vehicleRegistrations = {}
    wrap(arcade.cars, "vehicleRegistrations", function(packet)
      local current = {}
      for _, row in ipairs(packet.vehicles) do current[row.vid] = row end
      s.vehicleRegistrations = current
    end)
  end
  wrap(_G, "TriggerServerEvent", function(event, payload)
    if event ~= "cnr_aiVehicles" and event ~= "cnr_vehicleReport" then return end
    local data = jsonDecode(payload)
    if event == "cnr_aiVehicles" then
      for _, slot in ipairs(data and data.ai or {}) do s.aiReports[slot.id] = slot end
    elseif s.action then
      local meta = assert(data._cnr, "vehicle report did not have manager scope")
      assert(type(meta.session) == "number" and type(meta.seq) == "number" and type(meta.attachment) == "string",
        "vehicle report scope was incomplete")
      assert(type(data.instance) == "number" and type(data.vid) == "number", "vehicle report had no registration")
      if s.scopedVehicleReports then
        local current = assert(s.vehicleRegistrations[data.vid], "vehicle report had no current registration")
        assert(current.instance == data.instance and current.slot == data.slot, "vehicle report used a superseded registration")
      end
      local key = MPConfig.getPlayerServerID() .. "-" .. data.vid
      local entry = MPVehicleGE.getVehicles()[key]
      local id = entry and tonumber(entry.gameVehicleID)
      if s.scopedVehicleReports and key == s.action.key and data.kind == "reset" then
        if s.action.name == NAMES.ai then
          local current = s.vehicleRegistrations[data.vid]
          assert(data.slot == -10 and current.controller == s.action.instance, "reset report used a different Practice AI slot")
        elseif s.action.name == NAMES.native or s.action.name == NAMES.repair then
          assert(data.slot == nil, "driver reset report used an AI slot")
        end
      end
      noteFailure(ctx, "report " .. data.kind, id or (key == s.action.key and s.action.id or nil), key,
        string.format("registration=%d slot=%s session=%d seq=%d", data.instance, tostring(data.slot), meta.session, meta.seq))
    end
  end)
  checkInstalled(s)
  extensions.hook(HOOK_PROBE)
  assert(s.heartbeat == 1, "extension dispatcher did not reach the observer")
  s.observerInstalled = true
end

local function finish(ctx, id, key, extra)
  local s = ctx.state
  checkInstalled(s)
  local heartbeat = s.heartbeat
  extensions.hook(HOOK_PROBE)
  assert(s.heartbeat == heartbeat + 1, "extension dispatcher did not reach the observer")
  assert(not s.observerError, tostring(s.observerError))
  local a = assert(s.action, "controlled action was skipped")
  if ctx.t - a.started < SETTLE then return end
  assert(id and key, "missing local vehicle ID or BeamMP key")
  if s.scopedVehicleReports then
    local expected = ({ [NAMES.placement] = 0, [NAMES.denied] = 0, [NAMES.repair] = 1,
      [NAMES.native] = 1, [NAMES.ai] = 1, [NAMES.rebuild] = 0 })[a.name]
    local reports = count(a, "report reset", nil, key)
    if expected then
      assert(reports == expected, string.format("expected %d scoped reset reports, observed %d", expected, reports))
      local expectedNative = ({ [NAMES.placement] = 2, [NAMES.denied] = 0, [NAMES.repair] = 1,
        [NAMES.native] = 2, [NAMES.ai] = 1, [NAMES.rebuild] = 2 })[a.name]
      local resets = count(a, "onVehicleResetted", id)
      local packets = count(a, "Or", nil, key)
      assert(resets == expectedNative and packets == expectedNative,
        string.format("expected %d native reset callbacks and packets, observed callbacks=%d packets=%d", expectedNative, resets, packets))
    end
    extra = (extra and extra .. "; " or "") .. "scopedResetReports=" .. reports
  end
  record(ctx, "end", id, key)
  s.action = nil
  ctx.pass(a.name, string.format("%s before=(%s) reset=%d spawn=%d beforeReplacement=%d replaced=%d destroy=%d " ..
    "resetPacket=%d editPacket=%d destroyPacket=%d%s", target(id, key), target(a.id, a.key),
    count(a, "onVehicleResetted", id), count(a, "onVehicleSpawned", id),
    count(a, "onBeforeVehicleReplaced", id), count(a, "onVehicleReplaced", id), count(a, "onVehicleDestroyed", id),
    count(a, "Or", nil, key), count(a, "Oc", nil, key), count(a, "Od", nil, key),
    extra and " " .. extra or ""))
  return true
end

local function scopedStockPicker(ctx)
  local vehicles = require("copsAndRobbers/vehicles")
  local pick = vehicles.pick
  ctx.state.picker = {owner=vehicles, name="pick", prior=pick}
  local function wrapper(...)
    local list = core_vehicles.getConfigList
    core_vehicles.getConfigList = function(...)
      local original = list(...)
      for _, row in ipairs(original.configs or {}) do
        if row.model_key == "covet" and "/" .. row.pcFilename:gsub("^/+", "") == CONFIG then
          return {configs={row}}
        end
      end
      error("stock Covet DXi_M is unavailable", 0)
    end
    local ok, model, config = pcall(pick, ...)
    core_vehicles.getConfigList = list
    if not ok then error(model, 0) end
    return model, config
  end
  ctx.state.picker.wrapper = wrapper
  vehicles.pick = wrapper
end

local function restore(hook)
  if hook.owner[hook.name] == hook.wrapper then hook.owner[hook.name] = hook.prior end
  assert(hook.owner[hook.name] == hook.prior, "observation hook was not restored: " .. hook.name)
end

local function selectRoundCar()
  local id = arcade.cars.roundCar()
  local key = not arcade.cars.pending() and owned(id)
  if not key then return end
  local veh = getObjectByID(id)
  if veh and veh:getJBeamFilename() == "covet" then return veh, key, id end
end

local function selectAI(s)
  for _, slot in ipairs(require("copsAndRobbers/ai").objects()) do
    if slot.id == -10 and slot.role == "cop" and slot.reported then
      local id = slot.obj:getID()
      local key = owned(id)
      local report = s.aiReports[slot.id]
      local vid = key and tonumber(key:match("%-(%d+)$"))
      local registration = s.scopedVehicleReports and s.vehicleRegistrations[vid]
      if vid and report and report.instance == slot.instance and tonumber(report.vid) == vid
        and (not s.scopedVehicleReports or registration and registration.slot == slot.id
          and registration.controller == slot.instance) then
        return slot.obj, key, id, slot.instance
      end
    end
  end
end

local function hasTraffic()
  for id, row in pairs(gameplay_traffic.getTrafficData()) do
    local key = owned(tonumber(id))
    if row.isAi and key and arcade.traffic.isTraffic(key) then return key end
  end
end

local function setupTuning(veh, name)
  local data = core_vehicle_manager.getVehicleData(veh:getID())
  local vars = data and data.vdata and data.vdata.variables
  if name then
    local v = vars and vars[name]
    return v and tonumber(v.val)
  end
  local names = {}
  for key, v in pairs(vars or {}) do
    if type(v) == "table" and tonumber(v.val) and tonumber(v.min) and tonumber(v.max)
        and tonumber(v.max) > tonumber(v.min) then names[#names+1] = key end
  end
  table.sort(names)
  for _, key in ipairs(names) do
    if key:lower():find("tirepressure", 1, true) then
      local v = vars[key]
      local val, lo, hi = tonumber(v.val), tonumber(v.min), tonumber(v.max)
      return key, val, val < hi - 1 and hi or lo
    end
  end
end

local function changeTuning(veh)
  local variable, old, value = setupTuning(veh)
  assert(variable and math.abs(value - old) >= 1, "stock Covet tire pressure tuning unavailable")
  assert(getPlayerVehicle(0) == veh, "tuning would target a different vehicle")
  assert(extensions.core_vehicle_configTarget.resolveVehicleId() == veh:getID(),
    "vehicle configurator selected a different vehicle")
  core_vehicle_partmgmt.setConfigVars({[variable]=value}, true)
  return {variable=variable, old=old, value=value}
end

local function tuned(veh, edit)
  local value = setupTuning(veh, edit.variable)
  return value and math.abs(value - edit.value) < 0.01
end

local function cleanup(ctx)
  local s, errors = ctx.state, {}
  local function attempt(fn)
    local ok, err = pcall(fn)
    if not ok then errors[#errors+1] = tostring(err) end
  end
  for i = #(s.hooks or {}), 1, -1 do
    local hook = s.hooks[i]
    attempt(function() restore(hook) end)
  end
  if s.picker then attempt(function() restore(s.picker) end) end
  if s.viewHook then attempt(function() restore(s.viewHook) end) end
  if s.observerInstalled and #errors == 0 then
    attempt(function()
      local heartbeat = s.heartbeat
      extensions.hook(HOOK_PROBE)
      assert(s.heartbeat == heartbeat, "extension dispatcher still calls the observer")
      ctx.pass(NAMES.cleanup)
    end)
  end
  if s.round then attempt(function() command(ctx, "stop") end) end
  if s.build then attempt(function() panelAction(ctx, {action="build", op="reset"}) end) end
  if s.saved then
    attempt(function() panelAction(ctx, {action="settings", id="cnr75-cleanup", values=s.saved}) end)
  end
  if s.panelOpened then attempt(function() panelAction(ctx, {action="close"}) end) end
  if s.autoSyncChanged then attempt(function() settings.setValue("autoSyncVehicles", s.autoSync) end) end
  if s.fixture and not s.round then
    attempt(function()
      local veh = getObjectByID(s.fixture.id)
      if veh == s.fixture.veh and (not s.fixture.key or owned(s.fixture.id) == s.fixture.key) then veh:delete() end
    end)
  end
  assert(#errors == 0, table.concat(errors, "; "))
end

return function(h)
  local required = {}
  for _, name in pairs(NAMES) do required[#required+1] = name end
  table.sort(required)
  local steps = {required={[ROLE]=required}, cleanup=cleanup}
  local descriptions = {
    [NAMES.placement]="Start runner Practice and verify registration of the stock Covet.",
    [NAMES.denied]="Dispatch the native reset key through CNR while the round car is frozen.",
    [NAMES.repair]="Dispatch the same reset input after the server offers a repair.",
    [NAMES.native]="Call the engine reset on the owned running car and watch its corrective teleport.",
    [NAMES.ai]="Reset the registered BeamMP car for Practice AI cop 1.",
    [NAMES.teardown]="Stop Practice and verify removal of its registered AI car.",
    [NAMES.edit]="Change tire pressure in the lobby and observe native respawn and BeamMP edit sync.",
    [NAMES.replacement]="Replace the disposable Covet through the native vehicle selector path.",
    [NAMES.rebuild]="Create a separate evolving Practice, change its tuning and apply a native rebuild.",
    [NAMES.destroy]="Delete the disposable personal car in the lobby.",
  }
  local function step(name, seconds, enter, poll)
    steps[#steps+1] = h.on(ROLE, {
      name=name, description=descriptions[name] or name, timeout=seconds, fatal=true, enter=enter, poll=poll,
    })
  end
  local function roundStart(ctx)
    assertOnlyOwnedFixture(ctx.state.fixture.veh)
    ctx.state.round = true
    ctx.state.roundSetup, ctx.state.release, ctx.state.resetAllowed = nil, false, false
    command(ctx, "test runner")
  end
  local function panelIs(ctx, phase)
    return ctx.state.panel and ctx.state.panel.phase == phase
  end
  local function pressReset(ctx)
    h.input("reset_physics dispatched", "reset_physics").enter(ctx)
  end
  local function personal()
    local veh = arcade.spectate.personalCar()
    if not veh then return end
    return veh, owned(veh:getID()), veh:getID()
  end
  local function trackFixture(s, veh, key, id)
    s.fixture = {veh=veh, key=key, id=id}
  end

  step("Private West Coast fixture", 45, function(ctx)
    local s = ctx.state
    local server = MPCoreNetwork.getCurrentServer()
    assert(ctx.isOwn and server and server.ip == "127.0.0.1", "requires the managed local own client")
    assert(getMissionFilename():lower():find("/west_coast_usa/", 1, true), "West Coast USA is required")
    s.replies, s.aiReports = {}, {}
    local function panelReply(d)
      if d and d.id then s.replies[d.id] = d end
    end
    if arcade.net then
      local prior = guihooks.trigger
      local function wrapper(event, ...)
        local payload = ...
        if event == "CnRPanel" and payload and payload._cnr then s.panel = payload end
        if event == "CnRPanelReply" then panelReply(payload) end
        return prior(event, ...)
      end
      s.viewHook = {owner=guihooks, name="trigger", prior=prior, wrapper=wrapper}
      guihooks.trigger = wrapper
    else
      ctx.listen("cnr_panelState", function(d) s.panel = d end)
      ctx.listen("cnr_panelReply", panelReply)
    end
    ctx.listen("cnr_roundSetup", function(d) s.roundSetup = d end)
    ctx.listen("cnr_release", function() s.release = true end)
    ctx.listen("cnr_state", function(d) s.resetAllowed = d.resetAllowed == true end)
    ctx.listen("cnr_rebuild", function(d) s.rebuild = d end)
  end, function(ctx)
    local s = ctx.state
    if not s.panel then
      if s.viewHook and not arcade.net.scope() then return end
      if ctx.t >= (s.panelOpenRetryAt or 0) then
        if not s.panelOpenRetryAt then ctx.note("Opening the fixture panel") end
        s.panelOpened, s.panelOpenRetryAt = true, ctx.t + 1
        panelAction(ctx, {action="open"})
      end
      return
    end
    assert(s.panel.phase == "idle" and #s.panel.players == 1 and not s.panel.build,
      "requires a fresh lobby with one host and no existing evolving build")
    assert(not s.panel.players[1].sitOut, "host must be participating")
    if not s.fixture then
      assertOnlyOwnedFixture(nil)
      local veh = assert(core_vehicles.spawnNewVehicle("covet", {config=CONFIG, autoEnterVehicle=true}),
        "disposable stock Covet did not spawn")
      trackFixture(s, veh, nil, veh:getID())
      ctx.note("Fixture panel received and stock Covet spawned")
    end
    local veh, key, id = personal()
    if not key or veh ~= s.fixture.veh or veh ~= getPlayerVehicle(0) then return end
    assert(veh:getJBeamFilename() == "covet", "disposable lobby Covet unavailable")
    trackFixture(s, veh, key, id)
    install(ctx)
    scopedStockPicker(ctx)
    s.autoSync = settings.getValue("autoSyncVehicles") == true
    if not s.autoSync then
      s.autoSyncChanged = true
      settings.setValue("autoSyncVehicles", true)
    end
    s.saved = {}
    for key in pairs(SCENARIO) do
      s.saved[key] = s.panel.settings[key]
      assert(s.saved[key] ~= nil, "missing original setting: " .. key)
    end
    panelAction(ctx, {action="settings", id="cnr75-random", values=SCENARIO})
    return true
  end)

  step(NAMES.placement, 100, function(ctx)
    local s = ctx.state
    assert(s.fixture, "original vehicle was not recorded")
    begin(ctx, NAMES.placement, s.fixture.id)
  end, function(ctx)
    local s = ctx.state
    local reply = s.replies["cnr75-random"]
    if not reply then return end
    assert(reply.ok, tostring(reply.text))
    if not s.round then roundStart(ctx); return end
    local veh, key, id = selectRoundCar()
    local d = s.roundSetup
    if not veh or not d or not panelIs(ctx, "prep") then return end
    assert(d.practice and d.role == "runner" and not d.evolving and d.model == "covet"
      and type(d.config) == "string" and "/" .. d.config:gsub("^/+", "") == CONFIG, "wrong random practice setup")
    assert(arcade.cars.frozen(), "practice car was not frozen in preparation")
    trackFixture(s, veh, key, id)
    if ctx.t - s.action.started < SETTLE then return end
    restore(s.picker)
    s.picker = nil
    return finish(ctx, id, key, "stock Covet DXi_M; frozen runner; placement=" .. tostring(arcade.cars.roundPlacement()))
  end)

  step(NAMES.denied, 15, function(ctx)
    local veh, _, id = selectRoundCar()
    assert(veh and arcade.cars.frozen() and not ctx.state.resetAllowed, "no frozen unavailable-reset fixture")
    begin(ctx, NAMES.denied, id)
    pressReset(ctx)
  end, function(ctx)
    local a = assert(ctx.state.action, "reset action skipped")
    if ctx.t - a.started < SETTLE then return end
    assert(count(a, "trackVehReset") == 1 and count(a, "requestReset", a.id) == 1,
      "native reset input did not invoke CNR once")
    assert(count(a, "cars.teleport", a.id) == 0 and arcade.cars.frozen(), "the frozen reset was not denied")
    return finish(ctx, a.id, owned(a.id), "input dispatched while frozen; no manager teleport")
  end)

  step("Release Practice and await reset allowance", 75, nil, function(ctx)
    local s = ctx.state
    if not s.go then
      local p = s.panel
      if p and p.phase == "prep" and p.can and p.can.go and not p.goBlocked then
        s.go = true
        command(ctx, "go")
      end
      return
    end
    local trafficKey = hasTraffic()
    if not s.release or not panelIs(ctx, "running") or not s.resetAllowed or not trafficKey or not selectAI(s) then return end
    ctx.note("Practice running with server reset allowance and registered traffic key=" .. trafficKey)
    return true
  end)

  step(NAMES.repair, 15, function(ctx)
    local veh, _, id = selectRoundCar()
    assert(veh and ctx.state.resetAllowed and not arcade.cars.frozen(), "server has not offered a repair")
    begin(ctx, NAMES.repair, id)
    pressReset(ctx)
  end, function(ctx)
    local a = assert(ctx.state.action, "repair action skipped")
    if ctx.t - a.started < SETTLE then return end
    assert(count(a, "trackVehReset") == 1 and count(a, "requestReset", a.id) == 1
      and count(a, "cars.teleport", a.id) >= 1, "allowed repair did not run")
    return finish(ctx, a.id, owned(a.id), "manager repair teleport observed")
  end)

  step(NAMES.native, 15, function(ctx)
    local car, _, id = selectRoundCar()
    assert(car and panelIs(ctx, "running"), "running practice car unavailable")
    begin(ctx, NAMES.native, id)
    car:reset()
    record(ctx, "native reset called", id, owned(id))
  end, function(ctx)
    local a = assert(ctx.state.action, "native reset action skipped")
    assert(count(a, "native reset called", a.id) == 1, "native reset was not called")
    local key = owned(a.id)
    if finish(ctx, a.id, key) then
      local corrections, first = count(a, "corrective teleport", a.id)
      local laterResets, laterClusters = 0, 0
      for _, row in ipairs(a.events) do
        if row.id == a.id then
          if row.event == "corrective teleport" then first = first or row.order end
          if first and row.event == "onVehicleResetted" then laterResets = laterResets + 1 end
          if first and row.event == "onSetClusterPosRelRot" then laterClusters = laterClusters + 1 end
        end
      end
      local detail = string.format("%s correctiveCalls=%d laterClusterCallbacks=%d laterResetCallbacks=%d",
        target(a.id, key), corrections, laterClusters, laterResets)
      local completed = corrections > 0
      if ctx.state.scopedVehicleReports then
        completed = corrections == 1 and laterClusters == 1 and laterResets == 1
      end
      ctx.check(NAMES.correction, completed, detail)
      return true
    end
  end)

  step(NAMES.ai, 15, function(ctx)
    local car, key, id, instance = selectAI(ctx.state)
    assert(car, "registered practice AI cop slot unavailable")
    begin(ctx, NAMES.ai, id)
    ctx.state.action.instance = instance
    car:reset()
    record(ctx, "native AI reset called", id, key, "slot=-10 instance=" .. instance)
  end, function(ctx)
    local a = assert(ctx.state.action, "AI reset action skipped")
    assert(count(a, "native AI reset called", a.id) == 1, "AI reset was not called")
    local _, key, id, instance = selectAI(ctx.state)
    if id ~= a.id or key ~= a.key or instance ~= a.instance then return end
    return finish(ctx, id, key, "slot=-10 instance=" .. instance)
  end)

  step(NAMES.teardown, 45, function(ctx)
    local s = ctx.state
    local ai, key, id = selectAI(s)
    assert(ai, "AI slot missing before stop")
    begin(ctx, NAMES.teardown, id)
    s.action.player = s.fixture
    assert(key == s.action.key)
    command(ctx, "stop")
  end, function(ctx)
    local s, a = ctx.state, assert(ctx.state.action, "stop action skipped")
    if not panelIs(ctx, "idle") or arcade.cars.roundCar() or getObjectByID(a.id) or owned(a.id) then return end
    s.round = nil
    return finish(ctx, a.id, a.key, "AI removed; player before " .. target(a.player.id, a.player.key) ..
      " current key=" .. tostring(owned(a.player.id)))
  end)

  step(NAMES.edit, 35, function(ctx)
    local veh, key, id = personal()
    assert(key and veh:getJBeamFilename() == "covet" and panelIs(ctx, "idle"), "lobby Covet unavailable")
    begin(ctx, NAMES.edit, id)
    ctx.state.action.edit = changeTuning(veh)
  end, function(ctx)
    local veh, key, id = personal()
    local a = assert(ctx.state.action, "lobby edit skipped")
    if not key or not tuned(veh, a.edit) then return end
    trackFixture(ctx.state, veh, key, id)
    a.respawnAt = a.respawnAt or ctx.t
    if ctx.t - a.respawnAt < 18 then return end
    return finish(ctx, id, key, string.format("%s %.2f -> %.2f", a.edit.variable, a.edit.old, a.edit.value))
  end)

  step(NAMES.replacement, 30, function(ctx)
    local veh, key, id = personal()
    assert(key and veh == getPlayerVehicle(0) and panelIs(ctx, "idle"), "lobby replacement vehicle unavailable")
    begin(ctx, NAMES.replacement, id)
    local replacement = assert(core_vehicles.replaceVehicle("etk800", {}), "native lobby replacement returned no vehicle")
    ctx.state.action.replacement = replacement:getID()
  end, function(ctx)
    local veh, key, id = personal()
    local a = assert(ctx.state.action, "lobby replacement skipped")
    if not key or id ~= a.replacement or veh:getJBeamFilename() ~= "etk800" then return end
    trackFixture(ctx.state, veh, key, id)
    return finish(ctx, id, key, "Covet -> ETK 800")
  end)

  step(NAMES.rebuild, 120, function(ctx)
    local s = ctx.state
    assert(panelIs(ctx, "idle") and not s.panel.build, "synthetic evolving fixture requires an empty build store")
    s.build = true
    copsAndRobbers.newBuild({config=CONFIG})
    panelAction(ctx, {action="settings", id="cnr75-evolving", values={carMode="evolving"}})
  end, function(ctx)
    local s, p = ctx.state, ctx.state.panel
    local reply = s.replies["cnr75-evolving"]
    if not reply then return end
    assert(reply.ok, tostring(reply.text))
    if not s.round then
      if not p.build then return end
      roundStart(ctx)
      return
    end
    local veh, key, id = selectRoundCar()
    if not s.evolvingEdit then
      if not veh or not panelIs(ctx, "prep") then return end
      local d = s.roundSetup
      assert(d and d.evolving and d.practice and d.role == "runner" and d.model == "covet", "wrong evolving setup")
      trackFixture(s, veh, key, id)
      s.evolvingEdit = changeTuning(veh)
      s.evolvingEditAt = ctx.t
      return
    end
    if not s.action then
      if ctx.t - s.evolvingEditAt < SETTLE or not veh or not tuned(veh, s.evolvingEdit) then return end
      begin(ctx, NAMES.rebuild, id)
      s.rebuild, s.action.placement = nil, arcade.cars.roundPlacement()
      arcade.ui({action="apply"})
      return
    end
    local a = s.action
    if not veh or not s.rebuild or not panelIs(ctx, "ready") or arcade.cars.roundPlacement() == a.placement then return end
    assert(tuned(veh, s.evolvingEdit), "rebuilt Covet lacks the changed tuning")
    trackFixture(s, veh, key, id)
    return finish(ctx, id, key, string.format("rebuild=%s placement=%s -> %s %s=%.2f", tostring(s.rebuild.rebuild),
      tostring(a.placement), tostring(arcade.cars.roundPlacement()), s.evolvingEdit.variable, s.evolvingEdit.value))
  end)

  step("Return evolving fixture to lobby", 40, function(ctx) command(ctx, "stop") end, function(ctx)
    local s = ctx.state
    if not panelIs(ctx, "idle") or arcade.cars.roundCar() then return end
    s.round = nil
    if not s.resetBuild then
      s.resetBuild = true
      panelAction(ctx, {action="build", op="reset"})
      return
    end
    if s.panel.build then return end
    s.build = nil
    return true
  end)

  step(NAMES.destroy, 15, function(ctx)
    local veh, key, id = personal()
    assert(key and veh == ctx.state.fixture.veh and panelIs(ctx, "idle"), "owned teardown car unavailable")
    begin(ctx, NAMES.destroy, id)
    veh:delete()
  end, function(ctx)
    local a = assert(ctx.state.action, "destruction skipped")
    if getObjectByID(a.id) or owned(a.id) then return end
    ctx.state.fixture = nil
    return finish(ctx, a.id, a.key, "object and ownership both gone")
  end)

  step("Restore host settings", 20, function(ctx)
    panelAction(ctx, {action="settings", id="cnr75-restore", values=ctx.state.saved})
  end, function(ctx)
    local s = ctx.state
    local reply = s.replies["cnr75-restore"]
    if not reply then return end
    assert(reply.ok, tostring(reply.text))
    s.saved = nil
    return true
  end)
  return steps
end
