local SESSION = "synced local session"
local LOBBY = "Cops and Robbers lobby"

local function localSession()
  local network = MPCoreNetwork
  if worldReadyState ~= 2 or not (network and network.isMPSession()) then return false end
  local server = network.getCurrentServer()
  return server ~= nil and server.ip == "127.0.0.1" and tonumber(server.port) ~= nil
end

local function lobbyReceived()
  if not extensions.isExtensionLoaded("copsAndRobbers") then return false end
  local hud = require("copsAndRobbers/hudfeed")
  local trigger, observed = guihooks.trigger, false
  guihooks.trigger = function(event, payload, ...)
    if event == "CnRHud" and type(payload) == "table" and payload.visible and payload.mode == "lobby"
        and type(payload.lobby) == "table" and type(payload.lobby.color) == "string" and payload.lobby.color ~= "" then
      observed = true
    end
    return trigger(event, payload, ...)
  end
  local ok, err = pcall(hud.pushNow)
  guihooks.trigger = trigger
  if not ok then error(err, 0) end
  return observed
end

return function(helpers)
  return {
    helpers.on("you", {
      name = SESSION, description = "Wait for the local BeamMP session and the loaded world.", timeout = 60, fatal = true,
      poll = function(ctx)
        if not localSession() then return false end
        ctx.pass(SESSION)
        return true
      end,
    }),
    helpers.on("you", {
      name = LOBBY, description = "Observe the Cops and Robbers lobby HUD with a server-assigned player color.",
      timeout = 30, fatal = true,
      poll = function(ctx)
        if not localSession() or not lobbyReceived() then return false end
        ctx.pass(LOBBY)
        return true
      end,
    }),
    required = {you = {SESSION, LOBBY}},
    cleanup = function() end,
  }
end
