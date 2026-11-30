local clock = require("arcade/clock")
local resets = require("arcade/resets")

local M = { setClock = clock.set }
local hooks

function M.attach(gameHooks)
  resets.reset()
  arcade.conditions.reset()
  clock.reset()
  hooks = gameHooks
end

function M.detach()
  hooks = nil
end

function M.unloaded()
  resets.reset()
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
    local converted, message = pcall(tostring, result)
    if not converted or type(message) ~= "string" then message = "(error object could not be converted)" end
    log("E", "arcade", name .. " hook failed: " .. message)
    return false, nil, "error"
  end
  return true, result
end

function M.notify(text, tone)
  local ok, _, reason = M.call("notify", text, tone)
  if not ok and reason ~= "error" then
    log("E", "arcade", "notify hook unavailable: " .. text)
  end
end

return M
