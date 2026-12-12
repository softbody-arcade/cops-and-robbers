local vec = require("arcade.vec")
local tables = require("arcade.tables")
local cars = {}

function cars.new(roster, messages, traffic)
  local c = {}
  local entries = roster:perPlayer("roundCarEntries", "late")
  local publishing = false
  local nextInstance = 0
  local lastSignature
  local roundOwned, recovering, prior = {}, {}, {}
  local nextCleanupId = 0
  local parked, permits = {}, {}

  local function entryFor(pid)
    if not entries[pid] then entries[pid] = {} end
    return entries[pid]
  end

  function c:vehicles(owner)
    local vehicles = MP.GetPlayerVehicles(owner)
    return type(vehicles) == "table" and vehicles or {}
  end

  local function vehicleKey(pid, vid) return string.format("%d-%d", pid, vid) end

  function c:registerCleanup(pid, vid)
    local key = vehicleKey(pid, vid)
    nextCleanupId = nextCleanupId + 1
    local record = { id = nextCleanupId, pid = pid, vid = vid, key = key }
    roundOwned[key], recovering[key] = record, nil
    return record
  end

  function c:cleanupRegistration(pid, vid) return roundOwned[vehicleKey(pid, vid)] end

  function c:retireCleanup(record)
    if not record then return end
    local key = record.key
    if roundOwned[key] == record then roundOwned[key] = nil end
    if recovering[key] == record then recovering[key] = nil end
  end

  function c:forgetRecoveryVehicle(pid, vid)
    local key = vehicleKey(pid, vid)
    recovering[key], prior[key] = nil, nil
  end

  function c:vehicleGone(pid, vid)
    for _, records in pairs(parked[pid] or {}) do
      local record = records.vehicles[vid]
      if record then record.removed = true end
    end
    self:forgetRecoveryVehicle(pid, vid)
    roundOwned[vehicleKey(pid, vid)] = nil
  end

  function c:ownerGone(pid)
    parked[pid], permits[pid] = nil, nil
    for key, record in pairs(roundOwned) do
      if record.pid == pid then roundOwned[key] = nil end
    end
    for key, record in pairs(recovering) do
      if record.pid == pid then recovering[key] = nil end
    end
    for key, owner in pairs(prior) do
      if owner == pid then prior[key] = nil end
    end
  end

  function c:registerReported(pid, vid, replace)
    local key = vehicleKey(pid, vid)
    if prior[key] then return end
    if replace or not roundOwned[key] then return self:registerCleanup(pid, vid) end
    return roundOwned[key]
  end

  function c:rememberParked(pid, session, decode)
    parked[pid] = parked[pid] or {}
    local history = parked[pid]
    if history[session] then return end
    for oldSession, records in pairs(history) do
      if not records.recovering then history[oldSession] = nil end
    end
    local records = { vehicles = {} }
    for vid, raw in pairs(self:vehicles(pid)) do
      local data = decode(raw)
      local config = data and data.vcf
      if type(data and data.jbm) == "string" and type(config) == "table"
        and (type(config.parts) == "table" or type(config.partConfigFilename) == "string")
        and not self:cleanupRegistration(pid, vid) then
        records.vehicles[vid] = { vid = vid, model = data.jbm, config = config }
      end
    end
    history[session] = records
  end

  function c:recoverParked(pid, session)
    local records = parked[pid] and parked[pid][session]
    if records and next(records.vehicles) then records.recovering = true end
  end

  local function matchesPersonal(record, data)
    if type(data) ~= "table" or data.jbm ~= record.model or type(data.vcf) ~= "table" then return false end
    local saved, incoming = record.config, data.vcf
    if type(saved.parts) == "table" then
      return tables.deepEqual(saved.parts, incoming.parts) and tables.deepEqual(saved.vars, incoming.vars)
    end
    return saved.partConfigFilename == incoming.partConfigFilename
  end

  function c:requestPersonalRestore(pid, parkedSession, vid, restoredVid, scope, decode)
    if type(vid) ~= "number" or vid < 0 or vid % 1 ~= 0 then return end
    local records = parked[pid] and parked[pid][parkedSession]
    local record = records and records.vehicles[vid]
    if not record then return end
    local live = self:vehicles(pid)
    local restored = record.restoredVid and matchesPersonal(record, decode(live[record.restoredVid]))
    if restoredVid ~= nil then
      if record.restoredVid == restoredVid and restored then
        record.complete = true
        for _, saved in pairs(records.vehicles) do
          if not saved.complete then return true end
        end
        records.recovering = nil
        return true
      end
    elseif not restored and not record.complete and (record.removed or not live[vid]) then
      record.removed, records.recovering = true, true
      permits[pid] = { record = record, session = scope.session, attachment = scope.attachment }
      return true
    end
  end

  function c:admitPersonalRestore(pid, vid, data, session, attachment)
    local permit = permits[pid]
    if not permit or permit.session ~= session or permit.attachment ~= attachment then return false end
    local record = permit.record
    if record.complete or not matchesPersonal(record, data) or self:vehicles(pid)[vid] then return false end
    permits[pid], record.restoredVid = nil, vid
    self:forgetRecoveryVehicle(pid, vid)
    return true
  end

  function c:captureParticipant(pid)
    for key, record in pairs(roundOwned) do
      if record.pid == pid then
        recovering[key], roundOwned[key] = record, nil
      end
    end
  end

  function c:captureRecovery()
    for key, record in pairs(roundOwned) do recovering[key] = record end
    roundOwned = {}
  end

  function c:releaseRecovery(guard, pid)
    for key, record in pairs(recovering) do
      if not pid or pid == record.pid then
        local function release()
          local vehicles = MP.GetPlayerVehicles(record.pid)
          if type(vehicles) ~= "table" then error("vehicle ownership unavailable", 0) end
          if vehicles[record.vid] then
            local ok, err = MP.RemoveVehicle(record.pid, record.vid)
            if ok == false then error(err or "vehicle removal refused", 0) end
          end
        end
        if guard("vehicle " .. key, release) then self:retireCleanup(record) end
      end
    end
  end

  function c:rawPosition(owner, vid)
    local raw, err = MP.GetPositionRaw(owner, vid)
    if (err and err ~= "") or type(raw) ~= "table" then return nil, err end
    return raw, err
  end

  function c:position(owner, vid)
    if owner == nil or vid == nil then return nil end
    local raw = self:rawPosition(owner, vid)
    if not raw then return nil end
    local pos, vel = vec.toVec(raw.pos), vec.toVec(raw.vel)
    if pos and vel then return { pos = pos, vel = vel } end
  end

  function c:firstVid(pid)
    local best
    for vid in pairs(self:vehicles(pid)) do
      if not best or vid < best then best = vid end
    end
    return best
  end

  function c:activeVid(pid)
    return entries[pid] and entries[pid].vid
  end

  function c:confirmed(pid)
    return entries[pid] ~= nil and entries[pid].confirmed == true
  end

  function c:confirmedVid(pid)
    if self:confirmed(pid) then return entries[pid].vid end
  end

  function c:instance(pid)
    return entries[pid] and entries[pid].instance
  end

  function c:vidFor(pid)
    local vid = self:activeVid(pid)
    if vid or self:confirmed(pid) or traffic:openCount(pid) then return vid end
    vid = self:firstVid(pid)
    if vid then entryFor(pid).vid = vid end
    return vid
  end

  function c:setActive(pid, vid)
    local entry = entryFor(pid)
    local replaced = entry.confirmed == true and entry.vid ~= vid
    if replaced and vid ~= nil then
      nextInstance = nextInstance + 1
      entry.instance = nextInstance
    end
    entry.vid = vid
    return replaced
  end

  function c:rememberPreRound(pid)
    local entry = entryFor(pid)
    if entry.confirmed or entry.preRound then return end
    entry.preRound = {}
    for vid in pairs(self:vehicles(pid)) do
      entry.preRound[vid] = true
      prior[vehicleKey(pid, vid)] = pid
    end
  end

  function c:isPreRound(pid, vid)
    local preRound = entries[pid] and entries[pid].preRound
    return preRound ~= nil and preRound[vid] == true
  end

  function c:forgetPreRound(pid, vid)
    local preRound = entries[pid] and entries[pid].preRound
    if preRound then preRound[vid] = nil end
  end

  function c:setup(pid, payload, deliver)
    local entry = entryFor(pid)
    entry.participant = true
    local delivered, reason = (deliver or messages.send)(pid, "cnr_roundSetup", payload)
    if delivered ~= false then
      entry.rebuild = nil
      entry.permitted = true
      entry.placementPending = true
      self:rememberPreRound(pid)
    end
    return delivered, reason
  end

  function c:rebuild(targets, payload, id, deliver)
    local delivery = {}
    for _, pid in ipairs(targets) do
      delivery[pid] = (deliver or messages.send)(pid, "cnr_rebuild", payload) ~= false
      if delivery[pid] then entryFor(pid).rebuild = id end
    end
    return delivery
  end

  function c:acknowledgeRebuild(pid, id)
    if id == nil or not entries[pid] or entries[pid].rebuild ~= id then return false end
    entries[pid].rebuild = nil
    return true
  end

  function c:matchesPlacement(pid, rebuild)
    local entry = entries[pid]
    return entry ~= nil and entry.rebuild == rebuild
  end

  function c:pendingRebuild(pid)
    return entries[pid] ~= nil and entries[pid].rebuild ~= nil
  end

  function c:permitted(pid)
    return entries[pid] ~= nil and entries[pid].permitted == true
  end

  function c:placementPending(pid)
    return entries[pid] ~= nil and entries[pid].placementPending == true
  end

  function c:replacementAllowed(pid)
    return self:confirmed(pid) and entries[pid].vid == nil
  end

  function c:claim(pid, vid)
    local right
    if self:permitted(pid) then
      right = "permit"
    elseif self:replacementAllowed(pid) then
      right = "replacement"
    else
      return nil
    end
    local replaced = self:setActive(pid, vid)
    entries[pid].permitted = nil
    entries[pid].placementPending = true
    if self:confirmed(pid) then self:publish() end
    return right, replaced
  end

  function c:confirm(pid, vid)
    local replaced = self:setActive(pid, vid)
    local entry = entries[pid]
    local key = vehicleKey(pid, vid)
    if entry.cleanup ~= roundOwned[key] or not entry.cleanup or entry.rebuild ~= nil then
      entry.cleanup = self:registerCleanup(pid, vid)
    end
    entry.confirmed = true
    entry.placementPending = nil
    entry.permitted = nil
    entry.preRound = nil
    return replaced
  end

  function c:removeParticipant(pid)
    entries[pid] = nil
  end

  function c:setPublishing(on)
    publishing = on
  end

  function c:snapshot()
    local keys, instances = {}, {}
    for owner, entry in pairs(entries) do
      if entry.participant and entry.confirmed and entry.vid then
        local key = owner .. "-" .. entry.vid
        keys[#keys + 1] = key
        instances[key] = entry.instance
      end
    end
    table.sort(keys)
    return { keys = keys, instances = next(instances) and instances }
  end

  function c:publish(pid)
    if not publishing then return end
    local payload = self:snapshot()
    if pid then return messages.send(pid, "cnr_roundCars", payload) end
    local registrations = {}
    local instances = payload.instances or {}
    for i, key in ipairs(payload.keys) do
      registrations[i] = instances[key] and key .. ":" .. instances[key] or key
    end
    local signature = table.concat(registrations, ",")
    if signature == lastSignature then return end
    lastSignature = signature
    messages.send(-1, "cnr_roundCars", payload)
  end

  function c:clearPublished()
    if lastSignature and lastSignature ~= "" then messages.send(-1, "cnr_roundCars", { keys = {} }) end
    lastSignature = nil
  end

  function c:closeRound()
    roundOwned, prior = {}, {}
  end

  function c:clearRound(keepOwnership)
    roster:clear("roundCarEntries")
    if not keepOwnership then self:closeRound() end
  end

  return c
end

return cars
