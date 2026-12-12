local autoRounds = {}

function autoRounds.new()
  local a = {}
  local nextAt

  function a:schedule(at)
    nextAt = at
  end

  function a:cancel()
    local previous = nextAt
    nextAt = nil
    return previous
  end

  function a:pending()
    return nextAt
  end

  function a:due(now)
    return nextAt ~= nil and now >= nextAt
  end

  return a
end

function autoRounds.register(p, ctx)
  p:command("auto", function(pid, cmd, m)
    local arg = cmd.args[1] and cmd.args[1]:lower()
    if arg ~= "on" and arg ~= "off" then arg = ctx.settings:get("autoNextRound") and "off" or "on" end
    local ok, err = ctx.settings:set("autoNextRound", arg)
    if not ok then return m.refuse(pid, err) end
    ctx.pushRules()
    if arg == "off" then
      ctx.a:cancel()
      ctx.send(-1, "cnr_autoNext", {})
    end
    m.reply(pid, "Automatic next round: " .. arg)
  end)

  local function startScheduled(caller)
    ctx.a:cancel()
    if ctx.isActive() then return end
    if not ctx.startNext(caller) then ctx.send(-1, "cnr_autoNext", {}) end
  end

  p:command("next", function(pid, cmd, m)
    if not ctx.a:pending() then return m.refuse(pid, "No round is scheduled") end
    startScheduled(pid)
  end)

  p:command("reload", function(pid, cmd, m)
    if ctx.isActive() then return m.refuse(pid, "Stop the round before reloading") end
    local _, warnings, _, fallback, panelWarning = ctx.reloadRound()
    ctx.pushRules()
    if fallback then return m.reply(pid, fallback, "warn") end
    if warnings and #warnings > 0 then
      local summary = "Config applied with warnings."
      if panelWarning then summary = summary .. " " .. panelWarning .. "." end
      local more = #warnings - 1
      if more > 0 then
        summary = summary .. string.format(" %d more warning%s.", more, more == 1 and "" or "s")
      end
      return m.reply(pid, summary .. " See server log.", "warn")
    end
    m.reply(pid, "Config reloaded")
  end)

  return startScheduled
end

return autoRounds
