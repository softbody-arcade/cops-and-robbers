local sky = require("arcade.sky")
local strikeSchedule = require("arcade.strikeSchedule")
local M = {}

function M.new(services)
  local c = {}
  local currentSky, currentAudience

  function c:pick(cfg, window, year)
    return sky.pick(cfg, math.random, window, year)
  end

  function c:payload(s, cfg, clock)
    return sky.payload(s, cfg, clock)
  end

  function c:reroll(s, cfg, window, random)
    s = s or {}
    random = random or math.random
    local picked
    for _ = 1, 11 do
      picked = sky.pick(cfg, random, window)
      if picked.time ~= s.time or picked.weather ~= s.weather then break end
    end
    return picked
  end

  function c:startLightning(s, audience)
    s.lightningTimer = services.clock.timer()
    s.strikeCursor = strikeSchedule.new(s.lightningSeed)
    currentSky, currentAudience = s, audience
  end

  function c:tickLightning(s, focusPos, startPos, audience)
    if not (s and s.strikeCursor) then return end
    local elapsed = s.lightningTimer:GetCurrent()
    local horizon = elapsed + 1.25
    if focusPos then s.lastOrigin = focusPos end
    local events = strikeSchedule.between(s.strikeCursor, s, math.max(s.lightningHorizon or 0, elapsed - 2), horizon)
    s.lightningHorizon = horizon
    if #events == 0 then return end
    local positions = {}
    for _, p in ipairs(s.lightningPositions or {}) do
      if p.at >= elapsed - 2 then positions[#positions + 1] = p end
    end
    local origin = s.lastOrigin or startPos or {x = 0, y = 0, z = 0}
    for _, event in ipairs(events) do
      local angle = math.rad(event.bearing)
      positions[#positions + 1] = {id = event.id, at = event.at, x = origin.x + event.range * math.sin(angle),
        y = origin.y + event.range * math.cos(angle), z = origin.z}
    end
    s.lightningPositions = positions
    services.messages.send(audience, "cnr_lightningPositions", {lightningSeed = s.lightningSeed, positions = positions})
  end

  function c:snapshot(pid)
    if currentSky and (currentAudience == -1 or currentAudience == pid) then
      return { lightningSeed = currentSky.lightningSeed, positions = currentSky.lightningPositions }
    end
  end

  function c:onClockRequest(pid, packet)
    local timer = currentSky and currentSky.lightningTimer
    if not timer or services.state() ~= "round" then return end
    if not services.roster:players()[pid] or (currentAudience ~= -1 and pid ~= currentAudience) then return end
    if type(packet) ~= "table" or packet.seed ~= currentSky.lightningSeed then return end
    if not (type(packet.id) == "number" and math.abs(packet.id) < math.huge) then return end
    services.messages.send(pid, "cnr_lightningClock", {seed = packet.seed, id = packet.id, elapsed = timer:GetCurrent()})
  end

  function c:finish()
    currentSky, currentAudience = nil, nil
  end

  return c
end

return M
