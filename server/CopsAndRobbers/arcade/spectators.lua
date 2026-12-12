local spectators = {}

function spectators.new(roster, messages)
  local k = {}
  local parked = roster:perPlayer("parkedBystanders", "early")

  function k:spectate(pid, payload, label)
    messages.log(string.format("%s spectates (%s)", roster:name(pid) or tostring(pid), tostring(label)))
    return messages.send(pid, "cnr_spectate", payload)
  end

  function k:isParked(pid)
    return parked[pid] == true
  end

  function k:park(pid)
    if parked[pid] then return end
    if messages.send(pid, "cnr_parkBystanderCars", { on = true }) ~= false then parked[pid] = true end
  end

  local function release(pid)
    local delivered = messages.send(pid, "cnr_parkBystanderCars", { on = false })
    if delivered ~= false then parked[pid] = nil end
  end

  function k:releaseAll()
    for pid in pairs(parked) do
      release(pid)
      parked[pid] = nil
    end
  end

  function k:releaseRecovery(guard)
    for pid in pairs(parked) do guard("parked spectator " .. pid, release, pid) end
  end

  return k
end

return spectators
