local clock = require("arcade/clock")

local M = { setClock = clock.set }
local hooks

function M.attach(gameHooks)
  arcade.conditions.reset()
  clock.reset()
  hooks = gameHooks
end

function M.detach()
  hooks = nil
end

function M.unloaded()
  arcade.conditions.reset()
  M.detach()
end

function M.attached()
  return hooks ~= nil
end

function M.call(name, ...)
  if not hooks then return false, nil, "detached" end
  local hook = hooks[name]
  if not hook then return false, nil, "missing" end
  local ok, result = pcall(hook, ...)
  if not ok then
    log("E", "arcade", name .. " hook failed: " .. tostring(result))
    return false, nil, "error"
  end
  return true, result
end

return M
