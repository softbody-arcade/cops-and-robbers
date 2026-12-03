package.loaded["arcadePlaytest/suites/cnr_110_gaps"] = nil
local gaps = require("arcadePlaytest/suites/cnr_110_gaps")

local CHECK = "check 3a round car survives traffic"

local function pickup(id, own, entry, vehicle, unregistered)
  local sample = {id = id}
  if own ~= nil then sample.ownership = own and "local" or "remote" end
  if unregistered then
    sample.isAi = "not registered in traffic"
  elseif type(entry) == "table" and type(entry.isAi) == "boolean" then
    sample.isAi = entry.isAi
  end
  local ok, group = pcall(function() return vehicle and vehicle.vehicleGroup end)
  if ok and type(group) == "string" then sample.vehicleGroup = group == "" and '""' or group end
  return sample
end

local function report(ctx, c, pickupAfterStop, roundAfterStop, kind, detail)
  c.reported = true
  local missing = {}
  local function value(label, field, reading)
    if reading ~= nil then return tostring(reading) end
    missing[#missing + 1] = label .. " / " .. field .. " unavailable"
    return "inconclusive (" .. field .. " unavailable)"
  end
  local function pickupNote(label, sample)
    sample = sample or {}
    ctx.note(label .. ": pickup " .. value(label, "vehicle ID", sample.id) ..
      ", ownership=" .. value(label, "MPVehicleGE.isOwn", sample.ownership) ..
      ", isAi=" .. value(label, "isAi", sample.isAi) ..
      ", vehicleGroup=" .. value(label, "vehicleGroup", sample.vehicleGroup))
  end
  local lobby = c.lobbyCar
  pickupNote("before takeover", c.beforeTakeover and c.beforeTakeover[lobby])
  pickupNote("after takeover", c.afterTakeover)

  local car = c.registeredCar
  local confirmed = car ~= nil and c.car == car and c.publishedKey ~= nil and c.publishedKey == c.registeredKey and
    c.registeredAt ~= nil and c.registeredOther == nil
  if confirmed and lobby then
    ctx.note("Practice selected pickup " .. lobby .. " as round car " .. car .. ": " .. (lobby == car and "yes" or "no"))
  else
    local why = "the tagged pickup or a single registered round car was not confirmed"
    missing[#missing + 1] = why
    ctx.note("Practice selection inconclusive: " .. why)
  end

  local function existenceNote(label, pickupExists, roundExists)
    ctx.note(label .. ": pickup " .. tostring(lobby or "unknown") .. " exists=" .. value(label, "pickup existence", pickupExists) ..
      ", round car " .. tostring(car or "unknown") .. " exists=" .. value(label, "round car existence", roundExists))
  end
  local start = c.trafficStart or {}
  local started = start.returned and start.deleteVehicles and start.spawnTraffic
  local pickupAfterStart, roundAfterStart
  if started then
    pickupAfterStart = start.pickupAfter
    if confirmed and start.roundId == car then roundAfterStart = start.roundAfter end
  end
  existenceNote("after traffic start", pickupAfterStart, roundAfterStart)
  existenceNote("after traffic stop", pickupAfterStop, roundAfterStop)

  if roundAfterStart == false and start.existed == true and start.seat == car then
    ctx.check(CHECK, false, "registered round car " .. car .. " disappeared during traffic start")
  elseif kind == "fail" or (kind == "pass" and #missing == 0) then
    ctx.check(CHECK, kind == "pass", detail)
  else
    if kind == "inconclusive" then missing[#missing + 1] = detail end
    if c.guestMissing then missing[#missing + 1] = "the second client did not confirm it had joined" end
    local reason = table.concat(missing, "; ")
    ctx.note("check 3a inconclusive: " .. reason)
    ctx.skip(CHECK, reason)
  end
end

return function(helpers)
  local steps = gaps(helpers, false, {pickup = pickup, report = report})
  steps.required = {first = {CHECK}}
  return steps
end
