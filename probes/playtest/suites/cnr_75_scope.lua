local SETTINGS = "host settings saved and restored"
local BOARD = "leaderboard opened and filtered"
local SAVE = "75-settings"
local RESTORE = "75-settings-restore"

return function(h)
  local function step(name, description, enter, poll)
    return h.on("you", {name = name, description = description, timeout = 30, fatal = true,
      enter = enter, poll = poll})
  end

  local function setHeadStart(id, value, view)
    assert(copsAndRobbers.panel({action = "settings", id = id, values = {headStartSeconds = value},
      _cnr = view._cnr}), "host settings request was not sent")
  end

  return {
    step("manager attached", "Wait for an authenticated Cops and Robbers session.", nil, function()
      return worldReadyState == 2 and arcade and arcade.net and arcade.net.scope() ~= nil
    end),
    step("host panel opened", "Open the host panel and collect its current server view.", function(ctx)
      local s = ctx.state
      s.trigger = guihooks.trigger
      s.replies = {}
      s.observe = function(event, ...)
        local payload = ...
        if event == "CnRPanel" and payload and payload._cnr then s.panel = payload end
        if event == "CnRPanelReply" and payload and (payload.id == SAVE or payload.id == RESTORE) then
          s.replies[payload.id] = payload
        end
        if event == "CnRBoard" and payload and payload._cnr then s.board = payload end
        return s.trigger(event, ...)
      end
      guihooks.trigger = s.observe
      assert(copsAndRobbers.panel({action = "open"}), "host panel open was not sent")
    end, function(ctx)
      local p = ctx.state.panel
      return p and p.phase == "idle" and p.can.settings and type(p.settings.headStartSeconds) == "number"
    end),
    step("host settings saved", "Save a temporary value through the same bridge as the host panel.", function(ctx)
      local s = ctx.state
      s.original = s.panel.settings.headStartSeconds
      s.temporary = s.original == 17 and 18 or 17
      s.restoreNeeded = true
      setHeadStart(SAVE, s.temporary, s.panel)
    end, function(ctx)
      local s = ctx.state
      local reply = s.replies[SAVE]
      if not reply then return end
      assert(reply.ok, reply.text)
      return s.panel.settings.headStartSeconds == s.temporary
    end),
    step(SETTINGS, "Restore the original value and verify the server acknowledgement.", function(ctx)
      local s = ctx.state
      setHeadStart(RESTORE, s.original, s.panel)
    end, function(ctx)
      local s = ctx.state
      local reply = s.replies[RESTORE]
      if not reply then return end
      assert(reply.ok, reply.text)
      if s.panel.settings.headStartSeconds ~= s.original then return end
      s.restoreNeeded = false
      ctx.pass(SETTINGS)
      return true
    end),
    step("leaderboard opened", "Open the leaderboard through its client bridge.", function(ctx)
      ctx.state.board = nil
      assert(copsAndRobbers.board({action = "open"}), "leaderboard open was not sent")
    end, function(ctx)
      local b = ctx.state.board
      return b and type(b.map) == "string" and type(b.filter) == "string"
    end),
    step(BOARD, "Apply a different map filter using the scope of the received leaderboard.", function(ctx)
      local s = ctx.state
      s.filter = s.board.filter == "all" and s.board.map or "all"
      assert(copsAndRobbers.board({action = "filter", map = s.filter, mode = s.board.mode,
        traffic = s.board.traffic, _cnr = s.board._cnr}), "leaderboard filter was not sent")
    end, function(ctx)
      if ctx.state.board.filter ~= ctx.state.filter then return end
      ctx.pass(BOARD)
      return true
    end),
    required = {you = {SETTINGS, BOARD}},
    cleanup = function(ctx)
      local s = ctx.state
      if not s.observe then return end
      if guihooks.trigger == s.observe then guihooks.trigger = s.trigger end
      if not copsAndRobbers then return end
      if s.restoreNeeded then
        copsAndRobbers.panel({action = "settings", id = RESTORE, values = {headStartSeconds = s.original}, _cnr = s.panel._cnr})
      end
      copsAndRobbers.panel({action = "close"})
      copsAndRobbers.board({action = "close"})
    end,
  }
end
