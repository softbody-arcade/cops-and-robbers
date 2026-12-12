local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local CHECK = "spectates the running round"
local ROUND_CHECK = "round goes on undisturbed"
local JOIN_WINDOW = 240
local SPECTATE_WINDOW = 60
local CHECK_TIMEOUT = 315

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function phase(ctx)
  return ctx.state.panel and ctx.state.panel.phase
end

local function ownId()
  local pid = MPConfig and MPConfig.getPlayerServerID and MPConfig.getPlayerServerID()
  if pid == nil or tostring(pid) == "" or tonumber(pid) == nil or tonumber(pid) < 0 then return nil end
  return tostring(pid)
end

local function worldReady()
  local ok, state = pcall(function() return worldReadyState end)
  return ok and state == 2
end

local function loadingScreenClear()
  local ok, loading = pcall(function() return core_gamestate.loading() end)
  return ok and loading == false
end

local function roundCar(pid)
  return arcade.traffic.roundCar(pid)
end

local function ownsIn(keys, pid)
  for _, key in pairs(keys) do
    if type(key) == "string" and key:match("^(%d+)%-") == pid then return true end
  end
  return false
end

local function originals(s)
  local values = {}
  for key in pairs(s.changed or {}) do values[key] = s.saved[key] end
  return values
end

local function rolesIn(ctx)
  local runner, cops, participants = nil, 0, {}
  for _, row in ipairs(ctx.state.panel and ctx.state.panel.players or {}) do
    if row.role == "runner" then runner = row.name end
    if row.role == "cop" then cops = cops + 1 end
    if row.role == "runner" or row.role == "cop" then participants[row.name] = row.role end
  end
  return runner, cops, participants
end

local function rosterChanges(before, after)
  local changes = {}
  for name, role in pairs(before) do
    if after[name] ~= role then
      changes[#changes + 1] = name .. " was " .. role .. ", now " .. (after[name] or "out of the round")
    end
  end
  for name, role in pairs(after) do
    if not before[name] then changes[#changes + 1] = name .. " added as " .. role end
  end
  table.sort(changes)
  return changes
end

local function cleanup(ctx)
  if ctx.role ~= "runner" then return end
  local s = ctx.state
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn)
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  undo("round", function() command(ctx, "stop") end)
  if s.changed and next(s.changed) then
    local ok, err = pcall(cnr_lib.send, ctx, "cnr_panel", {action = "settings", id = "latejoin-cleanup", values = originals(s)})
    if ok then s.changed = {} else ctx.fail("cleanup settings", tostring(err)) end
  end
  undo("panelOpen", function() cnr_lib.send(ctx, "cnr_panel", {action = "close"}) end)
end

return function(helpers)
  local steps = {cleanup = cleanup}
  local function add(step, description)
    step.description = description
    steps[#steps + 1] = step
  end
  local function poll(role, name, timeout, description, fn, enter, onTimeout)
    add(helpers.on(role, {name = role .. " / " .. name, timeout = timeout, enter = enter, poll = fn, onTimeout = onTimeout}),
      description)
  end
  local function action(role, name, description, fn)
    add(helpers.on(role, helpers.action(role .. " / " .. name, fn)), description)
  end
  local function setupFail(ctx, name, reason)
    local s = ctx.state
    ctx.fail(name, reason)
    if not s.setupFailed then
      s.setupFailed = name .. ": " .. reason
      ctx.signal("setup-failed")
    end
    return true
  end
  local function setup(role, name, timeout, description, fn, enter, onTimeout)
    poll(role, name, timeout, description, function(ctx)
      if ctx.state.setupFailed then return true end
      return fn(ctx)
    end, function(ctx)
      if not ctx.state.setupFailed and enter then enter(ctx) end
    end, function(ctx)
      if not ctx.state.setupFailed then onTimeout(ctx) end
    end)
  end

  action("you", "watch for spectating",
    "Records your join, the first spectate message and the round cars from the server, as soon as Cops and Robbers loads during your join.",
    function(ctx)
      local s = ctx.state
      s.loadedAt = ctx.t
      s.carLists = {}
      ctx.listen("cnr_mode", function()
        s.joinedAt = s.joinedAt or ctx.t
      end)
      ctx.listen("cnr_spectate", function(data)
        if s.spectate then return end
        local ok, owned = pcall(function()
          return roundCar(assert(ownId(), "your server player ID is not available"))
        end)
        s.spectate = {at = ctx.t, phase = type(data) == "table" and data.phase or nil,
          owns = ok and owned ~= nil, ownsError = not ok and tostring(owned) or nil}
      end)
      ctx.listen("cnr_roundCars", function(data)
        if not s.spectate then return end
        local keys = type(data) == "table" and data.keys
        if type(keys) ~= "table" then return end
        s.carLists[#s.carLists + 1] = keys
      end)
    end)

  setup("runner", "open the panel", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.",
    function(ctx)
      local s = ctx.state
      if not s.panel then return end
      if phase(ctx) ~= "idle" then return setupFail(ctx, "preflight", "stop the round first (phase " .. tostring(phase(ctx)) .. ")") end
      if type(s.panel.settings) ~= "table" then return setupFail(ctx, "preflight", "the panel sent no settings") end
      s.saved, s.changed = s.panel.settings, {}
      ctx.pass("preflight", "idle")
      return true
    end,
    function(ctx)
      local s = ctx.state
      s.replies, s.roundEnds, s.panelSerial = {}, {}, 0
      ctx.listen("cnr_panelState", function(data)
        s.panel = data
        s.panelSerial = s.panelSerial + 1
      end)
      ctx.listen("cnr_panelReply", function(data) if type(data) == "table" and data.id then s.replies[data.id] = data end end)
      ctx.listen("cnr_roundEnd", function(data)
        if s.round and not s.endRequested then s.roundEnds[#s.roundEnds + 1] = tostring(type(data) == "table" and data.reason) end
      end)
      s.panelOpen = true
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    end,
    function(ctx) setupFail(ctx, "preflight", "the host panel did not answer") end)

  local settingsSent = false
  setup("runner", "round settings", 30,
    "Setting a one-hour catch hold, no time limit and no countdown or head start, so the round keeps running until you have joined. Waits up to 30 seconds for confirmation.",
    function(ctx)
      local s = ctx.state
      if not settingsSent then
        if phase(ctx) ~= "idle" then return end
        local values = {catchHoldSeconds = 3600, roundTimeLimitSeconds = 0, runnerCountdownSeconds = 0, headStartSeconds = 0}
        if s.saved.carMode == "evolving" then values.carMode = "random" end
        for key in pairs(values) do
          if s.saved[key] == nil then return setupFail(ctx, "round settings", "missing original " .. key) end
          s.changed[key] = true
        end
        cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "latejoin-settings", values = values})
        settingsSent = true
      end
      local reply = s.replies["latejoin-settings"]
      if not reply then return end
      if reply.ok ~= true then return setupFail(ctx, "round settings", tostring(reply.text)) end
      ctx.pass("round settings", tostring(reply.text or "accepted"))
      return true
    end,
    function() settingsSent = false end,
    function(ctx) setupFail(ctx, "round settings", "no confirmation within 30 s") end)

  local startSent = false
  setup("runner", "start the round", 120,
    "Starting a normal round with the runner client as runner; the cop client joins it as a participant. Waits up to two minutes for preparation.",
    function(ctx)
      local s = ctx.state
      if not startSent then
        if phase(ctx) ~= "idle" then return end
        s.round = true
        startSent = true
        command(ctx, "start " .. MPConfig.getNickname())
        return
      end
      local p = phase(ctx)
      if p == "prep" or p == "ready" then
        ctx.pass("normal round start", "phase " .. p)
        return true
      end
    end,
    function() startSent = false end,
    function(ctx) setupFail(ctx, "normal round start", "the round did not reach preparation; it needs the cop client as a participant") end)

  setup("runner", "go", 60, "The suite presses GO as soon as the round allows it.",
    function(ctx)
      local p, panel = phase(ctx), ctx.state.panel
      if (p == "prep" or p == "ready") and panel.can and panel.can.go and not panel.goBlocked then
        command(ctx, "go")
        return true
      end
    end, nil,
    function(ctx) setupFail(ctx, "go", "GO was not allowed within 60 s (phase " .. tostring(phase(ctx)) .. ")") end)

  setup("runner", "round running", 60, "Waiting up to a minute for the chase to run with this client as runner and a cop.",
    function(ctx)
      if phase(ctx) ~= "running" then return end
      local runner, cops, participants = rolesIn(ctx)
      if runner ~= MPConfig.getNickname() or cops < 1 then return end
      ctx.state.participants = participants
      ctx.pass("round running", "runner " .. runner .. ", " .. cops .. " cop(s)")
      return true
    end, nil,
    function(ctx)
      local runner, cops = rolesIn(ctx)
      setupFail(ctx, "round running", "phase " .. tostring(phase(ctx)) .. ", runner " .. tostring(runner) .. ", " .. cops .. " cop(s)")
    end)

  local join = helpers.request("runner / join you", "join", "you", nil, 360)
  add(helpers.on("runner", join),
    "Asks the conductor to start your game and join it to the running round, which can take up to five minutes through Steam.")

  local function judge(ctx)
    local s = ctx.state
    local pid = ownId()
    if not pid then return "fail", "your server player ID is not available" end
    if s.spectate.at - s.joinedAt > SPECTATE_WINDOW then
      return "fail", string.format("the spectate message came %.0f s after the join", s.spectate.at - s.joinedAt)
    end
    if s.spectate.phase ~= "running" then return "fail", "the spectate message was for phase " .. tostring(s.spectate.phase) end
    if s.spectate.ownsError then return "fail", "could not read the round cars at spectate: " .. s.spectate.ownsError end
    if s.spectate.owns then return "fail", "you owned a round car when the spectate message arrived" end
    if ownsIn(s.carLists[#s.carLists], pid) then return "fail", "the round cars include a car of yours" end
    local ok, owned = pcall(roundCar, pid)
    if not ok then return "fail", "could not read the round cars: " .. tostring(owned) end
    if owned ~= nil then return "fail", "you own a round car while spectating" end
    return "pass", string.format("spectate in phase running %.1f s after the join, no round car", s.spectate.at - s.joinedAt)
  end
  poll("you", "check spectating", CHECK_TIMEOUT,
    "Checking for a running-round spectate message within a minute of your join, then waiting until the check times out for a subsequent round car list with none of your cars.",
    function(ctx)
      local s = ctx.state
      if ctx.signaled("runner", "setup-failed") then
        ctx.fail(CHECK, "the runner client could not set up the round")
        return true
      end
      if not s.joinedAt then
        if ctx.t - s.loadedAt > JOIN_WINDOW then
          ctx.fail(CHECK, "the server did not confirm your join within " .. JOIN_WINDOW .. " s")
          return true
        end
        return
      end
      if not s.spectate then
        if ctx.t - s.joinedAt > SPECTATE_WINDOW then
          ctx.fail(CHECK, "no spectate message within " .. SPECTATE_WINDOW .. " s of the join")
          return true
        end
        return
      end
      if #s.carLists == 0 then return end
      local kind, detail = judge(ctx)
      ctx[kind](CHECK, detail)
      return true
    end, nil,
    function(ctx)
      local s = ctx.state
      local missing = not s.joinedAt and "join confirmation" or not s.spectate and "spectate message" or "round car list after spectate"
      ctx.fail(CHECK, "no " .. missing .. " before the check timed out")
    end)

  poll("you", "wait until the map has loaded", 240,
    "Waits up to four minutes for the map to finish loading and the loading screen to clear, then gives it five seconds to fade before the screenshot.",
    function(ctx)
      if ctx.signaled("runner", "setup-failed") then return true end
      local s = ctx.state
      if not worldReady() or not loadingScreenClear() then
        s.mapReadySince = nil
        return
      end
      s.mapReadySince = s.mapReadySince or ctx.t
      if ctx.t - s.mapReadySince < 5 then return end
      local detail = s.joinedAt and string.format("%.0f s after the join", ctx.t - s.joinedAt)
        or "join confirmation was unavailable"
      ctx.pass("map loaded", detail)
      return true
    end, nil,
    function(ctx)
      if not ctx.signaled("runner", "setup-failed") then
        ctx.fail("map loaded", "the map did not finish loading and stay ready for 5 s within the 240 s wait")
      end
    end)

  local look = helpers.look("you / spectator view", "Does the late joiner see the running round from the spectator camera?")
  add(helpers.on("you", look), "Takes a screenshot of the spectator view for the agent to judge after the run.")

  action("you", "signal observed", "Checks that you still have no round car after the map wait and the screenshot, then tells the other clients that you have observed the round.",
    function(ctx)
      if ctx.signaled("runner", "setup-failed") then ctx.signal("observed") return end
      local check = "no round car after loading"
      local ok, owned = pcall(function()
        local pid = assert(ownId(), "your server player ID is not available")
        for _, keys in ipairs(ctx.state.carLists) do
          if ownsIn(keys, pid) then return "a round car list included a car of yours" end
        end
        if roundCar(pid) ~= nil then return "you own a round car after loading" end
      end)
      if not ok then
        ctx.fail(check, "could not read the round cars: " .. tostring(owned))
      elseif owned then
        ctx.fail(check, owned)
      else
        ctx.pass(check, "no round car assigned")
      end
      ctx.signal("observed")
    end)

  add(helpers.on("runner", helpers.waitFor("runner / wait until you observed", "you", "observed", 600)),
    "Keeps the round running until your game has joined and observed it, up to ten minutes.")
  poll("cop", "wait until you observed", 900,
    "Keeps the cop in the round until your game has joined and observed it, or the runner reports that setup failed.",
    function(ctx)
      if ctx.signaled("you", "observed") or ctx.signaled("runner", "setup-failed") then return true end
    end)

  local refreshFrom
  setup("runner", "round goes on", 15, "Asking the panel for a fresh roster and checking that the same players are still in the round in the same roles.",
    function(ctx)
      local s = ctx.state
      if s.panelSerial <= refreshFrom then return end
      local _, _, participants = rolesIn(ctx)
      local changes = rosterChanges(s.participants, participants)
      local p = phase(ctx)
      if p == "running" and #s.roundEnds == 0 and #changes == 0 then
        ctx.pass(ROUND_CHECK, "phase running, same runner and cops")
      else
        ctx.fail(ROUND_CHECK, "phase " .. tostring(p)
          .. (#s.roundEnds > 0 and "; round ended: " .. table.concat(s.roundEnds, ", ") or "")
          .. (#changes > 0 and "; roster changed: " .. table.concat(changes, "; ") or ""))
      end
      return true
    end,
    function(ctx)
      refreshFrom = ctx.state.panelSerial
      cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    end,
    function(ctx) ctx.fail(ROUND_CHECK, "the panel sent no fresh state within 15 s") end)
  action("runner", "report setup failure", "Reporting the round check as failed when setup failed.",
    function(ctx)
      if ctx.state.setupFailed then ctx.fail(ROUND_CHECK, "setup failed: " .. ctx.state.setupFailed) end
    end)

  action("runner", "end the round", "Ending the round with stop.",
    function(ctx)
      if not ctx.state.round then return end
      ctx.state.endRequested = true
      command(ctx, "stop")
    end)

  poll("runner", "back to idle", 20, "Waiting up to 20 seconds for the round to end and the server to return to idle.",
    function(ctx)
      if not ctx.state.round or phase(ctx) == "idle" then
        ctx.state.round = nil
        return true
      end
    end)

  local restoreSent = false
  poll("runner", "restore settings", 30, "Restoring the host settings and waiting up to 30 seconds for confirmation.",
    function(ctx)
      local s = ctx.state
      if not restoreSent then
        if not next(s.changed or {}) then return true end
        cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "latejoin-restore", values = originals(s)})
        restoreSent = true
      end
      local reply = s.replies["latejoin-restore"]
      if not reply then return end
      if reply.ok ~= true then
        ctx.fail("restore settings", tostring(reply.text))
        return true
      end
      s.changed = {}
      ctx.pass("restore settings", tostring(reply.text or "accepted"))
      return true
    end,
    function() restoreSent = false end)

  action("runner", "close the panel", "Closing the host panel.",
    function(ctx)
      if not ctx.state.panelOpen then return end
      ctx.state.panelOpen = nil
      cnr_lib.send(ctx, "cnr_panel", {action = "close"})
    end)

  steps.required = {you = {CHECK}, runner = {ROUND_CHECK}}
  return steps
end
