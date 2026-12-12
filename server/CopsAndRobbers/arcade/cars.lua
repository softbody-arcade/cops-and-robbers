local vec = require("arcade.vec")
local tables = require("arcade.tables")
local cars = {}
local PARKED_LIMIT = 128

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

  function c:reportRegistration(pid, vid)
    local record = self:cleanupRegistration(pid, vid)
    return record and record.report and record
  end

  function c:registerVehicleReport(record, slot, controller, operation)
    if not record then return end
    record.report = { vid = record.vid, instance = record.id, slot = slot, controller = controller, operation = operation }
    return record
  end

  function c:vehicleRegistrations(pid)
    local vehicles = {}
    for _, record in pairs(roundOwned) do
      if record.pid == pid and record.report then vehicles[#vehicles + 1] = record.report end
    end
    table.sort(vehicles, function(a, b) return a.vid < b.vid end)
    return { vehicles = vehicles }
  end

  function c:publishVehicleRegistrations(pid)
    return messages.send(pid, "cnr_vehicleRegistration", self:vehicleRegistrations(pid))
  end

  function c:forgetRecoveryVehicle(pid, vid)
    local key = vehicleKey(pid, vid)
    recovering[key], prior[key] = nil, nil
  end

  local function parkVehicle(records, vid)
    local record = records.live[vid]
    if not record then return end
    records.live[vid] = nil
    local saved = records.vehicles[vid] or {}
    saved[#saved + 1] = record
    records.vehicles[vid] = saved
  end

  local function liveParkingRecord(pid, vid)
    for _, records in pairs(parked[pid] or {}) do
      if records.live[vid] then return records, records.live[vid] end
    end
  end

  function c:vehicleGone(pid, vid)
    local records, parkedVehicle = liveParkingRecord(pid, vid)
    if parkedVehicle then
      if parkedVehicle.present then
        parkVehicle(records, vid)
      else
        records.live[vid] = nil
        records.count = records.count - 1
      end
    end
    for _, history in pairs(parked[pid] or {}) do
      for _, claimed in pairs(history.claims) do
        if claimed.restoredVid == vid then claimed.restoredVid = nil end
      end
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

  local function personalConfig(data)
    local config = data and data.vcf
    if type(data and data.jbm) == "string" and type(config) == "table"
      and (type(config.parts) == "table" or type(config.partConfigFilename) == "string") then
      return config
    end
  end

  local function recordPersonal(records, vid, data, present)
    local config = personalConfig(data)
    if not config then return true end
    if records.count >= records.limit then return false end
    records.live[vid] = { vid = vid, model = data.jbm, config = config, present = present }
    records.count = records.count + 1
    return true
  end

  function c:rememberParked(pid, session, decode)
    parked[pid] = parked[pid] or {}
    local history = parked[pid]
    if history[session] then return end
    for oldSession, records in pairs(history) do
      if not records.recovering then history[oldSession] = nil end
    end
    local vehicles = self:vehicles(pid)
    local ownedCount = 0
    for _ in pairs(vehicles) do ownedCount = ownedCount + 1 end
    local records = { vehicles = {}, live = {}, claims = {}, count = 0, limit = math.max(PARKED_LIMIT, ownedCount) }
    for vid, raw in pairs(vehicles) do
      if not self:cleanupRegistration(pid, vid) and not liveParkingRecord(pid, vid) then
        recordPersonal(records, vid, decode(raw), true)
      end
    end
    history[session] = records
  end

  function c:recordBystanderVehicle(pid, session, vid, kind, data)
    local records = parked[pid] and parked[pid][session]
    if not records or self:cleanupRegistration(pid, vid) then return true end
    local oldRecords, previous = liveParkingRecord(pid, vid)
    local present = self:vehicles(pid)[vid] ~= nil
    if kind == "edit" then
      if not present then return true end
      if previous then
        local config = personalConfig(data)
        if config then previous.model, previous.config, previous.present = data.jbm, config, true end
        return true
      end
      recordPersonal(records, vid, data, true)
      return true
    end
    if previous then
      if present then return false end
      if previous.present then
        parkVehicle(oldRecords, vid)
      else
        oldRecords.live[vid] = nil
        oldRecords.count = oldRecords.count - 1
      end
    end
    -- Admission records a candidate. Only committed inventory establishes
    -- that the car was owned before a deletion can archive it.
    return recordPersonal(records, vid, data, false)
  end

  function c:recoverParked(pid, session)
    local records = parked[pid] and parked[pid][session]
    if records and records.count > 0 then records.recovering = true end
  end

  local function matchesPersonal(record, data)
    if type(data) ~= "table" or data.jbm ~= record.model or type(data.vcf) ~= "table" then return false end
    local saved, incoming = record.config, data.vcf
    if type(saved.parts) == "table" then
      return tables.deepEqual(saved.parts, incoming.parts) and tables.deepEqual(saved.vars, incoming.vars)
    end
    return saved.partConfigFilename == incoming.partConfigFilename
  end

  local function completeRestore(records, record)
    if record.complete then return end
    record.complete = true
    if not next(records.live) then
      for _, saved in pairs(records.vehicles) do
        for _, lifetime in ipairs(saved) do
          if not lifetime.complete then return end
        end
      end
      records.recovering = nil
    end
  end

  function c:requestPersonalRestore(pid, parkedSession, slot, vid, restoredVid, scope, decode)
    if type(vid) ~= "number" or vid < 0 or vid % 1 ~= 0 then return end
    if type(slot) ~= "number" or slot < 1 or slot % 1 ~= 0 then return end
    local records = parked[pid] and parked[pid][parkedSession]
    if not records or slot > records.limit then return end
    local live = self:vehicles(pid)
    if records.live[vid] and records.live[vid].present and not live[vid] then parkVehicle(records, vid) end
    local claimed = records.claims[slot]
    if claimed and claimed.vid ~= vid then return end
    if claimed then
      if restoredVid ~= nil then
        if claimed.restoredVid == restoredVid and matchesPersonal(claimed, decode(live[restoredVid])) then
          completeRestore(records, claimed)
          return true
        end
        return
      end
      -- The native callback may approve a spawn before the inventory shows it.
      if claimed.complete or claimed.restoredVid then return end
    elseif restoredVid ~= nil then
      return
    end

    for _, record in ipairs(records.vehicles[vid] or {}) do
      if record == claimed or (not claimed and not record.slot) then
        records.recovering = true
        permits[pid] = { records = records, vid = vid, slot = slot, session = scope.session, attachment = scope.attachment }
        return true
      end
    end
  end

  function c:admitPersonalRestore(pid, vid, data, session, attachment)
    local permit = permits[pid]
    if not permit or permit.session ~= session or permit.attachment ~= attachment then return false end
    local records, slot = permit.records, permit.slot
    local claimed = records.claims[slot]
    if self:vehicles(pid)[vid] then return false end
    for _, record in ipairs(records.vehicles[permit.vid] or {}) do
      if (record == claimed or (not claimed and not record.slot)) and not record.complete and matchesPersonal(record, data) then
        record.restoredVid, record.slot = vid, slot
        permits[pid], records.claims[slot] = nil, record
        self:forgetRecoveryVehicle(pid, vid)
        return true
      end
    end
    return false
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

  function c:wasPreRound(pid, vid)
    return prior[vehicleKey(pid, vid)] ~= nil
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

  function c:claim(pid, vid, verified)
    local right
    if self:permitted(pid) then
      right = "permit"
    elseif self:replacementAllowed(pid) then
      right = "replacement"
    else
      return nil
    end
    local previous = self:confirmation(pid)
    local replaced = self:setActive(pid, vid)
    if replaced and previous then previous.report = nil end
    if verified then entries[pid].cleanup = self:registerCleanup(pid, vid) end
    entries[pid].permitted = nil
    entries[pid].placementPending = true
    if self:confirmed(pid) then self:publish() end
    return right, replaced
  end

  function c:confirmation(pid)
    local entry = entries[pid]
    local record = entry and entry.vid and self:reportRegistration(pid, entry.vid)
    if record and record == entry.cleanup then return record end
  end

  function c:confirm(pid, vid, controller, operation, replace)
    local previous = self:confirmation(pid)
    local replaced = self:setActive(pid, vid)
    local entry = entries[pid]
    local key = vehicleKey(pid, vid)
    if entry.cleanup ~= roundOwned[key] or not entry.cleanup or entry.rebuild ~= nil or replace
      or (previous and operation ~= previous.report.operation) then
      if previous then previous.report = nil end
      entry.cleanup = self:registerCleanup(pid, vid)
    end
    if not entry.cleanup.report then self:registerVehicleReport(entry.cleanup, nil, controller, operation) end
    prior[key] = nil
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
