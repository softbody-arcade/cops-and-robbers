local M = {}

M.FORMAT = 2

function M.document(decoded)
  local runs = type(decoded) == "table" and type(decoded.runs) == "table" and decoded.runs or {}
  return { format = M.FORMAT, runs = runs }
end

function M.append(board, run)
  board.runs[#board.runs + 1] = run
end

function M.validShape(decoded)
  if decoded == nil then return true end
  return type(decoded) == "table" and decoded.format == M.FORMAT and type(decoded.runs) == "table"
end

function M.new(opts)
  local path, store, clock = opts.path, opts.store, opts.clock
  local log, roster, send = opts.log, opts.roster, opts.send
  local subs = roster:perPlayer("boardSubs", "early")
  local doc, locked = M.document(), "the leaderboard has not been loaded"
  local hooks, dispatch
  local service = {}

  function service:attach(game, protectedDispatch)
    hooks = game and type(game.boardSubscription) == "function" and type(game.boardView) == "function" and game or nil
    dispatch = hooks and protectedDispatch or nil
  end

  function service:load()
    local decoded, corrupt, bytes, readErr, code = store.decode(path, log)
    locked = nil
    if readErr and code ~= 2 then
      locked = "the old file could not be read"
      log("could not read leaderboard.json: " .. tostring(readErr) .. "; runs are not saved until the server restarts")
    elseif corrupt or bytes == "" or not M.validShape(decoded) then
      local prefix = path .. ".corrupt-" .. clock.unixTime()
      local aside, index = prefix, 1
      local ok, moved, err = pcall(function()
        while FS.Exists(aside) do
          index = index + 1
          aside = prefix .. "-" .. index
        end
        local archived, archive = store.archiveSavingBackup(path, aside)
        if not archived then return nil, archive end
        if archive then log("kept the previous leaderboard backup at " .. archive) end
        return FS.Rename(path, aside)
      end)
      if not ok then err, moved = moved, nil end
      if not moved then
        locked = "the old file could not be moved aside"
        log(string.format("leaderboard.json was unreadable but could not be moved to %s (%s): runs are not saved until the server restarts", aside, tostring(err)))
      else
        log(string.format("leaderboard.json was unreadable, moved to %s; starting a fresh one", aside))
      end
      decoded = nil
    end
    doc = M.document(decoded)
  end

  function service:append(run)
    M.append(doc, run)
  end

  function service:persist()
    if locked then return log("leaderboard not saved: " .. locked) end
    local called, ok, err = pcall(store.writeJson, path, doc)
    if not called or not ok then log("could not save leaderboard.json: " .. tostring(called and err or ok)) end
  end

  function service:add(run)
    self:append(run)
    self:persist()
  end

  function service:document()
    return doc
  end

  local function boardState(pid)
    if dispatch then return dispatch("boardView", subs[pid], roster:key(pid), doc) end
    local ok, state = pcall(hooks.boardView, hooks, subs[pid], roster:key(pid), doc)
    if ok then return state end
    log("board update failed: " .. tostring(state))
  end

  function service:snapshot(pid)
    if hooks and subs[pid] then return boardState(pid) end
  end

  local function sendBoard(pid)
    local state = boardState(pid)
    if state then send(pid, "cnr_boardState", state) end
  end

  function service:push()
    if not hooks then return end
    for pid in pairs(subs) do sendBoard(pid) end
  end

  function service:onBoard(pid, msg)
    if type(msg) ~= "table" then return end
    if msg.action == "close" then
      subs[pid] = nil
    elseif hooks and (msg.action == "open" or msg.action == "filter" or (msg.action == "more" and subs[pid])) then
      if dispatch then
        subs[pid] = dispatch("boardSubscription", subs[pid], msg)
      else
        subs[pid] = hooks:boardSubscription(subs[pid], msg)
      end
      if subs[pid] ~= nil then sendBoard(pid) end
    end
  end

  return service
end

return M
