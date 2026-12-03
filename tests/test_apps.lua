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

test("a delayed Help dismissal preserves manual Help on the newly selected layout", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts })
  env.fire("cnr_mode", {})
  env.tick(4, 0.5)
  local apps = service(env)
  local howto = "copsAndRobbersHowToPlay"
  assertEq(apps.isOpen("howto"), true)
  local edited = layouts.api.getCurrentLayout()
  for i, app in ipairs(edited.apps) do
    if app.appName == howto then table.remove(edited.apps, i) break end
  end
  layouts.api.saveLayout(edited)
  env.manager.game.setClock(15)
  apps.update()
  assertEq(apps.dismissed("howto"), true)
  assertEq(env.hud().help.open, true)

  layouts.current = layouts.other
  layouts.api.saveLayout({ filename = layouts.other, apps = {
    { appName = howto, placement = { left = "7%" } },
    { appName = howto, settings = { cnrAutoPlaced = true } },
  } })
  env.tick(0.5)
  assertEq(env.hud().help.open, false)
  assertEq(env.written[HELP_FILE], nil)
  local entries = layouts.disk[layouts.other].apps
  assertEq(#entries, 1)
  assertEq(entries[1].placement.left, "7%")
  arcade.ui({ action = "help", open = false })
  assertEq(apps.isOpen("howto"), false)
  assertEq(env.written[HELP_FILE].seen, true)
end)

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

test("a filesystem exception during retry keeps pending removals for the next reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function() error("layout is busy") end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 2)

  layouts.api.saveLayout = save
  local fileExists = FS.fileExists
  FS.fileExists = function() error("filesystem is busy") end
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 2)

  FS.fileExists = fileExists
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 0)
end)

test("a failed explicit close retries on the layout where the player closed the panel", function()
  local layouts = fakeLayouts()
  local panel = "copsAndRobbersPanel"
  layouts.disk[layouts.name].apps = { { appName = panel } }
  layouts.disk[layouts.other].apps = { { appName = panel } }
  local env = bootClient({ layouts = layouts })
  local available = layouts.api.getAvailableLayouts
  layouts.api.getAvailableLayouts = function() error("layout list is busy") end
  arcade.ui({ action = "toggleApp", name = "panel" })
  assertEq(service(env).isOpen("panel"), true)

  layouts.current = layouts.other
  layouts.api.getAvailableLayouts = available
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(service(env).isOpen("panel"), true)
end)

test("a successful close with unreadable confirmation preserves a newly placed manual panel", function()
  local layouts = fakeLayouts()
  local panel = "copsAndRobbersPanel"
  local name = layouts.name
  layouts.disk[name].apps = {
    { appName = panel, placement = { width = "36em" } },
    { appName = "speedometer" },
  }
  local env = bootClient({ layouts = layouts })
  local save, read = layouts.api.saveLayout, jsonReadFile
  layouts.api.saveLayout = function(layout)
    local result = save(layout)
    if layout.filename == name then
      jsonReadFile = function(path)
        if path == name then
          jsonReadFile = read
          return nil
        end
        return read(path)
      end
      layouts.api.saveLayout = save
    end
    return result
  end
  arcade.ui({ action = "toggleApp", name = "panel" })
  assertEq(service(env).isOpen("panel"), false)
  layouts.api.saveLayout({ filename = name, apps = {
    { appName = "speedometer" },
    { appName = panel, placement = { width = "48em" } },
  } })

  service(env).leave()
  assertEq(#layouts.disk[name].apps, 2)
  assertEq(layouts.disk[name].apps[2].appName, panel)
  assertEq(layouts.disk[name].apps[2].placement.width, "48em")
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a failed close write retries removal of the original manual panel", function()
  local layouts = fakeLayouts()
  local panel = "copsAndRobbersPanel"
  local name = layouts.name
  layouts.disk[name].apps = { { appName = panel, placement = { width = "36em" } } }
  local env = bootClient({ layouts = layouts })
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function() error("layout is busy") end
  arcade.ui({ action = "toggleApp", name = "panel" })
  assertEq(service(env).isOpen("panel"), true)

  layouts.api.saveLayout = save
  table.insert(layouts.disk[name].apps, { appName = "speedometer" })
  service(env).leave()
  assertEq(#layouts.disk[name].apps, 1)
  assertEq(layouts.disk[name].apps[1].appName, "speedometer")
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a scan retry after close preserves a manual panel edited while the list was unavailable", function()
  local layouts = fakeLayouts()
  local name = layouts.name
  local panel = "copsAndRobbersPanel"
  layouts.disk[name].apps = { { appName = panel, placement = { width = "36em" } } }
  local env = bootClient({ layouts = layouts })
  local available = layouts.api.getAvailableLayouts
  layouts.api.getAvailableLayouts = function() error("layout list is busy") end
  arcade.ui({ action = "toggleApp", name = "panel" })
  layouts.api.saveLayout({ filename = name, apps = { { appName = panel, placement = { width = "48em" } } } })

  layouts.api.getAvailableLayouts = available
  service(env).leave()
  assertEq(#layouts.disk[name].apps, 1)
  assertEq(layouts.disk[name].apps[1].placement.width, "48em")
  assertEq(#require("arcade/apps").pending(), 0)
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

test("a renamed mod layout keeps its user file after a failed removal", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
  layouts.disk[layouts.name].title = "BeamMP"
  placeApps(env)
  FS.removeFile = function() error("file is busy") end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  layouts.disk[layouts.name].title = "My BeamMP layout"
  local removals = 0
  FS.removeFile = function()
    removals = removals + 1
    layouts.disk[layouts.name] = nil
    return 0
  end
  require("arcade/resets").reset()
  assertEq(removals, 0)
  assertEq(layouts.disk[layouts.name].title, "My BeamMP layout")
  assertEq(#require("arcade/apps").pending(), 0)
end)

for _, edited in ipairs({ false, true }) do
  local outcome = edited and "keeps the edited archive copy" or "deletes the unedited archive copy"
  test("a missing placement readback still " .. outcome, function()
    local layouts = fakeLayouts()
    local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
    layouts.disk[layouts.name].apps = { { appName = "speedometer" } }
    local save, read = layouts.api.saveLayout, jsonReadFile
    layouts.api.saveLayout = function(layout)
      local result = save(layout)
      jsonReadFile = function(name)
        if name == layouts.name then
          jsonReadFile = read
          if edited then layouts.disk[name].title = "My layout" end
          return nil
        end
        return read(name)
      end
      layouts.api.saveLayout = save
      return result
    end
    env.tick(4, 0.5)
    assertEq(layouts.userCopies[layouts.name], true)
    assertEq(#layouts.disk[layouts.name].apps, 3)
    service(env).leave()
    assertEq(layouts.userCopies[layouts.name], edited)
    if edited then
      assertEq(#layouts.disk[layouts.name].apps, 1)
      assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
      assertEq(layouts.disk[layouts.name].title, "My layout")
    else
      assertEq(env.removedFiles[1], layouts.name)
    end
  end)
end

local function versionedModLayout()
  local layouts = fakeLayouts()
  local name = layouts.name
  layouts.disk[name] = { apps = { { appName = "speedometer", placement = { left = "8%" } } } }
  local env = bootClient({ layouts = layouts, origins = { [name] = "/mods/beammp.zip" } })
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function(layout)
    if layout.filename == name then
      layout.version = layout.version or 4
      layout.removedApps = layout.removedApps or { tachometer = 2 }
      for _, app in ipairs(layout.apps) do
        if app.appName == "speedometer" then app.appVersion = 3 end
      end
    end
    save(layout)
  end
  return env, layouts
end

for _, missing in ipairs({ false, true }) do
  local whenSaved = missing and "with a missing first readback" or "with immediate readback"
  test("leave releases a mod layout after engine save normalization " .. whenSaved, function()
    local env, layouts = versionedModLayout()
    local name = layouts.name
    local read = jsonReadFile
    if missing then
      jsonReadFile = function(path)
        if path == name and layouts.userCopies[name] then
          jsonReadFile = read
          return nil
        end
        return read(path)
      end
    end
    env.tick(4, 0.5)
    assertEq(layouts.disk[name].version, 4)
    assertEq(layouts.disk[name].apps[1].appVersion, 3)
    assertEq(layouts.userCopies[name], true)
    service(env).leave()
    assertEq(#layouts.disk[name].apps, 1)
    assertEq(layouts.userCopies[name], false)
    assertEq(env.removedFiles[1], name)
  end)
end

test("a host edit during a normalized save preserves the user copy", function()
  local env, layouts = versionedModLayout()
  local name = layouts.name
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function(layout)
    save(layout)
    layouts.disk[name].title = "My layout"
    layouts.api.saveLayout = save
  end
  env.tick(4, 0.5)
  service(env).leave()
  assertEq(layouts.userCopies[name], true)
  assertEq(layouts.disk[name].title, "My layout")
  assertEq(#layouts.disk[name].apps, 1)
end)

for _, edited in ipairs({ false, true }) do
  local outcome = edited and "retains a host metadata edit" or "releases the unchanged copy"
  test("a normalized layout removal retry " .. outcome, function()
    local env, layouts = versionedModLayout()
    local name = layouts.name
    env.tick(4, 0.5)
    local remove = FS.removeFile
    FS.removeFile = function() return -1 end
    service(env).leave()
    assertEq(#layouts.disk[name].apps, 1)
    assertEq(layouts.userCopies[name], true)
    if edited then layouts.disk[name].removedApps.tachometer = 5 end
    FS.removeFile = remove
    require("arcade/resets").reset()
    assertEq(layouts.userCopies[name], edited)
    if edited then assertEq(layouts.disk[name].removedApps.tachometer, 5) end
    assertEq(#require("arcade/apps").pending(), 0)
  end)
end

test("a negative file removal result stays pending", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
  placeApps(env)
  local remove = FS.removeFile
  FS.removeFile = function() return -1 end
  service(env).leave()
  assertEq(#env.removedFiles, 0)
  FS.removeFile = remove
  require("arcade/resets").reset()
  assertEq(env.removedFiles[1], layouts.name)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a file removal reporting success without deleting the copy stays pending", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
  placeApps(env)
  local remove = FS.removeFile
  FS.removeFile = function() return 0 end
  service(env).leave()
  assertEq(#env.removedFiles, 0)
  FS.removeFile = remove
  require("arcade/resets").reset()
  assertEq(env.removedFiles[1], layouts.name)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a stock reset returning the filename without deleting the copy stays pending", function()
  local layouts = fakeLayouts()
  local current = layouts.api.getCurrentLayout
  layouts.api.getCurrentLayout = function()
    local layout = current()
    layout.userFileExists = FS:fileExists(layout.filename)
    return layout
  end
  local env = bootClient({ layouts = layouts, files = {
    ["/settings/ui_apps/originalLayouts/beammp.uilayout.json"] = { apps = {} },
  } })
  local copyPresent = false
  local exists, save = FS.fileExists, layouts.api.saveLayout
  FS.fileExists = function(self, name)
    if name == layouts.name then return copyPresent end
    return exists(self, name)
  end
  layouts.api.saveLayout = function(layout)
    if layout.filename == layouts.name then copyPresent = true end
    return save(layout)
  end
  placeApps(env)
  layouts.api.resetLayout = function(name) return name end
  service(env).leave()
  assertEq(copyPresent, true)
  layouts.api.resetLayout = function(name)
    if name == layouts.name then copyPresent = false end
    return name
  end
  require("arcade/resets").reset()
  assertEq(copyPresent, false)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a thrown layout enumeration is logged and retried at reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local available = layouts.api.getAvailableLayouts
  local errors = {}
  log = function(level, tag, msg)
    if level == "E" and tag == "arcade" then errors[#errors + 1] = msg end
  end
  layouts.api.getAvailableLayouts = function() error("layout list is busy") end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 2)
  assert(table.concat(errors, "\n"):find("layout list is busy", 1, true))
  assert(#require("arcade/apps").pending() > 0)
  layouts.api.getAvailableLayouts = available
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("retry removes the moved auto-placed HUD and keeps a manual HUD", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local save = layouts.api.saveLayout
  layouts.api.saveLayout = function() error("layout is busy") end
  service(env).leave()
  local apps = layouts.disk[layouts.name].apps
  apps[1].placement.left = "26%"
  apps[#apps + 1] = { appName = "copsAndRobbersHud", placement = { left = "32%" } }
  layouts.api.saveLayout = save
  require("arcade/resets").reset()
  apps = layouts.disk[layouts.name].apps
  assertEq(#apps, 1)
  assertEq(apps[1].appName, "copsAndRobbersHud")
  assertEq(apps[1].placement.left, "32%")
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

for _, abort in ipairs({ false, true }) do
  local ending = abort and "on abort" or "on completion"
  test("the Help playtest restores the session preference and file " .. ending, function()
    local env = bootClient({ gameFiles = { [HELP_FILE] = '{"seen":false}' } })
    local function step(name, fn) return { name = name, enter = fn } end
    local suite = dofile("probes/playtest/suites/cnr_lib.lua")(
      { action = step, ask = step, wait = step }, { "howtoplay" })
    local function run(label, ctx)
      for _, item in ipairs(suite) do
        if item.name == "#12 How to play / " .. label then return item.enter(ctx) end
      end
      error("missing " .. label)
    end
    local ctx = { state = {}, listen = function() end, send = function() end,
      fail = function(name, why) error(name .. ": " .. why) end }
    local backup = "settings/cnr_help_seen.playtest-backup.json"
    local exists, jsonRead, jsonWrite = FS.fileExists, jsonReadFile, jsonWriteFile
    FS.fileExists = function(self, path)
      if path == HELP_FILE or path == backup then return env.files[path] ~= nil end
      return exists(self, path)
    end
    jsonReadFile = function(path)
      if path == backup then return env.files[path] end
      return jsonRead(path)
    end
    jsonWriteFile = function(path, data, pretty)
      if path == backup then return writeFile(path, deepcopy(data)) end
      return jsonWrite(path, data, pretty)
    end
    assertEq(arcade.apps.helpSeen(), false)
    run("reset help flag", ctx)
    arcade.ui({ action = "help", open = false })
    assertEq(arcade.apps.helpSeen(), true)
    if abort then suite.cleanup(ctx) else run("restore help flag", ctx) end
    assertEq(env.files[HELP_FILE], '{"seen":false}')
    assertEq(arcade.apps.helpSeen(), false)
  end)
end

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
  env.manager.game.setClock(0)
  env.engineHook("onGameStateUpdate", {})
  require("arcade/resets").reset()
  env.manager.game.setClock(-2)
  env.engineHook("onWorldReadyState", 2)
  env.manager.game.setClock(1)
  apps.update()
  assertEq(apps.placed(), false, "an old layout change must not force placement")
  env.manager.game.setClock(2)
  apps.update()
  assertEq(apps.placed(), true, "the placement interval should start at reset")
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
    assert(require("arcade/game").call("serverLeave"))
    assertEq(#layouts.disk[layouts.name].apps, 0)
    assertIdle(lines, apps.leave)
  end })
end)

test("a stale stock flag cannot make a player's existing file disposable", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts })
  local current = layouts.api.getCurrentLayout
  layouts.api.getCurrentLayout = function()
    local layout = current()
    layout.userFileExists = false
    return layout
  end
  layouts.api.saveLayout({ filename = layouts.name, apps = { { appName = "speedometer" } } })
  env.tick(4, 0.5)
  assertEq(#layouts.disk[layouts.name].apps, 3)
  local resets = 0
  layouts.api.resetLayout = function(name)
    resets = resets + 1
    layouts.disk[name] = { apps = {} }
    return name
  end
  service(env).leave()
  assertEq(resets, 0)
  assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
end)

test("a failed persisted read cannot let stale cached placement overwrite a layout", function()
  local layouts = fakeLayouts()
  local env = bootClient({ layouts = layouts })
  layouts.api.saveLayout({ filename = layouts.name, apps = { { appName = "speedometer" } } })
  local current = layouts.api.getCurrentLayout
  layouts.api.getCurrentLayout = function()
    local layout = current()
    layout.apps = {}
    return layout
  end
  local read = jsonReadFile
  jsonReadFile = function(name)
    if name == layouts.name then return nil end
    return read(name)
  end
  env.tick(4, 0.5)
  assertEq(#layouts.disk[layouts.name].apps, 1)
  assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
  jsonReadFile = read
  env.tick(2, 0.5)
  assertEq(#layouts.disk[layouts.name].apps, 3)
  assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
end)

test("reordering or resizing a marked HUD keeps the layout's user file", function()
  for _, edit in ipairs({
    function(apps) table.insert(apps, 1, table.remove(apps, 2)) end,
    function(apps) apps[2].placement.width = "48em" end,
  }) do
    local layouts = fakeLayouts()
    local env = bootClient({ layouts = layouts, origins = { [layouts.name] = "/mods/beammp.zip" } })
    layouts.disk[layouts.name].apps = { { appName = "speedometer" } }
    env.tick(4, 0.5)
    assertEq(#layouts.disk[layouts.name].apps, 3)
    edit(layouts.disk[layouts.name].apps)
    service(env).leave()
    assertEq(#env.removedFiles, 0)
    assertEq(#layouts.disk[layouts.name].apps, 1)
    assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
  end
end)

test("failed cleanup reads keep the on-disk layout and retry next reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  table.insert(layouts.disk[layouts.name].apps, { appName = "speedometer" })
  local available = layouts.api.getAvailableLayouts
  layouts.api.getAvailableLayouts = function()
    local layout = available()[1]
    layout.apps = { layout.apps[1], layout.apps[2] }
    return { layout }
  end
  local read = jsonReadFile
  jsonReadFile = function(name)
    if name == layouts.name then return nil end
    return read(name)
  end
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 3)
  jsonReadFile = read
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 1)
  assertEq(layouts.disk[layouts.name].apps[1].appName, "speedometer")
end)

test("unavailable layout API leaves cleanup pending for the next reset", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local current = layouts.api.getCurrentLayout
  layouts.api.getCurrentLayout = nil
  service(env).leave()
  assertEq(#layouts.disk[layouts.name].apps, 2)
  assert(#require("arcade/apps").pending() > 0)
  layouts.api.getCurrentLayout = current
  require("arcade/resets").reset()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a failed attach cleanup is retried while the new layout gets apps", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local available = layouts.api.getAvailableLayouts
  local attempts, errors = 0, 0
  log = function(level, tag)
    if level == "E" and tag == "arcade" then errors = errors + 1 end
  end
  layouts.api.getAvailableLayouts = function()
    attempts = attempts + 1
    error("layout list is busy")
  end
  local game = env.manager.game
  local apps = service(env)
  game.attach({})
  layouts.current = layouts.other
  game.setClock(4)
  apps.update()
  assertEq(#layouts.disk[layouts.other].apps, 2)
  assertEq(attempts, 1)
  game.setClock(5)
  apps.update()
  game.setClock(6)
  apps.update()
  assertEq(attempts, 2)
  assertEq(errors, 1)
  layouts.api.getAvailableLayouts = available
  game.setClock(10)
  apps.update()
  assertEq(#layouts.disk[layouts.name].apps, 0)
  assertEq(#layouts.disk[layouts.other].apps, 2)
  assertEq(#require("arcade/apps").pending(), 0)
end)

test("a retried attach cleanup removes the old leaderboard from a layout with new placements", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local game, apps = env.manager.game, service(env)
  arcade.ui({ action = "toggleApp", name = "board" })
  assertEq(apps.isOpen("board"), true)

  local available = layouts.api.getAvailableLayouts
  layouts.api.getAvailableLayouts = function() error("layout list is busy") end
  game.attach({})
  table.remove(layouts.disk[layouts.name].apps, 1)
  game.setClock(4)
  apps.update()
  apps.open("panel")
  assertEq(#layouts.disk[layouts.name].apps, 4)

  layouts.api.getAvailableLayouts = available
  game.setClock(5)
  apps.update()
  assertEq(apps.isOpen("board"), false)
  assertEq(apps.isOpen("panel"), true)
  assertEq(#layouts.disk[layouts.name].apps, 3)
  local names = {}
  for _, app in ipairs(layouts.disk[layouts.name].apps) do names[app.appName] = true end
  assertEq(names.copsAndRobbersHud, true)
  assertEq(names.copsAndRobbersAnnouncements, true)
end)

test("another attach makes placements from the previous session eligible for cleanup", function()
  local env = bootClient({ layouts = fakeLayouts() })
  local layouts = placeApps(env)
  local game, apps = env.manager.game, service(env)
  local available = layouts.api.getAvailableLayouts
  layouts.api.getAvailableLayouts = function() error("layout list is busy") end
  game.attach({})
  game.setClock(4)
  apps.update()
  apps.open("board")
  assertEq(apps.isOpen("board"), true)

  game.attach({})
  game.setClock(4)
  apps.update()
  layouts.api.getAvailableLayouts = available
  game.setClock(5)
  apps.update()
  assertEq(apps.isOpen("board"), false)
  assertEq(#layouts.disk[layouts.name].apps, 2)
end)

test("the stock reset fake removes the user file from reads and current layout", function()
  clientTraceRun({ effects = "full", steps = function(env)
    local layouts = env.layouts
    layouts.api.saveLayout({ filename = layouts.name, apps = { { appName = "speedometer" } } })
    assertEq(jsonReadFile(layouts.name).apps[1].appName, "speedometer")
    assertEq(layouts.api.getCurrentLayout().userFileExists, true)
    layouts.api.resetLayout(layouts.name)
    assertEq(jsonReadFile(layouts.name), nil)
    assertEq(layouts.api.getCurrentLayout().userFileExists, false)
  end })
end)
