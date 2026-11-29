local CHECK = "spectates the running round"
local ROUND_CHECK = "round goes on undisturbed"
local SPECTATE_WINDOW = 60

local function command(ctx, text)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function phase(ctx)
  return ctx.state.panel and ctx.state.panel.phase
end

local function ownsRoundCar()
  local pid = MPConfig and MPConfig.getPlayerServerID and MPConfig.getPlayerServerID()
  return require("copsAndRobbers/traffic").roundCar(pid) ~= nil
end

local function originals(s)
  local values = {}
  for key in pairs(s.changed or {}) do values[key] = s.saved[key] end
  return values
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
    local ok, err = pcall(ctx.send, "cnr_panel", {action = "settings", id = "latejoin-cleanup", values = originals(s)})
    if ok then s.changed = {} else ctx.fail("cleanup settings", tostring(err)) end
  end
  undo("panelOpen", function() ctx.send("cnr_panel", {action = "close"}) end)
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

  action("you", "watch for spectating",
    "Records the first spectate message from the server as soon as Cops and Robbers loads during your join.",
    function(ctx)
      local s = ctx.state
      s.joinedAt = ctx.t
      ctx.listen("cnr_spectate", function(data)
        if s.spectate then return end
        local ok, owns = pcall(ownsRoundCar)
        s.spectate = {at = ctx.t, phase = type(data) == "table" and data.phase or nil, owns = ok and owns or nil,
          ownsError = not ok and tostring(owns) or nil}
      end)
    end)

  poll("runner", "open the panel", 15, "Opening the host panel and checking that the server is idle, within 15 seconds.",
    function(ctx)
      local s = ctx.state
      if not s.panel then return end
      if phase(ctx) ~= "idle" then
        ctx.fail("preflight", "stop the round first (phase " .. tostring(phase(ctx)) .. ")")
        return "abort"
      end
      if type(s.panel.settings) ~= "table" then
        ctx.fail("preflight", "the panel sent no settings")
        return "abort"
      end
      s.saved, s.changed = s.panel.settings, {}
      ctx.pass("preflight", "idle")
      return true
    end,
    function(ctx)
      local s = ctx.state
      s.replies, s.roundEnds = {}, {}
      ctx.listen("cnr_panelState", function(data) s.panel = data end)
      ctx.listen("cnr_panelReply", function(data) if type(data) == "table" and data.id then s.replies[data.id] = data end end)
      ctx.listen("cnr_roundEnd", function(data)
        if s.round and not s.endRequested then s.roundEnds[#s.roundEnds + 1] = tostring(type(data) == "table" and data.reason) end
      end)
      s.panelOpen = true
      ctx.send("cnr_panel", {action = "open"})
    end)

  local settingsSent = false
  poll("runner", "round settings", 30,
    "Setting a one-hour catch hold and no countdown or head start, so the round keeps running until you have joined. Waits up to 30 seconds for confirmation.",
    function(ctx)
      local s = ctx.state
      if not settingsSent then
        if phase(ctx) ~= "idle" then return end
        local values = {catchHoldSeconds = 3600, runnerCountdownSeconds = 0, headStartSeconds = 0}
        if s.saved.carMode == "evolving" then values.carMode = "random" end
        for key in pairs(values) do
          if s.saved[key] == nil then
            ctx.fail("round settings", "missing original " .. key)
            return "abort"
          end
          s.changed[key] = true
        end
        ctx.send("cnr_panel", {action = "settings", id = "latejoin-settings", values = values})
        settingsSent = true
      end
      local reply = s.replies["latejoin-settings"]
      if not reply then return end
      if reply.ok ~= true then
        ctx.fail("round settings", tostring(reply.text))
        return "abort"
      end
      ctx.pass("round settings", tostring(reply.text or "accepted"))
      return true
    end,
    function() settingsSent = false end)

  local startSent = false
  poll("runner", "start the round", 120,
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
    function(ctx)
      ctx.fail("normal round start", "the round did not reach preparation; it needs the cop client as a participant")
    end)

  poll("runner", "go", 60, "The suite presses GO as soon as the round allows it.",
    function(ctx)
      local p, panel = phase(ctx), ctx.state.panel
      if (p == "prep" or p == "ready") and panel.can and panel.can.go and not panel.goBlocked then
        command(ctx, "go")
        return true
      end
    end)

  poll("runner", "round running", 60, "Waiting up to a minute for the chase to run.",
    function(ctx)
      if phase(ctx) == "running" then
        ctx.state.runningSince = ctx.t
        ctx.pass("round running", "phase running")
        return true
      end
    end, nil,
    function(ctx) ctx.fail("round running", "the chase did not start (phase " .. tostring(phase(ctx)) .. ")") end)

  local join = helpers.request("runner / join you", "join", "you", nil, 360)
  add(helpers.on("runner", join),
    "Asks the conductor to start your game and join it to the running round, which can take up to five minutes through Steam.")

  local function judge(ctx)
    local s = ctx.state
    local event = s.spectate
    if event.ownsError then return "fail", "could not read the round cars: " .. event.ownsError end
    if event.at - s.joinedAt > SPECTATE_WINDOW then
      return "fail", string.format("the spectate message came %.0f s after the join", event.at - s.joinedAt)
    end
    if event.phase ~= "running" then return "fail", "the spectate message was for phase " .. tostring(event.phase) end
    if event.owns then return "fail", "you owned a round car when the spectate message arrived" end
    local ok, owns = pcall(ownsRoundCar)
    if not ok then return "fail", "could not read the round cars: " .. tostring(owns) end
    if owns then return "fail", "you own a round car while spectating" end
    return "pass", string.format("spectate in phase running %.1f s after the join, no round car", event.at - s.joinedAt)
  end
  poll("you", "check spectating", SPECTATE_WINDOW + 15,
    "Checking that the server sent you a spectate message for the running round within a minute of your join, and that you own no round car.",
    function(ctx)
      local s = ctx.state
      if s.spectate then
        local kind, detail = judge(ctx)
        ctx[kind](CHECK, detail)
        return true
      end
      if ctx.t - s.joinedAt > SPECTATE_WINDOW then
        ctx.fail(CHECK, "no spectate message within " .. SPECTATE_WINDOW .. " s of the join")
        return true
      end
    end, nil,
    function(ctx) ctx.fail(CHECK, "no spectate message within " .. SPECTATE_WINDOW .. " s of the join") end)

  local look = helpers.look("you / spectator view", "Does the late joiner see the running round from the spectator camera?")
  add(helpers.on("you", look), "Takes a screenshot of the spectator view for the agent to judge after the run.")

  action("you", "signal observed", "Tells the other clients that you have observed the round.",
    function(ctx) ctx.signal("observed") end)

  add(helpers.on("runner", helpers.waitFor("runner / wait until you observed", "you", "observed", 600)),
    "Keeps the round running until your game has joined and observed it, up to ten minutes.")
  add(helpers.on("cop", helpers.waitFor("cop / wait until you observed", "you", "observed", 600)),
    "Keeps the cop in the round until your game has joined and observed it, up to ten minutes.")

  action("runner", "round goes on", "Checking that the round is still running after you joined.",
    function(ctx)
      local s = ctx.state
      if phase(ctx) == "running" and #s.roundEnds == 0 then
        ctx.pass(ROUND_CHECK, "phase running")
      else
        ctx.fail(ROUND_CHECK, "phase " .. tostring(phase(ctx))
          .. (#s.roundEnds > 0 and ", round ended: " .. table.concat(s.roundEnds, ", ") or ""))
      end
    end)

  action("runner", "end the round", "Ending the round with stop.",
    function(ctx)
      ctx.state.endRequested = true
      command(ctx, "stop")
    end)

  poll("runner", "back to idle", 20, "Waiting up to 20 seconds for the round to end and the server to return to idle.",
    function(ctx)
      if phase(ctx) == "idle" then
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
        ctx.send("cnr_panel", {action = "settings", id = "latejoin-restore", values = originals(s)})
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
      ctx.state.panelOpen = nil
      ctx.send("cnr_panel", {action = "close"})
    end)

  steps.required = {you = {CHECK}, runner = {ROUND_CHECK}}
  return steps
end
