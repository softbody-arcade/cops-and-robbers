local messages = {}

function messages.new(options)
  local m = {}
  local prefix = assert(options and options.prefix, "messages require a prefix")
  local panelMirror

  function m.log(text)
    print(prefix .. text)
  end

  local function validRecipient(pid)
    return type(pid) == "number" and (pid >= 0 or pid == -1)
  end

  function m.sendControl(pid, event, payload)
    if not validRecipient(pid) then return end
    return MP.TriggerClientEvent(pid, event, Util.JsonEncode(payload or {}))
  end

  function m.send(pid, event, payload, operation)
    if not validRecipient(pid) then return end
    if options.channel then
      local session = options.channel()
      if not session then return false, "session authority unavailable" end
      local player = session.players[pid]
      if pid ~= -1 and not (player and player.attachment) then return false, "client not attached" end
      payload = session:tag(payload, { attachment = player and player.attachment, operation = operation })
    end
    return MP.TriggerClientEvent(pid, event, Util.JsonEncode(payload or {}))
  end

  function m.notify(pid, text, tone)
    m.send(pid, "cnr_notice", { msg = text, tone = tone or "info" })
  end

  function m.reply(pid, text, tone)
    if panelMirror and pid == panelMirror then
      m.send(pid, "cnr_panelReply", { text = text, tone = tone })
    else
      m.notify(pid, text, tone)
    end
  end

  function m.refuse(pid, text)
    m.reply(pid, text, "warn")
  end

  function m.broadcast(text, tone)
    m.notify(-1, text, tone)
  end

  function m.mirrored(pid, fn, ...)
    local previous = panelMirror
    panelMirror = pid
    local ok, err = pcall(fn, ...)
    panelMirror = previous
    if not ok and m.rethrowFault then m.rethrowFault(err) end
    return ok, err
  end

  return m
end

return messages
