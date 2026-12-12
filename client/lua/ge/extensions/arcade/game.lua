local clock = require("arcade/clock")
local resets = require("arcade/resets")
local net = require("arcade/net")

local M = { setClock = clock.set }
local hooks, faultHandler, executing, failure, quarantined
local unpack = table.unpack or unpack

local function pack(...)
  return { n = select("#", ...), ... }
end

local function errorText(err)
  local ok, text = pcall(tostring, err)
  return ok and type(text) == "string" and text or "(error object could not be converted)"
end

function M.onFault(handler)
  faultHandler = handler
end

function M.attach(gameHooks, replacing)
  if not replacing and not quarantined then
    resets.reset()
    arcade.conditions.reset()
    clock.reset()
  end
  hooks = gameHooks
  if replacing then quarantined = nil end
end

function M.detach()
  hooks = nil
end

function M.unloaded()
  if not quarantined then
    resets.reset()
    arcade.conditions.reset()
  end
  M.detach()
end

function M.attached()
  return hooks ~= nil and quarantined == nil
end

function M.quarantined()
  return quarantined
end

function M.run(name, hook, scope, ...)
  if quarantined then return false, nil, "quarantined" end
  if failure then error(failure, 0) end
  local outer = not executing
  if outer then executing = { scope = scope or net.scope() } end
  local args = pack(...)
  local ok, result = xpcall(function()
    return hook(unpack(args, 1, args.n))
  end, function(err)
    if not failure then
      failure = { operation = name, scope = scope or executing.scope, message = errorText(err) }
    end
    return failure
  end)
  if not outer and failure then error(failure, 0) end
  if outer then executing = nil end
  if failure then
    quarantined, failure = failure, nil
    log("E", "arcade", quarantined.operation .. " hook failed: " .. quarantined.message)
    if faultHandler then faultHandler(quarantined) end
    return false, nil, "error"
  end
  return ok, result
end

function M.call(name, ...)
  if quarantined then return false, nil, "quarantined" end
  if not hooks then return false, nil, "detached" end
  if not hooks[name] then return false, nil, "missing" end
  return M.run(name, hooks[name], nil, ...)
end

function M.lifecycle(name)
  if not M.attached() or not hooks[name] then return end
  local ok, result = pcall(hooks[name])
  if not ok then
    log("E", "arcade", name .. " hook failed: " .. errorText(result))
    return false, nil, "error"
  end
  return true, result
end

function M.notify(text, tone)
  local ok = M.call("notify", text, tone)
  if not ok then
    log("E", "arcade", "notice dropped: " .. text)
  end
end

return M
