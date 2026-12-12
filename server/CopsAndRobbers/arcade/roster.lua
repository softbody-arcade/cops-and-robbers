local roster = {}

function roster.new(attached)
  local r = {}
  local groupByName = {}
  local groups = { early = {}, late = {} }

  function r:perPlayer(name, group)
    local existingGroup = groupByName[name]
    if existingGroup and existingGroup ~= group then
      error(string.format("per-player table %s belongs to group %s, requested %s", name, existingGroup, group), 2)
    end
    local entriesByName = groups[group]
    if not entriesByName then error("unknown per-player group " .. tostring(group), 2) end
    if not existingGroup then
      entriesByName[name] = {}
      groupByName[name] = group
    end
    return entriesByName[name]
  end

  function r:clear(name)
    local group = groupByName[name]
    if not group then error("unknown per-player table " .. tostring(name), 2) end
    local entries = groups[group][name]
    for pid in pairs(entries) do entries[pid] = nil end
  end

  function r:leaveEarly(pid)
    for _, entries in pairs(groups.early) do entries[pid] = nil end
  end

  function r:leaveLate(pid)
    for _, entries in pairs(groups.late) do entries[pid] = nil end
  end

  function r:players()
    return MP.GetPlayers() or {}
  end

  function r:attached(pid)
    return not attached or attached(pid)
  end

  function r:compatible(players)
    local list = {}
    for pid, name in pairs(players or self:players()) do
      if self:attached(pid) then list[pid] = name end
    end
    return list
  end

  function r:name(pid)
    return MP.GetPlayerName(pid)
  end

  function r:key(pid)
    local ids = MP.GetPlayerIdentifiers and MP.GetPlayerIdentifiers(pid)
    if type(ids) == "table" and ids.beammp and tostring(ids.beammp) ~= "" then
      return "beammp:" .. tostring(ids.beammp)
    end
    return "name:" .. tostring(self:name(pid) or pid)
  end

  function r:pidForKey(key)
    for pid in pairs(self:players()) do
      if self:key(pid) == key then return pid end
    end
    return nil
  end

  local sitOut = r:perPlayer("sitOut", "early")

  local faults = r:perPlayer("clientFaults", "early")

  function r:clientFault(pid, session, participant)
    local history = faults[pid] or { strikes = 0 }
    if history.session == session then return false end
    history.session = session
    if participant then
      history.participation = session
      history.strikes = history.strikes + 1
      if history.strikes >= 2 then history.sitOut = true end
    end
    faults[pid] = history
    return true
  end

  function r:faulted(pid, session)
    return faults[pid] ~= nil and faults[pid].session == session
  end

  function r:lostParticipation(pid, session)
    return session ~= nil and faults[pid] ~= nil and faults[pid].participation == session
  end

  function r:healthyRound(pid)
    if faults[pid] then faults[pid].strikes = 0 end
  end

  function r:setSitOut(pid, on)
    sitOut[pid] = on or nil
  end

  function r:sittingOut(pid)
    return sitOut[pid] == true or (faults[pid] ~= nil and faults[pid].sitOut == true)
  end

  function r:sitOutSnapshot()
    local snapshot = {}
    for pid, on in pairs(sitOut) do snapshot[pid] = on end
    for pid, history in pairs(faults) do
      if history.sitOut then snapshot[pid] = true end
    end
    return snapshot
  end

  function r:playing(players)
    local list, count = {}, 0
    for pid, name in pairs(players) do
      if self:attached(pid) and not self:sittingOut(pid) then
        list[pid] = name
        count = count + 1
      end
    end
    return list, count
  end

  function r:playingList(players)
    local playing = self:playing(players)
    local pids = {}
    for pid in pairs(playing) do pids[#pids + 1] = pid end
    table.sort(pids)
    return pids
  end

  return r
end

return roster
