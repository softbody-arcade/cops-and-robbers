dofile("tests/server_boot.lua")

local leaderboard = require("arcade.leaderboard")
local rosterModule = require("arcade.roster")

local function serviceTest(name, check)
  test(name, function()
    local mp, fs, util = MP, FS, Util
    local path = os.tmpname()
    os.remove(path)
    local aside = path .. ".corrupt-123"
    local env = { names = { "Alex", "Blair" }, writes = {}, archives = {}, aside = aside }
    local ok, err = pcall(function()
      serverBoot.fakes(env, {})
      local roster = rosterModule.new()
      local store = {
        decode = function() return nil, false, nil, "missing", 2 end,
        writeJson = function(dest, doc)
          env.writes[#env.writes + 1] = { path = dest, doc = doc }
          return true
        end,
        archiveSavingBackup = function(source, dest)
          env.archives[#env.archives + 1] = { source = source, dest = dest }
          return true
        end,
      }
      local service = leaderboard.new({
        path = path, store = store, roster = roster, clock = { unixTime = function() return 123 end },
        log = function(message) env.logs[#env.logs + 1] = message end,
        send = function(pid, event, state) env.sent[#env.sent + 1] = { pid = pid, event = event, state = state } end,
      })
      check(env, service, store, roster, path)
    end)
    MP, FS, Util = mp, fs, util
    os.remove(path)
    os.remove(aside)
    os.remove(aside .. "-2")
    assert(ok, err)
  end)
end

local function write(path, bytes)
  local file = assert(io.open(path, "wb"))
  assert(file:write(bytes))
  assert(file:close())
end

local function request(service, pid, action)
  service:onBoard(pid, serverBoot.encode({ action = action }))
end

local function viewHooks()
  return {
    boardSubscription = function(self, previous, msg)
      return { action = msg.action, previous = previous }
    end,
    boardView = function(_, sub, key, doc)
      return { sub = sub, key = key, doc = doc }
    end,
  }
end

serviceTest("load missing starts empty and permits saving", function(env, service, _, _, path)
  service:load()
  assertEq(service:document().format, 2)
  assertEq(#service:document().runs, 0)
  assertEq(#env.logs, 0)
  local run = { player = "Alex" }
  service:add(run)
  assertEq(#env.writes, 1)
  assertEq(env.writes[1].path, path)
  assertEq(env.writes[1].doc, service:document())
  assertEq(service:document().runs[1], run)
  assertEq(#env.logs, 0)
end)

serviceTest("load read error locks saving but add retains the run", function(env, service, store)
  store.decode = function() return nil, false, nil, "denied", 13 end
  service:load()
  assertEq(env.logs[1], "could not read leaderboard.json: denied; runs are not saved until the server restarts")
  local run = { player = "Alex" }
  service:add(run)
  assertEq(#service:document().runs, 1)
  assertEq(service:document().runs[1], run)
  assertEq(env.logs[2], "leaderboard not saved: the old file could not be read")
  assertEq(#env.writes, 0)
  assertEq(#env.archives, 0)
end)

for _, case in ipairs({
  { name = "corrupt", bytes = "{", corrupt = true },
  { name = "empty", bytes = "", collision = true },
  { name = "wrong shape", bytes = '{"format":1,"runs":[]}', decoded = { format = 1, runs = {} } },
}) do
  serviceTest("load " .. case.name .. " moves the old file aside", function(env, service, store, _, path)
    write(path, case.bytes)
    local aside = env.aside
    if case.collision then
      write(aside, "previous")
      aside = aside .. "-2"
    end
    store.decode = function() return case.decoded, case.corrupt, case.bytes end
    service:load()
    assertEq(#service:document().runs, 0)
    assertEq(FS.Exists(path), false)
    local file = assert(io.open(aside, "rb"))
    assertEq(file:read("*a"), case.bytes)
    assert(file:close())
    assertEq(#env.archives, 1)
    assertEq(env.archives[1].source, path)
    assertEq(env.archives[1].dest, aside)
    assertEq(env.logs[1], "leaderboard.json was unreadable, moved to " .. aside .. "; starting a fresh one")
    service:add({})
    assertEq(#env.writes, 1)
  end)
end

serviceTest("load locks saving when the move fails", function(env, service, store)
  store.decode = function() return nil, true, "{" end
  FS.Rename = function() return false, "denied" end
  service:load()
  assertEq(env.logs[1], "leaderboard.json was unreadable but could not be moved to " .. env.aside
    .. " (denied): runs are not saved until the server restarts")
  service:add({})
  assertEq(env.logs[2], "leaderboard not saved: the old file could not be moved aside")
  assertEq(#env.writes, 0)
end)

serviceTest("load accepts format 2 and a failed write retains the new run", function(env, service, store)
  local run = { player = "Alex" }
  store.decode = function() return { format = 2, runs = { run } }, false, "{}" end
  store.writeJson = function() return nil, "disk full" end
  service:load()
  assertEq(service:document().runs[1], run)
  assertEq(#env.logs, 0)
  service:add({})
  assertEq(#service:document().runs, 2)
  assertEq(env.logs[1], "could not save leaderboard.json: disk full")
end)

serviceTest("open calls the hooks and sends the view", function(env, service, _, roster)
  service:load()
  service:attach(viewHooks())
  request(service, 1, "open")
  local message = env.sent[1]
  assertEq(#env.sent, 1)
  assertEq(message.pid, 1)
  assertEq(message.event, "cnr_boardState")
  assertEq(message.state.sub.action, "open")
  assertEq(message.state.sub.previous, nil)
  assertEq(message.state.key, roster:key(1))
  assertEq(message.state.doc, service:document())

  request(service, 1, "filter")
  request(service, 1, "more")
  assertEq(env.sent[2].state.sub.action, "filter")
  assertEq(env.sent[2].state.sub.previous, message.state.sub)
  assertEq(env.sent[3].state.sub.action, "more")
  assertEq(env.sent[3].state.sub.previous, env.sent[2].state.sub)
end)

serviceTest("more without a subscription and invalid messages are ignored", function(env, service)
  service:attach(viewHooks())
  request(service, 1, "more")
  service:onBoard(1, "{")
  service:onBoard(1, '"open"')
  service:push()
  assertEq(#env.sent, 0)
end)

serviceTest("close drops the subscription", function(env, service)
  service:attach(viewHooks())
  request(service, 1, "open")
  assertEq(#env.sent, 1)
  request(service, 1, "close")
  service:push()
  request(service, 1, "more")
  assertEq(#env.sent, 1)
end)

serviceTest("a throwing view logs and other subscribers still get a state", function(env, service, _, roster)
  local hooks = viewHooks()
  service:attach(hooks)
  request(service, 1, "open")
  request(service, 2, "open")
  env.sent = {}
  local view = hooks.boardView
  function hooks:boardView(sub, key, doc)
    if key == roster:key(1) then error("broken view", 0) end
    return view(self, sub, key, doc)
  end
  service:push()
  assertEq(env.logs[1], "board update failed: broken view")
  assertEq(#env.sent, 1)
  assertEq(env.sent[1].pid, 2)
end)

serviceTest("a game without either hook ignores board requests", function(env, service)
  request(service, 1, "open")
  service:attach({})
  request(service, 1, "open")
  service:attach({ boardSubscription = viewHooks().boardSubscription })
  request(service, 1, "open")
  service:attach(viewHooks())
  service:push()
  assertEq(#env.sent, 0)
  assertEq(#env.logs, 0)
end)

serviceTest("early leave drops the subscription", function(env, service, _, roster)
  service:attach(viewHooks())
  request(service, 1, "open")
  assertEq(#env.sent, 1)
  roster:leaveEarly(1)
  service:push()
  assertEq(#env.sent, 1)
end)

serviceTest("add before load does not save", function(env, service)
  service:add({ player = "Alex" })
  assertEq(#env.writes, 0)
  assertEq(#env.logs, 1)
end)

serviceTest("a nil subscription sends nothing and clears the previous subscription", function(env, service)
  local hooks = viewHooks()
  function hooks:boardSubscription(previous, msg)
    if msg.action == "open" then return { action = msg.action } end
  end
  service:attach(hooks)
  request(service, 1, "filter")
  assertEq(#env.sent, 0)
  request(service, 1, "open")
  assertEq(#env.sent, 1)
  request(service, 1, "filter")
  request(service, 1, "more")
  service:push()
  assertEq(#env.sent, 1)
  assertEq(#env.logs, 0)
end)

serviceTest("a failed backup archive locks saving without moving the old file", function(env, service, store, _, path)
  write(path, "{")
  store.decode = function() return nil, true, "{" end
  store.archiveSavingBackup = function() return nil, "archive denied" end
  service:load()
  assertEq(FS.Exists(path), true)
  assertEq(FS.Exists(env.aside), false)
  assertEq(env.logs[1], "leaderboard.json was unreadable but could not be moved to " .. env.aside
    .. " (archive denied): runs are not saved until the server restarts")
  service:add({})
  assertEq(#env.writes, 0)
end)

serviceTest("load logs the archived backup path", function(env, service, store, _, path)
  write(path, "{")
  store.decode = function() return nil, true, "{" end
  local backup = env.aside .. ".saving-backup"
  store.archiveSavingBackup = function() return true, backup end
  service:load()
  assertEq(env.logs[1], "kept the previous leaderboard backup at " .. backup)
  assertEq(FS.Exists(env.aside), true)
end)

serviceTest("load locks saving when the move throws", function(env, service, store)
  store.decode = function() return nil, true, "{" end
  FS.Rename = function() error("move denied", 0) end
  service:load()
  assertEq(env.logs[1], "leaderboard.json was unreadable but could not be moved to " .. env.aside
    .. " (move denied): runs are not saved until the server restarts")
  service:add({})
  assertEq(#env.writes, 0)
end)
