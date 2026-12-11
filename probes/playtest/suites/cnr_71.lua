local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function originalSettings(s)
  return {autoNextDelaySeconds = s.origDelay, carMode = s.originalCarMode}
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
  undo("changedSettings", function()
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", values = originalSettings(s), id = "pt-cleanup"})
    ctx.note("Requested original autoNextDelaySeconds " .. s.origDelay .. (s.originalCarMode and ", carMode evolving" or ""))
  end)
  undo("restoreAuto", function()
    command(ctx, "auto on")
    ctx.note("Restored automatic next round to on")
  end)
  undo("boardOpen", function() cnr_lib.send(ctx, "cnr_board", {action = "close"}) end)
  undo("panelOpen", function() cnr_lib.send(ctx, "cnr_panel", {action = "close"}) end)
end

local function phase(ctx)
  return ctx.state.panel and ctx.state.panel.phase
end

local function roundEnd(ctx)
  for _, row in ipairs(ctx.events("cnr_roundEnd")) do
    if row.at >= ctx.state.since then return row.data end
  end
end

local function reply(ctx, pattern)
  for _, row in ipairs(ctx.state.messages) do
    if row.at >= ctx.state.since and type(row.text) == "string" and row.text:find(pattern, 1, true) then return row end
  end
end

local function settingsReply(ctx, id)
  for _, row in ipairs(ctx.events("cnr_panelReply")) do
    if row.data.id == id then return row.data end
  end
end

return function(helpers)
  local steps = {cleanup = cleanup}
  local function add(name, timeout, description, enter, poll, fatal)
    local function guarded(ctx, fn)
      local ok, result = pcall(fn, ctx)
      if ok then return result end
      cleanup(ctx, true)
      ctx.fail(name, tostring(result))
      ctx.state.failedStep = name
      return true
    end
    steps[#steps + 1] = {
      name = name, description = description or "Waiting for " .. name .. ".", generic = not description, timeout = timeout, fatal = fatal,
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

  add("panel opens", 10, "Opening the host panel and checking the idle server within ten seconds.", function(ctx)
    assert(AddEventHandler and TriggerServerEvent, "not connected to a BeamMP server")
    local s = ctx.state
    s.nick = MPConfig.getNickname()
    assert(s.nick and s.nick ~= "", "no nickname")
    ctx.listen("cnr_panelState", function(d) s.panel = d end)
    ctx.listen("cnr_boardState", function(d) s.board = d end)
    s.messages = {}
    local function listenMessage(event, field)
      ctx.listen(event, function(data)
        if type(data) == "table" then
          local rows = ctx.events(event)
          s.messages[#s.messages + 1] = {at = rows[#rows].at, text = data[field], tone = data.tone}
        end
      end)
    end
    listenMessage("cnr_panelReply", "text")
    listenMessage("cnr_notice", "msg")
    ctx.listen("cnr_roundEnd", function() end)
    s.panelOpen = true
    cnr_lib.send(ctx, "cnr_panel", {action = "open"})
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
    if p.settings.carMode == "evolving" and not ctx.state.originalCarMode then
      ctx.state.originalCarMode = "evolving"
      ctx.state.changedSettings = true
      cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "pt-mode", values = {carMode = "random"}})
    end
    if ctx.state.originalCarMode then
      local r = settingsReply(ctx, "pt-mode")
      if not r then return end
      assert(r.ok == true, tostring(r.text))
      if p.settings.carMode ~= "random" then return end
    end
    ctx.pass("panel opens", "version " .. tostring(p.version) .. " on " .. tostring(p.map) .. ", carMode " .. tostring(p.settings.carMode) .. ", autoNextDelaySeconds " .. ctx.state.origDelay)
    return true
  end, true)

  add("check 4: save a setting", 10, "Saving the automatic-round delay and waiting up to ten seconds for confirmation.", function(ctx)
    ctx.state.changedSettings = true
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", values = {autoNextDelaySeconds = 10}, id = "pt1"})
  end, function(ctx)
    local r = settingsReply(ctx, "pt1")
    if not r then return end
    if r.ok ~= true then ctx.fail("check 4: save a setting", tostring(r.text)) return true end
    if ctx.state.panel.settings.autoNextDelaySeconds == 10 then
      ctx.pass("check 4: save a setting", "autoNextDelaySeconds " .. ctx.state.origDelay .. " -> 10, panel shows 10")
      cleanup(ctx, true)
      return true
    end
  end)
  add("check 5: leaderboard opens", 10, "Opening the leaderboard and waiting up to ten seconds for its rounds.", function(ctx)
    ctx.state.boardOpen = true
    cnr_lib.send(ctx, "cnr_board", {action = "open"})
  end, function(ctx)
    local b = ctx.state.board
    if b then
      ctx.state.roundsBefore = #(b.rounds or {})
      ctx.pass("check 5: leaderboard opens", "rounds " .. ctx.state.roundsBefore .. ", runners " .. #(b.runners or {}))
      cleanup(ctx, true)
      return true
    end
  end)
  add("check 6: automatic rounds on", 10, "Enabling automatic rounds and waiting up to ten seconds for confirmation.", function(ctx)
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
    add(name, 90, practice and "Starting runner practice and waiting up to 90 seconds for preparation; stay still." or "Starting a round and waiting up to 90 seconds for preparation; do not touch the panel.", function(ctx)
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
    add(prefix .. ": GO", 60, "The suite presses GO itself as soon as the round allows it; nothing to do.", nil, function(ctx)
      local p = ctx.state.panel
      if p.can and p.can.go and not p.goBlocked then
        command(ctx, "go")
        return true
      end
    end)
    add(prefix .. ": chase running", 60, "Waiting up to one minute for the chase to start; stay still.", nil, function(ctx)
      return phase(ctx) == "running"
    end)
  end

  start("check 1: round starts", false)
  chase("check 1")
  local drive = helpers.wait("check 1: drive a while", 8)
  drive.description = "Waiting eight seconds during the chase; stay still and leave the panel alone."
  drive.onTimeout = function(ctx) cleanup(ctx, true) end
  steps[#steps + 1] = drive
  add("check 1: end the round", 20, "Ending the round and waiting up to 20 seconds for the result.", function(ctx) command(ctx, "end") end, function(ctx)
    local e = roundEnd(ctx)
    if not e then return end
    if e.reason == "called" and e.autoNextSeconds == 10 then
      ctx.pass("check 1: end the round", "reason called, survived " .. tostring(e.survivedSeconds) .. ", next round in 10 s")
    else
      ctx.fail("check 1: end the round", "reason " .. tostring(e.reason) .. ", autoNextSeconds " .. tostring(e.autoNextSeconds))
    end
    return true
  end)
  add("check 5: rounds tab gets the round", 20, "Waiting up to 20 seconds for the finished round to appear on the leaderboard.", nil, function(ctx)
    local s = ctx.state
    if s.board and s.roundsBefore and #(s.board.rounds or {}) > s.roundsBefore then
      local top = s.board.rounds[1] or {}
      ctx.pass("check 5: rounds tab gets the round", "rounds " .. s.roundsBefore .. " -> " .. #s.board.rounds .. ", newest " .. tostring(top.player) .. " " .. tostring(top.endReason or top.reason))
      return true
    end
  end)
  add("check 6: next round is scheduled", 10, "Waiting up to ten seconds for the next automatic round to be scheduled.", nil, function(ctx)
    local nextRound = ctx.state.panel.autoNext
    if nextRound then
      ctx.pass("check 6: next round is scheduled", "in " .. tostring(nextRound.seconds) .. " s, runner " .. tostring(nextRound.runner))
      return true
    end
  end)
  add("check 6: automatic round starts", 30, "Waiting up to 30 seconds for the scheduled round to start.", nil, function(ctx)
    if phase(ctx) and phase(ctx) ~= "idle" then
      ctx.pass("check 6: automatic round starts", "phase " .. phase(ctx))
      return true
    end
  end)
  add("check 6: cancel it", 20, "Stopping the automatic round and waiting up to 20 seconds for idle.", function(ctx) command(ctx, "stop") end, function(ctx)
    if phase(ctx) == "idle" then
      ctx.state.round = nil
      return true
    end
  end)
  add("check 6: automatic rounds off", 10, "Disabling automatic rounds and waiting up to ten seconds for confirmation.", function(ctx) command(ctx, "auto off") end, function(ctx)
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
  add("check 2: AI cops catch the runner", 240, "Stay still while the AI cops catch you; this can take up to four minutes.", nil, function(ctx)
    local e = roundEnd(ctx)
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
  add("back to idle", 30, "Waiting up to 30 seconds for the server to return to idle after the practice.", nil, function(ctx)
    return phase(ctx) == "idle"
  end)
  add("restore the setting", 10, "Restoring the original host settings and waiting up to ten seconds for confirmation.", function(ctx)
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", values = originalSettings(ctx.state), id = "pt2"})
  end, function(ctx)
    local r = settingsReply(ctx, "pt2")
    if not r then return end
    if r.ok == true then
      ctx.pass("restore the setting", "autoNextDelaySeconds back to " .. ctx.state.origDelay)
      ctx.state.changedSettings = nil
    else
      ctx.fail("restore the setting", tostring(r.text))
    end
    cleanup(ctx, true)
    return true
  end)
  return steps
end
