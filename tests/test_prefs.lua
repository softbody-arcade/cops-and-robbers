dofile("tests/client_stubs.lua")

local FILE = "settings/cnr_settings.json"
local keys = {
  siren = { default = false }, beam = { default = true },
  sound = { default = true }, model = { default = true },
  route = { default = "sight", choices = { always = true, sight = true, never = true } },
}

local function fresh(decoded, write)
  local chunk = assert(loadfile("client/lua/ge/extensions/arcade/prefs.lua", "t", setmetatable({
    jsonReadFile = function(path)
      assertEq(path, FILE)
      return decoded
    end,
    jsonWriteFile = write or function() end,
  }, { __index = _G })))
  local ps = chunk()
  ps.load()
  return ps
end

local function declared(decoded)
  local ps = fresh(decoded)
  ps.declare(keys)
  return ps
end

local function load(decoded)
  return declared(decoded).values()
end

test("a missing or broken settings file means headlights on and siren off", function()
  for _, bad in ipairs({ "x", 3, { headlights = "yes", siren = 1 }, { 1, 2 } }) do
    local p = load(bad)
    assertEq(p.headlights, true); assertEq(p.siren, false)
  end
  local n = load(nil)
  assertEq(n.headlights, true); assertEq(n.siren, false)
  local p = load({ headlights = false, siren = true, extra = true })
  assertEq(p.headlights, false); assertEq(p.siren, true); assertEq(p.extra, nil)
  local only = load({ siren = true })
  assertEq(only.headlights, true); assertEq(only.siren, true)
end)
test("set takes only known keys and booleans", function()
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("headlights", false), true); assertEq(p.headlights, false)
  assertEq(ps.set("headlights", false), false)
  assertEq(ps.set("siren", "on"), false); assertEq(p.siren, false)
  assertEq(ps.set("color", true), false); assertEq(p.color, nil)
end)
test("route loads as out of sight when missing or unknown", function()
  assertEq(load(nil).route, "sight")
  assertEq(load({ route = 5 }).route, "sight")
  assertEq(load({ route = "fast" }).route, "sight")
  assertEq(load({ route = "never" }).route, "never")
end)
test("route takes only its three values", function()
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("route", "always"), true); assertEq(p.route, "always")
  assertEq(ps.set("route", "always"), false)
  assertEq(ps.set("route", true), false)
  assertEq(ps.set("route", "fast"), false)
  assertEq(ps.set("headlights", "never"), false)
end)
test("the searchlight beam is on by default and loads and sets as a boolean", function()
  assertEq(load(nil).beam, true)
  assertEq(load({ beam = false }).beam, false)
  assertEq(load({ beam = "no" }).beam, true)
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("beam", false), true); assertEq(p.beam, false)
  assertEq(ps.set("beam", "no"), false); assertEq(p.beam, false)
end)
test("the helicopter sound is on by default and loads and sets as a boolean", function()
  assertEq(load(nil).sound, true)
  assertEq(load({ sound = false }).sound, false)
  assertEq(load({ sound = "no" }).sound, true)
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("sound", false), true); assertEq(p.sound, false)
  assertEq(ps.set("sound", false), false)
  assertEq(ps.set("sound", "no"), false); assertEq(p.sound, false)
  assertEq(ps.set("sound", true), true); assertEq(p.sound, true)
end)
test("the helicopter model is on by default and loads and sets as a boolean", function()
  assertEq(load(nil).model, true)
  assertEq(load({ model = false }).model, false)
  assertEq(load({ model = "no" }).model, true)
  assertEq(load({ model = 0 }).model, true)
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("model", false), true); assertEq(p.model, false)
  assertEq(ps.set("model", false), false)
  assertEq(ps.set("model", "no"), false); assertEq(p.model, false)
  assertEq(ps.set("model", true), true); assertEq(p.model, true)
end)
test("the HUD is shown by default and hudHidden loads and sets as a boolean", function()
  assertEq(load(nil).hudHidden, false)
  assertEq(load({ hudHidden = true }).hudHidden, true)
  assertEq(load({ hudHidden = "yes" }).hudHidden, false)
  assertEq(load({ hudHidden = 1 }).hudHidden, false)
  local ps = declared(nil)
  local p = ps.values()
  assertEq(ps.set("hudHidden", true), true); assertEq(p.hudHidden, true)
  assertEq(ps.set("hudHidden", true), false)
  assertEq(ps.set("hudHidden", "no"), false); assertEq(p.hudHidden, true)
end)

test("lightning preference round trips and rejects invalid or unchanged writes", function()
  assertEq(load(nil).lightning, true)
  assertEq(load("invalid file").lightning, true)
  assertEq(load({sound = false}).lightning, true)
  assertEq(load({lightning = "false"}).lightning, true)
  local ps = declared({lightning = false})
  local prefs = ps.values()
  assertEq(prefs.lightning, false)
  assertEq(ps.set("lightning", false), false)
  assertEq(ps.set("lightning", 1), false)
  assertEq(ps.set("lightning", true), true)
  assertEq(ps.set("lightning", false), true)
  assertEq(load(prefs).lightning, false)
end)

local function assertSettings(actual, expected)
  for key, value in pairs(expected) do assertEq(actual[key], value, key) end
  for key, value in pairs(actual) do assertEq(value, expected[key], key) end
end

local defaults = {
  headlights = true, siren = false, beam = true, sound = true,
  model = true, lightning = true, hudHidden = false, route = "sight",
}

test("a file written by today's code reads back the same values", function()
  local saved = {
    headlights = false, siren = true, beam = false, sound = false,
    model = false, lightning = false, hudHidden = true, route = "never",
  }
  local ps = fresh(saved)
  local values = ps.values()
  ps.declare(keys)
  assertEq(ps.values(), values)
  assertSettings(values, saved)
end)

test("a change passes jsonWriteFile today's path, table and pretty flag", function()
  local path, data, pretty
  local ps = fresh(nil, function(...) path, data, pretty = ... end)
  ps.declare(keys)
  assertEq(ps.set("route", "always"), true)
  local expected = {}
  for key, value in pairs(defaults) do expected[key] = value end
  expected.route = "always"
  assertEq(path, FILE)
  assertEq(pretty, true)
  assertSettings(data, expected)
end)

test("a global-only write before declare keeps the game's values", function()
  local written
  local ps = fresh({ siren = false, route = "never", model = "old", extra = { 7 } }, function(_, data)
    written = data
  end)
  assertEq(ps.set("headlights", false), true)
  assertEq(written.siren, false)
  assertEq(written.route, "never")
  assertEq(written.model, "old")
  assertEq(written.extra[1], 7)
  assertEq(ps.values().extra, nil)
  ps.declare(keys)
  assertEq(ps.values().model, true)
  assertEq(ps.values().route, "never")
  assertEq(ps.set("hudHidden", true), true)
  assertEq(written.model, true)
  assertEq(written.extra[1], 7)
end)

test("a write with no game attached keeps the game's values", function()
  local env = bootClient({ files = { [FILE] = { route = "never", beam = false, extra = "saved" } } })
  env.manager.game.detach()
  local ps = require("arcade/prefs")
  assertEq(ps.set("lightning", false), true)
  assertEq(env.written[FILE].route, "never")
  assertEq(env.written[FILE].beam, false)
  assertEq(env.written[FILE].extra, "saved")
end)

test("prefs outlive a game unload", function()
  local env = bootClient()
  local ps = assert(env.manager.prefs, "manager provides the preferences service")
  local values = ps.values()
  arcade.ui({ action = "setting", key = "route", value = "always" })
  extensions.unload("copsAndRobbers")
  assertEq(ps.values(), values)
  assertEq(values.route, "always")
  extensions.load("copsAndRobbers")
  assertEq(env.reads[FILE], 1)
  env.fire("cnr_mode", { version = CNR_VERSION })
  env.tick(0.2)
  assertEq(env.hud().settings.route, "always")
end)

test("redeclaring preferences retires omitted keys and validates against the new choices", function()
  local written
  local ps = fresh({ headlights = false, beam = false, route = "never", sound = false }, function(_, data)
    written = data
  end)
  ps.declare(keys)
  assertEq(ps.set("beam", true), true)
  local values = ps.values()
  ps.declare({
    headlights = { default = "off", choices = { off = true } },
    route = { default = "sight", choices = { sight = true, nearby = true } },
    sound = { default = true },
  })
  assertEq(ps.values(), values)
  assertEq(values.beam, nil)
  assertEq(ps.set("beam", false), false)
  assertEq(values.route, "sight")
  assertEq(values.sound, false)
  assertEq(values.headlights, false)
  assertEq(ps.set("route", "never"), false)
  assertEq(ps.set("route", "nearby"), true)
  assertEq(written.route, "nearby")
  assertEq(written.beam, true)
  assertEq(ps.set("headlights", true), true)
  ps.declare(keys)
  assertEq(values.beam, true)
  assertEq(values.route, "sight")
end)

test("only the manager can load and write preferences directly", function()
  local env = bootClient()
  assertEq(arcade.prefs.load, nil)
  assertEq(arcade.prefs.set, nil)
  arcade.ui({ action = "setting", key = "lightning", value = false })
  assertEq(arcade.prefs.values().lightning, false)
  assertEq(env.written[FILE].lightning, false)
end)
