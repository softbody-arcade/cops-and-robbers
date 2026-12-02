local NOTICE = "AI cop 1: crash penalty 10s"
local ISSUER_CHECK = "Issuer sees the AI crash and ESCAPED"
local OBSERVER_CHECK = "Bystander returns to the lobby with the original car"

local function command(ctx, text, practiceRequest)
  ctx.send("cnr_panel", {action="command", text=text, practiceRequest=practiceRequest})
end

local function listen(ctx)
  local s = ctx.state
  s.crashes, s.freezes, s.ends = {}, {}, {}
  ctx.listen("cnr_notice", function(d)
    if d.msg and d.msg:find("crash penalty", 1, true) then s.crashes[#s.crashes+1] = d end
  end)
  ctx.listen("cnr_penalty", function(d) s.freezes[#s.freezes+1] = d end)
  ctx.listen("cnr_roundEnd", function(d) s.ends[#s.ends+1] = d end)
  ctx.listen("cnr_parkBystanderCars", function(d)
    if d.on then s.parked = true else s.unparkedAt = ctx.t end
  end)
  assert(not _G.cnr178Hud, "HUD reader already installed")
  s.hudToken = tostring({})
  s.hudReader = function(token, sampledAt, lobby, escaped, crash)
    if token ~= s.hudToken then return end
    s.lastHudAt, s.lobby = sampledAt, lobby
    s.escaped = s.escaped or escaped
    s.crashVisible = s.crashVisible or crash
  end
  _G.cnr178Hud = s.hudReader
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
    const lobby = visible(".hud-lobby .status", "Waiting for the host to start a round") ||
      visible(".hud-lobby .status", "You're sitting out")
    const escaped = visible(".hud-result .cnr-hud-title", "ESCAPED")
    const crash = visible(".hud-notices .notice span", %s)
    window.bngApi.engineLua(%s + [lobby, escaped, crash].join(",") + ") end")
  })()]], jsonEncode(NOTICE), jsonEncode(prefix)))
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

local function cleanup(ctx)
  local s = ctx.state
  if _G.cnr178Hud == s.hudReader then _G.cnr178Hud = nil end
  if s.practiceRequest then command(ctx, "stop", s.practiceRequest) end
  if s.saved then ctx.send("cnr_panel", {action="settings", id="178-restore", values=s.saved}) end
end

return function(h)
  local steps = {cleanup=cleanup, required={issuer={ISSUER_CHECK}, you={OBSERVER_CHECK}}}
  local function step(role, name, description, timeout, enter, poll)
    steps[#steps+1] = h.on(role, {name=name, description=description, timeout=timeout, fatal=true, enter=enter, poll=poll})
  end

  step("you", "Record the original car", "Reading the bystander's owned car and checking the visible lobby.", 60,
    listen, function(ctx)
      local s = ctx.state
      readHud(ctx)
      local car = require("copsAndRobbers/spectator").personalCar()
      if not car or not MPVehicleGE.isOwn(car:getID()) or not s.lobby then return end
      local cfg = configuration(car)
      if not cfg then return end
      assert(not s.escaped and not s.crashVisible, "previous result or crash notice still visible")
      s.original, s.originalId = deepcopy(cfg), car:getID()
      ctx.signal("original-ready")
      return true
    end)

  step("issuer", "Prepare a one-tick chase", "Saving host settings and setting the time limit shorter than the 250 ms server tick.", 90,
    function(ctx)
      listen(ctx)
      local s = ctx.state
      ctx.listen("cnr_panelState", function(d) s.panel = d end)
      ctx.listen("cnr_panelReply", function(d) if d.id then s.replies[d.id] = d end end)
      s.replies = {}
      ctx.send("cnr_panel", {action="snapshot"})
    end, function(ctx)
      local s = ctx.state
      if not s.panel or not ctx.signaled("you", "original-ready") then return end
      assert(s.panel.phase == "idle", "issuer must start in the idle lobby")
      if not s.saved then
        local values = {roundTimeLimitSeconds=0.1, runnerCountdownSeconds=0, headStartSeconds=0,
          crashPenaltySeconds=10, crashSpeedLossKmh=40, copResetMinDistanceMeters=2000,
          copSpawnMinMeters=50, copSpawnMaxMeters=150, carMode="random", trafficPerPlayer=0}
        s.saved = {}
        for key in pairs(values) do
          assert(s.panel.settings[key] ~= nil, "missing original " .. key)
          s.saved[key] = s.panel.settings[key]
        end
        ctx.send("cnr_panel", {action="settings", id="178-settings", values=values})
      end
      local reply = s.replies["178-settings"]
      if not reply then return end
      assert(reply.ok, reply.text)
      s.practiceRequest = ctx.launch
      command(ctx, "test runner", s.practiceRequest)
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
      ctx.listen("cnr_release", function()
        if s.go then velocity(s.cop, 0); s.released = true end
      end)
    end, function(ctx)
      local s = ctx.state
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
      end
      if s.released then return true end
      velocity(s.cop, 22)
      if s.cop:getVelocity().z < 18 then s.movingSince = nil; return end
      s.movingSince = s.movingSince or ctx.t
      if not s.go and ctx.t - s.movingSince >= 0.5 then
        s.go = true
        command(ctx, "go")
      end
    end)

  step("issuer", ISSUER_CHECK, "Checking the freeze target, exact crash notice, escaped result and both rendered HUD messages.", 15,
    nil, function(ctx)
      local s = ctx.state
      readHud(ctx)
      if not (s.escaped and s.crashVisible and #s.ends > 0) then return end
      assert(#s.ends == 1 and s.ends[1].reason == "escaped", "expected one escaped result")
      assert(#s.crashes == 1 and s.crashes[1].msg == NOTICE and s.crashes[1].about == -10, "wrong crash notice")
      assert(#s.freezes == 1 and s.freezes[1].aiId == -10 and s.freezes[1].seconds == 10, "wrong AI freeze")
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
      if s.lobby and ownsMatchingCar(s.original) then
        ctx.pass(OBSERVER_CHECK)
        return true
      end
    end)

  step("issuer", "Restore the host settings", "Waiting for the server to confirm the saved host settings.", 20,
    function(ctx)
      ctx.send("cnr_panel", {action="settings", id="178-restore", values=ctx.state.saved})
    end, function(ctx)
      local reply = ctx.state.replies["178-restore"]
      if not reply then return end
      assert(reply.ok, reply.text)
      ctx.state.saved = nil
      return true
    end)
  return steps
end
