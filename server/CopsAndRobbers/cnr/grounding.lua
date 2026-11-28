local weather = require("arcade.weather")
local GROUNDS = require("cnr.groundingWeather")

local M = {}

function M.at(s, t)
  if not s then return nil end
  local now = weather.at(s, t)
  if GROUNDS[now] then return now end
  local n = weather.lastChangeIndex(s, t)
  if n > 0 and t < s.changes[n].at + weather.CHANGE_SECONDS then
    local old = n > 1 and s.changes[n - 1].to or s.weather
    if GROUNDS[old] then return old end
  end
  return nil
end

return M
