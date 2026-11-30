local M = {}
local time = 0

function M.set(now)
  time = now
end

function M.now()
  return time
end

function M.reset()
  time = 0
end

return M
