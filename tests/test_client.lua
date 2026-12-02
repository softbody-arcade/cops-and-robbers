dofile("tests/client_stubs.lua")

local SETUP = { role = "cop", runnerId = 2, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", runnerPos = { x = 0, y = 0, z = 0 } }

local function copy(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

local function startCop(env)
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
end

test("joining registers the server events", function()
  local env = bootClient()
  for _, ev in ipairs({ "cnr_roundSetup", "cnr_countdown", "cnr_runnerGo", "cnr_release", "cnr_state", "cnr_roundEnd", "cnr_panelState", "cnr_panelReply" }) do
    assertEq(env.handlerCount(ev), 1, ev)
  end
end)

test("a cop round places the car, reports it and shows the prep line", function()
  local env = bootClient()
  startCop(env)
  assertEq(env.replaced[1].model, "pickup")
  assertEq(env.lastSent("cnr_myVehicle").vid, 100)
  assertEq(env.teleported, 1)
  local h = env.hud()
  assertEq(h.visible, true); assertEq(h.mode, "round"); assertEq(h.driving, false)
  assertEq(h.center.kind, "role"); assertEq(h.center.role, "cop"); assertEq(h.center.car, "Gavril Pickup")
  assertEq(h.center.title, "YOU'RE A COP")
  assertEq(h.prep.waiting, "Waiting for the host to press GO")
end)

test("a player reports the round car once BeamMP assigns its late server ID", function()
  local env = bootClient()
  local setup = copy(SETUP)
  local ready = false
  MPVehicleGE.getVehicleByGameID = function(id)
    if ready then return { serverVehicleString = "1-" .. id } end
  end
  env.fire("cnr_roundSetup", setup)
  env.tick(8)
  assertEq(env.lastSent("cnr_myVehicle"), nil)
  local roundCar = env.veh
  env.veh = env.addObject(301, vec3(0, 0, 0))
  ready = true
  env.tick(0.25)
  local report = env.lastSent("cnr_myVehicle")
  assertEq(report and report.vid, roundCar:getID())
  assertEq(env.teleported, 1)
  env.tick(1)
  assertEq(env.teleported, 1)
end)

test("prep freezes the local round car and GO releases it while BeamMP registration is pending", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.role = "runner"
  MPVehicleGE.getVehicleByGameID = function() return nil end
  env.fire("cnr_roundSetup", setup)
  MPVehicleGE.isOwn = function() return false end
  env.tick(1)
  local function freezes(value)
    local count = 0
    for _, command in ipairs(env.veh.commands) do
      if command == "controller.setFreeze(" .. value .. ")" then count = count + 1 end
    end
    return count
  end
  assertEq(freezes(1) > 0, true)
  local initial = freezes(1)
  env.tick(7)
  assertEq(freezes(1) > initial, true)
  initial = freezes(1)
  env.fire("cnr_runnerGo", { headStartSeconds = 5 })
  env.tick(1)
  assertEq(freezes(0), 1); assertEq(freezes(1), initial)
  MPVehicleGE.getVehicleByGameID = function() return { serverVehicleString = "1-3" } end
  env.tick(1)
  assertEq(env.lastSent("cnr_myVehicle").vid, 3)
  assertEq(freezes(1), initial)
end)

test("helicopter events drive the status item", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_release", {})
  env.tick(0.2)
  env.fire("cnr_heli", { phase = "arriving", seconds = 60 })
  env.tick(0.1)
  assertEq(env.hud().status.heli.text, "HELICOPTER IN")
  assertEq(env.hud().status.heli.time, "1:00")
  env.tick(10)
  assertEq(env.hud().status.heli.time, "0:50")
  env.fire("cnr_heli", {})
  env.tick(0.2)
  assertEq(env.hud().status.heli, nil)
end)

test("a mid-round setup carries the helicopter and a new round clears it", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.phase = "running"; setup.heli = { phase = "searching" }
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  assertEq(env.hud().status.heli.text, "HELICOPTER SEARCHING")
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
  env.tick(0.2)
  startCop(env)
  env.fire("cnr_release", {})
  env.tick(1)
  assertEq(env.hud().status.heli, nil)
end)

test("countdown, runner go and release drive the centre and status", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_countdown", { seconds = 3 })
  env.tick(0.2)
  assertEq(env.hud().center.kind, "countdown")
  assertEq(env.hud().center.label, "RUNNER STARTS IN"); assertEq(env.hud().center.tone, "runner")
  assertEq(env.hud().prep, nil)
  assertEq(env.hud().driving, true)
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  env.tick(0.2)
  assertEq(env.hud().center.label, "COPS RELEASED IN"); assertEq(env.hud().center.tone, "cop")
  assertEq(env.hud().status, nil)
  env.fire("cnr_release", {})
  env.tick(0.2)
  assertEq(env.hud().center.kind, "flash"); assertEq(env.hud().center.text, "GO!")
  env.tick(3)
  assertEq(env.hud().status.role, "cop")
  assertEq(env.hud().status.time, "0:03")
  assertEq(env.hud().driving, true)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
  env.tick(0.2)
  assertEq(env.hud().mode, "result"); assertEq(env.hud().driving, false)
end)

test("cops turn their emergency lights on and off", function()
  local env = bootClient()
  startCop(env)
  env.tick(2.5)
  local on = false
  for _, c in ipairs(env.veh.commands) do if c == "electrics.set_lightbar_signal(1)" then on = true end end
  assertEq(on, true)
  local before = #env.veh.commands
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local off = false
  for i = before + 1, #env.veh.commands do
    if env.veh.commands[i] == "electrics.set_lightbar_signal(0)" then off = true end
  end
  assertEq(off, true)
end)

test("catch progress fills the bar", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { catchProgress = 0.5, resetAllowed = false })
  env.tick(0.2)
  assertEq(env.hud().catch.visible, true)
  assertEq(env.hud().catch.label, "HOLDING RUNNER")
end)

test("a refused reset highlights the reset part of the status line", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_release", {})
  env.tick(0.2)
  env.M.requestReset("place")
  env.tick(0.2)
  assertEq(env.hud().status.resetFlash, true)
end)

test("an allowed road reset puts a cop on the road", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { resetAllowed = true })
  local before = env.teleported
  env.veh.pos = vec3(500, 500, 0)
  env.M.requestReset("road")
  assertEq(env.teleported, before + 1)
  assertEq(env.veh.pos.y, 60)
end)

local function resetOnce(env)
  startCop(env)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { resetAllowed = true })
  env.tick(0.2)
  env.M.requestReset("place")
  return env.teleported
end

test("with no state after a reset, the key comes back after 2 s when the server last allowed it", function()
  local env = bootClient()
  local after = resetOnce(env)
  env.tick(1)
  env.M.requestReset("place")
  assertEq(env.teleported, after, "still locked at 1 s")
  assertEq(env.hud().status.reset, "")
  env.tick(1.2)
  assertEq(env.hud().status.reset, "Reset ready")
  env.M.requestReset("place")
  assertEq(env.teleported, after + 1)
end)

test("after a reset, the key stays locked past 2 s when the server last refused it", function()
  local env = bootClient()
  local after = resetOnce(env)
  env.tick(0.5)
  env.fire("cnr_state", { resetAllowed = false, resetHint = "Reset in 7s" })
  env.tick(2)
  assertEq(env.hud().status.reset, "Reset in 7s")
  env.M.requestReset("place")
  assertEq(env.teleported, after)
end)

test("a state message inside the 2 s after a reset wins at once", function()
  local env = bootClient()
  local after = resetOnce(env)
  env.tick(0.5)
  env.fire("cnr_state", { resetAllowed = true })
  env.M.requestReset("place")
  assertEq(env.teleported, after + 1)
end)

test("a round ending inside the 2 s after a reset leaves no lock for the next round", function()
  local env = bootClient()
  resetOnce(env)
  env.tick(0.5)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
  env.tick(0.2)
  startCop(env)
  env.fire("cnr_release", {})
  env.tick(0.2)
  local before = env.teleported
  assertEq(env.hud().status.reset, "")
  env.tick(2)
  assertEq(env.hud().status.reset, "", "nothing flips the key after the old lock's 2 s")
  env.M.requestReset("place")
  assertEq(env.teleported, before, "no reset without the server's state")
  env.fire("cnr_state", { resetAllowed = true })
  env.M.requestReset("place")
  assertEq(env.teleported, before + 1)
end)

test("an AI crash shows once in the event line", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", name = "AI cop 1", index = 1 } } })
  env.tick(1)
  assertEq(#env.spawned, 1)
  env.fire("cnr_release", {})
  env.fire("cnr_notice", { msg = "AI cop 1: crash penalty 10s", about = -10 })
  env.fire("cnr_penalty", { aiId = -10, seconds = 10 })
  env.tick(0.2)
  assertEq(#env.hud().notices, 1)
end)

test("the result card shows the top 3, and leaving the server clears it", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 75, catchers = { "Reinder" }, runnerId = 2 })
  env.fire("cnr_top", { rows = { { rank = 1, player = "Bob", time = "1:15" }, { rank = 2, player = "Reinder", time = "0:40", me = true } } })
  env.tick(0.2)
  assertEq(env.hud().mode, "result")
  assertEq(env.hud().result.title, "RUNNER CAUGHT")
  assertEq(env.hud().result.rows[1].player, "Bob"); assertEq(env.hud().result.rows[1].me, false)
  assertEq(env.hud().result.rows[2].me, true)
  assertEq(env.hud().result.top, nil)
  env.M.onBeamMPServerLeave()
  env.tick(0.5)
  assertEq(env.hud().visible, false)
  assertEq(env.lastTrigger("CnRPanel").phase, nil)
end)

test("auto off drops Next round in from the result card", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2, autoNextSeconds = 15 })
  env.tick(0.2)
  assertEq(env.hud().result.nextIn ~= nil, true)
  env.fire("cnr_autoNext", {})
  env.tick(0.2)
  assertEq(env.hud().result.nextIn, nil)
end)

test("the client advertises grid readiness when the server offers the starting grid", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  assertEq(env.lastSent("cnr_startGridReady"), nil)
  env.fire("cnr_mode", { version = CNR_VERSION, startGrid = true })
  assertEq(type(env.lastSent("cnr_startGridReady")), "table")
end)

test("a server mode message resets the panel so it resubscribes", function()
  local env = bootClient()
  env.triggers = {}
  env.fire("cnr_mode", { version = CNR_VERSION })
  local p = env.lastTrigger("CnRPanel")
  assertEq(p ~= nil and p.phase, nil)
  assertEq(p ~= nil, true)
end)

test("the panel bridge forwards requests and state", function()
  local env = bootClient()
  env.M.panel({ action = "open" })
  assertEq(env.lastSent("cnr_panel").action, "open")
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").phase, "idle")
  env.fire("cnr_panelReply", { ok = true, text = "Saved" })
  assertEq(env.lastTrigger("CnRPanelReply").text, "Saved")
end)

test("picking a vehicle sends an official car config", function()
  local env = bootClient({ configs = {
    { model_key = "pickup", key = "base", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/pickup/base.pc" },
    { model_key = "modcar", key = "x", Source = "Some Mod", Type = "Car" },
  } })
  env.fire("cnr_pickVehicle", { includeMods = false, excludedModels = {} })
  local s = env.lastSent("cnr_vehiclePicked")
  assertEq(s.model, "pickup"); assertEq(s.config, "vehicles/pickup/base.pc")
end)

local TYPE_CONFIGS = {
  { model_key = "dumptruck", key = "a", Configuration = "A", Source = "BeamNG - Official", Type = "Heavy Machinery", pcFilename = "/vehicles/dumptruck/a.pc" },
  { model_key = "flatbed", key = "t", Configuration = "T", Source = "BeamNG - Official", Type = "Trailer", pcFilename = "/vehicles/flatbed/t.pc" },
  { model_key = "barrels", key = "p", Configuration = "P", Source = "BeamNG - Official", Type = "Prop", pcFilename = "/vehicles/barrels/p.pc" },
}

test("picking a vehicle allows heavy machinery, never props or trailers", function()
  local env = bootClient({ configs = TYPE_CONFIGS })
  for _ = 1, 20 do
    env.fire("cnr_pickVehicle", { includeMods = false, excludedModels = {} })
    assertEq(env.lastSent("cnr_vehiclePicked").model, "dumptruck")
  end
end)

test("the build car list allows heavy machinery, never props or trailers", function()
  local env = bootClient({ configs = TYPE_CONFIGS })
  env.M.configs({ includeMods = false, excludedModels = {} })
  local list = env.lastTrigger("CnRConfigs")
  assertEq(#list, 1)
  assertEq(list[1].model, "dumptruck")
end)

local function pickWith(configs, origins, data, randoms)
  local env = bootClient({ configs = configs, origins = origins })
  local calls, i = {}, 0
  local real = math.random
  math.random = function(n)
    i = i + 1
    calls[#calls + 1] = n
    return math.min(randoms[i] or 1, n)
  end
  local ok, err = pcall(env.fire, "cnr_pickVehicle", data)
  math.random = real
  if not ok then error(err, 0) end
  return env.lastSent("cnr_vehiclePicked"), calls
end

local function manyConfigs()
  local list = { { model_key = "bmodel", key = "only", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/bmodel/only.pc" } }
  for i = 1, 10 do
    list[#list + 1] = { model_key = "amodel", key = "c" .. i, Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/amodel/c" .. i .. ".pc" }
  end
  return list
end

test("a random pick chooses the model first, then the config", function()
  local s, calls = pickWith(manyConfigs(), nil, { includeMods = false, excludedModels = {} }, { 1, 7 })
  assertEq(s.model, "amodel"); assertEq(s.config, "vehicles/amodel/c7.pc")
  assertEq(calls[1], 2); assertEq(calls[2], 10)
  s, calls = pickWith(manyConfigs(), nil, { includeMods = false, excludedModels = {} }, { 2, 1 })
  assertEq(s.model, "bmodel"); assertEq(s.config, "vehicles/bmodel/only.pc")
  assertEq(calls[2], 1)
end)

test("a random pick gives each model half the draws", function()
  local a, b = 0, 0
  for r = 1, 2 do
    local s = pickWith(manyConfigs(), nil, { includeMods = false, excludedModels = {} }, { r, 1 })
    if s.model == "amodel" then a = a + 1 else b = b + 1 end
  end
  assertEq(a, 1); assertEq(b, 1)
end)

test("a random pick with mods skips mod cars the server does not provide", function()
  local configs = {
    { model_key = "meocar", key = "drag", Source = "Meo", Type = "Car", pcFilename = "/vehicles/meocar/drag.pc" },
    { model_key = "localcar", key = "x", Source = "Mine", Type = "Car", pcFilename = "/vehicles/localcar/x.pc" },
  }
  local origins = { ["/vehicles/meocar/drag.pc"] = "/mods/multiplayer/meo.zip", ["/vehicles/localcar/x.pc"] = "/mods/repo/mine.zip" }
  local data = { includeMods = true, excludedModels = {} }
  local s, calls = pickWith(configs, origins, data, { 1, 1 })
  assertEq(s.model, "meocar"); assertEq(calls[1], 1)
  s = pickWith(configs, origins, data, { 2, 1 })
  assertEq(s.model, "meocar")
  s = pickWith({ configs[2] }, origins, data, { 1, 1 })
  assertEq(s, nil)
  s = pickWith(configs, origins, { includeMods = false, excludedModels = {} }, { 1, 1 })
  assertEq(s, nil)
end)

test("a random pick never takes an excluded model or the unicycle", function()
  local configs = manyConfigs()
  configs[#configs + 1] = { model_key = "unicycle", key = "u", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/unicycle/u.pc" }
  local s, calls = pickWith(configs, nil, { includeMods = false, excludedModels = { "amodel" } }, { 1, 1 })
  assertEq(s.model, "bmodel"); assertEq(calls[1], 1)
end)

local function fakeLayouts()
  local name = "/settings/ui_apps/layouts/beammp.uilayout.json"
  local other = "/settings/ui_apps/layouts/alternate.uilayout.json"
  local L = { disk = { [name] = { apps = {} }, [other] = { apps = {} } }, added = {}, current = name }
  L.api = {
    getCurrentLayout = function() return { filename = L.current, apps = L.disk[L.current].apps, userFileExists = true } end,
    setCurrentLayout = function() end,
    getAvailableLayouts = function()
      return { { filename = name, apps = L.disk[name].apps }, { filename = other, apps = L.disk[other].apps } }
    end,
    saveLayout = function(layout)
      L.disk[layout.filename].apps = layout.apps
      local last = layout.apps[#layout.apps]
      if last then L.added[#L.added + 1] = last.placement end
      return true
    end,
    removeApp = function(file, idx0) table.remove(L.disk[file].apps, idx0 + 1); return true end,
  }
  L.name, L.other = name, other
  return L
end

local function names(L)
  local list = {}
  for _, a in ipairs(L.disk[L.name].apps) do list[#list + 1] = a.appName end
  return list
end

local function has(L, app)
  for _, n in ipairs(names(L)) do if n == app then return true end end
  return false
end

local function countApp(L, app)
  local n = 0
  for _, name in ipairs(names(L)) do if name == app then n = n + 1 end end
  return n
end

local function assertPlacement(L, app, expected)
  local placement
  for _, a in ipairs(L.disk[L.name].apps) do
    if a.appName == app then placement = a.placement end
  end
  assertEq(type(placement), "table", app)
  for k, v in pairs(expected) do assertEq(placement[k], v, app .. "." .. k) end
  for k in pairs(placement) do assertEq(expected[k] ~= nil, true, app .. "." .. k) end
end

local ANNOUNCE_PLACEMENT = { left = "50%", right = "", top = "10em", bottom = "", width = "40em", height = "12em" }
local HUD_PLACEMENT = { left = "50%", right = "", top = "", bottom = "2em", width = "40em", height = "22em" }
local HOWTO_PLACEMENT = { left = "50%", right = "", top = "50%", bottom = "", width = "40em", height = "26em" }

test("joining places Announcements and the HUD, then checks less often", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  env.tick(4, 0.5)
  assertEq(#L.added, 2)
  assertPlacement(L, "copsAndRobbersAnnouncements", ANNOUNCE_PLACEMENT)
  assertPlacement(L, "copsAndRobbersHud", HUD_PLACEMENT)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  local before = env.reads[L.name]
  env.tick(20, 0.5)
  assertEq(env.reads[L.name] - before <= 4, true)
end)

test("the player can't remove Announcements or the HUD: both come back", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  env.tick(4, 0.5)
  L.disk[L.name].apps = {}
  env.tick(10, 0.5)
  assertEq(countApp(L, "copsAndRobbersAnnouncements"), 1)
  assertEq(countApp(L, "copsAndRobbersHud"), 1)
end)

test("toggle opens and closes the leaderboard", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  local apps = require("copsAndRobbers/apps")
  env.tick(4, 0.5)
  apps.toggle("board")
  env.tick(0.5, 0.5)
  assertEq(has(L, "copsAndRobbersLeaderboard"), true)
  assertEq(apps.isOpen("board"), true)
  apps.toggle("board")
  env.tick(0.5, 0.5)
  assertEq(has(L, "copsAndRobbersLeaderboard"), false)
  assertEq(apps.isOpen("board"), false)
  assertEq(has(L, "copsAndRobbersHud"), true)
end)

local function layoutEntry(L, file, app)
  for _, entry in ipairs(L.disk[file].apps) do
    if entry.appName == app then return entry end
  end
end

test("How to play, Host panel and Leaderboard reopen at their edited positions and sizes", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  env.tick(4, 0.5)
  local cases = {
    { app = "copsAndRobbersHowToPlay", open = { action = "help", open = true }, close = { action = "help", open = false }, width = "34em" },
    { app = "copsAndRobbersPanel", toggle = { action = "toggleApp", name = "panel" }, width = "39em" },
    { app = "copsAndRobbersLeaderboard", toggle = { action = "toggleApp", name = "board" }, width = "48em" },
  }
  for _, c in ipairs(cases) do
    env.M.ui(c.open or c.toggle)
    local entry = layoutEntry(L, L.name, c.app)
    entry.placement = { right = "8em", bottom = "3em", width = c.width, height = "27em", ["min-width"] = "20em" }
    entry.settings = { cnrAutoPlaced = true, hideInCockpit = true }
    env.M.ui(c.close or c.toggle)
    assertEq(has(L, c.app), false)
  end
  for _, c in ipairs(cases) do
    env.M.ui(c.open or c.toggle)
    assertPlacement(L, c.app, { right = "8em", bottom = "3em", width = c.width, height = "27em", ["min-width"] = "20em" })
    local settings = layoutEntry(L, L.name, c.app).settings
    assertEq(settings.cnrAutoPlaced, true)
    assertEq(settings.hideInCockpit, nil)
  end
end)

test("closing a board remembers each layout, then leaving with it open saves the newest edit for a fresh session", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  local board, toggle = "copsAndRobbersLeaderboard", { action = "toggleApp", name = "board" }
  env.tick(4, 0.5)
  env.M.ui(toggle)
  local first = { left = "7em", top = "50%", width = "28em", height = "20em" }
  layoutEntry(L, L.name, board).placement = first
  L.current = L.other
  env.M.onGameStateUpdate({})
  env.tick(1, 0.25)
  local other = layoutEntry(L, L.other, board)
  assertEq(other.placement.left, "1em")
  other.placement = { right = 12, bottom = "28px", width = "50%", height = "24rem", margin = "auto" }
  env.M.ui(toggle)
  assertEq(layoutEntry(L, L.name, board), nil)
  assertEq(layoutEntry(L, L.other, board), nil)
  L.current = L.name
  env.M.ui(toggle)
  assertPlacement(L, board, first)
  layoutEntry(L, L.name, board).placement.width = "51em"
  env.M.onBeamMPServerLeave()
  assertEq(layoutEntry(L, L.name, board), nil)
  local again = bootClient({ layouts = L, files = env.written })
  again.tick(4, 0.5)
  again.M.ui(toggle)
  assertEq(layoutEntry(L, L.name, board).placement.width, "51em")
  L.current = L.other
  again.M.onGameStateUpdate({})
  again.tick(1, 0.25)
  local restored = layoutEntry(L, L.other, board).placement
  assertEq(restored.right, 12)
  assertEq(restored.bottom, "28px")
  assertEq(restored.width, "50%")
  assertEq(restored.height, "24rem")
  assertEq(restored.margin, "auto")
end)

test("existing manual panels keep their own placement until explicitly closed", function()
  local L = fakeLayouts()
  local panel = "copsAndRobbersPanel"
  L.disk[L.name].apps = { { appName = panel, placement = { left = "12em", width = "45em" }, settings = { hideInCockpit = true } } }
  L.disk[L.other].apps = { { appName = panel, placement = { right = "15em" } } }
  local files = { ["settings/cnr_app_placements.json"] = { panel = { [L.name] = { left = "3em" } } } }
  local env = bootClient({ layouts = L, files = files })
  env.tick(4, 0.5)
  local original = layoutEntry(L, L.name, panel)
  assertEq(original.placement.left, "12em")
  assertEq(original.settings.cnrAutoPlaced, nil)
  assertEq(original.settings.hideInCockpit, true)
  local toggle = { action = "toggleApp", name = "panel" }
  env.M.ui(toggle)
  assertEq(layoutEntry(L, L.name, panel), nil)
  env.M.ui(toggle)
  assertPlacement(L, panel, { left = "12em", width = "45em", height = "34em" })
  env.M.onBeamMPServerLeave()
  assertEq(layoutEntry(L, L.name, panel), nil)
  assertEq(layoutEntry(L, L.other, panel).placement.right, "15em")
end)

test("unusable saved placements and manual entries without geometry use app defaults on reopen", function()
  local L = fakeLayouts()
  local files = { ["settings/cnr_app_placements.json"] = { howto = { [L.name] = { width = {} } }, board = false } }
  local env = bootClient({ layouts = L, files = files })
  env.tick(4, 0.5)
  env.M.ui({ action = "help", open = true })
  assertPlacement(L, "copsAndRobbersHowToPlay", HOWTO_PLACEMENT)
  local toggle = { action = "toggleApp", name = "board" }
  env.M.ui(toggle)
  local board = "copsAndRobbersLeaderboard"
  layoutEntry(L, L.name, board).placement = { width = "80em", height = "60em" }
  env.M.ui(toggle)
  table.insert(L.disk[L.name].apps, { appName = board })
  env.M.ui(toggle)
  env.M.ui(toggle)
  assertPlacement(L, board, { left = "1em", top = "6em", width = "25em", height = "32em" })
end)

test("invalid saved dimensions use positive app defaults and retain the edited anchor", function()
  for _, dimensions in ipairs({
    { width = "", height = 0 },
    { width = "-4em", height = "2vh" },
    { width = "1..2px", height = "auto" },
    { width = "1e2", height = {} },
  }) do
    local L = fakeLayouts()
    local files = { ["settings/cnr_app_placements.json"] = { board = { [L.name] = {
      right = "0em", bottom = "14px", width = dimensions.width, height = dimensions.height,
    } } } }
    local env = bootClient({ layouts = L, files = files })
    env.tick(4, 0.5)
    env.M.ui({ action = "toggleApp", name = "board" })
    assertPlacement(L, "copsAndRobbersLeaderboard", { right = "0em", bottom = "14px", width = "25em", height = "32em" })
  end
end)

test("isOpen sees an app the player added", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  local apps = require("copsAndRobbers/apps")
  assertEq(apps.isOpen("panel"), false)
  table.insert(L.disk[L.name].apps, { appName = "copsAndRobbersPanel" })
  assertEq(apps.isOpen("panel"), true)
  apps.toggle("panel")
  assertEq(has(L, "copsAndRobbersPanel"), false)
end)

test("leaving the server removes the HUD apps, How to play and the apps it opened, not ones the player added", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  local apps = require("copsAndRobbers/apps")
  env.tick(4, 0.5)
  apps.toggle("board")
  env.M.ui({ action = "help", open = true })
  assertEq(has(L, "copsAndRobbersHowToPlay"), true)
  table.insert(L.disk[L.name].apps, { appName = "copsAndRobbersPanel" })
  env.M.onBeamMPServerLeave()
  assertEq(has(L, "copsAndRobbersHud"), false)
  assertEq(has(L, "copsAndRobbersAnnouncements"), false)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  assertEq(has(L, "copsAndRobbersLeaderboard"), false)
  assertEq(has(L, "copsAndRobbersPanel"), true)
end)

test("disconnect cleans optional apps left by a crashed session even when never reopened", function()
  local L = fakeLayouts()
  local board = "copsAndRobbersLeaderboard"
  local manual = { appName = board, placement = { top = "7em" } }
  L.disk[L.other].apps = {
    { appName = board, settings = { cnrAutoPlaced = true } },
    manual,
    { appName = "copsAndRobbersPanel", settings = { cnrAutoPlaced = true } },
    { appName = "copsAndRobbersHowToPlay", settings = { cnrAutoPlaced = true } },
  }
  local env = bootClient({ layouts = L })
  env.tick(4, 0.5)
  env.M.onBeamMPServerLeave()
  assertEq(#L.disk[L.other].apps, 1)
  assertEq(L.disk[L.other].apps[1].appName, board)
  assertEq(L.disk[L.other].apps[1].placement.top, "7em")
end)

test("a layout switch is picked up right away, not after the slow check", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  env.tick(4, 0.5)
  assertEq(#L.added, 2)
  L.current = L.other
  env.M.onGameStateUpdate({})
  env.tick(1, 0.25)
  assertEq(#L.added, 4)
  assertEq(#L.disk[L.other].apps, 2)
end)

test("leaving deletes the HUD apps' copy of BeamMP's own layout, which comes from the BeamMP zip", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L, origins = { [L.name] = "/mods/multiplayer/beammp.zip" } })
  env.tick(4, 0.5)
  assertEq(#L.added, 2)
  env.M.onBeamMPServerLeave()
  assertEq(#env.removedFiles, 1); assertEq(env.removedFiles[1], L.name)
end)

test("leaving keeps a layout file that is the player's own", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L, origins = { [L.name] = "" } })
  env.tick(4, 0.5)
  env.M.onBeamMPServerLeave()
  assertEq(#env.removedFiles, 0)
end)

test("unloading drops the cached helper modules so a rejoin loads fresh code", function()
  local env = bootClient()
  assertEq(package.loaded["copsAndRobbers/hudfeed"] ~= nil, true)
  env.M.onExtensionUnloaded()
  for name in pairs(package.loaded) do
    assertEq(name:find("^copsAndRobbers/") == nil, true, name)
  end
end)

local function copInChase(env)
  local setup = copy(SETUP)
  setup.sightMaxMeters = 400
  setup.sky = { time = "noon", weather = "clear" }
  core_environment.getFogDensity = function() return 0.0004, {} end
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  env.addObject(300, vec3(0, 100, 0))
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_release", {})
end

local function countSentEv(env, ev)
  local n = 0
  for _, s in ipairs(env.sent) do if s.ev == ev then n = n + 1 end end
  return n
end

test("a cop who can see the runner reports it once, then as a keep-alive", function()
  local env = bootClient()
  copInChase(env)
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, true)
  local n = countSentEv(env, "cnr_sight")
  env.tick(2)
  assertEq(countSentEv(env, "cnr_sight"), n)
  env.tick(4)
  assertEq(countSentEv(env, "cnr_sight"), n + 1)
end)

test("a blocked view or a runner out of range reports out of sight", function()
  local env = bootClient()
  copInChase(env)
  env.blockAt = 5
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, false)
  env.blockAt = nil
  env.objects[300].pos = vec3(0, 900, 0)
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, false)
  env.objects[300].pos = vec3(0, 100, 0)
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, true)
end)

test("a live update without route shows IN SIGHT, with route the live distance", function()
  local env = bootClient()
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { live = true, route = false, pos = { x = 0, y = 100, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "IN SIGHT"); assertEq(env.hud().status.info, nil)
  env.fire("cnr_lastSeen", { live = true, route = true, pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "LIVE"); local i = env.hud().status.info
  assertEq(i.before, "Runner"); assertEq(i.dist, "640 m"); assertEq(i.after, "N")
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.tag, nil); local i2 = env.hud().status.info
  assertEq(i2.before, "Runner seen"); assertEq(i2.dist, "640 m"); assertEq(i2.after, "N")
end)

test("a last-seen route point shows its age, counting up without a new ping", function()
  local env = bootClient()
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.info.age, "0 s ago")
  env.tick(12)
  assertEq(env.hud().status.info.age, "12 s ago")
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.info.age, "0 s ago")
  env.tick(125)
  assertEq(env.hud().status.info.age, "2 min ago")
end)

test("one lost sighting follows the cop, survives losing the car and expires with the role", function()
  for _, nextRole in ipairs({ "runner", "spectator" }) do
    local env = bootClient()
    env.fire("cnr_mode", {})
    copInChase(env)
    env.veh.pos = vec3(0, 0, 0)
    env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
    local function expect(seconds, distance, bearing, age)
      env.tick(seconds)
      local info = env.hud().status.info
      assertEq(info.dist, distance); assertEq(info.after, bearing); assertEq(info.age, age)
    end
    expect(0.2, "640 m", "N", "0 s ago")
    env.objects[300].pos = vec3(1000, 1000, 0)
    expect(2, "640 m", "N", "2 s ago")
    env.veh.pos = vec3(0, 700, 0)
    expect(2, "60 m", "S", "4 s ago")
    local getCar = getPlayerVehicle
    _G.getPlayerVehicle = function() return nil end
    env.tick(2)
    assertEq(env.hud().status.info, nil)
    _G.getPlayerVehicle = getCar
    expect(2, "60 m", "S", "8 s ago")
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    if nextRole == "runner" then
      local setup = copy(SETUP)
      setup.role, setup.phase = "runner", "running"
      env.fire("cnr_roundSetup", setup)
    else
      env.fire("cnr_spectate", { phase = "running" })
    end
    env.tick(0.2)
    local hud = env.hud()
    assertEq(hud.status and hud.status.info, nil)
    if nextRole == "runner" then assertEq(hud.status.role, "runner")
    else assertEq(type(hud.spectate), "table") end
  end
end)

test("a live route point and an ended round show no age", function()
  local env = bootClient()
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { live = true, route = true, pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.info.age, nil)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.info.age, "0 s ago")
  env.fire("cnr_lastSeen", { live = true, route = true, pos = { x = 0, y = 640, z = 0 } })
  env.tick(5)
  assertEq(env.hud().status.info.age, nil)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
  env.tick(0.2)
  assertEq(env.hud().status, nil)
  copInChase(env)
  env.tick(0.2)
  assertEq(env.hud().status.info, nil)
end)

local function trackPaths(env)
  env.paths = {}
  _G.core_groundMarkers = { setPath = function(t) env.paths[#env.paths + 1] = t or false end }
end

local function targetPaths(env)
  local n = 0
  for _, t in ipairs(env.paths) do if t then n = n + 1 end end
  return n
end

test("last-seen XYZ points show all eight compass directions", function()
  local env = bootClient()
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  for _, point in ipairs({
    { 0, 100, "N" }, { 100, 100, "NE" }, { 100, 0, "E" }, { 100, -100, "SE" },
    { 0, -100, "S" }, { -100, -100, "SW" }, { -100, 0, "W" }, { -100, 100, "NW" },
  }) do
    env.fire("cnr_lastSeen", { pos = { x = point[1], y = point[2], z = 10 } })
    env.tick(0.2)
    assertEq(env.hud().status.info.after, point[3])
    local target = env.paths[#env.paths]
    assertEq(target.x, point[1]); assertEq(target.y, point[2]); assertEq(target.z, 10)
  end
end)

test("ending or leaving a round clears the last-seen route", function()
  for _, leave in ipairs({ false, true }) do
    local env = bootClient()
    trackPaths(env)
    copInChase(env)
    env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
    assertEq(targetPaths(env), 1)
    if leave then
      env.M.onBeamMPServerLeave()
    else
      env.fire("cnr_roundEnd", { reason = "cancelled" })
    end
    assertEq(env.paths[#env.paths], false)
  end
end)

test("out of sight clears the route when you see the runner, as today", function()
  local env = bootClient()
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { live = true, route = true, pos = { x = 0, y = 640, z = 0 } })
  assertEq(targetPaths(env), 1)
  env.fire("cnr_lastSeen", { live = true, route = false, pos = { x = 0, y = 100, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "IN SIGHT"); assertEq(env.hud().status.info, nil)
  assertEq(env.paths[#env.paths], false)
end)

test("always keeps the route while you see the runner", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { route = "always" } } })
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { live = true, route = false, pos = { x = 0, y = 100, z = 0 } })
  env.tick(0.2)
  local last = env.paths[#env.paths]
  assertEq(last ~= false and last.y, 100)
  assertEq(env.hud().status.tag, "IN SIGHT")
  assertEq(env.hud().status.info.before, "Runner"); assertEq(env.hud().status.info.dist, "100 m")
  assertEq(env.hud().status.info.after, "N")
end)

test("never draws no route and still shows distance and direction", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { route = "never" } } })
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(targetPaths(env), 0)
  local i = env.hud().status.info
  assertEq(i.before, "Runner seen"); assertEq(i.dist, "640 m"); assertEq(i.after, "N")
  env.fire("cnr_lastSeen", { live = true, route = true, pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(targetPaths(env), 0)
  assertEq(env.hud().status.info.before, "Runner")
end)

test("Never clears a route left from before", function()
  local env = bootClient()
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  assertEq(targetPaths(env), 1)
  env.M.ui({ action = "setting", key = "route", value = "never" })
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  assertEq(env.paths[#env.paths], false)
  assertEq(targetPaths(env), 1)
end)

test("Never leaves a waypoint the mod did not draw alone", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { route = "never" } } })
  trackPaths(env)
  copInChase(env)
  local before = #env.paths
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.fire("cnr_lastSeen", { live = true, route = false, pos = { x = 0, y = 100, z = 0 } })
  assertEq(#env.paths, before)
end)

test("Never shows IN SIGHT on a live update in sight and draws nothing", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { route = "never" } } })
  trackPaths(env)
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { live = true, route = false, pos = { x = 0, y = 100, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "IN SIGHT"); assertEq(env.hud().status.info, nil)
  assertEq(targetPaths(env), 0)
end)

test("a last-seen ping past 1 km shows in km", function()
  local env = bootClient()
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 1500, z = 0 } })
  env.tick(0.2)
  local i = env.hud().status.info
  assertEq(i.before, "Runner seen"); assertEq(i.dist, "1.5 km")
end)

test("the chase distance follows the game's unit", function()
  local env = bootClient()
  copInChase(env)
  env.veh.pos = vec3(0, 0, 0)
  env.gameSettings.uiUnitLength = "imperial"
  env.fire("cnr_lastSeen", { pos = { x = 0, y = 640, z = 0 } })
  env.tick(0.2)
  assertEq(env.hud().status.info.dist, "0.4 mi")
  env.gameSettings.uiUnitLength = "metric"
  env.tick(0.2)
  assertEq(env.hud().status.info.dist, "640 m")
end)

test("the runner sees SPOTTED or HIDDEN with the nearest cop", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.tick(1)
  env.fire("cnr_release", {})
  env.fire("cnr_nearestCop", { dist = 1200 })
  env.fire("cnr_spotted", { spotted = true })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "SPOTTED"); local i = env.hud().status.info
  assertEq(i.before, "Nearest cop"); assertEq(i.dist, "1.2 km")
  env.fire("cnr_spotted", { spotted = false })
  env.tick(0.2)
  assertEq(env.hud().status.tag, "HIDDEN"); local i = env.hud().status.info
  assertEq(i.before, "Nearest cop"); assertEq(i.dist, "1.2 km")
end)

test("the leaderboard bridge forwards requests and state with car names", function()
  local env = bootClient()
  env.M.board({ action = "open" })
  assertEq(env.lastSent("cnr_board").action, "open")
  env.fire("cnr_boardState", { filter = "west_coast_usa", runners = { { player = "Bob", survivedSeconds = 90, model = "pickup" } }, cops = {}, players = {} })
  local b = env.lastTrigger("CnRBoard")
  assertEq(b.runners[1].car, "Gavril Pickup")
  env.M.onBeamMPServerLeave()
  assertEq(env.lastTrigger("CnRBoard").filter, nil)
end)

test("sight follows the runner's round car, never one of his traffic cars", function()
  local env = bootClient()
  copInChase(env)
  env.addObject(301, vec3(0, 900, 0))
  env.mpVehicles["2-1"] = { gameVehicleID = 301, isSpawned = true }
  env.mpPlayers[2] = { activeVehicleID = "2-1" }
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, true)
  env.fire("cnr_roundCars", { keys = {} })
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, false)
end)

test("sight needs a clear ray in both directions", function()
  local env = bootClient()
  copInChase(env)
  env.blockFrom = vec3(0, 101, 0)
  env.tick(0.3)
  assertEq(env.lastSent("cnr_sight").seen, false)
end)

test("prep keeps the parts menu closed for everyone in random mode", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  assertEq(env.actionFilter.cnr_parts, true)
  local cop = bootClient()
  cop.fire("cnr_roundSetup", copy(SETUP))
  assertEq(cop.actionFilter.cnr_parts, true)
end)

test("in evolving prep only the runner gets the parts menu", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", evolving = true })
  assertEq(env.actionFilter.cnr_parts, false)
  env.fire("cnr_countdown", { seconds = 3 })
  assertEq(env.actionFilter.cnr_parts, true)
  local cop = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  cop.fire("cnr_roundSetup", setup)
  assertEq(cop.actionFilter.cnr_parts, true)
end)

test("no pop-ups during a full round", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  env.fire("cnr_countdown", { seconds = 3 })
  env.tick(1)
  env.fire("cnr_runnerGo", { headStartSeconds = 5 })
  env.tick(1)
  env.fire("cnr_release", {})
  env.fire("cnr_state", { resetAllowed = false, resetHint = "Reset in 5s", catchProgress = 0.4 })
  env.tick(1.2)
  env.fire("cnr_penalty", { seconds = 5 })
  env.tick(1)
  env.fire("cnr_penaltyEnd", {})
  env.fire("cnr_lastSeen", { pos = { x = 10, y = 0, z = 0 } })
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 30, runnerId = 2, catchers = { "Ann" } })
  env.tick(1)
  assertEq(#env.toasts, 0)
end)

test("notices become HUD events with their tone", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_notice", { msg = "Ann reset illegally", tone = "warn" })
  env.fire("cnr_notice", { msg = "Change 7 by Bob", tone = "info" })
  env.tick(0.2)
  local events = env.hud().notices
  assertEq(#events, 2)
  assertEq(events[1].text, "Change 7 by Bob"); assertEq(events[1].tone, "info")
  assertEq(events[2].text, "Ann reset illegally"); assertEq(events[2].tone, "warn")
  assertEq(#env.toasts, 0)
end)

test("a cancelled round says why on the result card and keeps the notice", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_notice", { msg = "Runner left, round cancelled" })
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Runner left, round cancelled" })
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.mode, "result"); assertEq(h.result.title, "ROUND CANCELLED")
  assertEq(h.result.message, "Runner left, round cancelled")
  assertEq(h.notices[1] and h.notices[1].text, "Runner left, round cancelled")
end)

test("a plain cancel does not repeat the title on the result card", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
  env.tick(0.2)
  assertEq(env.hud().mode, "result"); assertEq(env.hud().result.message, nil)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2, message = "x" })
  env.tick(0.2)
  assertEq(env.hud().result.message, nil)
end)

test("the host sees why a vehicle pick timed out", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_notice", { msg = "Vehicle pick timed out" })
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Vehicle pick timed out" })
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.mode, "lobby")
  assertEq(h.notices[1] and h.notices[1].text, "Vehicle pick timed out")
end)

test("a missing reset binding is a standing warning until bound", function()
  local env = bootClient()
  local hudfeed = package.loaded["copsAndRobbers/hudfeed"]
  local text = "Bind a reset or recover button to reset during rounds"
  core_input_bindings.bindings = {}
  env.fire("cnr_roundSetup", copy(SETUP))
  assertEq(hudfeed.warnings()[1], text)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  core_input_bindings.bindings = { { contents = { bindings = { { action = "reset_physics" } } } } }
  env.fire("cnr_roundSetup", copy(SETUP))
  assertEq(#hudfeed.warnings(), 0)
end)

test("a missing reset binding also shows a warn notice at round setup", function()
  local env = bootClient()
  local text = "Bind a reset or recover button to reset during rounds"
  core_input_bindings.bindings = {}
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(0.2)
  local n = env.hud().notices[1]
  assertEq(n and n.text, text); assertEq(n and n.tone, "warn")
end)

test("binding a reset key clears the lobby line when the lobby refreshes", function()
  local env = bootClient()
  local hudfeed = package.loaded["copsAndRobbers/hudfeed"]
  local text = "Bind a reset or recover button to reset during rounds"
  core_input_bindings.bindings = {}
  env.fire("cnr_roundSetup", copy(SETUP))
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  assertEq(hudfeed.warnings()[1], text)
  core_input_bindings.bindings = { { contents = { bindings = { { action = "reset_physics" } } } } }
  env.fire("cnr_lobby", { online = 2 })
  assertEq(#hudfeed.warnings(), 0)
end)

test("binding a reset key clears the lobby line within a few seconds", function()
  local env = bootClient()
  local hudfeed = package.loaded["copsAndRobbers/hudfeed"]
  env.fire("cnr_mode", { version = CNR_VERSION })
  core_input_bindings.bindings = {}
  env.fire("cnr_roundSetup", copy(SETUP))
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  env.tick(0.5)
  assertEq(#hudfeed.warnings(), 1)
  core_input_bindings.bindings = { { contents = { bindings = { { action = "reset_physics" } } } } }
  env.tick(2.5)
  assertEq(#hudfeed.warnings(), 0)
  env.tick(8)
  assertEq(env.hud().mode, "lobby"); assertEq(#env.hud().lobby.warnings, 0)
end)

test("a version mismatch shows a standing warning until the versions match", function()
  local env = bootClient()
  local hudfeed = package.loaded["copsAndRobbers/hudfeed"]
  env.fire("cnr_mode", { version = "9.9.9" })
  assertEq(hudfeed.warnings()[1], "Your copy is " .. CNR_VERSION .. ", the server runs 9.9.9: rejoin to update")
  env.fire("cnr_mode", { version = CNR_VERSION })
  assertEq(#hudfeed.warnings(), 0)
  assertEq(#env.toasts, 0)
end)

test("reset refused in prep is a HUD event", function()
  local env = bootClient()
  startCop(env)
  env.M.requestReset("place")
  env.tick(0.2)
  local events = env.hud().notices
  assertEq(#events, 1)
  assertEq(events[1].text, "Reset not available"); assertEq(events[1].tone, "warn")
  assertEq(#env.toasts, 0)
end)

local EVOLVING_RUNNER = { role = "runner", runnerId = 1, model = "pickup", phase = "prep", evolving = true,
  config = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = { gear1 = 3.1 } } }

test("the evolving runner's change is diffed against his own build and sent once per change", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  local first = env.lastSent("cnr_change")
  assertEq(first ~= nil and #first.changes, 0)
  env.liveParts.pickup_engine = "v8_60"
  env.liveParts.pickup_paint_design = "flames"
  env.tick(1.2)
  local sent = env.lastSent("cnr_change")
  assertEq(#sent.changes, 1)
  assertEq(sent.changes[1].label, "Engine"); assertEq(sent.changes[1].from, "4.5L V8"); assertEq(sent.changes[1].to, "6.0L V8")
  assertEq(sent.changes[1].parts[1], "v8_60")
  local n = 0
  for _, s in ipairs(env.sent) do if s.ev == "cnr_change" then n = n + 1 end end
  env.tick(3)
  local m = 0
  for _, s in ipairs(env.sent) do if s.ev == "cnr_change" then m = m + 1 end end
  assertEq(m, n)
end)

test("on apply the runner sends his exact setup without the livery", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.liveParts.pickup_engine = "v8_60"
  env.tick(1.2)
  env.fire("cnr_requestSetup", {})
  local s = env.lastSent("cnr_setup")
  assertEq(s.parts.pickup_engine, "v8_60"); assertEq(s.parts.pickup_paint_design, nil); assertEq(s.vars.gear1, 3.1)
  assertEq(s.changes[1].label, "Engine")
end)

test("a rebuild replaces the car in place, closes the parts menu and reports missing parts", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  local before = #env.replaced
  env.fire("cnr_rebuild", { model = "pickup", config = { format = 2, model = "pickup", parts = { pickup_engine = "v8_60", pickup_turbo = "meo_turbo" }, vars = {} } })
  assertEq(#env.replaced, before + 1)
  assertEq(env.replaced[#env.replaced].opt.config.parts.pickup_engine, "v8_60")
  assertEq(env.actionFilter.cnr_parts, true)
  local missing = env.lastSent("cnr_missing")
  assertEq(#missing.parts, 1); assertEq(missing.parts[1], "meo_turbo")
  env.tick(0.2)
  assertEq(env.hud().center.kind, "applying"); assertEq(env.hud().center.text, "APPLYING CHANGES")
  assertEq(env.hud().prep.waiting, "Waiting for the host to press GO")
  env.fire("cnr_applied", {})
  env.tick(0.2)
  assertEq(env.hud().center.kind, "role")
  assertEq(env.hud().prep.waiting, "Waiting for the host to press GO")
end)

test("the car report after a rebuild carries the rebuild id", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  assertEq(env.lastSent("cnr_myVehicle").rebuild, nil)
  env.fire("cnr_rebuild", { model = "pickup", rebuild = 7, config = { format = 2, model = "pickup", parts = { pickup_engine = "v8_60" }, vars = {} } })
  env.tick(1)
  assertEq(env.lastSent("cnr_myVehicle").rebuild, 7)
end)

test("a player who joins while applying reports with the rebuild id from his setup", function()
  local env = bootClient()
  local setup = copy(EVOLVING_RUNNER)
  setup.role, setup.runnerId, setup.phase, setup.rebuild = "cop", 2, "applying", 5
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  assertEq(env.lastSent("cnr_myVehicle").rebuild, 5)
end)

test("practice as runner: a rebuild respawns the AI cops in place with the new build and reports them again", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.fire("cnr_setupAI", { model = "pickup", config = EVOLVING_RUNNER.config, runnerId = 1,
    ai = { { id = -10, role = "cop", name = "AI cop 1", index = 1, color = { r = 0, g = 1, b = 0 } } } })
  env.tick(1)
  assertEq(#env.spawned, 1)
  local old = env.spawned[1].veh
  old.pos = vec3(30, 40, 0)
  env.fire("cnr_rebuild", { model = "pickup", rebuild = 3, config = { format = 2, model = "pickup", parts = { pickup_engine = "v8_60" }, vars = {} } })
  assertEq(#env.spawned, 2)
  assertEq(env.objects[old.id], nil)
  local new = env.spawned[2]
  assertEq(new.opt.config.parts.pickup_engine, "v8_60")
  assertEq(new.opt.pos.x, 30); assertEq(new.opt.pos.y, 40)
  assertEq(new.opt.paint.y, 1)
  assertEq(new.opt.autoEnterVehicle, false)
  env.sent = {}
  env.tick(0.2)
  local report = env.lastSent("cnr_aiVehicles")
  assertEq(report.ai[1].id, -10); assertEq(report.ai[1].vid, new.veh.id)
end)

test("everyone sees the queued change in the HUD", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  env.fire("cnr_roundSetup", setup)
  env.fire("cnr_queued", { runner = "Bob", changes = { { label = "Engine", from = "4.5L V8", to = "6.0L V8" } } })
  env.tick(0.2)
  assertEq(env.hud().change.title, "Bob's change"); assertEq(env.hud().change.count, 1)
end)

test("a player who lacks a part of the queued change sees it marked missing", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  env.fire("cnr_roundSetup", setup)
  env.fire("cnr_queued", { runner = "Bob", changes = {
    { label = "Engine", from = "4.5L V8", to = "6.0L V8", parts = { "v8_60" } },
    { label = "Turbo", from = "(none)", to = "Meo Turbo", parts = { "meo_turbo" } },
  } })
  env.tick(0.2)
  local lines = env.hud().change.lines
  assertEq(lines[1].missing, nil); assertEq(lines[1].parts, nil)
  assertEq(lines[2].missing, true)
end)

test("a repaint during evolving prep keeps the runner's queued change", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.liveParts.pickup_engine = "v8_60"
  env.fire("cnr_paint", { color = { r = 1, g = 0, b = 0 } })
  assertEq(env.replaced[#env.replaced].opt.config.parts.pickup_engine, "v8_60")
end)

test("a cop's evolving car gets the build with emergency lights checked", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  setup.config = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = {} }
  env.fire("cnr_roundSetup", setup)
  assertEq(type(env.replaced[#env.replaced].opt.config), "table")
  assertEq(env.replaced[#env.replaced].opt.config.parts.pickup_engine, "v8")
end)

local CONFIGS = {
  { model_key = "pickup", key = "base", Configuration = "Base", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/pickup/base.pc" },
  { model_key = "meocar", key = "drag", Configuration = "Drag", Source = "Meo's Drag", Type = "Car", pcFilename = "/vehicles/meocar/drag.pc" },
  { model_key = "localcar", key = "x", Configuration = "X", Source = "My Mod", Type = "Car", pcFilename = "/vehicles/localcar/x.pc" },
  { model_key = "citybus", key = "city", Configuration = "City", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/citybus/city.pc" },
  { model_key = "pickup", key = "mine", Configuration = "Mine", Source = "Custom", Type = "Car", pcFilename = "/vehicles/pickup/mine.pc" },
}
local ORIGINS = { ["/vehicles/meocar/drag.pc"] = "/mods/multiplayer/meosdrag.zip", ["/vehicles/localcar/x.pc"] = "/mods/repo/mymod.zip" }

test("the build car list has only server-provided configs", function()
  local env = bootClient({ configs = CONFIGS, origins = ORIGINS })
  env.M.configs({ includeMods = true, excludedModels = { "citybus" } })
  local list, filter = env.lastTrigger("CnRConfigs")
  assertEq(filter and filter.includeMods, true)
  assertEq(filter.excludedModels[1], "citybus")
  local byConfig = {}
  for _, c in ipairs(list) do byConfig[c.config] = c end
  assertEq(#list, 2)
  assertEq(byConfig["vehicles/pickup/base.pc"] ~= nil, true); assertEq(byConfig["vehicles/meocar/drag.pc"] ~= nil, true)
  assertEq(byConfig["vehicles/pickup/base.pc"].label, "Gavril Pickup – Base")
  env.M.configs({ includeMods = false, excludedModels = {} })
  assertEq(#env.lastTrigger("CnRConfigs"), 2)
end)

test("starting a build reads the chosen config and sends its parts", function()
  local env = bootClient({ configs = CONFIGS, origins = ORIGINS,
    files = { ["/vehicles/pickup/base.pc"] = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = { gear1 = 3.1 } } } })
  env.M.newBuild({ config = "vehicles/pickup/base.pc" })
  local msg = env.lastSent("cnr_panel")
  assertEq(msg.action, "build"); assertEq(msg.op, "new"); assertEq(msg.model, "pickup")
  assertEq(msg.parts.pickup_engine, "v8"); assertEq(msg.vars.gear1, 3.1); assertEq(msg.name, "Gavril Pickup")
  env.M.newBuild({ config = "vehicles/pickup/missing.pc" })
  assertEq(env.lastTrigger("CnRPanelReply").text, "That car can't start a build")
  assertEq(env.lastTrigger("CnRPanelReply").tone, "warn")
end)

test("an engine swap is sent as one change with the parts that came with it", function()
  local env = bootClient({ jbeamParts = {
    pickup = { slots2 = { { name = "pickup_engine", description = "Engine" } } },
    v8 = { information = { name = "4.5L V8" }, slots2 = { { name = "pickup_intake", description = "Intake" } } },
    v8_60 = { information = { name = "6.0L V8" }, slots2 = { { name = "pickup_intake", description = "Intake" } } },
    intake_big = { information = { name = "Big Intake" } },
  } })
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.liveParts.pickup_engine = "v8_60"
  env.liveParts.pickup_intake = "intake_big"
  env.tick(1.2)
  local sent = env.lastSent("cnr_change")
  assertEq(#sent.changes, 1)
  assertEq(sent.changes[1].label, "Engine"); assertEq(sent.changes[1].to, "6.0L V8"); assertEq(sent.changes[1].extra, 1)
end)

test("during a round no menu can change a cop's parts or paint", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  core_vehicle_partmgmt.setNewParts({})
  core_vehicle_partmgmt.setConfigVars({})
  core_vehicle_colors.setVehiclePaint({})
  assertEq(#env.edits, 0)
  env.tick(0.2)
  assertEq(env.hud().notices[1].text, "Parts and paint are locked during a round. Use Settings for your car colour")
  assertEq(#env.toasts, 0)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  core_vehicle_partmgmt.setNewParts({})
  assertEq(#env.edits, 1)
end)

test("the evolving runner may change parts and tuning in prep, but not paint, and nothing after apply", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  core_vehicle_partmgmt.setNewParts({})
  core_vehicle_partmgmt.setConfigVars({})
  assertEq(#env.edits, 2)
  core_vehicle_partmgmt.setConfigPaints({})
  core_vehicle_colors.setVehicleColor({})
  assertEq(#env.edits, 2)
  env.fire("cnr_rebuild", { model = "pickup", config = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = {} } })
  core_vehicle_partmgmt.setNewParts({})
  assertEq(#env.edits, 2)
end)

test("changing one tuning value shows only that value, with rounded numbers", function()
  local env = bootClient()
  env.liveVars = { ["$gear_1"] = { val = 3.1, step = 0.01 }, ["$arb_F"] = { val = 40000, step = 100 } }
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.liveVars["$arb_F"].val = 40000.0000001
  env.liveVars["$gear_1"].val = 3.4500000001
  env.tick(1.2)
  local sent = env.lastSent("cnr_change")
  assertEq(#sent.changes, 1)
  assertEq(sent.changes[1].label, "Gear 1"); assertEq(sent.changes[1].from, "3.1"); assertEq(sent.changes[1].to, "3.45")
end)

test("a player who joins while applying or ready is frozen and sees the prep line", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.phase = "ready"
  setup.evolving = true
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  local frozen = false
  for _, c in ipairs(env.veh.commands) do if c == "controller.setFreeze(1)" then frozen = true end end
  assertEq(frozen, true)
  assertEq(env.hud().center.role, "cop"); assertEq(env.hud().mode, "round")
end)

test("cars ready clears the queued change and closes the parts menu", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.fire("cnr_queued", { runner = "Reinder", changes = { { label = "Engine", from = "a", to = "b" } } })
  env.fire("cnr_applied", {})
  env.tick(0.2)
  assertEq(env.hud().change, nil)
  assertEq(env.actionFilter.cnr_parts, true)
end)

test("only the tuning value that really changed shows, with the game's title", function()
  local env = bootClient()
  env.liveVars = {
    ["$brakestrength"] = { val = 1, step = 0.01, title = "Brake Force" },
    ["$camber_FR"] = { val = 1.002, step = 0.001, title = "Camber Front" },
    ["$caster_FR"] = { val = 1, step = 0.01 },
  }
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.liveVars["$brakestrength"].val = 0.6
  env.liveVars["$camber_FR"].val = 1.0020000004
  env.tick(1.2)
  local sent = env.lastSent("cnr_change")
  assertEq(#sent.changes, 1)
  assertEq(sent.changes[1].label, "Brake Force"); assertEq(sent.changes[1].from, "1"); assertEq(sent.changes[1].to, "0.6")
end)

local MODES_FILE = "/settings/cnr_vehicle_modes.json"

local function hasCommand(env, text, from)
  for i = from or 1, #env.veh.commands do
    if env.veh.commands[i]:find(text, 1, true) then return true end
  end
  return false
end

test("your traction control and drive mode are noted during a round, not right after a new car", function()
  local env = bootClient()
  startCop(env)
  local mark = #env.veh.commands + 1
  env.tick(1)
  assertEq(hasCommand(env, "copsAndRobbers.vehicleModes", mark), false)
  env.tick(4)
  assertEq(hasCommand(env, "copsAndRobbers.vehicleModes", mark), true)
end)

test("noted modes are saved and put back on the next car", function()
  local env = bootClient()
  startCop(env)
  env.M.vehicleModes({ controller = { escConfigKey = "off", driveModesActiveMode = "sport" }, powertrain = { rearDiffMode = "locked" } })
  assertEq(env.written[MODES_FILE].byModel.pickup.controller.escConfigKey, "off")
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local mark = #env.veh.commands + 1
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  assertEq(hasCommand(env, "setState", mark), true)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, '"sport"', mark), true)
  assertEq(hasCommand(env, '"locked"', mark), true)
end)

test("doors, bonnet and boot are never carried over to the next car", function()
  local env = bootClient()
  startCop(env)
  env.M.vehicleModes({ controller = { escMode = "off", doorFL_coupler_groupState = "detached", hood_latch_groupState = "broken" } })
  local saved = env.written[MODES_FILE].byModel.pickup.controller
  assertEq(saved.escMode, "off"); assertEq(saved.doorFL_coupler_groupState, nil); assertEq(saved.hood_latch_groupState, nil)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local mark = #env.veh.commands + 1
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "groupState", mark), false)
end)

test("only driver settings are carried over, never physical state", function()
  local env = bootClient()
  startCop(env)
  env.M.vehicleModes({
    controller = {
      escConfigKey = "off", driveModesActiveMode = "sport", controlModes_modeIndex = 2, grb_bhv = "arcade", grb_mde = "S",
      axleLiftMode = "up", liftAxleControl_mode = "auto", compressionBrakeCoef = 0.5, compressionBrakeLevelIndex = 2,
      retarder_settingIndex = 1, pumpBrake_hillAssistCoef = 0.3, twoStep_enabled = true, twoStep_rpm = 4000,
      antilag_mode = "on", autoLevel_front_targetLength = 0.2, lightbar_modeIndex = 1,
      frzn = true, grb_idx = 4, postCrashBrake_state = "braking", postCrashBrake_crashCounter = 3, transbrakeActive = true,
      jato_fuel = 10, jato_fuelCoef = 1, nitrousPurgeTimeRemaining = 2, hydraulicSuspension_FL_currentPosition = 0.4,
      tirePressureControlActivePressureChange = -1, tirePressureControlFLPressure = 20, doorFL_coupler_groupState = "detached",
    },
    powertrain = { rearDiffMode = "locked", rangeboxMode = "low", pump_accumulatorOilVolume = 3 },
  })
  local saved = env.written[MODES_FILE].byModel.pickup
  for _, k in ipairs({ "escConfigKey", "driveModesActiveMode", "controlModes_modeIndex", "grb_bhv", "grb_mde", "axleLiftMode",
    "liftAxleControl_mode", "compressionBrakeCoef", "compressionBrakeLevelIndex", "retarder_settingIndex", "pumpBrake_hillAssistCoef",
    "twoStep_enabled", "twoStep_rpm", "antilag_mode", "autoLevel_front_targetLength", "lightbar_modeIndex" }) do
    assertEq(saved.controller[k] ~= nil, true, k)
  end
  for _, k in ipairs({ "frzn", "grb_idx", "postCrashBrake_state", "postCrashBrake_crashCounter", "transbrakeActive", "jato_fuel",
    "jato_fuelCoef", "nitrousPurgeTimeRemaining", "hydraulicSuspension_FL_currentPosition", "tirePressureControlActivePressureChange",
    "tirePressureControlFLPressure", "doorFL_coupler_groupState" }) do
    assertEq(saved.controller[k], nil, k)
  end
  assertEq(saved.powertrain.rearDiffMode, "locked"); assertEq(saved.powertrain.rangeboxMode, "low")
  assertEq(saved.powertrain.pump_accumulatorOilVolume, nil)
end)

test("a frozen state in the saved file never freezes the next car", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escConfigKey = "off", frzn = true } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "frzn", mark), false)
end)

test("door states already in the saved file are not put back", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escMode = "off", doorRL_coupler_groupState = "detached" } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
  assertEq(hasCommand(env, "groupState", mark), false)
end)

test("saved modes from an earlier session are used", function()
  local env = bootClient({ files = { [MODES_FILE] = { byModel = { pickup = { controller = { escMode = "off" } } } } } })
  local mark = #env.veh.commands + 1
  startCop(env)
  assertEq(hasCommand(env, '"off"', mark), true)
end)

test("the runner gets an Apply button on his own change line, cops don't", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(2)
  env.fire("cnr_queued", { runner = "Reinder", changes = {} })
  env.tick(0.2)
  assertEq(env.hud().change.canApply, true)
  assertEq(env.hud().change.title, "Your change"); assertEq(env.hud().change.count, 0)
  env.M.applyChange()
  assertEq(env.lastSent("cnr_panel").action, "apply")
  local cop = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  cop.fire("cnr_roundSetup", setup)
  cop.fire("cnr_queued", { runner = "Bob", changes = {} })
  cop.tick(0.2)
  assertEq(cop.hud().change.canApply, nil)
end)

test("in evolving prep the prep line says what's next, then waiting for GO", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(EVOLVING_RUNNER))
  env.tick(0.2)
  assertEq(env.hud().prep.waiting, "Make your change, then press Apply")
  env.fire("cnr_applied", {})
  env.tick(0.2)
  assertEq(env.hud().prep.waiting, "Waiting for the host to press GO")
  local cop = bootClient()
  cop.mpPlayers[2] = { name = "Bob" }
  local setup = copy(SETUP)
  setup.evolving = true
  cop.fire("cnr_roundSetup", setup)
  cop.tick(0.2)
  assertEq(cop.hud().prep.waiting, "Waiting for Bob's change")
  local plain = bootClient()
  plain.fire("cnr_roundSetup", copy(SETUP))
  plain.tick(0.2)
  assertEq(plain.hud().prep.waiting, "Waiting for the host to press GO")
end)

test("the runner reads HIDDEN from the start of the chase when sight is on", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep", sightMaxMeters = 400 })
  env.tick(1)
  env.fire("cnr_release", {})
  env.tick(0.2)
  assertEq(env.hud().status.tag, "HIDDEN")
end)

test("the queued change shows on the change card, not as an event", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.evolving = true
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  env.fire("cnr_queued", { runner = "Bob", changes = { { label = "Engine", from = "2.0L I4", to = "3.0L I6", extra = 12 } } })
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.change.title, "Bob's change"); assertEq(h.change.count, 1)
  assertEq(#h.notices, 0)
  assertEq(#env.toasts, 0)
end)

test("a repeated identical HUD event is refreshed, not stacked", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  core_vehicle_partmgmt.setNewParts({})
  core_vehicle_partmgmt.setNewParts({})
  env.tick(0.2)
  assertEq(#env.hud().notices, 1)
end)

test("a repeated notice keeps one line and turns yellow when the repeat is a warning", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  local hudfeed = require("copsAndRobbers/hudfeed")
  hudfeed.event("Bob is close", 1, "info")
  hudfeed.event("Bob is close", 1.1, "warn")
  env.tick(0.2)
  assertEq(#env.hud().notices, 1)
  assertEq(env.hud().notices[1].tone, "warn")
end)

test("a random new build skips cars that can't start a build", function()
  local env = bootClient({ configs = {
    { model_key = "pickup", key = "old", Configuration = "Old", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/pickup/old.pc" },
    { model_key = "pickup", key = "base", Configuration = "Base", Source = "BeamNG - Official", Type = "Car", pcFilename = "/vehicles/pickup/base.pc" },
  }, files = {
    ["/vehicles/pickup/old.pc"] = { format = 4, partsTree = {} },
    ["/vehicles/pickup/base.pc"] = { format = 2, model = "pickup", parts = { pickup_engine = "v8" }, vars = {} },
  } })
  for _ = 1, 5 do
    env.sent = {}
    env.M.newBuild({ random = true })
    assertEq(env.lastSent("cnr_panel").parts.pickup_engine, "v8")
  end
end)

local HELP_FILE = "settings/cnr_help_seen.json"
local RULES = {
  runnerCountdownSeconds = 3, headStartSeconds = 7, catchHoldSeconds = 7, catchRadiusMeters = 10, catchMaxSpeedKmh = 3,
  resetWaitSeconds = 7, copResetMinDistanceMeters = 1000, crashSpeedLossKmh = 50, crashPenaltySeconds = 10,
  sightMaxMeters = 400, helicopter = true, helicopterArrivalSeconds = 60, helicopterUpSeconds = 120, helicopterRefuelSeconds = 90, roundTimeLimitSeconds = 0, carMode = "random",
}

local function join(env)
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_myColor", { hex = "#ff8800" })
  env.fire("cnr_rules", copy(RULES))
  env.fire("cnr_lobby", { online = 3, active = false })
end

local function countHidden(env)
  local n = 0
  for _, t in ipairs(env.triggers) do
    if t.name == "CnRHud" and t.data.visible == false then n = n + 1 end
  end
  return n
end

test("connected, the HUD shows the lobby card between rounds", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.visible, true); assertEq(h.mode, "lobby"); assertEq(h.driving, false)
  assertEq(h.lobby.online, 3); assertEq(h.lobby.status, "Waiting for the host to start a round")
  assertEq(h.lobby.color, "#ff8800")
  assertEq(h.lobby.apps.panel, false); assertEq(h.lobby.apps.board, false)
  env.fire("cnr_lobby", { online = 4, practice = "Bob", active = false })
  env.tick(0.2)
  assertEq(env.hud().lobby.status, "Practice round: Bob"); assertEq(env.hud().lobby.online, 4)
end)

test("not connected, nothing is pushed", function()
  local env = bootClient()
  env.tick(1)
  assertEq(env.hud(), nil)
end)

test("cnr_rules reach How to play while it is open", function()
  local env = bootClient()
  join(env)
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.help.open, true)
  assertEq(h.help.rules.headStartSeconds, 7); assertEq(h.help.rules.catchMaxSpeedKmh, 3)
  assertEq(h.help.rules.noLimit, true); assertEq(h.help.rules.sightOff, false)
  local changed = copy(RULES)
  changed.roundTimeLimitSeconds = 600
  env.fire("cnr_rules", changed)
  env.tick(0.2)
  assertEq(env.hud().help.rules.roundTimeLimitSeconds, 600); assertEq(env.hud().help.rules.noLimit, false)
  env.M.ui({ action = "help", open = false })
  assertEq(env.hud().help.open, false); assertEq(env.hud().help.rules, nil)
end)

test("first join opens How to play and Got it remembers", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().help.open, true)
  env.M.ui({ action = "help", open = false })
  assertEq(env.written[HELP_FILE].seen, true)
  assertEq(env.hud().help.open, false)
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().help.open, false)
  local again = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  again.fire("cnr_mode", { version = CNR_VERSION })
  again.tick(0.2)
  assertEq(again.hud().help.open, false)
  again.M.ui({ action = "help", open = true })
  assertEq(again.hud().help.open, true)
end)

test("How to play opens and closes as its own app", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L, files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(4, 0.5)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  env.M.ui({ action = "help", open = true })
  assertPlacement(L, "copsAndRobbersHowToPlay", HOWTO_PLACEMENT)
  assertEq(env.hud().help.open, true)
  env.M.ui({ action = "help", open = true })
  env.tick(11, 0.5)
  assertEq(countApp(L, "copsAndRobbersHowToPlay"), 1)
  env.M.ui({ action = "help", open = false })
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  assertEq(env.hud().help.open, false)
  assertEq(env.written[HELP_FILE].seen, true)
  env.M.ui({ action = "help", open = false })
  env.tick(11, 0.5)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  assertEq(has(L, "copsAndRobbersHud"), true); assertEq(has(L, "copsAndRobbersAnnouncements"), true)
end)

test("a first join adds How to play to the layout along with the HUD", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  join(env)
  env.tick(4, 0.5)
  assertEq(env.hud().help.open, true)
  assertPlacement(L, "copsAndRobbersHowToPlay", HOWTO_PLACEMENT)
end)

local function withLeftoverHowTo()
  local L = fakeLayouts()
  table.insert(L.disk[L.name].apps, { appName = "copsAndRobbersHowToPlay", settings = { cnrAutoPlaced = true } })
  local env = bootClient({ layouts = L, files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(4, 0.5)
  env.M.ui({ action = "help", open = true })
  assertEq(countApp(L, "copsAndRobbersHowToPlay"), 1)
  return L, env
end

test("a How to play left in the layout by an unclean exit is removed on leaving once opened", function()
  local L, env = withLeftoverHowTo()
  env.M.onBeamMPServerLeave()
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
end)

test("a How to play left in the layout by an unclean exit counts as closed when the player removes it", function()
  local L, env = withLeftoverHowTo()
  local kept = {}
  for _, a in ipairs(L.disk[L.name].apps) do
    if a.appName ~= "copsAndRobbersHowToPlay" then kept[#kept + 1] = a end
  end
  L.disk[L.name].apps = kept
  env.tick(11, 0.5)
  assertEq(env.hud().help.open, false)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
end)

test("How to play removed by the player counts as closed, without marking it seen", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L })
  join(env)
  env.tick(4, 0.5)
  assertEq(has(L, "copsAndRobbersHowToPlay"), true)
  local kept = {}
  for _, a in ipairs(L.disk[L.name].apps) do
    if a.appName ~= "copsAndRobbersHowToPlay" then kept[#kept + 1] = a end
  end
  L.disk[L.name].apps = kept
  env.tick(11, 0.5)
  assertEq(env.hud().help.open, false)
  assertEq(has(L, "copsAndRobbersHowToPlay"), false)
  assertEq(env.written[HELP_FILE], nil)
  L.current = L.other
  env.M.onGameStateUpdate({})
  env.tick(1, 0.25)
  assertEq(#L.disk[L.other].apps, 2)
  L.current = L.name
  env.M.ui({ action = "help", open = true })
  assertEq(has(L, "copsAndRobbersHowToPlay"), true)
  assertEq(env.hud().help.open, true)
end)

test("the colour picker sends cnr_color and the server's answer sets your colour", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.M.ui({ action = "color", hex = "#00ff00" })
  assertEq(env.lastSent("cnr_color").hex, "#00ff00")
  env.M.ui({ action = "color" })
  assertEq(env.lastSent("cnr_color").hex, nil)
  env.fire("cnr_myColor", { hex = "#00ff00" })
  env.tick(0.2)
  assertEq(env.hud().lobby.color, "#00ff00")
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(0.2)
  assertEq(env.hud().prep.color, "#00ff00")
  env.fire("cnr_myColor", {})
  env.tick(0.2)
  assertEq(env.hud().prep.color, nil)
end)

test("a refused colour shows as a notice", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.fire("cnr_myColor", { hex = "#ff8800", error = "Use a colour like #ff8800" })
  env.tick(0.2)
  assertEq(env.hud().notices[1].text, "Use a colour like #ff8800"); assertEq(env.hud().notices[1].tone, "warn")
  assertEq(env.hud().lobby.color, "#ff8800")
end)

test("a mid-round joiner sees the round, not the lobby", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_myColor", { hex = "#ff8800" })
  env.fire("cnr_rules", copy(RULES))
  env.fire("cnr_lobby", { online = 4, active = true })
  env.tick(0.2)
  assertEq(env.hud().mode, "lobby"); assertEq(env.hud().lobby.status, "A round is running")
  local setup = copy(SETUP)
  setup.phase, setup.chaseElapsed = "running", 30
  env.fire("cnr_roundSetup", setup)
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.mode, "round"); assertEq(h.lobby, nil); assertEq(h.driving, true)
  assertEq(h.status.role, "cop"); assertEq(h.status.time, "0:30")
  assertEq(h.center, nil)
end)

test("a cop's prep names the runner and leaves the rules to How to play", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  env.mpPlayers[2] = { name = "Bob" }
  join(env)
  startCop(env)
  assertEq(env.hud().center.title, "YOU'RE A COP")
  assertEq(env.hud().center.runner, "Bob"); assertEq(env.hud().center.rule, nil)
end)

test("a cop's prep uses the runner name the server sends", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  env.mpPlayers[2] = { name = "Bobby" }
  join(env)
  local setup = copy(SETUP)
  setup.runnerName = "Bob"
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  assertEq(env.hud().center.runner, "Bob")
end)

test("the chase line shows the time limit when one is set", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  local limited = copy(RULES)
  limited.roundTimeLimitSeconds = 600
  env.fire("cnr_rules", limited)
  startCop(env)
  env.fire("cnr_release", {})
  env.tick(0.2)
  assertEq(env.hud().status.limit, "10:00")
end)

test("the runner's chase line counts down to the cops' release", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.tick(1)
  assertEq(env.hud().center.title, "YOU'RE THE RUNNER")
  env.fire("cnr_countdown", { seconds = 3 })
  env.tick(3)
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  env.tick(0.2)
  local h = env.hud()
  assertEq(h.center.kind, "flash"); assertEq(h.center.text, "GO! RUN!")
  assertEq(h.status.role, "runner"); assertEq(h.status.time, "0:00"); assertEq(h.status.releaseIn, 7)
  env.tick(2.5)
  assertEq(env.hud().status.releaseIn, 5)
  env.fire("cnr_release", {})
  env.tick(1.2)
  assertEq(env.hud().status.releaseIn, nil); assertEq(env.hud().status.time, "0:01")
end)

test("hello pushes right away", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(0.2)
  env.triggers = {}
  env.M.ui({ action = "hello" })
  assertEq(env.hud().mode, "lobby")
end)

test("the lobby card's buttons open and close the leaderboard and host panel", function()
  local L = fakeLayouts()
  local env = bootClient({ layouts = L, files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(4, 0.5)
  assertEq(env.hud().lobby.apps.board, false)
  env.M.ui({ action = "toggleApp", name = "board" })
  assertEq(has(L, "copsAndRobbersLeaderboard"), true)
  assertEq(env.hud().lobby.apps.board, true)
  env.M.ui({ action = "toggleApp", name = "panel" })
  assertEq(env.hud().lobby.apps.panel, true)
  env.M.ui({ action = "toggleApp", name = "board" })
  assertEq(env.hud().lobby.apps.board, false)
end)

test("Apply from the HUD sends the apply action", function()
  local env = bootClient()
  env.M.ui({ action = "apply" })
  assertEq(env.lastSent("cnr_panel").action, "apply")
end)

test("leaving the server hides the HUD with one push", function()
  local env = bootClient({ files = { [HELP_FILE] = { seen = true } } })
  join(env)
  env.tick(0.5)
  env.M.onBeamMPServerLeave()
  assertEq(env.hud().visible, false)
  env.tick(1)
  assertEq(countHidden(env), 1)
  env.M.ui({ action = "hello" })
  assertEq(countHidden(env), 1); assertEq(env.hud().visible, false)
end)

test("board gives cars to your best run and every round", function()
  local env = bootClient()
  env.fire("cnr_boardState", { filter = "all", runners = {}, cops = {}, players = {}, mine = { rank = 2, model = "pickup" }, rounds = { { id = 1, model = "pickup" }, { id = 2 } } })
  local b = env.lastTrigger("CnRBoard")
  assertEq(b.mine.car, "Gavril Pickup")
  assertEq(b.rounds[1].car, "Gavril Pickup")
  assertEq(b.rounds[2].car, nil)
end)

test("board names maps", function()
  local env = bootClient()
  env.fire("cnr_boardState", { map = "west_coast_usa", maps = { "coastal_route_uk", "gridmap_v2" }, filter = "east_coast_usa", runners = {}, rounds = { { id = 1, map = "utah" } } })
  local n = env.lastTrigger("CnRBoard").mapNames
  assertEq(n.west_coast_usa.pretty, "West Coast USA")
  assertEq(n.west_coast_usa.title, nil)
  assertEq(n.coastal_route_uk.id, "coastal_route_uk")
  assertEq(n.coastal_route_uk.pretty, "Coastal Route UK")
  assertEq(n.gridmap_v2.pretty, "Gridmap V2")
  assertEq(n.east_coast_usa.pretty, "East Coast USA")
  assertEq(n.utah.pretty, "Utah")
  env.fire("cnr_boardState", { filter = "all", runners = {} })
  assertEq(next(env.lastTrigger("CnRBoard").mapNames), nil)
end)

test("board uses the level title when the game has one", function()
  local env = bootClient()
  _G.core_levels = { getLevelTitle = function(id) return "levels." .. id .. ".info.title" end }
  env.fire("cnr_boardState", { map = "west_coast_usa", runners = {} })
  _G.core_levels = nil
  local n = env.lastTrigger("CnRBoard").mapNames.west_coast_usa
  assertEq(n.title, "levels.west_coast_usa.info.title")
  assertEq(n.pretty, "West Coast USA")
end)

test("the panel gets the map name", function()
  local env = bootClient()
  env.fire("cnr_panelState", { map = "uk_motorway" })
  assertEq(env.lastTrigger("CnRPanel").mapName.pretty, "UK Motorway")
  env.fire("cnr_panelState", {})
  assertEq(env.lastTrigger("CnRPanel").mapName, nil)
end)

test("the panel gets names for the excluded cars", function()
  local env = bootClient()
  local getModel = core_vehicles.getModel
  core_vehicles.getModel = function(model)
    if model == "citybus" then return { model = { Name = "City Bus", Brand = "Wentward" } } end
    error("no such model")
  end
  env.fire("cnr_panelState", { settings = { excludedModels = { "citybus", "gone_mod" } } })
  core_vehicles.getModel = getModel
  local names = env.lastTrigger("CnRPanel").excludedNames
  assertEq(names.citybus, "Wentward City Bus")
  assertEq(names.gone_mod, "gone_mod")
  env.fire("cnr_panelState", { settings = { excludedModels = {} } })
  assertEq(next(env.lastTrigger("CnRPanel").excludedNames), nil)
  env.fire("cnr_panelState", { settings = { excludedModels = "citybus" } })
  assertEq(env.lastTrigger("CnRPanel").excludedNames, nil)
  env.fire("cnr_panelState", {})
  assertEq(env.lastTrigger("CnRPanel").excludedNames, nil)
end)

test("panel state gets the round car's name", function()
  local env = bootClient()
  env.fire("cnr_panelState", { phase = "prep", car = "pickup" })
  assertEq(env.lastTrigger("CnRPanel").carName, "Gavril Pickup")
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").carName, nil)
end)

test("station list gives the nearest three and whether one can be removed", function()
  local env = bootClient()
  env.veh.pos = vec3(0, 0, 0)
  env.fire("cnr_stationList", { map = "italy", stations = { { x = 400, y = 0, z = 0 }, { x = 30, y = 0, z = 0 }, { x = 100, y = 0, z = 0 }, { x = 200, y = 0, z = 0 } } })
  local s = env.lastTrigger("CnRStations")
  assertEq(s.map, "italy")
  assertEq(s.count, 4); assertEq(#s.nearest, 3)
  assertEq(s.nearest[1].meters, 30); assertEq(s.nearest[3].meters, 200)
  assertEq(s.canRemove, true)
  env.fire("cnr_stationList", { stations = { { x = 51, y = 0, z = 0 } } })
  assertEq(env.lastTrigger("CnRStations").canRemove, false)
  env.fire("cnr_stationList", { stations = {} })
  s = env.lastTrigger("CnRStations")
  assertEq(s.count, 0); assertEq(#s.nearest, 0); assertEq(s.canRemove, false)
  env.fire("cnr_stationList", {})
  assertEq(env.lastTrigger("CnRStations").count, 0)
end)

test("a station just outside the inclusive 3D removal radius still displays 50 m", function()
  local env = bootClient()
  env.veh.pos = vec3(0, 0, 0)
  for _, z in ipairs({ 50, 50.4 }) do
    env.fire("cnr_stationList", { stations = { { x = 0, y = 0, z = z } } })
    local response = env.lastTrigger("CnRStations")
    assertEq(response.nearest[1].meters, 50)
    assertEq(response.canRemove, z == 50)
  end
end)

test("station list without a car of your own has nothing nearby", function()
  local env = bootClient()
  _G.MPVehicleGE.isOwn = function() return false end
  env.fire("cnr_stationList", { stations = { { x = 1, y = 0, z = 0 } } })
  local s = env.lastTrigger("CnRStations")
  assertEq(s.count, 1); assertEq(#s.nearest, 0); assertEq(s.canRemove, false)
end)

test("a round sky is applied at setup and shown on the role card", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { time = "night", weather = "rain", driving = true, windDir = 0, windSeed = 7 }
  env.fire("cnr_roundSetup", d); env.tick(5)
  assertEq(env.sky.locked, true)
  assertEq(env.hud().center.car, "Gavril Pickup · Night · Rain")
end)

test("the role card shows the round's date", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { time = "night", weather = "rain", year = 2026, month = 12, day = 14, windDir = 0, windSeed = 7, temps = { { t = -0.1, hour = 6, c = 3 }, { t = 0.2, hour = 14, c = 5 } } }
  env.fire("cnr_roundSetup", d); env.tick(1)
  assertEq(env.hud().center.car, "Gavril Pickup · Night · Rain · 14 Dec · 3 to 5 °C")
end)

test("New sky updates the card and says so", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { weather = "rain", windDir = 0, windSeed = 7 }
  env.fire("cnr_roundSetup", d); env.tick(1)
  env.fire("cnr_sky", { time = "noon", weather = "snow", year = 2026, month = 1, day = 3, windDir = 0, windSeed = 9, temps = { { t = -0.1, hour = 6, c = -5 }, { t = 0.2, hour = 14, c = -1 } } })
  env.tick(0.2)
  assertEq(env.hud().center.car, "Gavril Pickup · Noon · Snow · 3 Jan · -5 to -1 °C")
  env.tick(3.5)
  assertEq(env.sky.objects.cnr_precipitation:getField("dataBlock"), "Snow_menu")
  local found = false
  for _, n in ipairs(env.hud().notices) do if n.text == "New sky: Noon · Snow · 3 Jan · -5 to -1 °C" then found = true end end
  assertEq(found, true)
end)

test("a sky event with no round does nothing", function()
  local env = bootClient()
  env.fire("cnr_sky", { time = "noon", weather = "snow", windDir = 0, windSeed = 9 })
  env.tick(0.2)
  assertEq(env.sky.locked, false); assertEq(#env.sky.setStates, 0)
end)

test("the countdown starts the round clock", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { time = "sunset", daySeconds = 1440, windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", d); env.tick(1)
  env.fire("cnr_countdown", { seconds = 3 })
  local s = env.sky.setStates[#env.sky.setStates]
  assertEq(s.play, true); assertEq(s.dayLength, 1440)
end)

test("a mid-chase setup starts the clock at clockSeconds", function()
  local env = bootClient()
  local d = copy(SETUP); d.phase = "running"; d.chaseElapsed = 100
  d.sky = { time = "sunset", daySeconds = 1440, clockSeconds = 110, windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", d); env.tick(0.1)
  assertNear(env.sky.state.time, (0.245 - 1 / 24 + 110 / 1440) % 1, 1e-6)
end)

test("the round end gives the player's sky back, a map change only forgets it", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { weather = "storm", driving = true, windDir = 0, windSeed = 7 }
  env.fire("cnr_roundSetup", d); env.tick(5)
  assertEq(env.sky.locked, true)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  assertEq(env.sky.locked, false); assertEq(env.sky.state.cloudCover, 0.3)
  env.tick(5)
  assertEq(env.sky.locked, false); assertEq(env.sky.state.cloudCover, 0.3)
  env.fire("cnr_roundSetup", d); env.tick(5)
  local n = #env.sky.setStates
  assertEq(env.sky.locked, true)
  env.M.onClientEndMission()
  assertEq(#env.sky.setStates, n)
  assertEq(env.sky.locked, false)
end)

test("the round end puts the player's own sky lock back", function()
  local env = bootClient()
  env.sky.locked = true
  local d = copy(SETUP); d.sky = { weather = "storm", driving = true, windDir = 0, windSeed = 7 }
  env.fire("cnr_roundSetup", d); env.tick(5)
  assertEq(env.sky.locked, true); assertEq(env.sky.state.cloudCover ~= 0.3, true)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  assertEq(env.sky.locked, false)
  env.tick(5)
  assertEq(env.sky.locked, true); assertEq(env.sky.state.cloudCover, 0.3)
end)

test("leaving the server mid-rain removes the rain at once", function()
  local env = bootClient()
  local d = copy(SETUP); d.sky = { weather = "rain", driving = true, windDir = 0, windSeed = 7 }
  env.fire("cnr_roundSetup", d); env.tick(1)
  assertEq(env.sky.objects.cnr_precipitation ~= nil, true)
  assertEq(env.sky.objects.cnr_rain_sound ~= nil, true)
  env.M.onBeamMPServerLeave()
  assertEq(env.sky.objects.cnr_precipitation, nil)
  assertEq(env.sky.objects.cnr_rain_sound, nil)
end)

test("practice AI cars turn their headlights on at night", function()
  local env = bootClient()
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true
  d.sky = { time = "night", windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
  env.tick(3)
  local cmds = table.concat(env.spawned[1].veh.commands, "\n")
  assertEq(cmds:find("electrics.setLightsState(1)", 1, true) ~= nil, true)
end)

test("replacing a practice AI car in place ends AI control of the reused ID", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.role, setup.runnerId, setup.inPlace = "runner", 1, true
  setup.sky = { time = "night", windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", setup)
  env.fire("cnr_setupAI", { model = setup.model, config = setup.config, runnerId = 1,
    ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
  env.tick(3)
  local original = env.spawned[1].veh
  local commands = table.concat(original.commands, "\n")
  assert(commands:find("controller.setFreeze(1)", 1, true))
  assert(commands:find("electrics.setLightsState(1)", 1, true))

  local id = original:getID()
  env.M.onBeforeVehicleReplaced(id)
  local replacement = env.addObject(id, original:getPosition())
  replacement.model = "etk800"
  env.M.onVehicleSpawned(id)
  env.tick(3)
  assertEq(table.concat(replacement.commands, "\n"), "", "AI commands reached the replacement")

  env.M.onBeamMPServerLeave()
  assertEq(env.objects[id], replacement, "AI cleanup deleted the replacement")
  assertEq(#replacement.commands, 0, "AI cleanup sent commands to the replacement")
end)

test("practice AI headlights go off after sunrise and a day practice never turns them on", function()
  local env = bootClient()
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true
  d.sky = { time = "night", windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
  env.tick(3)
  local cmds = table.concat(env.spawned[1].veh.commands, "\n")
  assertEq(cmds:find("electrics.setLightsState(0)", 1, true), nil)
  env.sky.state.time = 0
  env.tick(3)
  cmds = table.concat(env.spawned[1].veh.commands, "\n")
  assertEq(cmds:find("electrics.setLightsState(0)", 1, true) ~= nil, true)
end)

test("a day practice never sends headlights", function()
  local env = bootClient()
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true
  d.sky = { time = "noon", windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
  env.tick(3)
  local cmds = table.concat(env.spawned[1].veh.commands, "\n")
  assertEq(cmds:find("electrics.setLightsState(1)", 1, true), nil)
end)

test("leaderboard round rows get a sky label", function()
  local env = bootClient()
  env.fire("cnr_boardState", { rounds = { { id = 1, model = "pickup", sky = { time = "night", weather = "rain", month = 12, day = 14 } }, { id = 2, model = "pickup" } } })
  local d = env.lastTrigger("CnRBoard")
  assertEq(d.rounds[1].skyLabel, "Night · Rain"); assertEq(d.rounds[2].skyLabel, nil)
end)

test("leaderboard round rows get a traffic label, for the runner only or per player", function()
  local env = bootClient()
  env.fire("cnr_boardState", { rounds = {
    { id = 1, model = "pickup", traffic = 5, trafficRunnerOnly = true },
    { id = 2, model = "pickup", traffic = 5 },
    { id = 3, model = "pickup" },
  } })
  local d = env.lastTrigger("CnRBoard")
  assertEq(d.rounds[1].trafficLabel, "Traffic: 5 for the runner")
  assertEq(d.rounds[2].trafficLabel, "Traffic: 5 per player")
  assertEq(d.rounds[3].trafficLabel, nil)
end)

local function trafficObjects(env)
  local list = {}
  for id in pairs(env.gameTraffic) do
    if env.objects[id] then list[#list + 1] = env.objects[id] end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end

local function hasCommand(obj, cmd)
  for _, c in ipairs(obj.commands) do if c == cmd then return true end end
  return false
end

local function countEvents(env, text)
  local hf = package.loaded["copsAndRobbers/hudfeed"]
  local seen = { n = 0 }
  local real = hf.event
  hf.event = function(msg, ...)
    if msg == text then seen.n = seen.n + 1 end
    return real(msg, ...)
  end
  return seen
end

test("traffic spawns only on the server's go-ahead, without police", function()
  local env = bootClient()
  startCop(env)
  assertEq(#env.trafficSpawns, 0)
  env.fire("cnr_trafficStart", { count = 3 })
  assertEq(env.trafficSpawns[1].amount, 3)
  for _, entry in ipairs(env.trafficSpawns[1].group) do assertEq(entry.model, "pickup") end
  assertEq(env.trafficVars.enableRandomEvents, false)
  assertEq(env.trafficVars.aiMode, "traffic")
end)

test("traffic stands still until the runner's GO", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(1)
  local cars = trafficObjects(env)
  assertEq(#cars, 3)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "controller.setFreeze(1)"), true) end
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  for _, obj in ipairs(cars) do
    assertEq(hasCommand(obj, "controller.setFreeze(0)"), true)
    obj.commands = {}
  end
  env.tick(2)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "controller.setFreeze(1)"), false) end
end)

test("traffic for a player who joins during the chase drives at once", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.phase = "running"
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(1)
  assertEq(env.trafficSpawns[1].amount, 3)
  local cars = trafficObjects(env)
  assertEq(#cars, 3)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "controller.setFreeze(1)"), false) end
end)

test("traffic is deleted at round end and on leaving, never when none was started", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_trafficStart", { count = 3 })
  local before = env.trafficDeletes
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  assertEq(env.trafficDeletes > before, true)
  assertEq(#trafficObjects(env), 0)
  local quiet = bootClient()
  startCop(quiet)
  quiet.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  quiet.tick(1)
  assertEq(quiet.trafficDeletes, 0)
  local leaving = bootClient()
  startCop(leaving)
  leaving.fire("cnr_trafficStart", { count = 3 })
  leaving.M.onBeamMPServerLeave()
  assertEq(#trafficObjects(leaving), 0)
end)

test("traffic that finishes spawning after the round is deleted too", function()
  local env = bootClient()
  startCop(env)
  env.deferTraffic = true
  env.fire("cnr_trafficStart", { count = 3 })
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  env.finishTraffic()
  assertEq(#trafficObjects(env), 3)
  env.tick(1)
  assertEq(#trafficObjects(env), 0)
end)

test("the game reports its traffic cars once per change", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(1.2)
  local cars = trafficObjects(env)
  local vids = env.lastSent("cnr_trafficCars").vids
  assertEq(#vids, 3)
  for i, obj in ipairs(cars) do assertEq(vids[i], obj.id) end
  local reports = 0
  for _, m in ipairs(env.sent) do if m.ev == "cnr_trafficCars" then reports = reports + 1 end end
  env.tick(2)
  local after = 0
  for _, m in ipairs(env.sent) do if m.ev == "cnr_trafficCars" then after = after + 1 end end
  assertEq(after, reports)
  cars[1]:delete()
  env.tick(1.2)
  assertEq(#env.lastSent("cnr_trafficCars").vids, 2)
end)

test("traffic cars have no name tags, players keep theirs", function()
  local env = bootClient()
  startCop(env)
  env.mpVehicles["1-100"] = { gameVehicleID = 100, isSpawned = true }
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.mpVehicles["2-5"] = { gameVehicleID = 305, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "1-100", "2-0" } })
  env.tick(0.2)
  assertEq(env.mpVehicles["2-5"].hideNametag, true)
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
  assertEq(env.mpVehicles["1-100"].hideNametag, nil)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  assertEq(env.mpVehicles["2-5"].hideNametag, nil)
end)

test("a cop loses the runner's name tag while the runner is not shown", function()
  local env = bootClient()
  startCop(env)
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_runnerShown", { shown = false })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
  env.fire("cnr_runnerShown", { shown = true })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
  env.fire("cnr_runnerShown", { shown = false })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
end)

test("leaving the server shows the runner's name tag again", function()
  local env = bootClient()
  startCop(env)
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_runnerShown", { shown = false })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
  env.M.onBeamMPServerLeave()
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
end)

test("a lobby player hides the tags on someone's practice traffic until it ends", function()
  local env = bootClient()
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.mpVehicles["2-5"] = { gameVehicleID = 305, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.tick(0.2)
  assertEq(env.mpVehicles["2-5"].hideNametag, true)
  env.fire("cnr_roundCars", { keys = {} })
  env.tick(0.2)
  assertEq(env.mpVehicles["2-5"].hideNametag, nil)
end)

local function noticeShown(env, text)
  for _, n in ipairs(env.hud().notices or {}) do
    if n.text:find(text, 1, true) then return true end
  end
  return false
end

test("an AI car that can't spawn gets a notice", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  core_vehicles.spawnNewVehicle = function() return nil end
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", name = "AI cop 1", index = 1 } } })
  env.tick(1)
  assertEq(noticeShown(env, "Could not spawn AI cop 1, is MaxCars high enough?"), true)
end)

test("a cop with no road near the runner is told they start where they are", function()
  local env = bootClient()
  _G.map = {
    getMap = function() return { nodes = {} } end,
    getGraphpath = function() return { graph = {} } end,
    findClosestRoad = function() return nil end,
  }
  startCop(env)
  assertEq(noticeShown(env, "No road found near the runner, you start where you are"), true)
end)

local function runnerSetup(env)
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.runnerPos = nil
  env.fire("cnr_roundSetup", d)
  env.tick(1)
end

test("the runner starts on the nearest road", function()
  local env = bootClient()
  env.veh.pos = vec3(6, 100, 0)
  runnerSetup(env)
  assertEq(env.teleported, 1)
  assertEq(env.veh.pos.x, 0)
  assertEq(env.veh.pos.y, 60)
end)

test("the runner faces the way they were heading", function()
  for _, case in ipairs({ { -1, -1 }, { 1, 1 } }) do
    local env = bootClient()
    local faced
    _G.spawn.safeTeleport = function(veh, pos, rot) veh.pos = pos faced = rot end
    env.veh.pos = vec3(6, 100, 0)
    env.veh.getDirectionVector = function() return vec3(0, case[1], 0) end
    runnerSetup(env)
    assertEq(faced ~= nil and faced.dir.y * case[2] > 0.99, true)
  end
end)

test("a runner far from any road stays in place with a notice", function()
  local env = bootClient()
  _G.map = {
    getMap = function() return { nodes = {} } end,
    getGraphpath = function() return { graph = {} } end,
    findClosestRoad = function() return nil end,
  }
  env.veh.pos = vec3(500, 500, 0)
  runnerSetup(env)
  assertEq(env.veh.pos.x, 500)
  assertEq(noticeShown(env, "No road found nearby, you start where you are"), true)
end)

test("a runner placed in place is not moved to a road", function()
  local env = bootClient()
  env.veh.pos = vec3(6, 100, 0)
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true
  env.fire("cnr_roundSetup", d)
  env.tick(1)
  assertEq(env.veh.pos.y, 100)
end)

test("a car pick with no vehicles available gets a notice", function()
  local env = bootClient({ configs = {} })
  env.fire("cnr_roundSetup", copy(SETUP))
  env.fire("cnr_pickVehicle", { includeMods = false, excludedModels = {} })
  env.tick(0.2)
  assertEq(noticeShown(env, "No vehicles available to pick"), true)
  assertEq(env.lastSent("cnr_vehiclePicked"), nil)
end)

test("warnings keep their order: a new one goes last, an update keeps its place", function()
  bootClient()
  local hudfeed = require("copsAndRobbers/hudfeed")
  hudfeed.warning("binding", "bind reset")
  hudfeed.warning("version", "old copy")
  assertEq(hudfeed.warnings()[1], "bind reset"); assertEq(hudfeed.warnings()[2], "old copy")
  hudfeed.warning("binding", "bind reset now")
  assertEq(hudfeed.warnings()[1], "bind reset now")
  hudfeed.warning("binding", nil)
  hudfeed.warning("binding", "bind reset")
  assertEq(hudfeed.warnings()[1], "old copy"); assertEq(hudfeed.warnings()[2], "bind reset")
end)

test("traffic name tags are checked a few times a second, not every frame", function()
  local env = bootClient()
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.tick(0.02, 0.02)
  local calls = 0
  local original = MPVehicleGE.getVehicles
  MPVehicleGE.getVehicles = function() calls = calls + 1 return original() end
  env.tick(0.4, 0.02)
  MPVehicleGE.getVehicles = original
  assertEq(calls <= 2, true, "calls " .. calls)
  env.mpVehicles["2-6"] = { gameVehicleID = 306, isSpawned = true }
  env.tick(0.3, 0.02)
  assertEq(env.mpVehicles["2-6"].hideNametag, true)
end)

test("in bad weather traffic gets headlights and keeps them, in a clear round none from us", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.sky = { weather = "fog" }
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(1.2)
  local cars = trafficObjects(env)
  assertEq(#cars, 3)
  for _, obj in ipairs(cars) do
    assertEq(hasCommand(obj, "electrics.setLightsState(1)"), true)
    obj.commands = {}
  end
  env.tick(1.1)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), true) end
  local clear = bootClient()
  local calm = copy(SETUP)
  calm.sky = { weather = "clear" }
  clear.fire("cnr_roundSetup", calm)
  clear.tick(1)
  clear.fire("cnr_trafficStart", { count = 3 })
  clear.tick(2)
  local calmCars = trafficObjects(clear)
  assertEq(#calmCars, 3)
  for _, obj in ipairs(calmCars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), false) end
  clear.fire("cnr_sky", { weather = "rain" })
  clear.tick(1.2)
  for _, obj in ipairs(calmCars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), true) end
end)

test("a failed traffic spawn tells the player once", function()
  local env = bootClient()
  startCop(env)
  local failed = countEvents(env, "Traffic could not spawn")
  env.deferTraffic = true
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(16)
  assertEq(failed.n, 1)
  local some = bootClient()
  startCop(some)
  local partial = countEvents(some, "Only 2 of 3 traffic cars spawned")
  local spawn = gameplay_traffic.spawnTraffic
  gameplay_traffic.spawnTraffic = function(amount, group) return spawn(2, group) end
  some.fire("cnr_trafficStart", { count = 3 })
  some.tick(16)
  assertEq(partial.n, 1)
end)

test("held traffic is lit at night by the mod, and only while held", function()
  local env = bootClient()
  local setup = copy(SETUP)
  setup.sky = { time = "night", windDir = 0, windSeed = 1 }
  env.fire("cnr_roundSetup", setup)
  env.tick(1)
  env.fire("cnr_trafficStart", { count = 3 })
  env.tick(1.2)
  local cars = trafficObjects(env)
  assertEq(#cars, 3)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), true) end
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  for _, obj in ipairs(cars) do obj.commands = {} end
  env.tick(2)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), false) end
end)

local function chaseWith(env, sky)
  local d = copy(SETUP); d.phase = "running"; d.chaseElapsed = 0; d.sky = sky
  env.fire("cnr_roundSetup", d)
end

local function hasNotice(env, text)
  for _, n in ipairs(env.hud().notices) do if n.text == text then return true end end
  return false
end

local function cloudyToRain()
  return { time = "noon", weather = "cloudy", windDir = 0, windSeed = 1, clockSeconds = 0, changes = { { at = 30, to = "rain", forecastFrom = 0 } } }
end

local function rainToStorm()
  return { time = "noon", weather = "rain", windDir = 0, windSeed = 1, clockSeconds = 100, changes = { { at = 500, to = "storm", forecastFrom = 430 } } }
end

test("a weather change during the chase shows its notice and moves the lights and the beam", function()
  local env = bootClient()
  local traffic = package.loaded["copsAndRobbers/traffic"]
  chaseWith(env, cloudyToRain())
  env.fire("cnr_trafficStart", { count = 3 })
  local notices = countEvents(env, "Weather: rain coming")
  env.tick(29)
  local cars = trafficObjects(env)
  assertEq(#cars, 3)
  assertEq(traffic.weather(), "cloudy")
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), false) end
  assertEq(notices.n, 0)
  env.tick(1.5)
  assertEq(hasNotice(env, "Weather: rain coming"), true)
  assertEq(traffic.weather(), "rain")
  env.tick(1.1)
  for _, obj in ipairs(cars) do assertEq(hasCommand(obj, "electrics.setLightsState(1)"), true) end
  env.tick(10)
  assertEq(notices.n, 1)
end)

test("traffic headlights stay on until the daytime rain has cleared", function()
  local env = bootClient()
  chaseWith(env, { time = "noon", weather = "rain", clockSeconds = 40, changes = { { at = 30, to = "cloudy", forecastFrom = 0 } } })
  env.fire("cnr_trafficStart", { count = 2 })
  env.tick(10, 0.5)
  local cars = trafficObjects(env)
  assertEq(#cars, 2)
  for _, car in ipairs(cars) do assertEq(hasCommand(car, "electrics.setLightsState(1)"), true) end
  env.tick(35, 0.5)
  for _, car in ipairs(cars) do assertEq(hasCommand(car, "electrics.setLightsState(0)"), false) end
  env.tick(10, 0.5)
  for _, car in ipairs(cars) do assertEq(hasCommand(car, "electrics.setLightsState(0)"), true) end
end)

test("a mid-chase joiner starts with the weather in effect and no notice for a change already past", function()
  local env = bootClient()
  local traffic = package.loaded["copsAndRobbers/traffic"]
  local sky = cloudyToRain(); sky.clockSeconds = 50
  local notices = countEvents(env, "Weather: rain coming")
  chaseWith(env, sky)
  assertEq(traffic.weather(), "rain")
  env.tick(2)
  assertEq(notices.n, 0)
end)

test("hudfeed adds the helicopter text to the forecast (pin)", function()
  local function line(from, to, on)
    local env = bootClient()
    env.fire("cnr_rules", { helicopter = on })
    local sky = rainToStorm()
    sky.weather, sky.changes[1].to = from, to
    chaseWith(env, sky)
    env.tick(1)
    local forecast = env.hud().status.forecast
    assertEq(forecast.from, nil); assertEq(forecast.to, nil)
    return forecast.heli
  end
  assertEq(line("rain", "storm", true), "(helicopter grounded)")
  assertEq(line("rain", "thunderstorm", true), "(helicopter grounded)")
  assertEq(line("cloudy", "fog", true), "(helicopter grounded)")
  assertEq(line("cloudy", "snow", true), "(helicopter grounded)")
  assertEq(line("fog", "clear", true), "(helicopter returns)")
  assertEq(line("storm", "rain", true), "(helicopter returns)")
  assertEq(line("thunderstorm", "rain", true), "(helicopter returns)")
  assertEq(line("thunderstorm", "cloudy", true), "(helicopter returns)")
  assertEq(line("clear", "cloudy", true), nil)
  assertEq(line("rain", "storm", false), nil)
  assertEq(line("fog", "clear", false), nil)
end)

test("the forecast reaches the HUD under the timer, with the helicopter hint when it is on", function()
  local env = bootClient()
  env.fire("cnr_rules", { helicopter = true })
  chaseWith(env, rainToStorm())
  env.tick(1)
  local f = env.hud().status.forecast
  assertEq(f.text, "Forecast: a storm in 5-8 min"); assertEq(f.heli, "(helicopter grounded)")
  env.fire("cnr_rules", { helicopter = false })
  env.tick(0.2)
  assertEq(env.hud().status.forecast.text, "Forecast: a storm in 5-8 min"); assertEq(env.hud().status.forecast.heli, nil)
  env.tick(330, 1)
  assertEq(env.hud().status.forecast.text, "Forecast: a storm any minute")
  env.tick(70, 1)
  assertEq(env.hud().status.forecast, nil)
  assertEq(env.hud().status.time ~= nil, true)
  env.fire("cnr_rules", { helicopter = true })
  env.M.onBeamMPServerLeave()
  chaseWith(env, rainToStorm())
  env.tick(1)
  assertEq(env.hud().status.forecast.text, "Forecast: a storm in 5-8 min"); assertEq(env.hud().status.forecast.heli, nil)
end)

test("a weather forecast is computed only when the HUD is pushed", function()
  local env = bootClient()
  chaseWith(env, rainToStorm())
  local sky = require("arcade/sky")
  local forecast = sky.forecast
  local calls = 0
  sky.forecast = function(...)
    calls = calls + 1
    return forecast(...)
  end
  env.triggers = {}
  env.tick(1, 1 / 60)
  local pushes = 0
  for _, event in ipairs(env.triggers) do
    if event.name == "CnRHud" then pushes = pushes + 1 end
  end
  assertEq(pushes > 0, true)
  assertEq(calls <= pushes, true)
end)

test("prep shows the first change's forecast", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.sky = { time = "noon", weather = "clear", windDir = 0, windSeed = 1, releaseAt = 10, changes = { { at = 400, to = "cloudy", forecastFrom = 330 } } }
  env.fire("cnr_roundSetup", d); env.tick(0.2)
  assertEq(env.hud().center.car, "Gavril Pickup · Noon · Clear · Forecast: clouds 5-8 min after release")
  assertEq(env.hud().status, nil)
  local news = countEvents(env, "New sky: Noon · Rain")
  env.fire("cnr_sky", { time = "noon", weather = "rain", windDir = 0, windSeed = 3, releaseAt = 10, changes = { { at = 200, to = "storm", forecastFrom = 100 } } })
  env.tick(0.2)
  assertEq(env.hud().center.car, "Gavril Pickup · Noon · Rain · Forecast: a storm 1-4 min after release")
  assertEq(news.n, 1)
  assertEq(package.loaded["copsAndRobbers/traffic"].weather(), "rain")
end)

test("no forecast without changes", function()
  local env = bootClient()
  env.fire("cnr_rules", { helicopter = true })
  local d = copy(SETUP); d.sky = { time = "noon", weather = "clear", windDir = 0, windSeed = 1, releaseAt = 10, changes = {} }
  env.fire("cnr_roundSetup", d); env.tick(0.2)
  assertEq(env.hud().center.car, "Gavril Pickup · Noon · Clear")
  local chase = bootClient()
  local sky = rainToStorm(); sky.changes = {}
  chaseWith(chase, sky)
  chase.tick(1)
  assertEq(chase.hud().status.time ~= nil, true); assertEq(chase.hud().status.forecast, nil)
  local bare = bootClient()
  chaseWith(bare, nil)
  bare.tick(1)
  assertEq(bare.hud().status.time ~= nil, true); assertEq(bare.hud().status.forecast, nil)
end)

local function practiceWith(env, sky)
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true; d.phase = "running"; d.chaseElapsed = 0
  d.sky = sky
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
end

test("practice AI cars switch their headlights on in bad weather by day", function()
  local env = bootClient()
  practiceWith(env, { time = "noon", weather = "rain", windDir = 0, windSeed = 1, clockSeconds = 0, changes = { { at = 10, to = "cloudy", forecastFrom = 0 } } })
  env.tick(3)
  local car = env.spawned[1].veh
  assertEq(hasCommand(car, "electrics.setLightsState(1)"), true)
  assertEq(hasCommand(car, "electrics.setLightsState(0)"), false)
  env.tick(60)
  assertEq(hasCommand(car, "electrics.setLightsState(0)"), false)
  env.tick(10)
  assertEq(hasCommand(car, "electrics.setLightsState(0)"), true)
end)

test("service vehicles never become traffic", function()
  bootClient()
  local traffic = require("copsAndRobbers/traffic")
  assertEq(traffic.civilian({ Source = "BeamNG - Official", ["Config Type"] = "Service", key = "22_security_late_A", Name = "Security (A)" }), false)
  assertEq(traffic.civilian({ Source = "BeamNG - Official", ["Config Type"] = "Service", key = "md_70_prisonbus", Name = "Prison Bus" }), false)
  assertEq(traffic.civilian({ Source = "BeamNG - Official", ["Config Type"] = "Factory", key = "d15_4wd_A", Name = "D15 4WD" }), true)
end)

test("starting or stopping traffic never deletes the player's own car", function()
  local env = bootClient()
  startCop(env)
  env.gameTraffic[env.veh.id] = { isAi = false }
  env.fire("cnr_trafficStart", { count = 3 })
  assertEq(env.objects[env.veh.id] ~= nil, true)
  env.gameTraffic[env.veh.id] = { isAi = false }
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  assertEq(env.objects[env.veh.id] ~= nil, true)
end)

test("a distance that rounds to 1000 m shows in km", function()
  bootClient()
  local units = require("arcade/units")
  assertEq(units.distance(999.5), "1.0 km")
  assertEq(units.distance(999.4), "999 m")
  assertEq(units.distance(1000), "1.0 km")
end)

test("a setting from the card is saved and shown", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.M.ui({ action = "setting", key = "siren", value = true })
  env.tick(0.2)
  local saved = env.written["settings/cnr_settings.json"]
  assertEq(saved.siren, true); assertEq(saved.headlights, true)
  assertEq(env.hud().settings.siren, true); assertEq(env.hud().settings.sirensAllowed, true)
  env.written = {}
  env.M.ui({ action = "setting", key = "nope", value = true })
  assertEq(next(env.written), nil)
end)

test("saved settings load on start", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { headlights = true } } })
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().settings.headlights, true)
  assertEq(env.hud().settings.siren, false)
end)

test("the host's siren rule reaches the card", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_rules", { sirensAllowed = false })
  env.tick(0.2)
  assertEq(env.hud().settings.sirensAllowed, false)
end)

test("Hide on the lobby card is saved and a round shows in full", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.M.ui({ action = "setting", key = "hudHidden", value = true })
  env.tick(0.2)
  assertEq(env.written["settings/cnr_settings.json"].hudHidden, true)
  assertEq(env.hud().lobby.hudHidden, true)
  startCop(env)
  assertEq(env.hud().mode, "round"); assertEq(env.hud().lobby, nil)
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
  env.tick(0.2)
  assertEq(env.hud().mode, "result")
  env.tick(11)
  assertEq(env.hud().mode, "lobby"); assertEq(env.hud().lobby.hudHidden, true)
  env.M.onClientEndMission()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().lobby.hudHidden, true)
end)

test("a hidden HUD stays hidden after a restart", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { hudHidden = true } } })
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().lobby.hudHidden, true)
end)

local ownLights = require("copsAndRobbers/ownLights")
local SIREN2, SIREN1, SIREN0 = ownLights.SIREN_ON, ownLights.LIGHTS_ONLY, "electrics.set_lightbar_signal(0)"

test("the siren command falls back to lights only without a siren sound", function()
  assertEq(ownLights.SIREN_ON, "electrics.set_lightbar_signal((v.data.soundscape and v.data.soundscape.siren) and 2 or 1)")
  assertEq(ownLights.LIGHTS_ONLY, "electrics.set_lightbar_signal(1)")
end)

local function count(veh, cmd)
  local n = 0
  for _, c in ipairs(veh.commands) do if c == cmd then n = n + 1 end end
  return n
end

local function lightbarCommands(veh)
  local out = {}
  for _, c in ipairs(veh.commands) do if c:find("set_lightbar_signal", 1, true) then out[#out + 1] = c end end
  return out
end

local function skyRound(env, sky, role)
  local d = copy(SETUP)
  d.sky = sky
  if role then d.role = role end
  env.fire("cnr_roundSetup", d)
  env.tick(1)
end

local NIGHT = { time = "night", windDir = 0, windSeed = 1 }
local HEAD_ON = { files = { ["settings/cnr_settings.json"] = { headlights = true } } }
local SIREN_ON = { files = { ["settings/cnr_settings.json"] = { siren = true } } }

test("own headlights come on when the car is placed at night", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, NIGHT)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
end)

test("own headlights are not re-sent while nothing changes", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, NIGHT)
  env.tick(10)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_OFF), 0)
end)

test("a day round in rain lights the car, a clear day does not", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, { time = "noon", weather = "rain", windDir = 0, windSeed = 1 })
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  env = bootClient(HEAD_ON)
  skyRound(env, { time = "noon", weather = "clear", windDir = 0, windSeed = 1 })
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 0)
end)

test("sunrise turns own headlights off once", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, NIGHT)
  env.sky.state.time = 0
  env.tick(3)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_OFF), 1)
end)

test("New sky to rain by day turns own headlights on", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, { time = "noon", windDir = 0, windSeed = 1 })
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 0)
  env.fire("cnr_sky", { time = "noon", weather = "rain", windDir = 0, windSeed = 1 })
  env.tick(2)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
end)

test("a repaint at night lights the new car again", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, NIGHT)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  env.fire("cnr_paint", { color = { r = 1, g = 0, b = 0 } })
  env.tick(1)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 2)
end)

test("a player with no settings file gets auto headlights", function()
  local env = bootClient()
  skyRound(env, NIGHT)
  env.tick(5)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
end)

test("the headlights switch off never touches the lights", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { headlights = false } } })
  skyRound(env, NIGHT)
  env.tick(5)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 0)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_OFF), 0)
end)

test("a day change while the car is away lights it once the car is back", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, { time = "noon", windDir = 0, windSeed = 1 })
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 0)
  local veh = env.veh
  _G.getPlayerVehicle = function() return nil end
  env.sky.state.time = 0.5
  env.tick(3)
  _G.getPlayerVehicle = function() return veh end
  env.tick(2)
  assertEq(count(veh, ownLights.HEADLIGHTS_ON), 1)
end)

test("an evolving rebuild at night lights the new car again", function()
  local env = bootClient(HEAD_ON)
  local d = copy(EVOLVING_RUNNER)
  d.sky = NIGHT
  env.fire("cnr_roundSetup", d)
  env.tick(2)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  env.fire("cnr_rebuild", { model = "pickup", config = { format = 2, model = "pickup", parts = { pickup_engine = "v8_60" }, vars = {} } })
  env.tick(2)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 2)
end)

test("rain turning clear by day switches own headlights off once", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, { time = "noon", weather = "rain", windDir = 0, windSeed = 1 })
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  env.fire("cnr_sky", { time = "noon", weather = "clear", windDir = 0, windSeed = 1 })
  env.tick(2)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_OFF), 1)
end)

test("a non-boolean setting value is ignored", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.M.ui({ action = "setting", key = "siren", value = "yes" })
  env.tick(0.2)
  assertEq(env.written["settings/cnr_settings.json"], nil)
  assertEq(env.hud().settings.siren, false)
end)

test("switching Auto headlights on in prep at night lights the car once", function()
  local env = bootClient({ files = { ["settings/cnr_settings.json"] = { headlights = false } } })
  skyRound(env, NIGHT, "cop")
  env.tick(1)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 0)
  env.M.ui({ action = "setting", key = "headlights", value = true })
  env.tick(2)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
end)

test("switching headlights off in prep and round end send nothing", function()
  local env = bootClient(HEAD_ON)
  skyRound(env, NIGHT)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_ON), 1)
  env.M.ui({ action = "setting", key = "headlights", value = false })
  env.tick(2)
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
  env.tick(1)
  assertEq(count(env.veh, ownLights.HEADLIGHTS_OFF), 0)
end)

test("a cop's siren runs only after release", function()
  local env = bootClient(SIREN_ON)
  skyRound(env, nil)
  env.tick(3)
  assertEq(count(env.veh, SIREN2), 0)
  env.fire("cnr_release", {})
  env.tick(3)
  assertEq(count(env.veh, SIREN2) > 0, true)
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
  local bars = lightbarCommands(env.veh)
  assertEq(bars[#bars], SIREN0)
end)

test("a runner's lightbar is forced off on the patch tick and a cop's is not", function()
  local env = bootClient(SIREN_ON)
  skyRound(env, nil, "runner")
  env.fire("cnr_release", {})
  env.tick(3)
  assertEq(count(env.veh, SIREN0) > 0, true)
  assertEq(count(env.veh, SIREN1), 0)
  assertEq(count(env.veh, SIREN2), 0)
  assertEq(ownLights.LIGHTBAR_OFF, SIREN0)
end)

test("the lightbar and siren keys are locked for a runner, free for a cop, and free after the round", function()
  local env = bootClient()
  skyRound(env, nil, "runner")
  assertEq(env.actionFilter.cnr_lightbar, true)
  local g = env.actionGroups.cnr_lightbar
  local has = {}
  for _, n in ipairs(g) do has[n] = true end
  assertEq(has.toggle_lightbar_signal, true)
  assertEq(has.toggleLightbarMode, true)
  env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
  assertEq(env.actionFilter.cnr_lightbar, false)
  env = bootClient()
  skyRound(env, nil, "cop")
  assertEq(env.actionFilter.cnr_lightbar, false)
end)

test("the host's switch silences a cop and never touches the saved switch", function()
  local env = bootClient(SIREN_ON)
  env.fire("cnr_rules", { sirensAllowed = false })
  skyRound(env, nil)
  env.fire("cnr_release", {})
  env.tick(3)
  assertEq(count(env.veh, SIREN2), 0)
  assertEq(count(env.veh, SIREN1) > 0, true)
  assertEq(env.written["settings/cnr_settings.json"], nil)
  env.fire("cnr_rules", { sirensAllowed = true })
  env.tick(3)
  assertEq(count(env.veh, SIREN2) > 0, true)
end)

test("leaving a server forgets its siren ban", function()
  local env = bootClient(SIREN_ON)
  env.fire("cnr_rules", { sirensAllowed = false })
  env.M.onBeamMPServerLeave()
  skyRound(env, nil)
  env.fire("cnr_release", {})
  env.tick(3)
  assertEq(count(env.veh, SIREN2) > 0, true)
end)

test("a runner only ever gets the light bar off command", function()
  local env = bootClient(SIREN_ON)
  skyRound(env, nil, "runner")
  env.fire("cnr_release", {})
  env.tick(3)
  for _, c in ipairs(lightbarCommands(env.veh)) do assertEq(c, SIREN0) end
end)

local function syncCommands(veh)
  local out = {}
  for _, c in ipairs(veh.commands) do if c:find("MPElectricsGE.sendElectrics", 1, true) then out[#out + 1] = c end end
  return out
end

test("during a round the car's lights are sent to the other players again every 5 s", function()
  local env = bootClient()
  skyRound(env, NIGHT)
  local first = #syncCommands(env.veh)
  env.tick(10)
  local list = syncCommands(env.veh)
  assertEq(#list >= first + 2, true)
  assertEq(list[#list] ~= list[#list - 1], true)
  assertEq(load(list[#list]) ~= nil, true)
  env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
  local after = #syncCommands(env.veh)
  env.tick(10)
  assertEq(#syncCommands(env.veh), after)
end)

test("practice AI cars get their lights sent to the other players too", function()
  local env = bootClient()
  local d = copy(SETUP); d.role = "runner"; d.runnerId = 1; d.inPlace = true
  d.sky = NIGHT
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -1, role = "cop", index = 1, name = "AI cop 1" } } })
  env.tick(12)
  assertEq(#syncCommands(env.spawned[1].veh) >= 1, true)
end)

test("a car that never appears doesn't break the client's update", function()
  local env = bootClient()
  local car = env.veh
  env.veh = nil
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(6)
  env.veh = car
  local ok, err = pcall(env.tick, 3)
  assertEq(ok, true, tostring(err))
end)

local function sentCount(env, ev)
  local n = 0
  for _, m in ipairs(env.sent) do if m.ev == ev then n = n + 1 end end
  return n
end

test("the runner reports cover from the head start, once, and a cop does not", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.tick(1)
  env.fire("cnr_countdown", { seconds = 3 })
  env.tick(1)
  assertEq(env.lastSent("cnr_cover"), nil)
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  env.tick(0.5)
  assertEq(env.lastSent("cnr_cover").covered, true)
  assertEq(sentCount(env, "cnr_cover"), 1)
  env.fire("cnr_release", {})
  env.tick(1)
  assertEq(sentCount(env, "cnr_cover"), 1)
  local cop = bootClient()
  startCop(cop)
  cop.fire("cnr_runnerGo", { headStartSeconds = 7 })
  cop.tick(0.5)
  cop.fire("cnr_release", {})
  cop.tick(1)
  assertEq(cop.lastSent("cnr_cover"), nil)
end)

local HELI_LIGHT = "cnr_heli_light"

local function nightTracking(role, seed, opts)
  local env = bootClient(opts)
  local d = copy(SETUP)
  d.phase = "running"
  d.sky = NIGHT
  d.heli = { phase = "tracking", seconds = 100, seed = seed }
  if role == "runner" then
    d.role, d.runnerId = "runner", 1
  else
    env.addObject(300, vec3(1000, 1000, 10))
    env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  end
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.tick(1)
  return env
end

local function near(a, b, eps) return math.abs(a - b) <= eps end

local function horizontal(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

test("at night the searchlight hangs from the helicopter circling the runner's car: the runner's own, a cop's runnerObject", function()
  local cop = nightTracking("cop")
  local light = cop.sky.objects[HELI_LIGHT]
  assertEq(light ~= nil, true)
  assertEq(near(horizontal(light.pos, vec3(1000, 1000, 10)), 80, 3), true, tostring(horizontal(light.pos, vec3(1000, 1000, 10))))
  assertEq(near(light.pos.z, 110, 1e-6), true, tostring(light.pos.z))
  local runner = nightTracking("runner")
  light = runner.sky.objects[HELI_LIGHT]
  assertEq(light ~= nil, true)
  local own = runner.veh:getPosition()
  assertEq(near(horizontal(light.pos, own), 80, 3), true, tostring(horizontal(light.pos, own)))
  assertEq(near(light.pos.z, own.z + 100, 1e-6), true, tostring(light.pos.z))
end)

test("turning the beam off stops the quads while the light and its glare stay", function()
  local saved = { _G.color, _G.core_camera, _G.castRayStatic, package.loaded["utils/debugDraw"] }
  local quads = 0
  package.loaded["utils/debugDraw"] = { drawTriSolid = function(_, _, _, clr)
    if type(clr) ~= "number" then error("expect number colour, got " .. type(clr)) end
    quads = quads + 0.5
  end }
  _G.color = function(r, g, b, a) return r * 16777216 + g * 65536 + b * 256 + (a or 255) end
  _G.castRayStatic = nil
  local ok, err = pcall(function()
    local env = nightTracking("cop")
    env.cameraPos = vec3(1100, 1100, 10)
    env.tick(0.5)
    assertEq(quads > 0, true, tostring(quads))
    local light = env.sky.objects[HELI_LIGHT]
    assertEq(light ~= nil, true)
    local glare = tonumber(light.fields.flareScale)
    assertEq(glare ~= nil and glare > 0, true, tostring(light.fields.flareScale))
    env.M.ui({ action = "setting", key = "beam", value = false })
    quads = 0
    env.tick(0.1)
    assertEq(quads, 0)
    assertEq(env.written["settings/cnr_settings.json"].beam, false)
    env.tick(1)
    assertEq(quads, 0)
    assertEq(light.fields.flareType, "BNG_LightFlare_1")
    assertEq(tonumber(light.fields.flareScale) >= glare - 1e-9, true, tostring(light.fields.flareScale))
    env.M.ui({ action = "setting", key = "beam", value = true })
    env.tick(1)
    assertEq(quads > 0, true, tostring(quads))
  end)
  _G.color, _G.core_camera, _G.castRayStatic = saved[1], saved[2], saved[3]
  package.loaded["utils/debugDraw"] = saved[4]
  if not ok then error(err, 0) end
end)

test("no searchlight by day; at night it stays on while the helicopter searches", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.phase, d.role, d.runnerId = "running", "runner", 1
  d.sky = { time = "noon", windDir = 0, windSeed = 1 }
  d.heli = { phase = "tracking", seconds = 100 }
  env.fire("cnr_roundSetup", d)
  env.tick(1)
  assertEq(env.sky.objects[HELI_LIGHT], nil)
  local night = nightTracking("runner")
  local light = night.sky.objects[HELI_LIGHT]
  assertEq(light ~= nil, true)
  night.fire("cnr_heli", { phase = "searching" })
  night.tick(0.2)
  assertEq(night.sky.objects[HELI_LIGHT], light)
end)

test("a tunnel loss sends the helicopter to the exit ahead", function()
  local saved = { _G.castRayStatic, _G.map }
  local ok, err = pcall(function()
    local env = nightTracking("runner", 7)
    local car = env.veh:getPosition()
    env.veh.getDirectionVector = function() return vec3(1, 0, 0) end
    local nodes, graph = {}, {}
    for i = 1, 5 do
      nodes[i] = { pos = vec3(car.x + (i - 2.5) * 100, car.y, car.z) }
      graph[i] = {}
    end
    for i = 1, 4 do
      local link = { inNode = i, outNode = i + 1, oneWay = false, gated = 0, len = 100 }
      graph[i][i + 1], graph[i + 1][i] = link, link
    end
    _G.map = {
      getMap = function() return { nodes = nodes } end,
      getGraphpath = function() return { graph = graph } end,
      findClosestRoad = function() return 2, 3, 2 end,
    }
    local roofs = { nodes[2].pos, nodes[3].pos, nodes[4].pos, car }
    _G.castRayStatic = function(origin, dir, len)
      if dir.x == 0 and dir.y == 0 and dir.z == 1 then
        for _, r in ipairs(roofs) do
          if horizontal(origin, r) <= 5 then return 5 end
        end
      end
      return len + 100
    end
    local light = env.sky.objects[HELI_LIGHT]
    assertEq(light ~= nil, true)
    env.fire("cnr_heli", { phase = "searching", seconds = 100 })
    env.tick(15)
    for t = 15, 37 do
      assertEq(env.sky.objects[HELI_LIGHT], light)
      local d = horizontal(light.pos, nodes[5].pos)
      assertEq(near(d, 120, 3), true, t .. ": " .. tostring(d))
      env.tick(1)
    end
    env.tick(20)
    for t = 58, 59 do
      assertEq(env.sky.objects[HELI_LIGHT], light)
      local d = horizontal(light.pos, nodes[1].pos)
      assertEq(near(d, 120, 3), true, t .. ": " .. tostring(d))
      env.tick(1)
    end
  end)
  _G.castRayStatic, _G.map = saved[1], saved[2]
  if not ok then error(err, 0) end
end)

test("the searchlight is gone after the round, a cancel, leaving, a map change and unloading", function()
  local exits = {
    function(env) env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 }) end,
    function(env) env.fire("cnr_roundEnd", { reason = "cancelled", runnerId = 2 }) end,
    function(env) env.M.onBeamMPServerLeave() end,
    function(env) env.M.onClientEndMission() end,
    function(env) env.M.onExtensionUnloaded() end,
  }
  for i, exit in ipairs(exits) do
    for _, role in ipairs({ "cop", "runner" }) do
      local env = nightTracking(role)
      assertEq(env.sky.objects[HELI_LIGHT] ~= nil, true, i .. " " .. role)
      exit(env)
      assertEq(env.sky.objects[HELI_LIGHT], nil, i .. " " .. role)
      if i < 5 then
        env.tick(2)
        assertEq(env.sky.objects[HELI_LIGHT], nil, i .. " " .. role)
      end
    end
  end
end)

local HELI_SOUND = "cnr_heli_sound"

local function samePlace(a, b, msg)
  assertEq(a.x, b.x, msg); assertEq(a.y, b.y, msg); assertEq(a.z, b.z, msg)
end

test("the sound plays at the helicopter and is gone after the round", function()
  for _, role in ipairs({ "cop", "runner" }) do
    local env = nightTracking(role)
    local snd, light = env.sky.objects[HELI_SOUND], env.sky.objects[HELI_LIGHT]
    assertEq(snd ~= nil, true, role)
    assertEq(snd:getField("fileName"), "/art/sound/cnr/heli_rotor.ogg", role)
    assertEq(snd.playing, true, role)
    samePlace(snd.pos, light.pos, role)
    env.tick(1)
    samePlace(snd.pos, light.pos, role)
    assertNear(snd.volume, 1, 1e-9, role)
  end
  local day = bootClient()
  local d = copy(SETUP)
  d.phase, d.role, d.runnerId = "running", "runner", 1
  d.sky = { time = "noon", windDir = 0, windSeed = 1 }
  d.heli = { phase = "tracking", seconds = 100 }
  day.fire("cnr_roundSetup", d)
  day.tick(1)
  assertEq(day.sky.objects[HELI_LIGHT], nil)
  assertEq(day.sky.objects[HELI_SOUND] ~= nil, true)
  local exits = {
    function(env) env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 }) end,
    function(env) env.fire("cnr_roundEnd", { reason = "cancelled", runnerId = 2 }) end,
    function(env) env.M.onBeamMPServerLeave() end,
    function(env) env.M.onClientEndMission() end,
    function(env) env.M.onExtensionUnloaded() end,
  }
  for i, exit in ipairs(exits) do
    for _, role in ipairs({ "cop", "runner" }) do
      local env = nightTracking(role)
      assertEq(env.sky.objects[HELI_SOUND] ~= nil, true, i .. " " .. role)
      exit(env)
      assertEq(env.sky.objects[HELI_SOUND], nil, i .. " " .. role)
      if i < 5 then
        env.tick(2)
        assertEq(env.sky.objects[HELI_SOUND], nil, i .. " " .. role)
      end
    end
  end
end)

test("a wall between the camera and helicopter halves rotor volume until the camera moves clear", function()
  local env = nightTracking("cop")
  local sound = env.sky.objects[HELI_SOUND]
  env.tick(1)
  assertNear(sound.volume, 1, 1e-9)
  env.blockFrom = vec3(65, 25, 10)
  env.cameraPos = env.blockFrom
  env.tick(1)
  assertNear(sound.volume, 0.5, 1e-9)
  env.cameraPos = vec3(85, 25, 10)
  env.tick(1)
  assertNear(sound.volume, 1, 1e-9)
end)

test("turning the sound off fades it out within about 1 s, and on fades it in", function()
  local env = nightTracking("runner")
  local base = _G.createObject
  local ok, err = pcall(function()
    env.tick(1)
    local snd = env.sky.objects[HELI_SOUND]
    assertNear(snd.volume, 1, 1e-9)
    env.M.ui({ action = "setting", key = "sound", value = false })
    assertEq(env.written["settings/cnr_settings.json"].sound, false)
    assertEq(env.hud().settings.sound, false)
    env.tick(0.5)
    assertEq(env.sky.objects[HELI_SOUND], snd)
    assertNear(snd.volume, 0.5, 0.11)
    env.tick(0.6)
    assertEq(env.sky.objects[HELI_SOUND], nil)
    env.tick(1)
    assertEq(env.sky.objects[HELI_SOUND], nil)
    local writes = {}
    _G.createObject = function(class)
      local obj = base(class)
      function obj:setVolumePitchCT(v)
        self.volume = v
        writes[#writes + 1] = v
      end
      return obj
    end
    env.M.ui({ action = "setting", key = "sound", value = true })
    env.tick(0.1)
    local again = env.sky.objects[HELI_SOUND]
    assertEq(again ~= nil and again ~= snd, true)
    assertEq(again:getField("volume"), "0")
    env.tick(0.4)
    assertNear(again.volume, 0.5, 0.11)
    env.tick(0.6)
    assertNear(again.volume, 1, 1e-9)
    local prev = 0
    for _, v in ipairs(writes) do
      assertEq(v - prev <= 0.1 + 0.02 + 1e-9, true, prev .. " -> " .. v)
      prev = v
    end
  end)
  _G.createObject = base
  if not ok then error(err, 0) end
end)

test("on a cop's game the sound fades out 2 s after the runner's car goes missing and back in when it returns", function()
  local env = nightTracking("cop")
  env.tick(1)
  local snd = env.sky.objects[HELI_SOUND]
  assertNear(snd.volume, 1, 1e-9)
  local car = env.objects[300]
  env.objects[300] = nil
  env.tick(1.9)
  assertEq(env.sky.objects[HELI_SOUND], snd)
  assertNear(snd.volume, 1, 1e-9)
  env.tick(1.4)
  assertEq(env.sky.objects[HELI_SOUND], nil)
  env.objects[300] = car
  env.tick(0.5)
  local again = env.sky.objects[HELI_SOUND]
  assertEq(again ~= nil, true)
  assertNear(again.volume, 0.5, 0.11)
end)

test("a leftover emitter is deleted while no round runs", function()
  local env = bootClient()
  env.tick(0.5)
  local planted = createObject("SFXEmitter")
  planted:registerObject(HELI_SOUND)
  assertEq(env.sky.objects[HELI_SOUND], planted)
  env.tick(1.2)
  assertEq(env.sky.objects[HELI_SOUND], nil)
end)

local HELI_VAN = "cnr_heli_van"

local function pigeon()
  return { ["/vehicles/pigeon/pigeon.dae"] = '<COLLADA>\n<material id="pigeon-material" name="pigeon"></material>\n' ..
    '<node id="pigeon_bed" name="pigeon_bed"></node>\n<node id="pigeon_box" name="pigeon_box"></node>\n</COLLADA>\n' }
end

local function copies(env)
  local n = 0
  for path in pairs(env.files) do
    if path:find("^/temp/cnr/pigeon_heli_%d+%.dae$") then n = n + 1 end
  end
  return n
end

local function dist3(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

test("the copy is made when the round's helicopter is set up, before it flies", function()
  local env = bootClient({ gameFiles = pigeon() })
  local d = copy(SETUP)
  d.heli = { phase = "arriving", seconds = 60 }
  env.fire("cnr_roundSetup", d)
  assertEq(copies(env), 1)
  assertEq(#env.materials, 3)
  assertEq(env.sky.objects[HELI_VAN], nil)
  env.tick(1)
  assertEq(env.sky.objects[HELI_VAN], nil)
  local off = bootClient({ gameFiles = pigeon(), files = { ["settings/cnr_settings.json"] = { model = false } } })
  off.fire("cnr_roundSetup", d)
  assertEq(copies(off), 0)
  local none = bootClient({ gameFiles = pigeon() })
  none.fire("cnr_roundSetup", copy(SETUP))
  assertEq(copies(none), 0)
end)

test("turning Helicopter model on makes the copy at the click when the round has a helicopter", function()
  local off = { ["settings/cnr_settings.json"] = { model = false } }
  local lobby = bootClient({ gameFiles = pigeon(), files = off })
  lobby.M.ui({ action = "setting", key = "model", value = true })
  assertEq(copies(lobby), 0)
  local env = bootClient({ gameFiles = pigeon(), files = off })
  local d = copy(SETUP)
  d.heli = { phase = "arriving", seconds = 60 }
  env.fire("cnr_roundSetup", d)
  assertEq(copies(env), 0)
  env.M.ui({ action = "setting", key = "model", value = false })
  assertEq(copies(env), 0)
  env.M.ui({ action = "setting", key = "model", value = true })
  assertEq(copies(env), 1)
  local write, writes = _G.writeFile, 0
  _G.writeFile = function(...) writes = writes + 1; return write(...) end
  local ok, err = pcall(env.M.ui, { action = "setting", key = "model", value = true })
  _G.writeFile = write
  if not ok then error(err, 0) end
  assertEq(writes, 0, "second model-on click rewrote the copy")
  assertEq(#env.materials, 3, "second model-on click repeated preparation")
  assertEq(env.sky.objects[HELI_VAN], nil)
end)

test("the Pigeon van flies with the helicopter by day and night and is gone after the round", function()
  for _, role in ipairs({ "cop", "runner" }) do
    local env = nightTracking(role, nil, { gameFiles = pigeon() })
    local van, light = env.sky.objects[HELI_VAN], env.sky.objects[HELI_LIGHT]
    assertEq(van ~= nil, true, role)
    assertEq(env.files[van.fields.shapeName] ~= nil, true, role)
    assertEq(van.fields.shapeName:find("^/temp/cnr/pigeon_heli_%d+%.dae$") ~= nil, true, role)
    assertEq(van.scale.x, 3, role)
    assertEq(dist3(van.pos, light.pos) < 0.5, true, role)
    local moves = van.moves
    env.tick(1)
    assertEq(van.moves, moves + 10, role)
    assertEq(dist3(van.pos, light.pos) < 0.5, true, role)
    assertEq(env.sky.objects[HELI_VAN], van, role)
  end
  local day = bootClient({ gameFiles = pigeon() })
  local d = copy(SETUP)
  d.phase, d.role, d.runnerId = "running", "runner", 1
  d.sky = { time = "noon", windDir = 0, windSeed = 1 }
  d.heli = { phase = "tracking", seconds = 100 }
  day.fire("cnr_roundSetup", d)
  day.tick(1)
  assertEq(day.sky.objects[HELI_LIGHT], nil)
  assertEq(day.sky.objects[HELI_VAN] ~= nil, true)
  day.fire("cnr_heli", { phase = "refuelling", seconds = 90 })
  day.tick(7)
  assertEq(day.sky.objects[HELI_VAN] ~= nil, true)
  day.tick(1.5)
  assertEq(day.sky.objects[HELI_VAN], nil)
  local exits = {
    function(env) env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 }) end,
    function(env) env.fire("cnr_roundEnd", { reason = "cancelled", runnerId = 2 }) end,
    function(env) env.M.onBeamMPServerLeave() end,
    function(env) env.M.onClientEndMission() end,
    function(env) env.M.onExtensionUnloaded() end,
  }
  for i, exit in ipairs(exits) do
    for _, role in ipairs({ "cop", "runner" }) do
      local env = nightTracking(role, nil, { gameFiles = pigeon() })
      assertEq(env.sky.objects[HELI_VAN] ~= nil, true, i .. " " .. role)
      exit(env)
      assertEq(env.sky.objects[HELI_VAN], nil, i .. " " .. role)
      if i < 5 then
        env.tick(2)
        assertEq(env.sky.objects[HELI_VAN], nil, i .. " " .. role)
      end
    end
  end
end)

test("grounding the helicopter keeps the van on its departing flight for eight seconds", function()
  local env = nightTracking("runner", 7, { gameFiles = pigeon() })
  local van = env.sky.objects[HELI_VAN]
  local start = van.pos
  env.fire("cnr_heli", { phase = "grounded", reason = "storm" })
  env.tick(7.9)
  assertEq(env.sky.objects[HELI_VAN], van)
  assertEq(dist3(van.pos, env.veh.pos) > dist3(start, env.veh.pos), true)
  assertEq(dist3(van.pos, env.sky.objects[HELI_LIGHT].pos) < 0.5, true)
  env.tick(0.3)
  assertEq(env.sky.objects[HELI_VAN], nil)
end)

test("a flight error drops the van until a new helicopter status", function()
  local env = nightTracking("runner", nil, { gameFiles = pigeon() })
  local first = env.sky.objects[HELI_VAN]
  assertEq(first ~= nil, true)
  local flight = require("copsAndRobbers/heliFlight")
  local step = flight.step
  flight.step = function() error("injected flight error") end
  local ok, err = pcall(env.tick, 0.1)
  flight.step = step
  if not ok then error(err, 0) end
  assertEq(env.sky.objects[HELI_VAN], nil)
  env.tick(1)
  assertEq(env.sky.objects[HELI_VAN], nil)
  env.fire("cnr_heli", { phase = "tracking", seconds = 80 })
  env.tick(0.1)
  local again = env.sky.objects[HELI_VAN]
  assertEq(again ~= nil and again ~= first, true)
end)

test("a second round flies a new van using the first round's prepared copy", function()
  local env = nightTracking("runner", nil, { gameFiles = pigeon() })
  local first = env.sky.objects[HELI_VAN]
  local path = first.fields.shapeName
  env.fire("cnr_roundEnd", { reason = "cancelled", runnerId = 1 })
  assertEq(env.sky.objects[HELI_VAN], nil)
  env.files["/vehicles/pigeon/pigeon.dae"] = nil -- Rebuilding the copy would now fail.
  local d = copy(SETUP)
  d.phase, d.role, d.runnerId = "running", "runner", 1
  d.heli = { phase = "tracking", seconds = 100 }
  env.fire("cnr_roundSetup", d)
  env.tick(1)
  local again = env.sky.objects[HELI_VAN]
  assertEq(again ~= nil and again ~= first, true)
  assertEq(again.fields.shapeName, path)
  assertEq(env.files[path] ~= nil, true)
  assertEq(again.moves > 1, true)
end)

test("night flight lights and beam share one fresh camera position on each moving frame", function()
  local camera, oldColor, draw = core_camera, color, package.loaded["utils/debugDraw"]
  local maxRadius, triangles, reads = 0, 0, 0
  _G.color = function(r, g, b, a) return r + g + b + a end
  package.loaded["utils/debugDraw"] = {
    Sphere = function(_, _, _, radius) maxRadius = math.max(maxRadius, radius) end,
    drawTriSolid = function() triangles = triangles + 1 end,
  }
  local ok, err = pcall(function()
    local env = nightTracking("runner", 3, { gameFiles = pigeon() })
    local light = env.sky.objects[HELI_LIGHT]
    local pos = vec3(light.pos.x, light.pos.y, light.pos.z)
    _G.core_camera = { getPosition = function() reads = reads + 1; return pos end }
    maxRadius = 0
    env.tick(0.05, 0.05)
    assertEq(reads, 1)
    assertNear(maxRadius, 0.25, 0.02)
    pos = vec3(pos.x + 1000, pos.y, pos.z)
    maxRadius, triangles = 0, 0
    env.tick(0.05, 0.05)
    assertEq(reads, 2)
    assertNear(maxRadius, 1.2, 1e-9)
    assertEq(triangles > 0, true)
  end)
  _G.core_camera, _G.color, package.loaded["utils/debugDraw"] = camera, oldColor, draw
  if not ok then error(err, 0) end
end)

test("Helicopter model off removes the van and its lights at once, on brings them back", function()
  local saved = { color = _G.color, draw = package.loaded["utils/debugDraw"] }
  local spheres = 0
  _G.color = function(r, g, b, a) return r + g + b + a end
  package.loaded["utils/debugDraw"] = { Sphere = function() spheres = spheres + 1 end, drawTriSolid = function() end }
  local ok, err = pcall(function()
    local env = nightTracking("runner", nil, { gameFiles = pigeon() })
    env.M.ui({ action = "setting", key = "beam", value = false })
    env.tick(1)
    assertEq(spheres > 0, true)
    local van = env.sky.objects[HELI_VAN]
    env.M.ui({ action = "setting", key = "model", value = false })
    assertEq(env.written["settings/cnr_settings.json"].model, false)
    assertEq(env.hud().settings.model, false)
    env.tick(0.1)
    assertEq(env.sky.objects[HELI_VAN], nil)
    assertEq(van.name == nil or env.sky.objects[van.name] ~= van, true)
    spheres = 0
    env.tick(2)
    assertEq(spheres, 0)
    assertEq(env.sky.objects[HELI_VAN], nil)
    assertEq(env.sky.objects[HELI_LIGHT] ~= nil, true)
    assertEq(env.sky.objects[HELI_SOUND] ~= nil, true)
    env.M.ui({ action = "setting", key = "model", value = true })
    env.tick(0.1)
    local again = env.sky.objects[HELI_VAN]
    assertEq(again ~= nil and again ~= van, true)
    assertEq(spheres > 0, true)
  end)
  _G.color, package.loaded["utils/debugDraw"] = saved.color, saved.draw
  if not ok then error(err, 0) end
end)

test("without a Pigeon there is no van, one log line, and the light and sound still work", function()
  local logs = {}
  local ok, err = pcall(function()
    local env = bootClient()
    _G.log = function(level, tag, msg) logs[#logs + 1] = { level = level, tag = tag, msg = msg } end
    for round = 1, 2 do
      local d = copy(SETUP)
      d.phase, d.role, d.runnerId = "running", "runner", 1
      d.sky = NIGHT
      d.heli = { phase = "tracking", seconds = 100 }
      env.fire("cnr_roundSetup", d)
      env.tick(2)
      assertEq(env.sky.objects[HELI_VAN], nil, tostring(round))
      assertEq(env.sky.objects[HELI_LIGHT] ~= nil, true, tostring(round))
      assertEq(env.sky.objects[HELI_SOUND] ~= nil, true, tostring(round))
      env.fire("cnr_roundEnd", { reason = "cancelled", runnerId = 1 })
      env.tick(1)
    end
  end)
  _G.log = function() end
  if not ok then error(err, 0) end
  local lines = 0
  for _, l in ipairs(logs) do
    if l.msg:find("helicopter model", 1, true) then lines = lines + 1 end
  end
  assertEq(lines, 1)
end)

local function inLockGroup(env, action)
  for _, name in ipairs(env.actionGroups.cnr_locked or {}) do
    if name == action then return true end
  end
  return false
end

test("free cam stays locked in a real round", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", copy(SETUP))
  assertEq(env.actionFilter.cnr_locked, true)
  assertEq(inLockGroup(env, "toggleCamera"), true)
  assertEq(inLockGroup(env, "dropCameraAtPlayer"), true)
  assertEq(inLockGroup(env, "dropPlayerAtCamera"), true)
end)

test("free cam is open in practice, while moving the car to the camera stays locked", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.practice = true
  env.fire("cnr_roundSetup", d)
  assertEq(env.actionFilter.cnr_locked, true)
  assertEq(inLockGroup(env, "toggleCamera"), false)
  assertEq(inLockGroup(env, "dropCameraAtPlayer"), false)
  assertEq(inLockGroup(env, "dropPlayerAtCamera"), true)
  assertEq(inLockGroup(env, "switch_next_vehicle"), true)
end)

local function withCommands(stub, fn)
  local saved = _G.commands
  _G.commands = stub
  local ok, err = pcall(fn)
  _G.commands = saved
  if not ok then error(err, 0) end
end

test("a practice round followed by a real one locks free cam again", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.practice = true
  env.fire("cnr_roundSetup", d)
  assertEq(inLockGroup(env, "toggleCamera"), false)
  env.fire("cnr_roundSetup", copy(SETUP))
  assertEq(inLockGroup(env, "toggleCamera"), true)
end)

test("a real round leaves free cam, a practice round does not", function()
  local calls = 0
  withCommands({ isFreeCamera = function() return true end, setGameCamera = function() calls = calls + 1 end }, function()
    local env = bootClient()
    local d = copy(SETUP)
    d.practice = true
    env.fire("cnr_roundSetup", d)
    assertEq(calls, 0)
    env.fire("cnr_roundSetup", copy(SETUP))
    assertEq(calls, 1)
  end)
  calls = 0
  withCommands({ isFreeCamera = function() return false end, setGameCamera = function() calls = calls + 1 end }, function()
    local env = bootClient()
    env.fire("cnr_roundSetup", copy(SETUP))
    assertEq(calls, 0)
  end)
end)

local AI_RUNNER = -10

local function practiceAsCop(env)
  local d = copy(SETUP)
  d.runnerId, d.inPlace = AI_RUNNER, true
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = AI_RUNNER, ai = {
    { id = AI_RUNNER, role = "runner", index = 1, name = "AI runner" },
    { id = AI_RUNNER - 1, role = "cop", index = 2, name = "AI cop" },
  } })
  env.tick(1)
  local aiRunner = env.spawned[1].veh
  aiRunner.pos = vec3(500, 500, 0)
  return aiRunner
end

test("practice as a cop: the AI runner's game id is the one skipped on the minimap, no name tag is touched", function()
  local saved = { iter = _G.activeVehiclesIterator, minimap = _G.ui_apps_minimap_vehicles }
  local ok, err = pcall(function()
    local env = bootClient()
    local aiRunner = practiceAsCop(env)
    local ids = { 100, aiRunner:getID(), env.spawned[2].veh:getID() }
    local seen
    _G.activeVehiclesIterator = function()
      local i = 0
      return function()
        i = i + 1
        if ids[i] then return ids[i], {} end
      end
    end
    _G.ui_apps_minimap_vehicles = { drawOtherVehicles = function()
      seen = {}
      for id in activeVehiclesIterator({}) do seen[#seen + 1] = id end
    end }
    env.mpVehicles["1-0"] = { gameVehicleID = 100, isSpawned = true }
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    env.fire("cnr_runnerShown", { shown = false })
    env.tick(1.2)
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(table.concat(seen, ","), ids[1] .. "," .. ids[3])
    assertEq(env.mpVehicles["1-0"].hideNametag, nil)
    env.fire("cnr_runnerShown", { shown = true })
    env.tick(0.2)
    ui_apps_minimap_vehicles.drawOtherVehicles()
    assertEq(table.concat(seen, ","), table.concat(ids, ","))
    env.M.onExtensionUnloaded()
  end)
  _G.activeVehiclesIterator, _G.ui_apps_minimap_vehicles = saved.iter, saved.minimap
  if not ok then error(err, 0) end
end)

test("the runner's game reports cover from the helicopter's view", function()
  local saved = _G.castRayStatic
  local slanted
  local function lastCover(blocked)
    local env = nightTracking("runner")
    slanted = 0
    _G.castRayStatic = function(origin, dir, len)
      if dir.z == 1 then return len + 100 end
      slanted = slanted + 1
      if blocked then return 1 end
      return len + 100
    end
    for _ = 1, 8 do env.tick(0.3) end
    return env.lastSent("cnr_cover")
  end
  local ok, err = pcall(function()
    assertEq(lastCover(true).covered, true)
    assertEq(slanted > 0, true)
    assertEq(lastCover(false).covered, false)
    assertEq(slanted > 0, true)
  end)
  _G.castRayStatic = saved
  if not ok then error(err, 0) end
end)

test("an error in the cover check is logged once and the game keeps running", function()
  local savedCast, savedLog = _G.castRayStatic, _G.log
  local env = nightTracking("runner")
  local lines = {}
  _G.log = function(level, tag, msg)
    if tostring(msg):find("cover check failed", 1, true) then lines[#lines + 1] = msg end
  end
  _G.castRayStatic = function() error("ray failed") end
  local sent = env.lastSent("cnr_cover")
  local ok, err = pcall(function()
    for _ = 1, 8 do env.tick(0.3) end
    assertEq(#lines, 1)
    assertEq(env.lastSent("cnr_cover"), sent)
  end)
  _G.castRayStatic, _G.log = savedCast, savedLog
  if not ok then error(err, 0) end
end)

test("practice as a cop: the practising cop's game reports cover for the AI runner", function()
  local saved = _G.castRayStatic
  local ok, err = pcall(function()
    local env = bootClient()
    practiceAsCop(env)
    env.tick(1)
    assertEq(env.lastSent("cnr_cover"), nil)
    local fromAbove = 0
    _G.castRayStatic = function(origin, dir, len)
      if dir.z >= 0 or dir.z == -1 then return len + 100 end
      if origin.z > 40 then fromAbove = fromAbove + 1 end
      return 1
    end
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    env.fire("cnr_heli", { phase = "searching", seconds = 100, seed = 7 })
    env.tick(1)
    assertEq(env.lastSent("cnr_cover").covered, true)
    assertEq(fromAbove > 0, true)
    _G.castRayStatic = function(origin, dir, len) return len + 100 end
    env.tick(1)
    assertEq(env.lastSent("cnr_cover").covered, false)
  end)
  _G.castRayStatic = saved
  if not ok then error(err, 0) end
end)

test("daytime rotor occlusion samples the moving camera only when a ray is due", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.phase, d.role, d.runnerId = "running", "runner", 1
  d.sky = { time = "noon", windDir = 0, windSeed = 1 }
  d.heli = { phase = "tracking", seconds = 100 }
  env.fire("cnr_roundSetup", d)
  local camera, cast = core_camera, castRayStatic
  local x, reads, origins = 500, 0, {}
  _G.core_camera = { getPosition = function() reads = reads + 1; return vec3(x, 0, 10) end }
  _G.castRayStatic = function(p, dir, len)
    if p.x == x then origins[#origins + 1] = p.x end
    return len + 100
  end
  local ok, err = pcall(function()
    for i = 1, 20 do
      x = 500 + i
      env.tick(0.05, 0.05)
    end
    assertEq(#origins >= 3 and #origins <= 4, true, tostring(#origins))
    assertEq(reads, #origins)
    env.M.ui({ action = "setting", key = "sound", value = false })
    local n = reads
    env.tick(1)
    assertEq(reads, n)
  end)
  _G.core_camera, _G.castRayStatic = camera, cast
  if not ok then error(err, 0) end
end)

test("the game asks whether it is night only while the helicopter tracks or searches, or a light is up", function()
  for _, phase in ipairs({ "tracking", "searching" }) do
    local env = bootClient()
    local d = copy(SETUP)
    d.phase, d.sky, d.heli = "running", NIGHT, { phase = "arriving", seconds = 60 }
    env.fire("cnr_roundSetup", d)
    env.tick(1)
    local asked = 0
    local getLightState = core_environment.getLightState
    core_environment.getLightState = function() asked = asked + 1; return getLightState() end
    env.tick(3)
    assertEq(asked < 10, true, phase .. " " .. asked)
    local idle = asked
    env.fire("cnr_heli", { phase = phase, seconds = 100 })
    env.tick(3)
    assertEq(asked - idle >= 30, true, phase .. " " .. (asked - idle))
  end
end)

local function hiddenRunnerTag()
  local env = bootClient()
  startCop(env)
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_runnerShown", { shown = false })
  env.tick(1.2)
  assertEq(env.mpVehicles["2-0"].hideNametag, true)
  return env
end

test("a map change shows the runner's name tag again", function()
  local env = hiddenRunnerTag()
  env.M.onClientEndMission()
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
end)

test("unloading the mod shows the runner's name tag again", function()
  local env = hiddenRunnerTag()
  env.M.onExtensionUnloaded()
  assertEq(env.mpVehicles["2-0"].hideNametag, nil)
end)

local function runnerWithCops(env)
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.mpVehicles["1-0"] = { gameVehicleID = 100, isSpawned = true }
  env.mpVehicles["3-0"] = { gameVehicleID = 300, isSpawned = true }
  env.mpVehicles["4-0"] = { gameVehicleID = 400, isSpawned = true }
  env.mpVehicles["1-9"] = { gameVehicleID = 109, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "1-0", "3-0", "4-0" } })
  env.tick(1.2)
end

local function withMinimap(ids, fn)
  local saved = { iter = _G.activeVehiclesIterator, minimap = _G.ui_apps_minimap_vehicles }
  local seen
  _G.activeVehiclesIterator = function()
    local i = 0
    return function()
      i = i + 1
      if ids[i] then return ids[i], {} end
    end
  end
  _G.ui_apps_minimap_vehicles = { drawOtherVehicles = function()
    seen = {}
    for id in activeVehiclesIterator({}) do seen[#seen + 1] = id end
  end }
  local ok, err = pcall(fn, function()
    ui_apps_minimap_vehicles.drawOtherVehicles()
    return table.concat(seen, ",")
  end)
  _G.activeVehiclesIterator, _G.ui_apps_minimap_vehicles = saved.iter, saved.minimap
  if not ok then error(err, 0) end
end

test("a runner never sees the cops' name tags or minimap markers, from setup to the end", function()
  withMinimap({ 100, 109, 300, 400 }, function(draw)
    local env = bootClient()
    runnerWithCops(env)
    assertEq(env.mpVehicles["3-0"].hideNametag, true)
    assertEq(env.mpVehicles["4-0"].hideNametag, true)
    assertEq(env.mpVehicles["1-0"].hideNametag, nil)
    assertEq(draw(), "100,109")
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 1 })
    assertEq(env.mpVehicles["3-0"].hideNametag, nil)
    assertEq(env.mpVehicles["4-0"].hideNametag, nil)
    assertEq(draw(), "100,109,300,400")
    env.M.onExtensionUnloaded()
  end)
end)

test("a cop hides and shows the runner as sightings change", function()
  withMinimap({ 100, 300 }, function(draw)
    local env = bootClient()
    local d = copy(SETUP)
    env.fire("cnr_roundSetup", d)
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    env.fire("cnr_runnerShown", { shown = false })
    env.addObject(300, vec3(0, 0, 0))
    env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
    env.fire("cnr_roundCars", { keys = { "1-0", "2-0" } })
    env.tick(1.2)
    assertEq(env.mpVehicles["2-0"].hideNametag, true)
    assertEq(draw(), "100")
    env.fire("cnr_runnerShown", { shown = true })
    env.tick(0.2)
    assertEq(env.mpVehicles["2-0"].hideNametag, nil)
    assertEq(draw(), "100,300")
    env.M.onExtensionUnloaded()
  end)
end)

test("leaving the server shows the cops to a runner again", function()
  local env = bootClient()
  runnerWithCops(env)
  assertEq(env.mpVehicles["3-0"].hideNametag, true)
  env.M.onBeamMPServerLeave()
  assertEq(env.mpVehicles["3-0"].hideNametag, nil)
  assertEq(env.mpVehicles["4-0"].hideNametag, nil)
end)

test("a cop joining during the chase is hidden when its key arrives, even if the vehicle arrives later", function()
  for _, late in ipairs({ false, true }) do
    withMinimap({ 100, 300, 400, 500 }, function(draw)
      local env = bootClient()
      runnerWithCops(env)
      env.fire("cnr_release", {})
      local cop = { gameVehicleID = 500, isSpawned = true }
      if not late then env.mpVehicles["5-0"] = cop end
      assertEq(draw(), "100,500")
      env.fire("cnr_roundCars", { keys = { "1-0", "3-0", "4-0", "5-0" } })
      env.tick(0.1)
      if late then
        assertEq(draw(), "100,500")
        env.mpVehicles["5-0"] = cop
        env.tick(1)
      end
      assertEq(cop.hideNametag, true)
      assertEq(draw(), "100")
      env.M.onExtensionUnloaded()
    end)
  end
end)

test("the runner's cop sets are rebuilt at most once a second, not every frame", function()
  local env = bootClient()
  runnerWithCops(env)
  local traffic = package.loaded["copsAndRobbers/traffic"]
  local real, calls = traffic.roundCarOwners, 0
  traffic.roundCarOwners = function() calls = calls + 1 return real() end
  env.tick(2)
  traffic.roundCarOwners = real
  assertEq(calls >= 1 and calls <= 2, true, "rebuilds in 20 frames: " .. calls)
end)

test("practice as a runner: the AI cops are skipped on the minimap", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.role, d.runnerId, d.inPlace = "runner", 1, true
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = {
    { id = -10, role = "cop", index = 1, name = "AI cop 1" },
    { id = -11, role = "cop", index = 2, name = "AI cop 2" },
  } })
  env.tick(1)
  local c1, c2 = env.spawned[1].veh:getID(), env.spawned[2].veh:getID()
  withMinimap({ 100, c1, c2 }, function(draw)
    env.tick(1.2)
    assertEq(draw(), "100")
    env.M.onExtensionUnloaded()
  end)
end)

test("practice as a runner: AI cops spawned mid-throttle are hidden on the next frame, not up to 1 s later", function()
  local env = bootClient()
  local d = copy(SETUP)
  d.role, d.runnerId, d.inPlace = "runner", 1, true
  withMinimap({ 100, 201, 202 }, function(draw)
    env.fire("cnr_roundSetup", d)
    env.tick(0.6)
    assertEq(draw(), "100,201,202")
    env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = {
      { id = -10, role = "cop", index = 1, name = "AI cop 1" },
      { id = -11, role = "cop", index = 2, name = "AI cop 2" },
    } })
    assertEq(env.spawned[1].veh:getID(), 201); assertEq(env.spawned[2].veh:getID(), 202)
    env.tick(0.1)
    assertEq(draw(), "100")
    env.M.onExtensionUnloaded()
  end)
end)

local function spyCopSpots()
  local roads = package.loaded["copsAndRobbers/roads"]
  local find, calls = roads.findCopSpot, {}
  roads.findCopSpot = function(center, minD, maxD, index, heading)
    calls[#calls + 1] = { center = center, heading = heading }
    return find(center, minD, maxD, index, heading)
  end
  return calls
end

test("a cop uses the runner's XYZ for placement and falls back to the cop's car", function()
  for _, available in ipairs({ true, false }) do
    local env = bootClient()
    local d = copy(SETUP)
    d.runnerPos = available and { x = 6, y = 8, z = 12 } or nil
    env.veh.pos = vec3(2, 4, 5)
    local calls = spyCopSpots()
    env.fire("cnr_roundSetup", d)
    env.tick(1)
    local center = calls[1].center
    assertEq(center.x, available and 6 or 2)
    assertEq(center.y, available and 8 or 4)
    assertEq(center.z, available and 12 or 5)
    assertEq(env.lastSent("cnr_myVehicle").vid, 100)
  end
end)

test("a cop's start spot is searched along the runner car's heading", function()
  local env = bootClient()
  local runnerCar = env.addObject(300, vec3(0, 0, 0))
  function runnerCar:getDirectionVector() return vec3(1, 0, 0) end
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.mpPlayers[2] = { activeVehicleID = "2-0" }
  local calls = spyCopSpots()
  startCop(env)
  assertEq(#calls, 1)
  assertEq(calls[1].heading.x, 1)
end)

test("a cop's start spot has no heading without the runner's car", function()
  local env = bootClient()
  local calls = spyCopSpots()
  startCop(env)
  assertEq(#calls, 1)
  assertEq(calls[1].heading, nil)
end)

test("practice AI cars start along the player's heading", function()
  local env = bootClient()
  function env.veh:getDirectionVector() return vec3(-1, 0, 0) end
  local calls = spyCopSpots()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", name = "AI cop 1", index = 1 } } })
  env.tick(1)
  assertEq(#calls, 1)
  assertEq(calls[1].heading.x, -1)
end)

local EXPLODE = "fire.explodeVehicle()"

local function queued(veh, cmd)
  for _, c in ipairs(veh.commands) do if c == cmd then return true end end
  return false
end

local function copWithRunnerCar(env)
  startCop(env)
  local runnerCar = env.addObject(300, vec3(0, 100, 0))
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_release", {})
  env.tick(0.2)
  return runnerCar
end

test("a caught runner's car explodes on a cop's game too", function()
  local env = bootClient()
  local runnerCar = copWithRunnerCar(env)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 75, catchers = { "Reinder" }, runnerId = 2, explode = true })
  assertEq(queued(runnerCar, EXPLODE), true)
  assertEq(queued(env.veh, EXPLODE), false)
end)

test("a cop's game without the runner's car at the explosion queues nothing and does not error", function()
  local env = bootClient()
  startCop(env)
  env.fire("cnr_roundCars", { keys = { "2-0" } })
  env.fire("cnr_release", {})
  env.tick(0.2)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 75, catchers = { "Reinder" }, runnerId = 2, explode = true })
  assertEq(queued(env.veh, EXPLODE), false)
end)

test("without explode a cop's game leaves the runner's car alone", function()
  local env = bootClient()
  local runnerCar = copWithRunnerCar(env)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 75, catchers = { "Reinder" }, runnerId = 2 })
  assertEq(queued(runnerCar, EXPLODE), false)
end)

test("the caught runner's own game explodes its own car", function()
  local env = bootClient()
  env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", config = "vehicles/pickup/base.pc", phase = "prep" })
  env.tick(1)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Reinder", survivedSeconds = 75, catchers = { "Bob" }, runnerId = 1, explode = true })
  assertEq(queued(env.veh, EXPLODE), true)
end)

test("a game not in the round explodes nothing", function()
  local env = bootClient()
  local runnerCar = env.addObject(300, vec3(0, 100, 0))
  env.mpVehicles["2-0"] = { gameVehicleID = 300, isSpawned = true }
  env.mpPlayers[2] = { activeVehicleID = "2-0" }
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 75, catchers = { "Ann" }, runnerId = 2, explode = true })
  assertEq(queued(runnerCar, EXPLODE), false)
  assertEq(queued(env.veh, EXPLODE), false)
end)

test("practice as a cop: the AI runner is removed at the round end, so nothing explodes", function()
  local env = bootClient()
  local aiRunner = practiceAsCop(env)
  env.fire("cnr_release", {})
  env.tick(0.2)
  env.fire("cnr_roundEnd", { reason = "caught", runnerName = "AI runner", survivedSeconds = 30, catchers = { "Reinder" }, runnerId = AI_RUNNER, explode = true })
  assertEq(queued(aiRunner, EXPLODE), false)
  assertEq(queued(env.veh, EXPLODE), false)
  assertEq(env.objects[aiRunner.id], nil)
end)

test("Sit out on the card goes to the server and the answer flips the button", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.M.ui({ action = "sitOut", on = true })
  assertEq(env.lastSent("cnr_sitOut").on, true)
  env.tick(0.2)
  assertEq(env.hud().lobby.sitOut, false)
  env.fire("cnr_sitOut", { on = true })
  env.tick(0.2)
  assertEq(env.hud().lobby.sitOut, true); assertEq(env.hud().lobby.status, "You're sitting out")
  local n = #env.sent
  env.M.ui({ action = "sitOut", on = "yes" })
  assertEq(#env.sent, n)
  env.M.ui({ action = "sitOut", on = false })
  assertEq(env.lastSent("cnr_sitOut").on, false)
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().lobby.sitOut, false)
end)

test("leaving the server forgets Sit out", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_sitOut", { on = true })
  env.M.onBeamMPServerLeave()
  env.fire("cnr_lobby", { online = 2 })
  env.M.ui({ action = "hello" })
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().lobby.sitOut, false)
end)

local SPECTATE = { runnerId = 2, runnerName = "Bob", phase = "prep" }

local function spectate(env, over)
  local d = copy(SPECTATE)
  for k, v in pairs(over or {}) do d[k] = v end
  env.fire("cnr_spectate", d)
end

local function withCamera(fn)
  local saved = _G.commands
  local cam = { free = false, games = 0 }
  _G.commands = {
    isFreeCamera = function() return cam.free end,
    setFreeCamera = function() cam.free = true end,
    setGameCamera = function() cam.free = false; cam.games = cam.games + 1 end,
  }
  local ok, err = pcall(fn, cam)
  _G.commands = saved
  if not ok then error(err, 0) end
end

local function roundCars(env)
  env.mpPlayers[2] = { name = "Bob" }
  env.mpPlayers[3] = { name = "Kim" }
  env.mpVehicles["2-0"] = { gameVehicleID = 201 }
  env.mpVehicles["3-0"] = { gameVehicleID = 202, ownerName = "Kim" }
  env.mpVehicles["2-5"] = { gameVehicleID = 250 }
  env.addObject(201, vec3(0, 0, 0)); env.addObject(202, vec3(50, 0, 0)); env.addObject(250, vec3(90, 0, 0))
  MPVehicleGE.getVehicleByGameID = function(id)
    if id == 100 then return {serverVehicleString = "1-0"} end
    for key, v in pairs(env.mpVehicles) do
      if v.gameVehicleID == id then return { serverVehicleString = key, ownerName = v.ownerName } end
    end
  end
  env.fire("cnr_roundCars", { keys = { "2-0", "3-0" } })
end

test("a sitting-out player's car is parked on spectate and comes back where it stood at the round end", function()
  withCamera(function(cam)
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.veh.pos = vec3(10, 20, 0)
    env.veh.model = "etk800"
    spectate(env)
    assertEq(env.objects[100], nil)
    assertEq(cam.free, true)
    env.tick(0.2)
    assertEq(env.hud().mode, "round"); assertEq(env.hud().spectate.name, "free camera")
    assertEq(#env.spawned, 0)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 30, runnerId = 2 })
    assertEq(#env.spawned, 1)
    local s = env.spawned[1]
    assertEq(s.model, "etk800"); assertEq(s.opt.pos.x, 10); assertEq(s.opt.pos.y, 20)
    assertEq(s.opt.config.parts.pickup_engine, "v8"); assertEq(s.opt.config.partsTree, nil); assertEq(s.opt.config.vars.gear1, 3.1)
    assertEq(s.opt.rot ~= nil, true); assertEq(s.opt.autoEnterVehicle ~= false, true)
    assertEq(cam.free, false)
  end)
end)

local function parkedTrailer(delayedSpawn, tag)
  tag = tag or "tow_hitch"
  local env = bootClient()
  env.veh.pos = vec3(14.6, 11, 5.2)
  function env.veh:getDirectionVector() return vec3(0.8, 0, 0.6) end
  function env.veh:getDirectionVectorUp() return vec3(-0.6, 0, 0.8) end
  local parked = env.addObject(90, vec3(13, 8.6, 2.2))
  parked.model = "cargotrailer"
  function parked:getDirectionVector() return vec3(0, 0.8, 0.6) end
  function parked:getDirectionVectorUp() return vec3(0, -0.6, 0.8) end
  env.addObject(150, vec3(8, -4, 0)).model = "cargotrailer"
  env.addObject(180, vec3(0, 4, 0))
  env.ownCars = { [90] = true, [150] = true }
  core_vehicles.attachedCouplers = { {90, 100, 11, 22}, {100, 180, 22, 11}, {100, 100, 22, 30} }
  core_vehicles.vehsCouplerTags = { [100] = { [22] = tag } }
  local ball, socket = vec3(0, 2, 0), vec3(0, -3, 0)
  core_vehicles.vehsCouplerOffset = { [90] = { [11] = socket }, [100] = { [22] = ball } }
  core_vehicles.couplerTagsOptions = { tow_hitch = "autoCouple", fifthwheel_v2 = true }
  local remove = env.veh.delete
  function env.veh:delete()
    core_vehicles.attachedCouplers, core_vehicles.vehsCouplerOffset = {}, {}
    remove(self)
  end
  core_vehicles.vehsCouplerCache = {}
  local placements = {}
  local spawnCar = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function(model, options)
    local car = spawnCar(model, options)
    local cache = {}
    if not delayedSpawn then core_vehicles.vehsCouplerCache[car.id] = cache end
    if #env.spawned == 1 then
      cache[22] = { cid = 22, couplerTag = tag }
      function car:getNodePosition(node) assertEq(node, 22); return vec3(-1.6, 0, -1.2) end
    elseif #env.spawned == 2 then
      cache[11] = { cid = 11, tag = tag }
      car.pos = car.pos + vec3(4, -5, 1)
      function car:getNodePosition(node) assertEq(node, 11); return vec3(0, 2.4, 1.8) end
    end
    function car:setClusterPosRelRot(cluster, x, y, z, rx, ry, rz, rw)
      assertEq(cluster, -1)
      assertEq(rx, 0); assertEq(ry, 0); assertEq(rz, 0); assertEq(rw, 1)
      self.pos = vec3(x, y, z)
      placements[#placements + 1] = self.id
    end
    return car
  end
  spectate(env)
  env.fire("cnr_roundEnd", { reason = "cancelled" })
  local warnings = {}
  _G.log = function(level, tag, message)
    if level == "W" and tag == "cnr_spectate" then warnings[#warnings + 1] = message end
  end
  return env, placements, warnings
end

test("sitting out restores the saved hitch once both new vehicles are owned", function()
  local env, placements = parkedTrailer()
  assertEq(#env.spawned, 3)
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function(id) return id == tow end
  env.tick(1)
  assertEq(#placements, 0)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 1); assertEq(placements[1], trailer)
  assertEq(env.objects[180] ~= nil, true)
end)

test("only the hitched vehicles bypass automatic ground and clearance placement", function()
  local env = parkedTrailer()
  assertEq(env.spawned[1].opt.safeSpawn, false)
  assertEq(env.spawned[2].opt.safeSpawn, false)
  assertEq(env.spawned[3].opt.safeSpawn ~= false, true)
end)

test("restoring an angled rig preserves each saved pose and closes the live hitch gap", function()
  for _, tag in ipairs({"tow_hitch", "fifthwheel_v2"}) do
    local env, placements = parkedTrailer(false, tag)
    local tow, trailer = env.spawned[1], env.spawned[2]
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    assertNear(tow.opt.rot.dir:distance(vec3(0.8, 0, 0.6)), 0, 1e-6)
    assertNear(tow.opt.rot.up:distance(vec3(-0.6, 0, 0.8)), 0, 1e-6)
    assertNear(trailer.opt.rot.dir:distance(vec3(0, 0.8, 0.6)), 0, 1e-6)
    assertNear(trailer.opt.rot.up:distance(vec3(0, -0.6, 0.8)), 0, 1e-6)
    assertNear(tow.veh.pos:distance(vec3(14.6, 11, 5.2)), 0, 1e-6)
    assertNear(trailer.veh.pos:distance(vec3(13, 8.6, 2.2)), 0, 1e-6)
    assertEq(#placements, 1); assertEq(placements[1], trailer.veh.id)
    assertNear(env.spawned[3].veh.pos:distance(vec3(8, -4, 0)), 0, 1e-6)
  end
end)

test("a restored trailer already within hitch lock distance stays in its footprint", function()
  local env, placements = parkedTrailer()
  local trailer = env.spawned[2].veh
  trailer.pos = vec3(13.001, 8.6, 2.2)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
  assertEq(trailer.pos.x, 13.001)
  assert(table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
end)

test("a restored config without the saved coupler cancels the request before placement", function()
  for _, i in ipairs({1, 2}) do
    local env, placements, warnings = parkedTrailer()
    local car = env.spawned[i].veh
    core_vehicles.vehsCouplerCache[car.id][i == 1 and 22 or 11] = nil
    MPVehicleGE.isOwn = function() return true end
    env.tick(12, 1)
    assertEq(#placements, 0); assertEq(#warnings, 1)
    assert(warnings[1]:find("coupler node", 1, true))
    assert(not table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
  end
end)

test("a different socket at the restored trailer's saved CID leaves the rig in place", function()
  local env, placements, warnings = parkedTrailer()
  local socket = core_vehicles.vehsCouplerCache[env.spawned[2].veh.id][11]
  socket.tag = "door_latch"
  MPVehicleGE.isOwn = function() return true end
  env.tick(12, 1)
  assertEq(#placements, 0)
  assertEq(#warnings, 1)
  assert(not table.concat(env.spawned[1].veh.commands):find("attachExternalCoupler", 1, true))
end)

test("a trailer which latched during spawn is left in place", function()
  local env, placements = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  core_vehicles.attachedCouplers = { {tow, trailer, 22, 11} }
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
end)

test("a delayed latch confirms the exact saved nodes without moving the trailer again", function()
  local env, placements, warnings = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function() return true end
  env.tick(2)
  assertEq(#placements, 1)
  core_vehicles.attachedCouplers = { {trailer, tow, 11, 22} }
  env.tick(11)
  assertEq(#placements, 1); assertEq(#warnings, 0)
end)

test("a missing latch or one on different nodes times out once", function()
  for _, wrongNodes in ipairs({false, true}) do
    local env, placements, warnings = parkedTrailer()
    local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    if wrongNodes then core_vehicles.attachedCouplers = { {tow, trailer, 22, 33} } end
    env.tick(20, 1)
    assertEq(#placements, 1); assertEq(#warnings, 1)
    assert(warnings[1]:find("timed out", 1, true))
  end
end)

test("restoring leaves an occupied hitch where it is", function()
  local env, placements, warnings = parkedTrailer()
  local tow, trailer = env.spawned[1].veh.id, env.spawned[2].veh.id
  MPVehicleGE.isOwn = function() return true end
  core_vehicles.attachedCouplers = { {trailer, tow, 33, 22} }
  env.tick(12, 1)
  assertEq(#placements, 0); assertEq(#warnings, 1)
end)

test("an expired hitch request never moves the trailer", function()
  local env, placements, warnings = parkedTrailer()
  env.tick(2)
  MPVehicleGE.isOwn = function() return true end
  env.M.onUpdate(12, 12)
  env.tick(1)
  assertEq(#placements, 0); assertEq(#warnings, 1)
end)

test("a trailer placement error ends the request without interrupting the update", function()
  local env, _, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local calls = 0
  env.spawned[2].veh.setClusterPosRelRot = function() calls = calls + 1; error("placement failed") end
  env.tick(12, 1)
  assertEq(calls, 1); assertEq(#warnings, 1)
  assert(warnings[1]:find("placement failed", 1, true))
end)

test("a pending hitch is forgotten on leave or when a restored vehicle disappears", function()
  for _, leave in ipairs({true, false}) do
    local env, placements = parkedTrailer()
    if leave then env.M.onBeamMPServerLeave() else env.spawned[2].veh:delete() end
    MPVehicleGE.isOwn = function() return true end
    env.tick(1)
    assertEq(#placements, 0)
  end
end)

test("replacing either end in place cancels the pending hitch before the reused ID can be used", function()
  for _, index in ipairs({1, 2}) do
    for _, placed in ipairs({false, true}) do
      local env, placements, warnings = parkedTrailer()
      MPVehicleGE.isOwn = function() return true end
      if placed then env.tick(0.3) end
      local id = env.spawned[index].veh.id
      env.M.onBeforeVehicleReplaced(id)
      env.addObject(id, vec3(10, 20, 0)).model = "etk800"
      env.tick(12, 1)
      assertEq(#placements, placed and 1 or 0)
      local tow = env.objects[env.spawned[1].veh.id]
      for _, cmd in ipairs(tow.commands) do assert(not cmd:find("attachExternalCoupler", 1, true)) end
      assertEq(#warnings, 0)
    end
  end
end)

test("destroying a trailer cancels retries even if its ID returns before the next update", function()
  local env, placements, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local tow, trailer = env.spawned[1].veh, env.spawned[2].veh
  local attempts = 0
  function tow:queueLuaCommand(cmd)
    if cmd:find("attachExternalCoupler", 1, true) then attempts = attempts + 1 end
  end
  env.tick(1)
  assertEq(attempts, 1)
  env.M.onVehicleDestroyed(trailer.id)
  trailer:delete()
  env.addObject(trailer.id, vec3(10, 20, 0))
  env.tick(12, 1)
  assertEq(#placements, 1); assertEq(attempts, 1); assertEq(#warnings, 0)
end)

test("a parts edit on either restored vehicle cancels the saved hitch", function()
  for _, index in ipairs({1, 2}) do
    for _, placed in ipairs({false, true}) do
      local env, placements, warnings = parkedTrailer()
      MPVehicleGE.isOwn = function() return true end
      if placed then env.tick(0.3) end
      local id = env.spawned[index].veh.id
      core_vehicles.vehsCouplerCache[id] = {}
      env.M.onVehicleSpawned(id)
      env.tick(12, 1)
      assertEq(#placements, placed and 1 or 0)
      for _, cmd in ipairs(env.spawned[1].veh.commands) do assert(not cmd:find("attachExternalCoupler", 1, true)) end
      assertEq(#warnings, 0)
    end
  end
end)

test("deferred initial spawn callbacks still allow the saved hitch", function()
  local env, placements = parkedTrailer(true)
  MPVehicleGE.isOwn = function() return true end
  env.tick(1)
  assertEq(#placements, 0)
  for i, spawnResult in ipairs(env.spawned) do
    local id = spawnResult.veh.id
    core_vehicles.vehsCouplerCache[id] = i == 1 and { [22] = { couplerTag = "tow_hitch" } } or { [11] = { tag = "tow_hitch" } }
    env.M.onVehicleSpawned(id)
  end
  env.tick(1)
  assertEq(#placements, 1)
end)

test("replacing an unrelated vehicle keeps the pending hitch", function()
  local env, placements = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  env.M.onBeforeVehicleReplaced(env.spawned[3].veh.id)
  env.tick(1)
  assertEq(#placements, 1)
end)

test("an unavailable vehicle command queue ends the hitch request once", function()
  local env, _, warnings = parkedTrailer()
  MPVehicleGE.isOwn = function() return true end
  local calls = 0
  env.spawned[1].veh.queueLuaCommand = function(_, command)
    if command:find("attachExternalCoupler", 1, true) then calls = calls + 1; error("queue failed") end
  end
  env.tick(12, 1)
  assertEq(calls, 1); assertEq(#warnings, 1)
  assert(warnings[1]:find("queue failed", 1, true))
end)

test("trailer restoration targets only its saved partner and stops on timeout, removal or leave", function()
  for _, stop in ipairs({"timeout", "remove", "leave"}) do
    local env, placements, warnings = parkedTrailer()
    local tow, trailer = env.spawned[1].veh, env.spawned[2].veh
    local attempts, latching = 0, false
    local vm = {
      beamstate = { couplerCache = { [22] = { cid = 22, couplerTag = "tow_hitch", couplerStrength = 801000 } } },
      obj = {
        getNodeLatch = function() return latching and 1 or 0 end,
        getNodeCoupler = function() return 0 end,
        attachExternalCoupler = function(_, node, target, targetNode, strength, radius, lockRadius, speed, targets)
          assertEq(node, 22); assertEq(target, trailer.id); assertEq(targetNode, 11); assertEq(strength, 801000)
          assertEq(radius, 0.2); assertEq(lockRadius, 0.025); assertEq(speed, 0.3); assertEq(targets, 0)
          assertEq(latching, false); attempts = attempts + 1; latching = true
        end,
      },
    }
    function tow:queueLuaCommand(command)
      if command:find("attachExternalCoupler", 1, true) then assert(load(command, nil, "t", vm))() end
    end
    MPVehicleGE.isOwn = function() return true end
    env.tick(1.5)
    assertEq(#placements, 1)
    assert(attempts > 0)
    if stop == "timeout" then env.tick(10, 1)
    elseif stop == "remove" then trailer:delete()
    else env.M.onBeamMPServerLeave() end
    local finished = attempts
    latching = false
    env.tick(55, 1)
    assertEq(attempts, finished); assertEq(#placements, 1)
    assertEq(#warnings, stop == "timeout" and 1 or 0)
    if stop == "timeout" then assert(warnings[1]:find("timed out", 1, true)) end
  end
end)

test("a cancelled round puts the parked car back too", function()
  withCamera(function()
    local env = bootClient()
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "pickup")
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1)
  end)
end)

test("the parked car is found while watching someone else's car", function()
  withCamera(function(cam)
    local env = bootClient()
    env.player = env.addObject(300, vec3(0, 0, 0))
    spectate(env)
    assertEq(env.objects[100], nil); assertEq(env.objects[300] ~= nil, true)
    assertEq(cam.free, false)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
    assertEq(#env.spawned, 1)
  end)
end)

test("a second spectate (New car) keeps the parked car", function()
  withCamera(function()
    local env = bootClient()
    env.veh.model = "etk800"
    spectate(env)
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "etk800")
  end)
end)

test("a mid-round joiner without a car gets nothing back", function()
  withCamera(function()
    local env = bootClient()
    env.objects[100] = nil
    spectate(env, { phase = "running", chaseElapsed = 30 })
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 40, runnerId = 2 })
    assertEq(#env.spawned, 0)
  end)
end)

test("a map change, leaving or unloading drops the parked car and leaves nothing behind", function()
  for _, leave in ipairs({ "onClientEndMission", "onBeamMPServerLeave", "onExtensionUnloaded" }) do
    withCamera(function()
      local env = bootClient()
      env.fire("cnr_mode", { version = CNR_VERSION })
      spectate(env, { phase = "running", chaseElapsed = 5, heli = { phase = "arriving", seconds = 60 },
        sky = { weather = "storm", driving = true, windDir = 0, windSeed = 7 } })
      env.tick(0.2)
      assertEq(env.actionFilter.cnr_locked, true); assertEq(env.sky.locked, true)
      env.M[leave]()
      assertEq(env.actionFilter.cnr_locked, false, leave)
      assertEq(env.sky.locked, false, leave)
      if leave ~= "onExtensionUnloaded" then
        env.fire("cnr_roundEnd", { reason = "cancelled" })
        assertEq(#env.spawned, 0, leave)
        env.fire("cnr_mode", { version = CNR_VERSION })
        env.tick(0.2)
        assertEq(env.hud().mode, "lobby", leave); assertEq(env.hud().spectate, nil, leave)
      end
    end)
  end
end)

test("a spectator's locks leave switching cars and free camera open", function()
  withCamera(function(cam)
    local env = bootClient()
    cam.free = true
    spectate(env)
    assertEq(env.actionFilter.cnr_locked, true)
    for _, open in ipairs({ "toggleCamera", "dropCameraAtPlayer", "switch_next_vehicle", "switch_previous_vehicle" }) do
      assertEq(inLockGroup(env, open), false, open)
    end
    for _, shut in ipairs({ "vehicle_selector", "toggleWalkingMode", "dropPlayerAtCamera", "nodegrabberGrab" }) do
      assertEq(inLockGroup(env, shut), true, shut)
    end
    assertEq(cam.games, 0); assertEq(cam.free, true)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(env.actionFilter.cnr_locked, false)
    startCop(env)
    assertEq(inLockGroup(env, "switch_next_vehicle"), true); assertEq(inLockGroup(env, "toggleCamera"), true)
  end)
end)

test("cycling lands on round cars only, in both directions", function()
  withCamera(function(cam)
    local env = bootClient()
    roundCars(env)
    spectate(env)
    env.tick(0.1)
    assertEq(cam.free, true)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(env.player:getID(), 201)
    assertEq(cam.free, false)
    env.tick(0.1)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.tick(0.1)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(env.player:getID(), 201)
    env.tick(0.1)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(-1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.tick(0.1)
    local n = #env.entered
    env.player = env.objects[201]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 201)
    assertEq(#env.entered, n)
    env.tick(0.1)
    cam.free = true
    env.tick(0.1)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(-1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.player = nil
    env.tick(0.1)
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(-1, 0, 250)
    assertEq(env.player:getID(), 202)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    n = #env.entered
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(#env.entered, n)
  end)
end)

test("a round player's cycling is left to the game", function()
  local env = bootClient()
  roundCars(env)
  startCop(env)
  env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
  assertEq(#env.entered, 0)
end)

test("spectating shows the countdowns, the chase clock, the helicopter and who is watched", function()
  withCamera(function(cam)
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.fire("cnr_rules", { roundTimeLimitSeconds = 600 })
    roundCars(env)
    spectate(env, { phase = "countdown", countdownRemaining = 2 })
    env.tick(0.2)
    local h = env.hud()
    assertEq(h.center.kind, "countdown"); assertEq(h.center.label, "RUNNER STARTS IN"); assertEq(h.center.number, 2)
    assertEq(h.spectate.time, nil); assertEq(h.driving, false); assertEq(h.prep, nil); assertEq(h.status, nil)
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    env.tick(0.2)
    assertEq(env.hud().center.label, "COPS RELEASED IN")
    env.fire("cnr_release", {})
    env.fire("cnr_heli", { phase = "arriving", seconds = 60 })
    env.tick(5.2)
    h = env.hud()
    assertEq(h.spectate.time, "0:05"); assertEq(h.spectate.limit, "10:00")
    assertEq(h.spectate.heli.text, "HELICOPTER IN")
    assertEq(h.center == nil or h.center.kind ~= "flash", true)
    assertEq(env.hud().spectate.name, "free camera")
    cam.free = false
    env.player = env.objects[201]
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "Bob")
    env.player = env.objects[202]
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "Kim")
    cam.free = true
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "free camera")
    assertEq(env.lastSent("cnr_sight"), nil)
  end)
end)

test("a mid-chase spectator starts the clock where the chase is", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    spectate(env, { phase = "running", chaseElapsed = 30, heli = { phase = "searching", seconds = 50 } })
    env.tick(0.2)
    assertEq(env.hud().spectate.time, "0:30"); assertEq(env.hud().spectate.heli.text, "HELICOPTER SEARCHING")
    spectate(env, { phase = "headstart", headStartRemaining = 4 })
    env.tick(0.2)
    assertEq(env.hud().center.label, "COPS RELEASED IN")
  end)
end)

test("a spectator sees the result card, a cancelled round too", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "caught", runnerName = "Bob", survivedSeconds = 90, runnerId = 2, catchers = { "Kim" } })
    env.tick(0.2)
    assertEq(env.hud().mode, "result"); assertEq(env.hud().result.title, "RUNNER CAUGHT")
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled", message = "Round cancelled" })
    env.tick(0.2)
    assertEq(env.hud().mode, "result"); assertEq(env.hud().result.title, "ROUND CANCELLED")
  end)
end)

test("a spectator gets the round's sky and New sky, and its own back afterwards", function()
  withCamera(function()
    local env = bootClient()
    spectate(env, { sky = { weather = "storm", driving = true, windDir = 0, windSeed = 7 } })
    env.tick(5)
    assertEq(env.sky.locked, true); assertEq(env.sky.state.cloudCover ~= 0.3, true)
    local n = #env.sky.setStates
    env.fire("cnr_sky", { weather = "clear", windDir = 0, windSeed = 3 })
    assertEq(#env.sky.setStates > n, true)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(env.sky.locked, false); assertEq(env.sky.state.cloudCover, 0.3)
  end)
end)

test("a spectator sees the forecast under the chase clock and the weather notices, and the beam follows the weather", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.fire("cnr_rules", { helicopter = true })
    spectate(env, { phase = "countdown", countdownRemaining = 1,
      sky = { time = "noon", weather = "rain", windDir = 0, windSeed = 1, clockSeconds = 0, changes = { { at = 400, to = "storm", forecastFrom = 330 } } } })
    env.tick(1)
    assertEq(env.hud().spectate.time, nil); assertEq(env.hud().spectate.forecast, nil)
    env.fire("cnr_runnerGo", { headStartSeconds = 1 })
    env.fire("cnr_release", {})
    env.tick(1)
    local f = env.hud().spectate.forecast
    assertEq(f.text, "Forecast: a storm in 5-8 min"); assertEq(f.heli, "(helicopter grounded)")
    local joiner = bootClient()
    local traffic = package.loaded["copsAndRobbers/traffic"]
    local past = countEvents(joiner, "Weather: rain coming")
    joiner.fire("cnr_mode", { version = CNR_VERSION })
    joiner.fire("cnr_rules", { helicopter = true })
    spectate(joiner, { phase = "running", chaseElapsed = 30,
      sky = { time = "noon", weather = "cloudy", windDir = 0, windSeed = 1, clockSeconds = 100,
        changes = { { at = 50, to = "rain", forecastFrom = 0 }, { at = 500, to = "storm", forecastFrom = 430 } } } })
    assertEq(traffic.weather(), "rain")
    joiner.tick(1.5)
    assertEq(joiner.hud().spectate.time, "0:31")
    assertEq(joiner.hud().spectate.forecast.text, "Forecast: a storm in 5-8 min")
    assertEq(joiner.hud().spectate.forecast.heli, "(helicopter grounded)")
    joiner.tick(400, 1)
    assertEq(hasNotice(joiner, "Weather: the rain is getting heavier"), true)
    assertEq(traffic.weather(), "storm")
    assertEq(joiner.hud().spectate.forecast, nil)
    assertEq(past.n, 0)
  end)
end)

test("a round setup ends spectating", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    spectate(env)
    env.objects[100] = env.veh
    startCop(env)
    assertEq(env.hud().spectate, nil); assertEq(env.hud().center.title, "YOU'RE A COP")
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 0)
  end)
end)

test("a sitting-out player's own traffic is removed on spectate and never comes back", function()
  withCamera(function()
    local env = bootClient()
    gameplay_traffic.spawnTraffic(2, {})
    local ids = {}
    for id in pairs(env.gameTraffic) do ids[#ids + 1] = id end
    assertEq(#ids, 2)
    spectate(env)
    assertEq(env.trafficDeletes, 1); assertEq(next(env.gameTraffic), nil)
    for _, id in ipairs(ids) do assertEq(env.objects[id], nil) end
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "pickup")
  end)
end)

test("spectating leaves parking-system cars alone and restores only the personal car", function()
  withCamera(function()
    local env = bootClient()
    local entered = env.veh
    local ambient = env.addObject(140, vec3(20, 30, 0))
    env.addObject(150, vec3(30, 40, 0)).model = "etk800"
    env.ownCars = { [140] = true, [150] = true }
    local oldParking = gameplay_parking
    _G.gameplay_parking = { getParkedCarsData = function() return { [entered.id] = {}, [140] = {} } end }
    local ok, err = pcall(spectate, env)
    _G.gameplay_parking = oldParking
    assert(ok, err)
    assertEq(env.objects[entered.id], entered); assertEq(env.objects[140], ambient)
    assertEq(env.objects[150], nil)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1); assertEq(env.spawned[1].model, "etk800")
    assertEq(env.spawned[1].opt.autoEnterVehicle, true)
  end)
end)

test("a walking player's walker is removed but only the real car comes back", function()
  withCamera(function()
    local env = bootClient()
    env.veh.model = "unicycle"
    local car = env.addObject(150, vec3(30, 40, 0))
    car.model = "etk800"
    env.ownCars = { [150] = true }
    spectate(env)
    assertEq(env.objects[100], nil); assertEq(env.objects[150], nil)
    env.fire("cnr_roundEnd", { reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2 })
    assertEq(#env.spawned, 1)
    assertEq(env.spawned[1].model, "etk800"); assertEq(env.spawned[1].opt.pos.x, 30)
    assertEq(env.spawned[1].opt.autoEnterVehicle ~= false, true)
    local walker = bootClient()
    walker.veh.model = "unicycle"
    spectate(walker)
    walker.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#walker.spawned, 0)
  end)
end)

test("a car that can't be put back says so once", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.addObject(150, vec3(30, 40, 0))
    env.ownCars = { [150] = true }
    local warnings = 0
    _G.log = function(level, tag) if level == "W" and tag == "cnr_spectate" then warnings = warnings + 1 end end
    core_vehicles.spawnNewVehicle = function() return false end
    spectate(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    env.tick(0.2)
    local found = false
    for _, n in ipairs(env.hud().notices) do
      if n.text == "Your car could not be put back" and n.tone == "warn" then found = true end
    end
    assertEq(found, true); assertEq(warnings, 1)
  end)
end)

test("the parked car comes back even when the rest of the round end fails", function()
  withCamera(function()
    local env = bootClient()
    spectate(env)
    core_input_actionFilter.setGroup = function() error("boom") end
    pcall(env.fire, "cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 1)
  end)
end)

test("recover keys are locked while spectating and freed after", function()
  withCamera(function()
    local env = bootClient()
    local recover = { "recover_vehicle", "recover_vehicle_alt", "recover_to_last_road", "loadHome" }
    spectate(env)
    for _, name in ipairs(recover) do assertEq(inLockGroup(env, name), true, name) end
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(env.actionFilter.cnr_locked, false)
    startCop(env)
    for _, name in ipairs(recover) do assertEq(inLockGroup(env, name), false, name) end
  end)
end)

local function aiOnlySetup()
  return { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = -10, aiOnly = true, copSpawnMin = 50, copSpawnMax = 150, ai = {
    { id = -10, role = "runner", index = 1, name = "AI runner" },
    { id = -11, role = "cop", index = 2, name = "AI cop 1" },
    { id = -12, role = "cop", index = 3, name = "AI cop 2" },
  } }
end

local function watchPractice(env, over)
  local d = { runnerId = -10, runnerName = "AI runner", practice = true }
  for k, v in pairs(over or {}) do d[k] = v end
  spectate(env, d)
  env.fire("cnr_setupAI", aiOnlySetup())
end

local function spyRoads()
  local roads = package.loaded["copsAndRobbers/roads"]
  local find, near, calls = roads.findCopSpot, roads.nearestRoad, { cop = {}, road = {} }
  roads.findCopSpot = function(center, minD, maxD, index, heading)
    calls.cop[#calls.cop + 1] = { center = center, index = index, heading = heading }
    return find(center, minD, maxD, index, heading)
  end
  roads.nearestRoad = function(pos, heading, followOneWay)
    calls.road[#calls.road + 1] = { pos = pos, heading = heading }
    return near(pos, heading, followOneWay)
  end
  return calls
end

local function targetsOf(veh)
  local list = {}
  for _, c in ipairs(veh.commands) do
    local id = c:match("^ai%.setTargetObjectID%((%-?%d+)%)$")
    if id then list[#list + 1] = tonumber(id) end
  end
  return list
end

test("watching AI practice: the runner starts on the road by your parked car and the cops around the runner", function()
  withCamera(function(cam)
    local env = bootClient()
    env.veh.pos = vec3(0, 20, 0)
    function env.veh:getDirectionVector() return vec3(1, 0, 0) end
    local calls = spyRoads()
    watchPractice(env)
    assertEq(env.objects[100], nil); assertEq(cam.free, true)
    assertEq(#env.spawned, 3)
    assertEq(calls.road[1].pos.y, 20); assertEq(calls.road[1].heading.x, 1)
    assertEq(env.spawned[1].opt.pos.y, 60); assertEq(env.spawned[1].opt.autoEnterVehicle, false)
    assertEq(#calls.cop, 2)
    assertEq(calls.cop[1].center.y, 60); assertEq(calls.cop[1].index, 1); assertEq(calls.cop[1].heading.y, 1)
    assertEq(calls.cop[2].center.y, 60); assertEq(calls.cop[2].index, 2)
  end)
end)

test("watching AI practice on the West Coast one-way turn starts both cops behind the runner", function()
  withCamera(function()
    local env = bootClient()
    env.veh.pos = vec3(-360.06, 619.75, 75.05)
    function env.veh:getDirectionVector() return vec3(-1, 0, 0) end
    local waypoints = {
      { "wp25", -432.85, 681.35 }, { "wp19", -395.25, 643.95 }, { "wp31", -380.15, 636.80 },
      { "wp30", -364.93, 621.97 }, { "wp29", -355.37, 621.09 },
    }
    local nodes, graph = {}, {}
    for i, wp in ipairs(waypoints) do
      local id = wp[1]
      nodes[id], graph[id] = { pos = vec3(wp[2], wp[3], 74.9) }, {}
      if i > 1 then
        local previous = waypoints[i - 1][1]
        local link = { inNode = previous, outNode = id, oneWay = true }
        graph[previous][id], graph[id][previous] = link, link
      end
    end
    map.getMap = function() return { nodes = nodes } end
    map.getGraphpath = function() return { graph = graph } end
    map.findClosestRoad = function() return "wp30", "wp29" end
    watchPractice(env)
    local runner = env.spawned[1].opt
    for i = 2, 3 do
      local offset = env.spawned[i].opt.pos - runner.pos
      assertEq(offset.x * runner.rot.dir.x + offset.y * runner.rot.dir.y < 0, true, "cop starts behind")
    end
    assertEq(runner.rot.dir.x > 0.99, true, "runner faces the legal exit toward wp29")
    assertEq(env.spawned[2].opt.pos:distance(env.spawned[3].opt.pos) >= 8, true)
  end)
end)

test("without a car of your own the AI practice starts where the camera is", function()
  withCamera(function()
    local camera = { getPosition = function() return vec3(5, 30, 40) end, getForward = function() return vec3(-1, 0, -0.5) end }
    local env = bootClient({ camera = camera })
    env.objects[100] = nil
    local calls = spyRoads()
    watchPractice(env)
    assertEq(calls.road[1].pos.y, 30); assertEq(calls.road[1].heading.x, -1)
    assertEq(#env.spawned, 3)
    assertEq(calls.cop[1].center.y, 60)
  end)
end)

test("the watched AI runner flees from the nearest AI cop, never from itself, and turns to a nearer one", function()
  withCamera(function()
    local env = bootClient()
    MPVehicleGE.isOwn = function() return true end
    watchPractice(env)
    env.tick(0.2)
    local runner, cop1, cop2 = env.spawned[1].veh, env.spawned[2].veh, env.spawned[3].veh
    runner.pos, cop1.pos, cop2.pos = vec3(0, 0, 0), vec3(100, 0, 0), vec3(0, 60, 0)
    env.player = runner
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    assertEq(queued(runner, 'ai.setMode("flee")'), true)
    assertEq(table.concat(targetsOf(runner), ","), tostring(cop2:getID()))
    env.tick(2)
    assertEq(#targetsOf(runner), 1)
    cop1.pos = vec3(20, 0, 0)
    env.tick(1.2)
    assertEq(table.concat(targetsOf(runner), ","), cop2:getID() .. "," .. cop1:getID())
    env.fire("cnr_release", {})
    assertEq(queued(cop1, "ai.setTargetObjectID(" .. runner:getID() .. ")"), true)
    assertEq(queued(cop1, 'ai.setMode("chase")'), true)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    local n = #targetsOf(runner)
    env.tick(2)
    assertEq(#targetsOf(runner), n)
  end)
  local env = bootClient()
  local aiRunner = practiceAsCop(env)
  env.fire("cnr_runnerGo", { headStartSeconds = 7 })
  assertEq(table.concat(targetsOf(aiRunner), ","), "100")
  env.tick(2)
  assertEq(#targetsOf(aiRunner), 1)
end)

test("Tab goes through the AI cars and the card names the one watched", function()
  withCamera(function()
    local env = bootClient()
    MPVehicleGE.isOwn = function() return true end
    env.fire("cnr_mode", { version = CNR_VERSION })
    env.mpPlayers[1] = { name = "Reinder" }
    env.addObject(250, vec3(90, 0, 0))
    watchPractice(env)
    env.tick(0.2)
    local ids = { env.spawned[1].veh:getID(), env.spawned[2].veh:getID(), env.spawned[3].veh:getID() }
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(env.player:getID(), ids[1])
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI runner")
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, 250)
    assertEq(env.player:getID(), ids[2])
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI cop 1")
    local n = #env.entered
    env.player = env.objects[ids[3]]
    env.M.onVehicleCycleSwitchPerformedByUser(1, 0, ids[3])
    assertEq(#env.entered, n)
    env.tick(0.2)
    assertEq(env.hud().spectate.name, "AI cop 2")
    env.player = env.objects[250]
    env.M.onVehicleCycleSwitchPerformedByUser(-1, 0, 250)
    assertEq(env.player:getID(), ids[2])
  end)
end)

test("New car in a watched practice keeps your parked car and puts the new AI cars by it again", function()
  withCamera(function()
    local env = bootClient()
    MPVehicleGE.isOwn = function() return true end
    env.veh.pos = vec3(0, 20, 0)
    env.veh.model = "etk800"
    local calls = spyRoads()
    watchPractice(env)
    local first = { env.spawned[1].veh:getID(), env.spawned[2].veh:getID(), env.spawned[3].veh:getID() }
    env.player = env.spawned[2].veh
    env.spawned[2].veh.pos = vec3(400, 0, 0)
    watchPractice(env)
    for _, id in ipairs(first) do assertEq(env.objects[id], nil) end
    assertEq(#env.spawned, 6)
    assertEq(calls.road[2].pos.y, 20)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 7)
    assertEq(env.spawned[7].model, "etk800"); assertEq(env.spawned[7].opt.pos.y, 20)
    for i = 4, 6 do assertEq(env.objects[env.spawned[i].veh:getID()], nil) end
  end)
end)

test("the AI cars get their lights while you watch", function()
  withCamera(function()
    local env = bootClient()
    watchPractice(env, { sky = { time = "night", windDir = 0, windSeed = 1 } })
    env.tick(6)
    local runner, cop = env.spawned[1].veh, env.spawned[2].veh
    assertEq(hasCommand(runner, "electrics.setLightsState(1)"), true)
    assertEq(hasCommand(cop, "electrics.set_lightbar_signal(1)"), true)
    assertEq(hasCommand(runner, "electrics.set_lightbar_signal(1)"), false)
    assertEq(table.concat(cop.commands, "\n"):find("cnrLightSync", 1, true) ~= nil, true)
  end)
end)

test("the panel knows you sit out, so it can offer watching the AI practise", function()
  local env = bootClient()
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").sitOut, nil)
  env.fire("cnr_sitOut", { on = true })
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").sitOut, true)
  env.fire("cnr_sitOut", { on = false })
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").sitOut, nil)
  env.fire("cnr_sitOut", { on = true })
  env.M.onBeamMPServerLeave()
  env.fire("cnr_panelState", { phase = "idle" })
  assertEq(env.lastTrigger("CnRPanel").sitOut, nil)
end)

local AI_CONTROLS = { "accelerate", "brake", "accelerate_brake", "steer_left", "steer_right", "steering", "clutch",
  "parkingbrake", "parkingbrake_toggle", "shiftUp", "shiftDown", "gearR", "gearN", "gear1", "toggleShifterMode",
  "activateStarterMotor", "setIgnitionLevel0", "toggleESCMode", "nextESCMode", "previousESCMode", "toggle_headlights",
  "toggle_hazard_signal", "horn", "toggleRadialMenuMulti", "toggleRadialMenuPlayerVehicle" }

test("watching AI practice locks the keys that drive a car, and only then", function()
  withCamera(function()
    local env = bootClient()
    watchPractice(env)
    assertEq(env.actionFilter.cnr_locked, true)
    for _, a in ipairs(AI_CONTROLS) do assertEq(inLockGroup(env, a), true, a) end
    for _, open in ipairs({ "toggleCamera", "switch_next_vehicle", "switch_previous_vehicle" }) do assertEq(inLockGroup(env, open), false, open) end
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(env.actionFilter.cnr_locked, false)
    for _, a in ipairs(AI_CONTROLS) do assertEq(inLockGroup(env, a), false, a) end
  end)
  withCamera(function()
    local env = bootClient()
    spectate(env)
    for _, a in ipairs(AI_CONTROLS) do assertEq(inLockGroup(env, a), false, a) end
  end)
  local env = bootClient()
  practiceAsCop(env)
  for _, a in ipairs({ "accelerate", "steering", "shiftUp", "horn" }) do assertEq(inLockGroup(env, a), false, a) end
end)

local AI_INPUTS = "if input and input.setAllowedInputSource then for _, t in ipairs({ 'steering', 'throttle', 'brake', 'parkingbrake', 'clutch' }) do input.setAllowedInputSource(t, 'ai', true) input.setAllowedInputSource(t, 'local', false) end end"

local function countOf(veh, cmd)
  local n = 0
  for _, c in ipairs(veh.commands) do if c == cmd then n = n + 1 end end
  return n
end

test("the AI cars you watch take no local driving input, from spawn on and again every 2 s", function()
  withCamera(function()
    local env = bootClient()
    watchPractice(env)
    for i = 1, 3 do assertEq(countOf(env.spawned[i].veh, AI_INPUTS), 1, i) end
    env.tick(4.2)
    for i = 1, 3 do assertEq(countOf(env.spawned[i].veh, AI_INPUTS) >= 2, true, i) end
  end)
  local env = bootClient()
  local aiRunner = practiceAsCop(env)
  env.tick(4.2)
  assertEq(countOf(aiRunner, AI_INPUTS), 0)
end)

test("the round end removes the AI cars before your car comes back", function()
  withCamera(function()
    local env = bootClient()
    env.veh.pos = vec3(0, 20, 0)
    local spawn, aliveAtRestore = core_vehicles.spawnNewVehicle, nil
    core_vehicles.spawnNewVehicle = function(model, opt)
      if #env.spawned == 3 then
        aliveAtRestore = 0
        for i = 1, 3 do if env.objects[env.spawned[i].veh:getID()] then aliveAtRestore = aliveAtRestore + 1 end end
      end
      return spawn(model, opt)
    end
    watchPractice(env)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(aliveAtRestore, 0)
    assertEq(env.spawned[4].opt.pos.y, 20)
  end)
end)

test("the AI runner doesn't flee from a cop serving a crash penalty, unless every cop is held", function()
  withCamera(function()
    local env = bootClient()
    watchPractice(env)
    env.tick(0.2)
    local runner, cop1, cop2 = env.spawned[1].veh, env.spawned[2].veh, env.spawned[3].veh
    runner.pos, cop1.pos, cop2.pos = vec3(0, 0, 0), vec3(20, 0, 0), vec3(0, 90, 0)
    env.fire("cnr_runnerGo", { headStartSeconds = 7 })
    assertEq(table.concat(targetsOf(runner), ","), tostring(cop1:getID()))
    env.fire("cnr_release", {})
    env.fire("cnr_penalty", { seconds = 10, aiId = -11 })
    env.tick(1.2)
    assertEq(table.concat(targetsOf(runner), ","), cop1:getID() .. "," .. cop2:getID())
    env.fire("cnr_penaltyEnd", { aiId = -11 })
    env.tick(1.2)
    assertEq(table.concat(targetsOf(runner), ","), cop1:getID() .. "," .. cop2:getID() .. "," .. cop1:getID())
  end)
end)

test("New car while watching an AI car goes to free camera first, not to some other car", function()
  withCamera(function(cam)
    local env = bootClient()
    env.addObject(250, vec3(90, 0, 0))
    watchPractice(env)
    env.player = env.spawned[2].veh
    cam.free = false
    spectate(env)
    assertEq(cam.free, true)
    for _, old in ipairs(env.spawned) do assertEq(env.objects[old.veh.id], nil, "old AI still uses a slot") end
    env.fire("cnr_setupAI", aiOnlySetup())
    env.player = env.objects[250]
    cam.free = false
    watchPractice(env)
    assertEq(cam.free, false)
  end)
  withCamera(function(cam)
    local env = bootClient()
    local d = copy(SETUP); d.role, d.runnerId, d.inPlace = "runner", 1, true
    env.fire("cnr_roundSetup", d)
    env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", index = 1, name = "AI cop 1" } } })
    env.tick(0.6)
    env.player = env.spawned[1].veh
    env.fire("cnr_setupAI", { model = "pickup", config = "vehicles/pickup/base.pc", runnerId = 1, ai = { { id = -10, role = "cop", index = 1, name = "AI cop 1" } } })
    assertEq(cam.free, false)
  end)
end)

local WATCH_SPAWN = "You can't spawn a car while watching the AI"
local WATCH_REMOVE = "You can't remove a car while watching the AI"

test("a failed watched AI setup restores the spawn lock", function()
  withCamera(function()
    local env = bootClient()
    spectate(env)
    package.loaded["copsAndRobbers/ai"].setup = function() error("failed to place AI") end
    assertEq(pcall(env.fire, "cnr_setupAI", aiOnlySetup()), false)
    assertEq(core_vehicles.spawnNewVehicle("etk800", {}), nil)
    assertEq(#env.spawned, 0)
  end)
end)

test("while you watch AI practice the game can't spawn, replace, clone or remove a car", function()
  withCamera(function()
    local env = bootClient()
    env.fire("cnr_mode", { version = CNR_VERSION })
    local own = {}
    core_vehicles.cloneCurrent = function() own.clone = (own.clone or 0) + 1 return true end
    core_vehicles.spawnDefault = function() own.default = (own.default or 0) + 1 return true end
    core_vehicles.removeCurrent = function() own.remove = (own.remove or 0) + 1 end
    local spawnSeen, removeSeen = countEvents(env, WATCH_SPAWN), countEvents(env, WATCH_REMOVE)
    watchPractice(env)
    assertEq(#env.spawned, 3)
    assertEq(core_vehicles.spawnNewVehicle("etk800", {}), nil)
    assertEq(core_vehicles.replaceVehicle("etk800", {}), nil)
    core_vehicles.cloneCurrent(); core_vehicles.spawnDefault(); core_vehicles.removeCurrent()
    assertEq(#env.spawned, 3); assertEq(#env.replaced, 0)
    assertEq(own.clone, nil); assertEq(own.default, nil); assertEq(own.remove, nil)
    assertEq(spawnSeen.n, 4); assertEq(removeSeen.n, 1)
    local rewrapped = function() own.rewrapped = true end
    core_vehicles.spawnNewVehicle = rewrapped
    env.tick(0.2)
    core_vehicles.spawnNewVehicle("etk800", {})
    assertEq(own.rewrapped, nil)
  end)
end)

test("the AI cars still spawn on New car, your car still comes back, and the game spawns again after", function()
  withCamera(function()
    local env = bootClient()
    env.veh.model = "etk800"
    watchPractice(env)
    watchPractice(env)
    assertEq(#env.spawned, 6)
    assertEq(core_vehicles.spawnNewVehicle("pickup", {}), nil)
    assertEq(#env.spawned, 6)
    env.fire("cnr_roundEnd", { reason = "cancelled" })
    assertEq(#env.spawned, 7); assertEq(env.spawned[7].model, "etk800")
    core_vehicles.spawnNewVehicle("pickup", {})
    core_vehicles.replaceVehicle("pickup", {})
    assertEq(#env.spawned, 8); assertEq(#env.replaced, 1)
  end)
  withCamera(function()
    local env = bootClient()
    watchPractice(env)
    env.M.onBeamMPServerLeave()
    core_vehicles.spawnNewVehicle("pickup", {})
    assertEq(#env.spawned, 4)
  end)
end)

test("practice where you drive, and spectating a real round, leave the game's spawning alone", function()
  local env = bootClient()
  practiceAsCop(env)
  local n = #env.spawned
  core_vehicles.spawnNewVehicle("etk800", {})
  assertEq(#env.spawned, n + 1)
  withCamera(function()
    local spec = bootClient()
    spectate(spec)
    core_vehicles.spawnNewVehicle("etk800", {})
    assertEq(#spec.spawned, 1)
  end)
end)

test("the starting anchor uses your parked car when watching a remote car", function()
  local env = bootClient()
  env.player = env.addObject(320, vec3(100, 300, 0))
  env.veh.pos = vec3(0, 20, 0)
  env.veh.getDirectionVector = function() return vec3(0, -1, 0) end
  env.fire("cnr_planStart", { id = 3, count = 1, copSpawnMin = 50, copSpawnMax = 150 })
  local p = env.lastSent("cnr_startGrid").slots[1]
  assertEq(type(p), "table")
  assertEq(p.dir.y, -1)
  assertEq(p.pos.y, 60)
end)

test("replacing an overturned personal car starts it upright with the assigned or in-place heading", function()
  local slot = { pos = { x = 18, y = 40, z = 2 }, dir = { x = 0, y = -1, z = 0 } }
  for _, case in ipairs({
    { startPose = slot, x = 0, y = -1 },
    { startPose = false, x = 1, y = 0 },
    { practice = true, inPlace = true, x = 1, y = 0 },
  }) do
    local env = bootClient()
    env.veh.getDirectionVector = function() return vec3(1, 0, 0) end
    env.veh.getDirectionVectorUp = function() return vec3(0, 0, -1) end
    local d = copy(SETUP)
    d.startPose, d.practice, d.inPlace = case.startPose, case.practice, case.inPlace
    env.fire("cnr_roundSetup", d)
    local rot = env.replaced[1].opt.rot or quatFromDir(env.veh:getDirectionVector(), env.veh:getDirectionVectorUp())
    assertEq(rot.up.z, 1)
    assertEq(rot.dir.x, case.x)
    assertEq(rot.dir.y, case.y)
  end
end)

test("a fresh personal spawn keeps its own vehicle ID when focus moves to a practice AI before the acknowledgement", function()
  local env = bootClient()
  env.objects[100] = nil
  local d = copy(SETUP)
  d.startPose = { pos = { x = 18, y = 40, z = 2 }, dir = { x = 0, y = -1, z = 0 } }
  env.fire("cnr_roundSetup", d)
  local mine = env.spawned[1].veh
  assertEq(mine.pos.x, 18)
  local other = env.addObject(450, vec3(800, 900, 0))
  MPVehicleGE.isOwn = function() return true end
  env.player = other
  env.tick(0.6)
  assertEq(env.lastSent("cnr_myVehicle").vid, mine:getID())
  assertEq(other.pos.x, 800)
end)

local function addSpareCars(env)
  env.ownCars = { [120] = true, [121] = true, [124] = true, [125] = true }
  env.addObject(120, vec3(0, -4, 0)).model = "cargotrailer"
  env.addObject(121, vec3(9, 8, 0)).model = "fullsize"
  env.addObject(122, vec3(3, 0, 0))
  env.addObject(123, vec3(5, 0, 0))
  env.addObject(124, vec3(7, 0, 0)).vehicleGroup = "autoParking"
  env.addObject(125, vec3(9, 0, 0)).vehicleGroup = "autoTraffic"
  env.gameTraffic[122] = { isAi = true }
  core_vehicles.attachedCouplers = { {100, 120, 22, 11} }
end

test("driving removes attached and loose personal cars and keeps the round cars and traffic", function()
  for _, practice in ipairs({false, true}) do
    local env = bootClient()
    addSpareCars(env)
    local d = copy(SETUP)
    d.practice, d.startPose = practice, false
    env.fire("cnr_roundSetup", d)
    if practice then
      env.fire("cnr_setupAI", { model = d.model, config = d.config, ai = { { id = -1, role = "runner", name = "AI runner" } } })
    end
    env.tick(1)
    if practice then env.ownCars[env.spawned[1].veh.id] = true; env.tick(1) end
    assertEq(env.objects[120], nil, "hitched trailer")
    assertEq(env.objects[121], nil, "loose car")
    for _, id in ipairs({100, 122, 123, 124, 125}) do assert(env.objects[id], "lost car " .. id) end
    if practice then assert(env.objects[env.spawned[1].veh.id], "lost AI runner") end
    env.fire("cnr_roundSetup", d)
    env.tick(1)
    env.fire("cnr_roundEnd", {reason = "cancelled"})
    assertEq(#env.spawned, practice and 1 or 0, "spare cars came back")
    assert(env.objects[100])
  end
end)

test("practice with three full slots places both AI cars after freeing the trailer and spare", function()
  local env = bootClient()
  env.ownCars = { [120] = true, [121] = true }
  env.addObject(120, vec3(0, -4, 0)).model = "cargotrailer"
  env.addObject(121, vec3(5, 8, 0)).model = "fullsize"
  core_vehicles.attachedCouplers = { {100, 120, 22, 11} }
  local spawnCar = core_vehicles.spawnNewVehicle
  core_vehicles.spawnNewVehicle = function(model, options)
    local count = 0
    for _ in pairs(MPVehicleGE.getOwnMap()) do count = count + 1 end
    if count >= 3 then return nil end
    local car = spawnCar(model, options)
    env.ownCars[car.id] = true
    return car
  end
  local d = copy(SETUP)
  d.practice, d.startPose = true, false
  env.fire("cnr_roundSetup", d)
  local aiSetup = {model = "pickup", ai = {
    {id = -1, role = "runner", name = "AI runner"}, {id = -2, role = "cop", name = "AI cop"}
  }}
  env.fire("cnr_setupAI", aiSetup)
  env.fire("cnr_setupAI", aiSetup)
  env.fire("cnr_paint", {color = {r = 0, g = 1, b = 0}})
  env.tick(2)
  assertEq(#env.spawned, 2)
  for _, car in ipairs(env.spawned) do assert(env.objects[car.veh.id]) end
  assertEq(env.objects[120], nil); assertEq(env.objects[121], nil)
  env.fire("cnr_roundEnd", {reason = "cancelled"})
  env.fire("cnr_roundSetup", d)
  env.fire("cnr_setupAI", aiSetup)
  env.fire("cnr_roundEnd", {reason = "cancelled"})
  env.tick(2)
  assertEq(#env.spawned, 2, "cancelled setup spawned AI")
end)

test("practice AI delivered after GO joins the current release phase", function()
  for _, watching in ipairs({false, true}) do
    for _, running in ipairs({false, true}) do
      local env = bootClient()
      if watching then
        spectate(env)
      else
        local d = copy(SETUP)
        d.practice, d.startPose = true, false
        env.fire("cnr_roundSetup", d)
        env.tick(1)
      end
      env.fire("cnr_runnerGo", {headStartSeconds = 5})
      if running then env.fire("cnr_release", {}) end
      env.fire("cnr_setupAI", {model = "pickup", aiOnly = watching, ai = {
        {id = -10, role = "runner", name = "AI runner"}, {id = -11, role = "cop", name = "AI cop"}
      }})
      env.tick(1)
      local runner, cop = env.spawned[1].veh, env.spawned[2].veh
      local runnerCommands, copCommands = table.concat(runner.commands, "\n"), table.concat(cop.commands, "\n")
      assert(runnerCommands:find('ai.setMode("flee")', 1, true), "runner should flee")
      assertEq(copCommands:find('ai.setMode("chase")', 1, true) ~= nil, running)
      assertEq(copCommands:find('controller.setFreeze(1)', 1, true) ~= nil, not running)
    end
  end
end)

test("extra cars are removed after round placement and their own BeamMP registration", function()
  local env = bootClient()
  addSpareCars(env)
  env.ownCars[121] = nil
  local acknowledged = false
  local send = TriggerServerEvent
  TriggerServerEvent = function(event, data)
    if event == "cnr_myVehicle" then assertEq(env.objects[120], nil, "extra still uses a slot at placement") end
    return send(event, data)
  end
  MPVehicleGE.getVehicleByGameID = function(id)
    if id ~= 100 or acknowledged then return {serverVehicleString = "1-" .. id} end
  end
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(1)
  assert(env.objects[120], "removed before placement")
  acknowledged = true
  env.tick(1)
  assertEq(env.objects[120], nil)
  assert(env.objects[121])
  env.ownCars[121] = true
  env.tick(2)
  assertEq(env.objects[121], nil)
end)

test("deleting the round car suspends cleanup until a replacement is placed", function()
  local env = bootClient()
  startCop(env)
  env.veh:delete()
  env.M.onVehicleDestroyed(100)
  local replacement = env.addObject(140, vec3(3, 4, 0))
  local spare = env.addObject(141, vec3(5, 8, 0))
  env.ownCars = {[140] = true, [141] = true}
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], spare)
  env.fire("cnr_roundCars", {keys = {"1-7"}})
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], spare)
  env.mpVehicles["1-7"] = {gameVehicleID = 140}
  MPVehicleGE.isOwn = function(id) return env.ownCars[id] end
  env.tick(2)
  assertEq(env.objects[140], replacement); assertEq(env.objects[141], nil)
end)

test("repainting or rebuilding while focused on an owned traffic car keeps the player's placed car", function()
  for _, event in ipairs({"cnr_paint", "cnr_rebuild"}) do
    local env = bootClient()
    startCop(env)
    env.player = env.addObject(130, vec3(30, 40, 0))
    env.gameTraffic[130] = {isAi = true}
    core_vehicles.replaceVehicle = function() return getPlayerVehicle(0) end
    env.fire(event, {color = {r = 0, g = 1, b = 0}, config = {parts = {}}, rebuild = 1})
    env.tick(1)
    assertEq(env.lastSent("cnr_myVehicle").vid, 100)
    assert(env.objects[100]); assert(env.objects[130])
  end
end)

test("failed replacement keeps the personal rig", function()
  local env = bootClient()
  addSpareCars(env)
  core_vehicles.replaceVehicle = function() return nil end
  env.fire("cnr_roundSetup", copy(SETUP))
  env.tick(2)
  assert(env.objects[100]); assert(env.objects[120]); assert(env.objects[121])
  assertEq(env.lastSent("cnr_myVehicle"), nil)
end)

test("practice bystanders park and restore their cars once, including late ownership", function()
  withCamera(function(cam)
    local env = bootClient()
    addSpareCars(env)
    core_vehicles.attachedCouplers = {}
    env.ownCars[121] = nil
    env.fire("cnr_parkBystanderCars", {on = true})
    assertEq(env.objects[100], nil); assertEq(env.objects[120], nil)
    assert(env.objects[121]); assert(cam.free)
    env.fire("cnr_parkBystanderCars", {on = true})
    env.ownCars[121] = true
    env.tick(2)
    assertEq(env.objects[121], nil)
    for _, id in ipairs({122, 123, 124, 125}) do assert(env.objects[id], "lost car " .. id) end
    env.fire("cnr_parkBystanderCars", {on = false})
    env.fire("cnr_parkBystanderCars", {on = false})
    env.tick(2)
    assertEq(#env.spawned, 3)
    assertEq(env.spawned[1].model, "pickup"); assertEq(env.spawned[1].opt.autoEnterVehicle, true)
    assertEq(env.spawned[2].model, "cargotrailer"); assertEq(env.spawned[3].model, "fullsize")
    assertEq(env.spawned[3].opt.pos.x, 9)
  end)
end)

test("all spectator parking waits for the whole rig and leaves owned practice AI on the map", function()
  for _, mode in ipairs({"sit out", "watch", "bystander"}) do
    local env = bootClient()
    local trailer = env.addObject(120, vec3(0, -4, 0))
    trailer.model = "cargotrailer"
    function trailer:getDirectionVectorUp() return vec3(0, 0, 1) end
    env.veh.getDirectionVectorUp = trailer.getDirectionVectorUp
    core_vehicles.attachedCouplers = { {100, 120, 22, 11} }
    core_vehicles.vehsCouplerTags = { [100] = { [22] = "tow_hitch" } }
    core_vehicles.couplerTagsOptions = { tow_hitch = "autoCouple" }
    core_vehicles.vehsCouplerOffset = { [100] = { [22] = vec3(0, -2, 0) }, [120] = { [11] = vec3(0, 2, 0) } }
    local getVehicle = MPVehicleGE.getVehicleByGameID
    MPVehicleGE.getVehicleByGameID = function(id)
      if id ~= 120 or env.ownCars then return getVehicle(id) end
    end
    if mode == "watch" then
      watchPractice(env)
    elseif mode == "sit out" then
      spectate(env)
    else
      env.fire("cnr_parkBystanderCars", {on = true})
    end
    assert(env.objects[100]); assert(env.objects[120])
    env.ownCars = {[120] = true}
    local aiCount = #env.spawned
    for _, car in ipairs(env.spawned) do env.ownCars[car.veh.id] = true end
    env.tick(2)
    for _, car in ipairs(env.spawned) do assert(env.objects[car.veh.id], "parked a practice AI car") end
    assertEq(env.objects[100], nil); assertEq(env.objects[120], nil)
    local towId, trailerId = env.nextId + 1, env.nextId + 2
    core_vehicles.vehsCouplerCache = {
      [towId] = { [22] = {cid = 22, couplerTag = "tow_hitch"} },
      [trailerId] = { [11] = {cid = 11, tag = "tow_hitch"} },
    }
    if mode == "bystander" then
      env.fire("cnr_parkBystanderCars", {on = false})
    else
      env.fire("cnr_roundEnd", {reason = "cancelled"})
    end
    assertEq(#env.spawned, aiCount + 2)
    local tow, restored = env.spawned[aiCount + 1], env.spawned[aiCount + 2]
    assertEq(tow.model, "pickup"); assertEq(restored.model, "cargotrailer")
    tow.veh.getNodePosition = function() return vec3(0, -2, 0) end
    restored.veh.getNodePosition = function() return vec3(0, 2, 0) end
    MPVehicleGE.isOwn = function(id) return id == towId or id == trailerId end
    env.tick(1)
    local commands = table.concat(tow.veh.commands, "\n")
    assert(commands:find("attachExternalCoupler(c.cid, " .. trailerId .. ", 11", 1, true))
  end
end)

test("the starting grid follows a two-way heading and the configured cop distance", function()
  for _, sign in ipairs({ -1, 1 }) do
    local client = bootClient()
    client.veh.getDirectionVector = function() return vec3(0, sign, 0) end
    client.fire("cnr_planStart", { id = 8, count = 3, copSpawnMin = 90, copSpawnMax = 130 })
    local slots = client.lastSent("cnr_startGrid").slots
    assertEq(slots[1].dir.y, sign)
    for i = 2, 3 do
      local d = math.abs(slots[i].pos.y - slots[1].pos.y)
      assertEq(d >= 90 and d <= 130, true)
    end
    assertEq(math.abs(slots[2].pos.y - slots[3].pos.y) >= 8, true)
  end
end)

test("without roads the runner uses the starting camera and both cop slots retain their fallback", function()
  local client = bootClient()
  client.objects[100] = nil
  map.findClosestRoad = function() return nil end
  map.getMap = function() return { nodes = {} } end
  map.getGraphpath = function() return { graph = {} } end
  local cam = core_camera
  core_camera = { getPosition = function() return vec3(125, 34, 77) end, getForward = function() return vec3(0, -1, -0.2) end }
  client.fire("cnr_planStart", { id = 5, count = 3, copSpawnMin = 50, copSpawnMax = 150 })
  core_camera = cam
  local slots = client.lastSent("cnr_startGrid").slots
  assertEq(slots[1].offRoad, true)
  assertEq(slots[1].pos.x, 125)
  assertEq(slots[1].dir.y, -1)
  assertEq(slots[2], false)
  assertEq(slots[3], false)
end)

test("a player seated in locally owned traffic gets a separate round car", function()
  for _, grid in ipairs({false, true}) do
    local env = bootClient()
    env.objects[100] = nil
    local car = env.addObject(450, vec3(800, 900, 0))
    env.gameTraffic[450] = { isAi = true }
    env.player = car
    local d = copy(SETUP)
    if grid then d.startPose = { pos = { x = 18, y = 40, z = 2 }, dir = { x = 0, y = -1, z = 0 } } end
    env.fire("cnr_roundSetup", d)
    assertEq(#env.replaced, 0)
    assertEq(#env.spawned, 1)
    assertEq(car.pos.x, 800)
  end
end)

test("round result, leave, mission end and unload release the lightning scene", function()
  local exits = {
    function(env) env.fire("cnr_roundEnd", {reason = "called", runnerName = "Bob", survivedSeconds = 3, runnerId = 2}) end,
    function(env) env.M.onBeamMPServerLeave() end,
    function(env) env.M.onClientEndMission() end,
    function(env) env.M.onExtensionUnloaded() end,
  }
  for _, exit in ipairs(exits) do
    local env = bootClient()
    startCop(env)
    local lightning = assert(package.loaded["arcade/lightning"])
    local clear, calls = lightning.clear, 0
    lightning.clear = function(s) calls = calls + 1; return clear(s) end
    local ok, err = pcall(exit, env)
    lightning.clear = clear
    assert(ok, err)
    assertEq(calls, 1)
  end
end)

test("the strike clock sends an encoded request and nothing when offline", function()
  local env = bootClient()
  local strikeClock = require("arcade/strikeClock")
  local encode, send = jsonEncode, TriggerServerEvent
  local before = #env.sent
  local ok, err = pcall(function()
    _G.jsonEncode = function(p) return "encoded:" .. p.seed .. ":" .. p.id end
    strikeClock.frame(strikeClock.new(55))
    assertEq(#env.sent, before + 1)
    assertEq(env.lastSent("cnr_lightningClock"), "encoded:55:1")
    _G.TriggerServerEvent, _G.jsonEncode = nil, nil
    strikeClock.frame(strikeClock.new(55))
    assertEq(#env.sent, before + 1)
  end)
  _G.jsonEncode, _G.TriggerServerEvent = encode, send
  assert(ok, err)
end)

local function thunderSky(clock, seed, minimum, maximum)
  local p = {weather = "thunderstorm", lightningSeed = seed or 55, clockSeconds = clock, driving = false,
    lightningMinSeconds = minimum, lightningMaxSeconds = maximum, lightningPositions = {}}
  local schedule = require("arcade.strikeSchedule")
  for _, event in ipairs(schedule.between(schedule.new(p.lightningSeed), p, 0, 700)) do
    local angle = math.rad(event.bearing)
    p.lightningPositions[#p.lightningPositions + 1] = {id = event.id, at = event.at,
      x = event.range * math.sin(angle), y = event.range * math.cos(angle), z = 0}
  end
  return p
end

local function withThunder(fn)
  local previousLightning = package.loaded["arcade/lightning"]
  local previousScene = package.loaded["arcade/lightningScene"]
  local previousStrikes = package.loaded["arcade/strikes"]
  local env = bootClient({files = {["settings/cnr_settings.json"] = {sound = false}}})
  local camera, cast = core_camera.getPosition, castRayStatic
  local strikes = require("arcade/strikes")
  local events = strikes.between(strikes.new(55), thunderSky(), 0, 100)
  local ok, err = pcall(fn, env, events, function() return env.sky.triangles end)
  core_camera.getPosition, _G.castRayStatic = camera, cast
  package.loaded["arcade/lightning"] = previousLightning
  package.loaded["arcade/lightningScene"] = previousScene
  package.loaded["arcade/strikes"] = previousStrikes
  assert(ok, err)
end

local function boltRods(env)
  local count = 0
  for name in pairs(env.sky.objects) do
    if name:match("^cnr_lightning_bolt_") then count = count + 1 end
  end
  return count
end

local function thunderPlays(env)
  local count = 0
  for _, obj in ipairs(env.sky.played) do
    if obj.name:match("^cnr_thunder_") then count = count + 1 end
  end
  return count
end

test("GO and joined lightning frames use the shared sky for each role", function()
  for _, role in ipairs({"runner", "cop", "spectator", "AI spectator", "missing runner"}) do
    withThunder(function(env)
      local sky = thunderSky(613.4)
      local lightning = require("arcade/lightning")
      local frame
      lightning.tick = function(_, p, lo, hi, flashes, covered, intersects)
        frame = {p = p, lo = lo, hi = hi, flashes = flashes, covered = covered, intersects = intersects}
      end
      if role == "runner" then
        local d = copy(SETUP)
        d.role, d.runnerId, d.sky = "runner", 1, sky
        env.fire("cnr_roundSetup", d)
        env.M.onUpdate(0.1)
        assertEq(frame and frame.p, nil)
        env.fire("cnr_countdown", {seconds = 3})
      elseif role == "AI spectator" then
        watchPractice(env, {phase = "running", sky = sky})
      elseif role == "spectator" then
        spectate(env, {phase = "running", sky = sky})
        roundCars(env)
      else
        chaseWith(env, sky)
        if role == "cop" then roundCars(env) end
      end
      env.M.onUpdate(0.1)
      assertEq(frame and frame.p, sky, role)
      assertNear(frame.lo, role == "runner" and 0 or 613.4, 1e-8, role)
      assertNear(frame.hi, role == "runner" and 0.1 or 613.5, 1e-8, role)
      assertEq(frame.flashes, true, role)
      assertEq(frame.covered, false, role)
      assertEq(frame.intersects, true, role)
    end)
  end
end)

test("a countdown player and delayed spectator render the same pulse on the server clock", function()
  for _, spectator in ipairs({false, true}) do
    withThunder(function(env, _, glow)
      local serverAt = spectator and 9.8 or 0.1
      local uptime = spectator and 3000 or 500
      env.sky.runtime = uptime + serverAt
      local sky = thunderSky(spectator and 8.9 or nil, 55, 5, 5)
      sky.lightningClockSync = true
      if spectator then
        spectate(env, {phase = "running", sky = sky})
      else
        local d = copy(SETUP)
        d.sky = sky
        env.fire("cnr_roundSetup", d)
        env.fire("cnr_countdown", {seconds = 3})
      end
      env.M.onUpdate(0.016)
      local probe = env.lastSent("cnr_lightningClock")
      assertEq(probe and probe.seed, 55)
      local oneWay = spectator and 0.04 or 0.012
      local sampledAt = serverAt + oneWay
      env.sky.runtime = uptime + sampledAt + oneWay
      env.fire("cnr_lightningClock", {seed = probe.seed, id = probe.id, elapsed = sampledAt})
      if not spectator then
        env.sky.runtime = uptime + 5.01
        env.M.onUpdate(0.3)
        assert(glow() > 0)
      end
      env.sky.runtime = uptime + 9.99
      env.M.onUpdate(0.011)
      assertEq(env.sky.objects.cnr_lightning_flash, nil)
      if spectator then assertEq(thunderPlays(env), 0) end
      env.sky.runtime = uptime + 10.02
      env.M.onUpdate(0.017)
      local light = env.sky.objects.cnr_lightning_flash
      assertEq(light and light.fields.isEnabled, "1")
    end)
  end
end)

test("expired clock samples and older replies cannot rewind a storm or replay past strikes", function()
  withThunder(function(env, _, glow)
    env.sky.runtime = 300
    local p = thunderSky(2, 55, 5, 5)
    p.lightningClockSync = true
    spectate(env, {phase = "running", sky = p})
    env.M.onUpdate(0.01)
    local first = assert(env.lastSent("cnr_lightningClock"))
    env.sky.runtime = 310
    env.fire("cnr_lightningClock", {seed = 55, id = first.id, elapsed = 4.99})
    env.M.onUpdate(8)
    local second = assert(env.lastSent("cnr_lightningClock"))
    assertEq(second.id ~= first.id, true)
    assertEq(glow(), 0)
    env.fire("cnr_lightningClock", {seed = 55, id = first.id, elapsed = 50})
    env.fire("cnr_lightningClock", {seed = 1, id = second.id, elapsed = 50})
    env.sky.runtime = 310.04
    env.fire("cnr_lightningClock", {seed = 55, id = second.id, elapsed = 14.72})
    env.sky.runtime = 310.29
    env.M.onUpdate(0.25)
    assertEq(glow(), 0)
    assertEq(thunderPlays(env), 0)
    env.sky.runtime = 310.31
    env.M.onUpdate(0.02)
    assert(glow() > 0)
    local seen = glow()
    env.fire("cnr_lightningClock", {seed = 55, id = second.id, elapsed = 9})
    env.sky.runtime = 310.9
    env.M.onUpdate(0.59)
    assertEq(glow(), seen)
  end)
end)

test("the runner, a cop and a late spectator see one bolt at the announced landmark", function()
  for _, role in ipairs({"runner", "cop", "spectator"}) do
    withThunder(function(env)
      local p = thunderSky(role == "spectator" and 4.9 or 0, 55, 5, 5)
      local landing = {id = p.lightningPositions[1].id, at = 5, x = 820, y = -375, z = 12}
      p.lightningPositions = role == "spectator" and {landing} or nil
      local camera = role == "runner" and vec3(120, 20, 80) or vec3(-1100, 500, 20)
      core_camera.getPosition = function() return camera end
      local rays = {}
      _G.castRayStatic = function(origin, direction, distance)
        if direction.z < 0 and distance == 5000 then
          rays[#rays + 1] = origin
          return 2425
        end
        return distance
      end
      if role == "spectator" then
        spectate(env, {phase = "running", sky = p})
      else
        local d = copy(SETUP)
        d.role, d.runnerId, d.sky = role, role == "runner" and 1 or 2, p
        env.fire("cnr_roundSetup", d)
        if role == "cop" then roundCars(env) end
        env.fire("cnr_countdown", {seconds = 3})
        env.fire("cnr_lightningPositions", {lightningSeed = 55, positions = {landing}})
        env.fire("cnr_lightningPositions", {lightningSeed = 56, positions = {}})
      end
      env.M.onUpdate(role == "spectator" and 0.101 or 5.001)
      assertEq(#rays, 1, role)
      assertEq(rays[1].x, 820, role)
      assertEq(rays[1].y, -375, role)
      assert(boltRods(env) > 0, role)
    end)
  end
end)

test("a fixed five-second storm flashes five seconds after the countdown starts", function()
  withThunder(function(env, _, lines)
    local d = copy(SETUP)
    d.sky = thunderSky(0, 55, 5, 5)
    env.fire("cnr_roundSetup", d)
    env.M.onUpdate(12)
    assertEq(lines(), 0)
    env.fire("cnr_countdown", {seconds = 3})
    env.M.onUpdate(3)
    env.fire("cnr_runnerGo", {headStartSeconds = 7})
    env.M.onUpdate(1.75)
    assertEq(lines(), 0)
    env.M.onUpdate(0.25)
    assert(lines() > 0)
    local drawn = lines()
    env.M.onUpdate(4.75)
    assertEq(lines(), drawn)
    env.M.onUpdate(0.25)
    assert(lines() > drawn)
  end)
end)

test("turning lightning off cancels the current flash and preserves its thunder", function()
  withThunder(function(env, events, glow)
    chaseWith(env, thunderSky(0))
    env.M.onUpdate(events[1].at)
    assertEq(env.sky.objects.cnr_lightning_flash ~= nil, true)
    local drawn = glow()
    assertEq(drawn > 0, true)
    assert(boltRods(env) > 0)
    env.M.ui({action = "setting", key = "lightning", value = false})
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(boltRods(env), 0)
    assertEq(env.written["settings/cnr_settings.json"].lightning, false)
    assertEq(env.hud().settings.lightning, false)
    assertEq(env.hud().settings.sound, false)
    env.M.ui({action = "setting", key = "lightning", value = true})
    local nextPulse = events[1].pulses[2].start + 0.01
    env.M.onUpdate(nextPulse)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(glow(), drawn)
    env.M.ui({action = "setting", key = "lightning", value = false})
    env.M.onUpdate(events[1].range / 343 + 0.01 - nextPulse)
    assertEq(thunderPlays(env), 1)
    assertEq(env.sky.objects.cnr_thunder_1.playing, true)
    local now = events[1].at + events[1].range / 343 + 0.01
    env.M.onUpdate(events[2].at - now)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    env.M.ui({action = "setting", key = "lightning", value = true})
    local pulse = events[2].pulses[2].start + 0.01
    env.M.onUpdate(pulse)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(glow(), drawn)
    env.M.onUpdate(events[3].at - events[2].at - pulse + 0.001)
    assertEq(env.sky.objects.cnr_lightning_flash ~= nil, true)
    assertEq(glow() > drawn, true)
  end)
end)

test("same-seed sky and repeated setup keep the schedule and pending thunder", function()
  withThunder(function(env, expected)
    local strikes = require("arcade/strikes")
    local between, observed = strikes.between, {}
    strikes.between = function(...)
      local events = between(...)
      for _, event in ipairs(events) do observed[#observed + 1] = event end
      return events
    end
    chaseWith(env, thunderSky(0))
    env.M.onUpdate(expected[1].at + 0.001)
    env.fire("cnr_sky", thunderSky(0))
    chaseWith(env, thunderSky(0))
    local delay = expected[1].range / 343 + 0.01
    env.M.onUpdate(delay)
    assertEq(thunderPlays(env), 1)
    env.M.onUpdate(100 - expected[1].at - 0.001 - delay)
    assertEq(#observed, #expected)
    for i, e in ipairs(expected) do
      assertEq(observed[i].at, e.at)
      assertEq(observed[i].shapeSeed, e.shapeSeed)
    end
  end)
end)

test("light, emitter and pending thunder are discarded when their round or seed ends", function()
  local exits = {
    result = function(env) env.fire("cnr_roundEnd", {reason = "called", runnerId = 2}) end,
    leave = function(env) env.M.onBeamMPServerLeave() end,
    mission = function(env) env.M.onClientEndMission() end,
    unload = function(env) env.M.onExtensionUnloaded() end,
    unseeded = function(env) env.fire("cnr_sky", {weather = "thunderstorm"}) end,
    replacement = function(env) env.fire("cnr_sky", {weather = "clear", lightningSeed = 12}) end,
    prep = function(env)
      local d = copy(SETUP)
      d.sky = thunderSky()
      env.fire("cnr_roundSetup", d)
    end,
    missingSky = function(env) chaseWith(env, nil) end,
  }
  for name, exit in pairs(exits) do
    withThunder(function(env, events, glow)
      chaseWith(env, thunderSky(0))
      env.M.onUpdate(events[1].at)
      env.M.onUpdate(events[2].at - events[1].at + 0.001)
      assertEq(env.sky.objects.cnr_lightning_flash ~= nil, true, name)
      assertEq(env.sky.objects.cnr_thunder_1 ~= nil, true, name)
      assert(boltRods(env) > 0, name)
      local drawn = glow()
      exit(env)
      env.M.onUpdate(0.01)
      assertEq(env.sky.objects.cnr_lightning_flash, nil, name)
      assertEq(env.sky.objects.cnr_thunder_1, nil, name)
      assertEq(boltRods(env), 0, name)
      env.M.onUpdate(30)
      assertEq(thunderPlays(env), 1, name)
      assertEq(glow(), drawn, name)
    end)
  end
end)

local function withBridge(fn)
  withThunder(function(env, _, glow)
    local camera, cast = core_camera, castRayStatic
    local pos, rays = vec3(0, 0, 0), 0
    _G.core_camera = {getPosition = function() return pos end}
    _G.castRayStatic = function(origin, direction, distance)
      if direction.z == 1 and distance == 12 then
        rays = rays + 1
        if origin.x >= 4 then return 5 end
      end
      return distance
    end
    local ok, err = pcall(function()
      local sky = thunderSky(9.865, 700, 10, 10)
      chaseWith(env, sky)
      env.M.onUpdate(0.01)
      assertEq(rays, 1)
      fn(env, pos, function() return rays end, glow)
    end)
    _G.core_camera, _G.castRayStatic = camera, cast
    assert(ok, err)
  end)
end

test("the first flash checks the moved camera under a bridge before rain's next poll", function()
  withBridge(function(env, pos, rays, glow)
    pos.x = 7
    env.M.onUpdate(0.13)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(glow(), 0)
    assertEq(rays(), 4)
    env.M.onUpdate(6)
    assertEq(thunderPlays(env), 1)
  end)
end)

test("entering a roofed area in a dark gap removes the scene before the return pulse", function()
  withBridge(function(env, pos, rays, glow)
    env.M.onUpdate(0.13)
    assert(env.sky.objects.cnr_lightning_flash)
    local drawn = glow()
    assert(drawn > 0)
    assertEq(rays(), 1)
    pos.x = 7
    env.M.onUpdate(0.07)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(boltRods(env), 0)
    assertEq(rays(), 4)
    env.M.onUpdate(0.048)
    assertEq(env.sky.objects.cnr_lightning_flash, nil)
    assertEq(glow(), drawn)
    env.M.onUpdate(6)
    assertEq(thunderPlays(env), 1)
  end)
end)

test("unavailable or failing roof rays at the moved camera suppress the flash and preserve thunder", function()
  for _, failure in ipairs({"missing", "thrown"}) do
    withBridge(function(env, pos, _, glow)
      pos.x = 7
      if failure == "missing" then _G.castRayStatic = nil
      else _G.castRayStatic = function() error("ray unavailable") end end
      env.M.onUpdate(0.13)
      assertEq(env.sky.objects.cnr_lightning_flash, nil, failure)
      assertEq(glow(), 0)
      env.M.onUpdate(6)
      assertEq(thunderPlays(env), 1)
    end)
  end
end)

test("a moving camera on a rain poll and an open pulse shares the one roof sample", function()
  withBridge(function(env, pos, rays, glow)
    pos.y = 7
    env.M.onUpdate(0.25)
    assertEq(rays(), 2)
    assertEq(env.sky.objects.cnr_lightning_flash.fields.isEnabled, "1")
    assert(glow() > 0)
    local strikeY = env.sky.objects.cnr_lightning_flash.pos.y
    pos.y = 8
    env.M.onUpdate(0.01)
    assertEq(rays(), 3)
    assertEq(env.sky.objects.cnr_lightning_flash.pos.y, strikeY)
    env.M.onUpdate(0.01)
    assertEq(rays(), 3)
  end)
end)

do
local function sightFixture()
  local env = bootClient()
  local camera = { mode = "orbit", direction = vec3(0, 1, 0) }
  core_camera.getActiveCamName = function(player)
    assertEq(player, 0)
    return camera.mode
  end
  core_camera.getForward = function() return camera.direction end
  core_environment.getFogDensity = function() return 0.0004, {} end
  local rays = {}
  local sight = require("copsAndRobbers/sight")
  local visible = sight.visible
  sight.visible = function(eye, runner, dir, meters, cast)
    return visible(eye, runner, dir, meters, function(origin, direction, length)
      rays[#rays + 1] = origin
      return cast(origin, direction, length)
    end)
  end
  return env, camera, rays
end

local function sample(env)
  env.tick(0.25, 0.25)
end

local function reportsSince(env, cursor)
  local reports = {}
  for i = cursor + 1, #env.sent do
    local packet = env.sent[i]
    if packet.ev == "cnr_sight" then
      local slot = packet.data.aiId or "human"
      assertEq(reports[slot], nil, "duplicate observation for " .. slot)
      reports[slot] = packet.data
    end
  end
  return reports
end

test("a cop reports a brief sighting as soon as their late VID is confirmed after GO", function()
  local env = bootClient()
  local resolve = MPVehicleGE.getVehicleByGameID
  MPVehicleGE.getVehicleByGameID = function() end
  copInChase(env)
  sample(env)
  assertEq(env.lastSent("cnr_myVehicle"), nil)
  MPVehicleGE.getVehicleByGameID = resolve
  sample(env)
  local vid = env.lastSent("cnr_myVehicle").vid
  local cursor = #env.sent
  env.fire("cnr_roundCars", {keys={"2-0", "1-" .. vid}})
  sample(env)
  local report = reportsSince(env, cursor).human
  assertEq(report and report.seen, true)
  cursor = #env.sent
  env.fire("cnr_roundCars", {keys={"1-" .. vid, "2-0"}})
  env.fire("cnr_roundCars", {keys={"1-" .. vid, "2-0", "3-7"}})
  sample(env)
  assertEq(reportsSince(env, cursor).human, nil)
  env.blockAt = 5
  sample(env)
  assertEq(reportsSince(env, cursor).human.seen, false)
end)

test("runner registration changes between frames renew sight even with a reused GE object ID", function()
  local env = bootClient()
  copInChase(env)
  env.fire("cnr_roundCars", {keys={"1-100", "2-0"}})
  sample(env)
  assertEq(env.lastSent("cnr_sight").seen, true)
  for _, newKey in ipairs({"2-0", "2-1"}) do
    local cursor = #env.sent
    if newKey == "2-0" then env.fire("cnr_roundCars", {keys={"1-100"}}) end
    env.objects[300]:delete()
    env.addObject(300, vec3(0, 120, 0))
    env.mpVehicles[newKey] = {gameVehicleID=300, isSpawned=true}
    env.fire("cnr_roundCars", {keys={"1-100", newKey}})
    sample(env)
    local row = reportsSince(env, cursor).human
    assertEq(row and row.seen, true, newKey)
  end
end)

test("malformed optional instances preserve keys-only sight registration", function()
  local env = bootClient()
  copInChase(env)
  env.fire("cnr_roundCars", {keys={}})
  local cursor = #env.sent
  env.fire("cnr_roundCars", {keys={"1-100", "2-0"}, instances=true})
  sample(env)
  local report = reportsSince(env, cursor).human
  assertEq(report and report.seen, true)
  assertEq(report.runnerInstance, nil)
end)

test("a new instance of the same runner car renews the human sight report", function()
  local env = bootClient()
  copInChase(env)
  for _, instance in ipairs({7, 8}) do
    local cursor = #env.sent
    env.fire("cnr_roundCars", {keys={"1-100", "2-0"}, instances={["2-0"]=instance, ["1-100"]=42}})
    sample(env)
    local report = reportsSince(env, cursor).human
    assertEq(report and report.seen, true)
    assertEq(report.runnerInstance, instance)
  end
end)

test("attached driving views look down the side street from the assigned car", function()
  withCamera(function(free)
    local env, camera, rays = sightFixture()
    copInChase(env)
    env.veh.pos = vec3(0, 0, 0)
    env.objects[300].pos = vec3(290, 0, 0)
    local previous
    local function check(seen, count)
      local cursor, before = countSentEv(env, "cnr_sight"), #rays
      sample(env)
      assertEq(countSentEv(env, "cnr_sight"), cursor + (previous == seen and 0 or 1), camera.mode)
      assertEq(env.lastSent("cnr_sight").seen, seen, camera.mode)
      assertEq(#rays - before, count, camera.mode)
      if count > 0 then assertNear(rays[before + 1]:distance(vec3(0, 0, 1.2)), 0, 1e-6) end
      previous = seen
    end
    check(false, 0)
    camera.direction = vec3(1, 0, 0)
    for _, mode in ipairs({"orbit", "chase", "driver", "occupant.driver", "onboard.hood"}) do
      camera.mode = mode
      check(true, 2)
    end
    for _, mode in ipairs({"path", "map", "cinematic", "relative", "unknown"}) do
      camera.mode = mode
      check(false, 0)
    end
    camera.mode, free.free = "orbit", true
    check(false, 0)
    free.free = false
    env.player = env.addObject(301, vec3(100, 0, 0))
    check(false, 0)
    env.player = env.veh
    env.cameraPos, env.blockAt = vec3(10, 0, 3), 5
    check(false, 3)
    env.blockAt = nil
    camera.direction = vec3(0.0001, 0, 1)
    check(false, 0)
    core_camera.getActiveCamName = function() error("mode unavailable") end
    camera.direction = vec3(1, 0, 0)
    check(false, 0)
  end)
end)

test("a rear mirror follows the assigned car while a turned camera can look farther", function()
  withCamera(function()
    local env, camera = sightFixture()
    copInChase(env)
    env.veh.pos = vec3(0, 0, 0)
    local function check(x, y, dx, dy, expected)
      env.objects[300].pos, camera.direction = vec3(x, y, 0), vec3(dx, dy, 0)
      sample(env)
      assertEq(env.lastSent("cnr_sight").seen, expected)
    end
    check(0, -180, 0, 1, true)
    env.blockAt = 1
    check(0, -180, 0, 1, false)
    env.blockAt = nil
    check(0, -260, 0, 1, false)
    check(0, -260, 0, -1, true)
    check(180, 0, -1, 0, false)
    env.veh.getDirectionVector = function() return nil end
    check(0, -180, 0, 1, false)
    check(0, 260, 0, 1, true)
  end)
end)

test("ground sight uses inclusive eye-centre 3D range and guarded two-way rays to three points", function()
  bootClient()
  local sight = require("copsAndRobbers/sight")
  local eye, target, heading = vec3(0, 0, 0), vec3(0, 10, 0.2), vec3(0, 1, 0)
  local points, blockReturn = {}, false
  local function cast(origin, dir, len)
    assertNear(origin.z, 1.2, 1e-8)
    local other = origin + dir * len
    points[#points + 1] = string.format("%.0f>%.0f", origin.y, other.y)
    return (origin.y == 8 and not blockReturn or origin.y == 0 and other.y == 8) and len - 0.5 or len - 0.51
  end
  assertEq(sight.visible(eye, target, heading, 10, cast), true)
  assertEq(table.concat(points, ","), "0>10,0>12,0>8,8>0")
  blockReturn = true
  assertEq(sight.visible(eye, target, heading, 10, cast), false)
  for _, p in ipairs({vec3(0, 10.001, 0.2), vec3(0, 9, 10), vec3(0/0, 0, 0)}) do
    local n = #points
    assertEq(sight.visible(eye, p, heading, 10, cast), false)
    assertEq(#points, n)
  end
  assertEq(sight.visible(nil, target, heading, 10, cast), false)
  assertEq(sight.visible(eye, nil, heading, 10, cast), false)
  for _, bad in ipairs({function() end, function() error("bad cast") end, function() return math.huge end, function() return 0/0 end}) do
    assertEq(sight.visible(eye, target, heading, 10, bad), false)
  end
  assertEq(sight.visible(eye, target, heading, 10, nil), false)
end)

test("unreadable positions miss and an unreadable camera vector uses the assigned car heading", function()
  withCamera(function()
    local env, camera = sightFixture()
    local sight = require("copsAndRobbers/sight")
    local unreadable = setmetatable({}, {__index = function() error("engine vector expired") end})
    local eye = vec3(0, 0, 0)
    for _, value in ipairs({unreadable, io.stdout}) do
      local casts = 0
      assertEq(sight.visible(eye, value, vec3(0, 1, 0), 400, function() casts = casts + 1; return 1000 end), false)
      assertEq(casts, 0)
      camera.direction = value
      local gaze, heading = sight.lookDirection(env.veh, true)
      assertEq(gaze:distance(heading), 0)
      assertEq(heading.y, 1)
    end
  end)
end)

test("only a live GE object for the registered remote round car permits clearance work", function()
  withCamera(function()
    local env, _, rays = sightFixture()
    copInChase(env)
    env.veh.pos = vec3(0, 0, 0)
    env.addObject(301, vec3(0, 50, 0))
    env.mpVehicles["2-1"] = {gameVehicleID = 301, isSpawned = true}
    env.mpPlayers[2] = {activeVehicleID = "2-1"}
    local function check(keys, seen, casts)
      env.fire("cnr_roundCars", {keys = keys})
      local before = #rays
      sample(env)
      assertEq(env.lastSent("cnr_sight").seen, seen)
      assertEq(#rays - before, casts)
    end
    check({}, false, 0)
    check({"2-0"}, true, 2)
    env.mpVehicles["2-0"].isSpawned = false
    check({"2-0"}, false, 0)
    env.mpVehicles["2-0"].isSpawned, env.mpVehicles["2-0"].isDeleted = true, true
    check({"2-0"}, false, 0)
    env.mpVehicles["2-0"].isDeleted, env.objects[300] = nil, nil
    check({"2-0"}, false, 0)
    check({}, false, 0)
  end)
end)

test("personal placement, repaint and rebuild bind sight even after a seat change", function()
  withCamera(function()
    for _, kind in ipairs({"replace", "spawn", "cnr_paint", "cnr_rebuild", "failed", "destroyed", "pending"}) do
      local env, _, rays = sightFixture()
      local assigned = env.addObject(350, vec3(12, 0, 0))
      if kind == "spawn" then env.objects[100] = nil end
      core_vehicles.replaceVehicle = function() return assigned end
      if kind == "pending" then MPVehicleGE.getVehicleByGameID = function() end end
      copInChase(env)
      if kind == "spawn" then assigned = env.spawned[1].veh end
      if kind == "cnr_paint" or kind == "cnr_rebuild" then
        assigned = env.addObject(351, vec3(12, 0, 0))
        env.fire(kind, {config = {parts = {}}, color = {r = 0, g = 1, b = 0}})
      elseif kind == "failed" then
        core_vehicles.replaceVehicle = function() end
        env.fire("cnr_paint", {color = {r = 0, g = 1, b = 0}})
      elseif kind == "pending" or kind == "destroyed" then
        assigned:delete()
        env.M.onVehicleDestroyed(assigned.id)
        env.addObject(assigned.id, vec3(12, 0, 0))
        MPVehicleGE.getVehicleByGameID = function(id) return {serverVehicleString = "1-" .. id} end
      end
      assigned.pos = vec3(12, 0, 0)
      env.player = env.addObject(345, vec3(800, 800, 0))
      sample(env)
      local live = kind ~= "failed" and kind ~= "destroyed" and kind ~= "pending"
      assertEq(env.lastSent("cnr_sight").seen, live, kind)
      if live then assertEq(rays[1].x, 12, kind) else assertEq(#rays, 0, kind) end
      if kind == "pending" then assertEq(env.lastSent("cnr_myVehicle"), nil) end
    end
  end)
end)

for _, loss in ipairs({"destruction", "failed repaint", "pending disappearance"}) do
  test("public sight waits for a fresh registration after " .. loss, function()
    withCamera(function()
      local env, _, rays = sightFixture()
      if loss == "pending disappearance" then MPVehicleGE.getVehicleByGameID = function() end end
      copInChase(env)
      env.veh.pos = vec3(0, 0, 0)
      env.mpVehicles["1-0"] = {gameVehicleID = 100, isSpawned = true}
      env.fire("cnr_roundCars", {keys = {"1-0", "2-0"}})
      sample(env)
      assertEq(env.lastSent("cnr_sight").seen, true)
      local before = #rays
      if loss == "failed repaint" then
        core_vehicles.replaceVehicle = function() return nil end
        env.fire("cnr_paint", {color = {r = 0, g = 1, b = 0}})
        env.tick(2, 0.25)
        assertEq(env.lastSent("cnr_sight").seen, false)
      end
      env.veh:delete()
      if loss == "pending disappearance" then
        sample(env)
        assertEq(env.lastSent("cnr_myVehicle"), nil)
      else
        env.M.onVehicleDestroyed(100)
      end
      env.player = env.addObject(100, vec3(10, 0, 0))
      env.tick(2, 0.25)
      assertEq(env.lastSent("cnr_sight").seen, false)
      assertEq(#rays, before)
      env.mpVehicles["1-7"] = {gameVehicleID = 100, isSpawned = true}
      env.fire("cnr_roundCars", {keys = {"1-7", "2-0"}})
      env.tick(1, 0.25)
      assertEq(env.lastSent("cnr_sight").seen, true)
      assertEq(rays[before + 1].x, 10)
    end)
  end)
end

local function practice(env, role, maximum, lateSetup)
  local setup = aiOnlySetup()
  setup.sightMaxMeters, setup.aiOnly = maximum, role == "watch"
  local sky = {time = "noon", weather = "clear"}
  if role == "watch" then
    spectate(env, {runnerId = -10, sky = sky})
  else
    local d = copy(SETUP)
    d.practice, d.role, d.inPlace, d.sky = true, role, true, sky
    d.sightMaxMeters = 0
    d.runnerId = role == "runner" and 1 or -10
    setup.runnerId = d.runnerId
    table.remove(setup.ai, role == "runner" and 1 or 3)
    env.fire("cnr_roundSetup", d)
  end
  if not lateSetup then env.fire("cnr_setupAI", setup) end
  env.tick(1, 0.25)
  return setup
end

local function registered(env)
  local result = {}
  for _, e in ipairs(env.sent) do
    if e.ev == "cnr_aiVehicles" then
      for _, item in ipairs(e.data.ai) do result[item.id] = item end
    end
  end
  return result
end

test("Practice setup keeps locally issued AI instances ahead of a lower server floor", function()
  local env = bootClient()
  local setup = practice(env, "runner", 400, true)
  setup.instanceFloor = 8
  env.fire("cnr_setupAI", setup)
  sample(env)
  local first = registered(env)
  local highest = math.max(first[-11].instance, first[-12].instance)
  assert(math.min(first[-11].instance, first[-12].instance) > 8)
  env.fire("cnr_setupAI", setup)
  sample(env)
  local nextCars = registered(env)
  assert(math.min(nextCars[-11].instance, nextCars[-12].instance) > highest)
end)

test("a Practice human cop's registration renews only their sight report", function()
  local env = bootClient()
  practice(env, "cop", 400)
  local runner, cop = env.spawned[1].veh, env.spawned[2].veh
  runner.pos = vec3(0, 90, 0)
  env.veh.pos, cop.pos = vec3(0, 0, 0), vec3(0, 0, 0)
  env.fire("cnr_release", {})
  sample(env)
  local aiId = -11
  assertEq(reportsSince(env, 0)[aiId].seen, true)
  local cursor = #env.sent
  env.fire("cnr_roundCars", {keys={"1-100"}})
  sample(env)
  local rows = reportsSince(env, cursor)
  assertEq(rows.human and rows.human.seen, true)
  assertEq(rows[aiId], nil)
  cursor = #env.sent
  env.tick(4.75, 0.25)
  assertEq(reportsSince(env, cursor)[aiId].seen, true)
  assertEq(reportsSince(env, cursor).human, nil)
end)

test("confirming a human Practice runner renews sight for every registered AI cop", function()
  local env = bootClient()
  practice(env, "runner", 400)
  env.veh.pos = vec3(0, 30, 0)
  for _, car in ipairs(env.spawned) do car.veh.pos = vec3(0, 0, 0) end
  env.fire("cnr_release", {})
  sample(env)
  local cursor = #env.sent
  env.fire("cnr_roundCars", {keys={"1-100"}})
  sample(env)
  local rows = reportsSince(env, cursor)
  for _, id in ipairs({-11, -12}) do assertEq(rows[id] and rows[id].seen, true) end
end)

test("watching Practice reports independent AI sight changes, keepalives and disappearance", function()
  withCamera(function()
    local env = sightFixture()
    practice(env, "watch", 400)
    local runner, cop, partner = env.spawned[1].veh, env.spawned[2].veh, env.spawned[3].veh
    runner.pos, cop.pos, partner.pos = vec3(0, 290, 0), vec3(0, 0, 0), vec3(0, 580, 0)
    env.fire("cnr_runnerGo", {headStartSeconds = 5})
    sample(env)
    assertEq(countSentEv(env, "cnr_sight"), 0)
    local ids, cursor = registered(env), #env.sent
    local function check(elapsed, first, second)
      env.tick(elapsed, 0.25)
      local reports = reportsSince(env, cursor)
      for id, name in pairs({[-11] = "first", [-12] = "second"}) do
        local seen = first
        if name == "second" then seen = second end
        local row = reports[id]
        assertEq(row and row.seen, seen, name)
        if row then assert(row.instance > 0); assertEq(row.instance, ids[id].instance) end
      end
      assertEq(reports.human, nil)
      cursor = #env.sent
    end
    env.fire("cnr_release", {})
    check(0.25, true, false)
    partner.direction = vec3(0, -1, 0)
    check(0.25, nil, true)
    check(4.5, nil, nil)
    check(0.25, true, nil)
    check(0.25, nil, true)
    cop:delete()
    env.M.onVehicleDestroyed(cop.id)
    env.addObject(cop.id, vec3(0, 0, 0))
    check(0.25, false, nil)
  end)
end)

test("AI mirrors follow each car heading and ignore the issuer camera", function()
  withCamera(function()
    local env, camera = sightFixture()
    practice(env, "watch", 400)
    local runner, cop = env.spawned[1].veh, env.spawned[2].veh
    cop.pos, runner.pos = vec3(0, 0, 0), vec3(0, -180, 0)
    env.fire("cnr_release", {})
    local cursor = #env.sent
    sample(env)
    assertEq(reportsSince(env, cursor)[-11].seen, true)
    camera.direction = vec3(0, -1, 0)
    runner.pos = vec3(0, -210, 0)
    cursor = #env.sent
    sample(env)
    assertEq(reportsSince(env, cursor)[-11].seen, false)
    cursor = #env.sent
    cop.direction = camera.direction
    sample(env)
    assertEq(reportsSince(env, cursor)[-11].seen, true)
  end)
end)

test("a late AI observer or target registers before the next acquisition, including after rebuild", function()
  withCamera(function()
    for _, late in ipairs({-10, -11, "rebuild"}) do
      local env = sightFixture()
      local held = late == -11 and 202 or late == -10 and 201 or nil
      MPVehicleGE.getVehicleByGameID = function(id)
        if id ~= held then return {serverVehicleString = "1-" .. id} end
      end
      practice(env, late == "rebuild" and "cop" or "watch", 400)
      local runner, cop = env.spawned[1].veh, env.spawned[2].veh
      runner.pos, cop.pos = vec3(0, 290, 0), vec3(0, 0, 0)
      env.fire("cnr_release", {})
      local observer = late == "rebuild" and "human" or -11
      if late == "rebuild" then
        env.veh.pos = cop.pos
        local before = #env.sent
        sample(env)
        assertEq(reportsSince(env, before).human.seen, true)
        env.fire("cnr_rebuild", {rebuild = 2, config = {parts = {}}})
        local ai = require("copsAndRobbers/ai")
        held = ai.runnerObject():getID()
        ai.runnerObject().pos = vec3(0, 290, 0)
      end
      local cursor = #env.sent
      env.tick(0.5, 0.25)
      local row = reportsSince(env, cursor)[observer]
      if late == -11 then assertEq(row, nil) else assertEq(row and row.seen, false) end
      held = nil
      cursor = #env.sent
      sample(env)
      local regIndex, sightIndex
      for i = cursor + 1, #env.sent do
        local e = env.sent[i]
        if e.ev == "cnr_aiVehicles" then
          for _, item in ipairs(e.data.ai) do
            if item.id == (late == -11 and -11 or -10) then regIndex = i end
          end
        elseif e.ev == "cnr_sight" and (e.data.aiId or "human") == observer and e.data.seen then sightIndex = i end
      end
      assert(regIndex and sightIndex and regIndex < sightIndex, tostring(late))
    end
  end)
end)

test("Practice cops chase the assigned human runner through cover and seat changes", function()
  withCamera(function()
    for _, case in ipairs({{400, false}, {0, false}, {400, true}}) do
      local env = sightFixture()
      local maximum, late = case[1], case[2]
      local setup = practice(env, "runner", maximum, late)
      local runner = env.veh
      env.player = env.addObject(333, vec3(900, 0, 0))
      env.fire("cnr_release", {})
      if late then env.fire("cnr_setupAI", setup) end
      runner.pos = vec3(0, 90, 0)
      local cursors = {}
      for i, spawn in ipairs(env.spawned) do
        spawn.veh.pos = vec3(0, 0, 0)
        local targets = targetsOf(spawn.veh)
        assertEq(targets[#targets], runner.id)
        assert(table.concat(spawn.veh.commands, "\n"):find('ai.setMode("chase")', 1, true))
        cursors[i] = #spawn.veh.commands
      end
      for _, seen in ipairs({true, false, true}) do
        env.blockAt = nil
        if not seen then env.blockAt = 1 end
        local cursor = #env.sent
        sample(env)
        local reports = reportsSince(env, cursor)
        assertEq(reports.human, nil)
        for _, slot in ipairs({-11, -12}) do
          if maximum > 0 then assertEq(reports[slot].seen, seen) else assertEq(reports[slot], nil) end
        end
      end
      for i, spawn in ipairs(env.spawned) do
        for n = cursors[i] + 1, #spawn.veh.commands do
          assert(not spawn.veh.commands[n]:match("^ai%.set"))
        end
      end
      env.fire("cnr_penalty", {aiId = -11})
      env.fire("cnr_penaltyEnd", {aiId = -11})
      local resumed = targetsOf(env.spawned[1].veh)
      assertEq(resumed[#resumed], runner.id)
    end
  end)
end)

test("Practice shares runner conditions and lighting and gives rebuilt cars new serials", function()
  withCamera(function()
    local env, camera, rays = sightFixture()
    practice(env, "cop", 400)
    local conditions = require("copsAndRobbers/sightConditions")
    local street = require("arcade/streetLights")
    local calls, lights = 0, 0
    local day = 1
    conditions.sample = function(runner)
      calls = calls + 1
      assertEq(runner, require("copsAndRobbers/ai").runnerObject())
      return day, false, 0.0004, 1
    end
    street.strength = function(center)
      lights = lights + 1
      assertEq(center.z, 1)
      return 0
    end
    local runner, partner = env.spawned[1].veh, env.spawned[2].veh
    env.veh.pos, partner.pos, runner.pos = vec3(0, 0, 0), vec3(0, 0, 0), vec3(290, 0, 0)
    partner.direction = vec3(1, 0, 0)
    env.fire("cnr_release", {})
    local cursor = #env.sent
    sample(env)
    local rows = reportsSince(env, cursor)
    assertEq(rows[-11].seen, true); assertEq(rows.human.seen, false)
    assertEq(calls, 1); assertEq(lights, 0)
    cursor = #env.sent
    camera.direction = partner.direction
    sample(env)
    rows = reportsSince(env, cursor)
    assertEq(rows.human.seen, true); assertEq(rows[-11], nil)
    assertEq(calls, 2); assertEq(lights, 0)
    day = 0
    runner.pos = vec3(70, 0, 0)
    sample(env)
    assertEq(calls, 3); assertEq(lights, 1)
    runner.pos = vec3(900, 0, 0)
    local before = #rays
    cursor = #env.sent
    sample(env)
    rows = reportsSince(env, cursor)
    assertEq(rows.human.seen, false); assertEq(rows[-11].seen, false)
    assertEq(calls, 3); assertEq(lights, 1); assertEq(#rays, before)
    local ids = registered(env)
    local highest = math.max(ids[-10].instance, ids[-11].instance)
    cursor = #env.sent
    env.fire("cnr_rebuild", {config = {parts = {}}, rebuild = 2})
    sample(env)
    rows = reportsSince(env, cursor)
    local newIds = registered(env)
    for _, slot in ipairs({-10, -11}) do assert(newIds[slot].instance > highest) end
    assertEq(rows.human.seen, false); assertEq(rows[-11].instance, newIds[-11].instance)
    assertEq(rows[-11].seen, false)
    require("copsAndRobbers/ai").runnerObject():delete()
    sample(env)
    assertEq(calls, 3); assertEq(lights, 1); assertEq(#rays, before)
    env.fire("cnr_roundEnd", {reason = "cancelled"})
    cursor = #env.sent
    spectate(env, {phase = "running"})
    env.tick(6, 0.25)
    assertEq(next(reportsSince(env, cursor)), nil)
    env.fire("cnr_roundEnd", {reason = "cancelled"})
    env.fire("cnr_parkBystanderCars", {on = true})
    env.tick(6, 0.25)
    assertEq(next(reportsSince(env, cursor)), nil)
  end)
end)

test("streetlight discovery pauses across idle rounds and is cleared at each mission exit", function()
  for _, exit in ipairs({"onClientEndMission", "onBeamMPServerLeave", "onExtensionUnloaded"}) do
    withCamera(function()
      local env = sightFixture()
      local street = require("arcade/streetLights")
      local advances, scans = 0, 0
      local advance, find = street.advance, scenetree.findClassObjects
      street.advance = function() advances = advances + 1; advance() end
      scenetree.findClassObjects = function(class)
        if class == "TSStatic" then scans = scans + 1 end
        return find and find(class) or {}
      end
      local function setup(maximum)
        local d = copy(SETUP)
        d.sightMaxMeters = maximum
        env.fire("cnr_roundSetup", d)
        sample(env)
      end
      setup(0)
      assertEq(advances, 0); assertEq(scans, 0)
      env.fire("cnr_roundEnd", {reason = "cancelled"})
      spectate(env)
      sample(env)
      env.fire("cnr_roundEnd", {reason = "cancelled"})
      env.fire("cnr_parkBystanderCars", {on = true})
      sample(env)
      assertEq(advances, 0); assertEq(scans, 0)
      env.fire("cnr_parkBystanderCars", {on = false})
      setup(400)
      assertEq(advances, 1); assertEq(scans, 1)
      env.fire("cnr_roundEnd", {reason = "cancelled"})
      sample(env)
      assertEq(advances, 1)
      setup(400)
      assertEq(advances, 2); assertEq(scans, 1)
      env.M[exit]()
      street.beginMissionIndex()
      assertEq(scans, 2, exit)
    end)
  end
end)
end
