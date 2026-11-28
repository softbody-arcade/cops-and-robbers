local function command(ctx, text)
  ctx.send("cnr_panel", {action = "command", text = text})
end

local function cleanup(ctx, continuing)
  local s = ctx.state
  local function undo(key, fn)
    if not s[key] then return end
    local ok, err = pcall(fn)
    if ok then s[key] = nil else ctx.fail("cleanup " .. key, tostring(err)) end
  end
  undo("auto", function() command(ctx, "auto off") end)
  undo("round", function() command(ctx, "stop") end)
  if continuing then return end
  undo("changedDelay", function()
    ctx.send("cnr_panel", {action = "settings", values = {autoNextDelaySeconds = s.origDelay}, id = "pt-cleanup"})
    ctx.note("Requested original autoNextDelaySeconds " .. s.origDelay)
  end)
  undo("restoreAuto", function()
    command(ctx, "auto on")
    ctx.note("Restored automatic next round to on")
  end)
  undo("boardOpen", function() ctx.send("cnr_board", {action = "close"}) end)
  undo("panelOpen", function() ctx.send("cnr_panel", {action = "close"}) end)
end

local function phase(ctx)
  return ctx.state.panel and ctx.state.panel.phase
end

local function recent(ctx, event, key, pattern)
  local rows = ctx.events(event)
  for i = #rows, 1, -1 do
    local row = rows[i]
    if row.at < ctx.state.since then break end
    local d = row.data
    if type(d) == "table" and (not key or type(d[key]) == "string" and d[key]:find(pattern, 1, true)) then return d end
  end
end

local function reply(ctx, pattern)
  return recent(ctx, "cnr_panelReply", "text", pattern) or recent(ctx, "cnr_notice", "msg", pattern)
end

return function(helpers)
  local steps = {cleanup = cleanup}
  local function add(name, timeout, enter, poll, fatal)
    local function guarded(ctx, fn)
      local ok, result = pcall(fn, ctx)
      if ok then return result end
      cleanup(ctx, true)
      ctx.fail(name, tostring(result))
      ctx.state.failedStep = name
      return true
    end
    steps[#steps + 1] = {
      name = name, timeout = timeout, fatal = fatal,
      enter = function(ctx)
        ctx.state.since = ctx.t
        if enter then return guarded(ctx, enter) end
      end,
      poll = function(ctx)
        if ctx.state.failedStep == name then return fatal and "abort" or true end
        local result = guarded(ctx, poll)
        if fatal and ctx.state.failedStep == name then return "abort" end
        return result
      end,
      onTimeout = function(ctx) cleanup(ctx, true) end,
    }
  end

  add("panel opens", 10, function(ctx)
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    local s = ctx.state
    s.nick = MPConfig.getNickname()
    assert(s.nick and s.nick ~= "", "no nickname")
    ctx.listen("cnr_panelState", function(d) s.panel = d end)
    ctx.listen("cnr_boardState", function(d) s.board = d end)
    ctx.listen("cnr_panelReply", function() end)
    ctx.listen("cnr_notice", function() end)
    ctx.listen("cnr_roundEnd", function() end)
    s.panelOpen = true
    ctx.send("cnr_panel", {action = "open"})
  end, function(ctx)
    local p = ctx.state.panel
    if not p then return end
    if p.phase ~= "idle" then
      ctx.fail("panel opens", "phase is " .. tostring(p.phase) .. ", cancel the round first")
      return "abort"
    end
    ctx.state.origDelay = p.settings and p.settings.autoNextDelaySeconds
    if ctx.state.origDelay == nil then
      ctx.fail("panel opens", "missing original autoNextDelaySeconds")
      return "abort"
    end
    ctx.pass("panel opens", "version " .. tostring(p.version) .. " on " .. tostring(p.map) .. ", carMode " .. tostring(p.settings.carMode) .. ", autoNextDelaySeconds " .. ctx.state.origDelay)
    return true
  end, true)

  local function delayReply(ctx, id)
    for _, row in ipairs(ctx.events("cnr_panelReply")) do
      if row.data.id == id then return row.data end
    end
  end
  add("check 4: save a setting", 10, function(ctx)
    ctx.state.changedDelay = true
    ctx.send("cnr_panel", {action = "settings", values = {autoNextDelaySeconds = 10}, id = "pt1"})
  end, function(ctx)
    local r = delayReply(ctx, "pt1")
    if not r then return end
    if r.ok ~= true then ctx.fail("check 4: save a setting", tostring(r.text)) return true end
    if ctx.state.panel.settings.autoNextDelaySeconds == 10 then
      ctx.pass("check 4: save a setting", "autoNextDelaySeconds " .. ctx.state.origDelay .. " -> 10, panel shows 10")
      cleanup(ctx, true)
      return true
    end
  end)
  add("check 5: leaderboard opens", 10, function(ctx)
    ctx.state.boardOpen = true
    ctx.send("cnr_board", {action = "open"})
  end, function(ctx)
    local b = ctx.state.board
    if b then
      ctx.state.roundsBefore = #b.rounds
      ctx.pass("check 5: leaderboard opens", "rounds " .. #b.rounds .. ", runners " .. #b.runners)
      cleanup(ctx, true)
      return true
    end
  end)
  add("check 6: automatic rounds on", 10, function(ctx)
    ctx.state.restoreAuto = ctx.state.panel.auto == true
    ctx.state.auto = true
    command(ctx, "auto on")
  end, function(ctx)
    if reply(ctx, "Automatic next round: on") and ctx.state.panel.auto then
      ctx.pass("check 6: automatic rounds on", "panel shows auto on")
      return true
    end
  end)

  local function start(name, practice)
    add(name, 90, function(ctx)
      ctx.toast(practice and "Practice round: stay still, the AI cops should catch you" or "Playtest running: don't drive or touch the panel until it says done", 20)
      ctx.state.round = true
      command(ctx, practice and "test runner" or "start " .. ctx.state.nick)
    end, function(ctx)
      local p = ctx.state.panel
      if p.phase == "prep" or p.phase == "ready" then
        local detail = practice and ", test " .. tostring(p.test) or ", car " .. tostring(p.car)
        ctx.pass(name, "phase " .. p.phase .. detail)
        return true
      end
      local r = reply(ctx, "")
      if not practice and r and r.tone == "warn" then
        ctx.fail(name, tostring(r.text or r.msg))
        return "abort"
      end
    end)
  end
  local function chase(prefix)
    add(prefix .. ": GO", 60, nil, function(ctx)
      local p = ctx.state.panel
      if p.can and p.can.go and not p.goBlocked then
        command(ctx, "go")
        ctx.pass(prefix .. ": GO", "go sent")
        return true
      end
    end)
    add(prefix .. ": chase running", 60, nil, function(ctx)
      if phase(ctx) == "running" then
        ctx.pass(prefix .. ": chase running", "phase running")
        return true
      end
    end)
  end

  start("check 1: round starts", false)
  chase("check 1")
  local drive = helpers.wait("check 1: drive a while", 8)
  drive.onTimeout = function(ctx) cleanup(ctx, true) end
  steps[#steps + 1] = drive
  add("check 1: end the round", 20, function(ctx) command(ctx, "end") end, function(ctx)
    local e = recent(ctx, "cnr_roundEnd")
    if not e then return end
    if e.reason == "called" and e.autoNextSeconds == 10 then
      ctx.pass("check 1: end the round", "reason called, survived " .. tostring(e.survivedSeconds) .. ", next round in 10 s")
    else
      ctx.fail("check 1: end the round", "reason " .. tostring(e.reason) .. ", autoNextSeconds " .. tostring(e.autoNextSeconds))
    end
    return true
  end)
  add("check 5: rounds tab gets the round", 20, nil, function(ctx)
    local s = ctx.state
    if s.board and #s.board.rounds > s.roundsBefore then
      local top = s.board.rounds[1] or {}
      ctx.pass("check 5: rounds tab gets the round", "rounds " .. s.roundsBefore .. " -> " .. #s.board.rounds .. ", newest " .. tostring(top.player) .. " " .. tostring(top.endReason or top.reason))
      return true
    end
  end)
  add("check 6: next round is scheduled", 10, nil, function(ctx)
    local nextRound = ctx.state.panel.autoNext
    if nextRound then
      ctx.pass("check 6: next round is scheduled", "in " .. tostring(nextRound.seconds) .. " s, runner " .. tostring(nextRound.runner))
      return true
    end
  end)
  add("check 6: automatic round starts", 30, nil, function(ctx)
    if phase(ctx) and phase(ctx) ~= "idle" then
      ctx.pass("check 6: automatic round starts", "phase " .. phase(ctx))
      return true
    end
  end)
  add("check 6: cancel it", 20, function(ctx) command(ctx, "stop") end, function(ctx)
    if phase(ctx) == "idle" then
      ctx.state.round = nil
      ctx.pass("check 6: cancel it", "phase idle")
      return true
    end
  end)
  add("check 6: automatic rounds off", 10, function(ctx) command(ctx, "auto off") end, function(ctx)
    local p = ctx.state.panel
    if reply(ctx, "Automatic next round: off") and p.auto == false and not p.autoNext then
      ctx.state.auto = nil
      ctx.pass("check 6: automatic rounds off", "panel shows auto off, nothing scheduled")
      cleanup(ctx, true)
      return true
    end
  end)
  start("check 2: practice as runner starts", true)
  chase("check 2")
  add("check 2: AI cops catch the runner", 240, nil, function(ctx)
    local e = recent(ctx, "cnr_roundEnd")
    if not e then return end
    if e.reason == "caught" then
      ctx.pass("check 2: AI cops catch the runner", "caught after " .. tostring(e.survivedSeconds) .. " s by " .. table.concat(type(e.catchers) == "table" and e.catchers or {}, ", "))
    else
      ctx.fail("check 2: AI cops catch the runner", "round ended with " .. tostring(e.reason))
    end
    ctx.state.round = nil
    cleanup(ctx, true)
    return true
  end)
  add("back to idle", 30, nil, function(ctx)
    if phase(ctx) == "idle" then ctx.pass("back to idle", "phase idle") return true end
  end)
  add("restore the setting", 10, function(ctx)
    ctx.send("cnr_panel", {action = "settings", values = {autoNextDelaySeconds = ctx.state.origDelay}, id = "pt2"})
  end, function(ctx)
    local r = delayReply(ctx, "pt2")
    if not r then return end
    if r.ok == true then
      ctx.pass("restore the setting", "autoNextDelaySeconds back to " .. ctx.state.origDelay)
      ctx.state.changedDelay = nil
    else
      ctx.fail("restore the setting", tostring(r.text))
    end
    cleanup(ctx, true)
    return true
  end)
  return steps
end
