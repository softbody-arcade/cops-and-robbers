dofile("tests/client_trace.lua")

local HELP_FILE = "settings/cnr_help_seen.json"

local function service(env)
  return assert(env.manager.apps, "manager did not publish the apps service")
end

local function placeApps(env)
  env.tick(4, 0.5)
  assertEq(#env.layouts.disk[env.layouts.name].apps, 2)
  return env.layouts
end

test("a failed layout removal is retried at the next reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function() error("layout is busy") end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 2)
  layouts.api.saveLayout = save
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 0)
end)

test("an edited layout counts as removed", function()
  local layouts = fakeLayouts()
  local current = layouts.api.getCurrentLayout
  layouts.api.getCurrentLayout = function()
    local layout = current()
    layout.userFileExists = false
    return layout
  end
  local env = bootClient({ layouts = layouts, files = {
    ["/settings/ui_apps/originalLayouts/beammp.uilayout.json"] = { apps = {} },
  } })
  placeApps(env)
  local resets = 0
  layouts.api.resetLayout = function()
    resets = resets + 1
    error("layout is busy")
  end
  service(env).leave()
  assertEq(resets, 1)
  layouts.disk[layouts.name].apps = { { appName = "speedometer" } }
  require("arcade/resets").reset()
  require("arcade/resets").reset()
  assertEq(resets, 1)
  assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
end)

test("a failed user-file removal stays pending", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
  placeApps(env)
  local remove = FS.removeFile
  FS.removeFile = function() error("file is busy") end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(#env.removedFiles, 0)
  FS.removeFile = remove
  require("arcade/resets").reset()
  assertEq(#env.removedFiles, 1)
  assertEq(env.removedFiles[1], layouts.name)
  require("arcade/resets").reset()
  assertEq(#env.removedFiles, 1)
end)

test("an unresolved layout removal is logged when the manager unloads", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  layouts.api.saveLayout = function() end
  local errors = {}
  log = function(level, tag, msg)
    if level == "E" and tag == "arcade" then errors[#errors + 1] = msg end
  end
  env.unload("arcade")
  assertEq(#layouts.disk[layouts.name].apps, 2)
  assert(table.concat(errors, "\n"):find(layouts.name, 1, true), "missing pending layout error")
end)

local function assertIdle(lines, action)
  local before = #lines
  local api = ui_appLayouts
  local available, current = api.getAvailableLayouts, api.getCurrentLayout
  local lookups = 0
  local function lookup()
    lookups = lookups + 1
    return {}
  end
  api.getAvailableLayouts, api.getCurrentLayout = lookup, lookup
  local ok, err = pcall(action)
  api.getAvailableLayouts, api.getCurrentLayout = available, current
  assert(ok, err)
  assertEq(lookups, 0)
  assertEq(#lines, before)
end

test("apps leave is idle with nothing placed and nothing pending", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local apps = service(env)
    env.manager.game.unloaded()
    assertIdle(lines, apps.leave)
  end })
end)

test("attach places the apps after the reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  env.manager.game.attach({})
  assertEq(#layouts.disk[layouts.name].apps, 0)
  local added = #layouts.added
  env.manager.game.setClock(3)
  service(env).update()
  assertEq(#layouts.disk[layouts.name].apps, 2)
  service(env).update()
  assertEq(#layouts.added, added + 2)
end)

test("help is read again while not seen", function()
  local files = {}
  local env = bootClient({ files = files })
  env.fire("cnr_mode", {})
  assertEq(env.reads[HELP_FILE], 1)
  env.fire("cnr_mode", {})
  assertEq(env.reads[HELP_FILE], 2)
  files[HELP_FILE] = { seen = true }
  env.fire("cnr_mode", {})
  assertEq(env.reads[HELP_FILE], 3)
  files[HELP_FILE] = nil
  env.fire("cnr_mode", {})
  assertEq(env.reads[HELP_FILE], 3)
end)

test("the route is cleared by apps leave", function()
  clientTraceRun({ effects = "full", steps = function(env)
    local apps = service(env)
    local target = vec3(10, 20, 0)
    apps.setRoute(target)
    assertEq(env.route, target)
    apps.leave()
    assertEq(env.route, nil)
  end })
end)

test("apps leave undoes what it holds", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  arcade.ui({ action = "toggleApp", name = "board" })
  assertEq(#layouts.disk[layouts.name].apps, 3)
  require("arcade/resets").leave()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(service(env).placed(), false)
end)

test("apps reset also clears its timestamps", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local apps = service(env)
  env.manager.game.setClock(100)
  apps.update()
  assertEq(apps.placed(), true)
  env.engineHook("onGameStateUpdate", {})
  require("arcade/resets").reset()
  env.manager.game.setClock(0)
  env.engineHook("onWorldReadyState", 2)
  env.manager.game.setClock(3)
  apps.update()
  assertEq(apps.placed(), true)
  env.manager.game.setClock(100)
  apps.update()
  env.engineHook("onGameStateUpdate", {})
  require("arcade/resets").reset()
  env.manager.game.setClock(97)
  env.engineHook("onWorldReadyState", 2)
  env.manager.game.setClock(100)
  apps.update()
  local layouts = env.layouts
  layouts.current = layouts.other
  env.manager.game.setClock(101)
  apps.update()
  assertEq(#layouts.disk[layouts.other].apps, 0)
end)

test("apps leave and reset are idle when nothing is held", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local apps = service(env)
    env.manager.game.unloaded()
    assertIdle(lines, apps.leave)
    assertIdle(lines, require("arcade/apps").reset)
  end })
end)

test("apps leave is idle after the game's normal cleanup", function()
  clientTraceRun({ effects = "full", steps = function(env, lines)
    local apps = service(env)
    local layouts = placeApps(env)
    env.fire("cnr_roundSetup", { role = "runner", runnerId = 1, model = "pickup", phase = "running" })
    env.fire("cnr_roundEnd", { reason = "called", runnerId = 1 })
    assertEq(#layouts.disk[layouts.name].apps, 2)
    env.serverLeave()
    assertEq(#layouts.disk[layouts.name].apps, 0)
    assertIdle(lines, apps.leave)
  end })
end)
