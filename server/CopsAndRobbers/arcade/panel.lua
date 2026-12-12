local commands = require("arcade.commands")

local M = {}

function M.managerCommand(text)
  return text == "auto on" or text == "auto off" or text == "next" or text == "reload"
end

function M.allowList(declared)
  local exact = {}
  for _, word in ipairs(declared.exact) do exact[word] = true end
  return function(text)
    if type(text) ~= "string" then return nil end
    local trimmed = text:match("^%s*(.-)%s*$")
    if #trimmed > 64 then return nil end
    local lower = trimmed:lower()
    if M.managerCommand(lower) or exact[lower] then return lower end
    for _, prefix in ipairs(declared.prefixes) do
      local rest = trimmed:sub(#prefix + 1)
      if lower:sub(1, #prefix) == prefix and rest:match("^%S") then return prefix .. rest end
    end
  end
end

function M.signature(t)
  if type(t) ~= "table" then
    return type(t) == "string" and string.format("%q", t) or tostring(t)
  end
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. M.signature(t[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

function M.new(m, r)
  local p = {}
  local subs = r:perPlayer("panelSubs", "early")
  local handlers = {}
  local lastPanelSig, lastLobbySig
  local lastPanelError, lastLobbyError

  function p:push(panelState, opener)
    if opener then subs[opener] = true end
    if not next(subs) then return end
    local state = panelState()
    local sig = M.signature(state)
    if sig ~= lastPanelSig then
      for pid in pairs(subs) do
        if pid ~= opener then m.send(pid, "cnr_panelState", state) end
      end
      lastPanelSig = sig
    end
    if opener then
      m.send(opener, "cnr_panelState", state)
    end
  end

  function p:pushLobby(lobbyState, pid, force)
    local state = lobbyState()
    if pid then return m.send(pid, "cnr_lobby", state) end
    local sig = M.signature(state)
    if force then lastLobbySig = nil end
    if sig ~= lastLobbySig and m.send(-1, "cnr_lobby", state) ~= false then
      lastLobbySig = sig
    end
  end

  function p:subscribed(pid) return subs[pid] == true end

  function p:close(pid)
    subs[pid] = nil
  end

  function p:command(name, handler)
    handlers[name] = handler
  end

  function p:run(pid, text)
    local cmd = commands.parseText(text)
    local handler = cmd and handlers[cmd.name]
    if handler then handler(pid, cmd, m) end
  end

  local function update(push, stateFn, name, previousError, rethrow)
    local ok, err = pcall(push, p, stateFn)
    if not ok then
      if rethrow then rethrow(err) end
      if err ~= previousError then m.log(name .. " update failed: " .. tostring(err)) end
      return err or nil
    end
  end

  function p:tick(panelStateFn, lobbyStateFn, rethrow)
    lastPanelError = update(self.push, panelStateFn, "panel", lastPanelError, rethrow)
    lastLobbyError = update(self.pushLobby, lobbyStateFn, "lobby", lastLobbyError, rethrow)
  end

  return p
end

return M
