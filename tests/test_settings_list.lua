dofile("tests/server_boot.lua")

local function read(path)
  local file = assert(io.open(path, "r"))
  local bytes = assert(file:read("*a"))
  file:close()
  return bytes
end

local function buildList()
  return require("arcade.settingsList").build(require("arcade.settingsGlobal"), require("cnr.settingsGame"))
end

local function sameValues(actual, expected, message)
  assertEq(serverBoot.encode(actual, true), serverBoot.encode(expected, true), message)
end

test("built list equals the committed list fixture", function()
  local path = "tests/fixtures/settings_list_4a.json"
  local encoded = serverBoot.encode(buildList(), true)
  if os.getenv("CNR_WRITE_SETTINGS_LIST") == "1" then
    local file = assert(io.open(path, "w"))
    assert(file:write(encoded))
    assert(file:close())
  else
    assertEq(encoded, read(path))
  end
end)

test("built list matches the recorded settings panel", function()
  local list = buildList()
  local panel = decodeJson(read("tests/fixtures/panel_settings_2_19.json"))
  local notes = {}
  assertEq(#list.groups, #panel.groups, "group count")
  for i, group in ipairs(list.groups) do
    local expected = panel.groups[i]
    assertEq(group.title, expected.title, "group " .. i)
    assertEq(#group.items, #expected.items, group.title .. " item count")
    for j, item in ipairs(group.items) do
      local static = {}
      for field, value in pairs(item) do
        if field ~= "when" and field ~= "vary" and field ~= "note" then static[field] = value end
      end
      sameValues(static, expected.items[j], item.key)
      notes[item.key] = item.note
    end
  end
  sameValues(notes, { trafficPerPlayer = "trafficNote" })

  local settingsList = require("arcade.settingsList")
  for i, case in ipairs(panel.cases) do
    local function valueOf(key) return case.values[key] end
    local visible = {}
    for groupIndex, group in ipairs(list.groups) do
      local keys = {}
      for itemIndex, item in ipairs(group.items) do
        if settingsList.holds(item.when, valueOf) then keys[#keys + 1] = item.key end
        local expected = case.varied[item.key] or panel.groups[groupIndex].items[itemIndex]
        local live = settingsList.live(item, valueOf)
        local context = "case " .. i .. ", " .. item.key
        assertEq(live.unit, expected.unit, context .. " unit")
        assertEq(live.help, expected.help, context .. " help")
      end
      visible[group.title] = keys
    end
    sameValues(visible, case.visible, "visible keys for case " .. i)
  end
end)

test("conditions match the shared cases", function()
  local holds = require("arcade.settingsList").holds
  for i, case in ipairs(decodeJson(read("tests/fixtures/setting_conditions.json"))) do
    assertEq(holds(case.cond, function(key) return case.values[key] end), case.expect, "case " .. i)
  end
  assertEq(holds({ key = "timeOfDay", is = "random" }, function() return "noon" end), false)
  assertEq(holds({ key = "enabled", is = false }, function() return false end), true)
end)

test("built list exposes settings with their own controls", function()
  sameValues(buildList().own, { autoNextRound = true, carMode = true })
end)

test("unplaced global settings appear once in key order in a trailing group", function()
  local settingsList = require("arcade.settingsList")
  local global = {
    SHOW = { zeta = { label = "Zeta" }, alpha = { label = "Alpha" }, own = { label = "Own" } },
    OWN_CONTROLS = { own = "round" },
  }
  local game = {
    SHOW = { placed = { label = "Placed" } },
    LAYOUT = { { title = "Round", keys = { "placed", "own" } } },
  }
  sameValues(settingsList.build(global, game), {
    groups = {
      { title = "Round", items = { { key = "placed", label = "Placed" } } },
      { title = "More settings", items = { { key = "alpha", label = "Alpha" }, { key = "zeta", label = "Zeta" } } },
    },
    own = { own = true },
  })
end)

test("live wording overrides only supplied fields and preserves the base wording", function()
  local live = require("arcade.settingsList").live
  local item = {
    key = "size", unit = "m", help = "Base help",
    vary = { when = { key = "changed", is = true }, unit = "cm" },
  }
  local changed = live(item, function() return true end)
  assertEq(changed.key, "size")
  assertEq(changed.unit, "cm")
  assertEq(changed.help, "Base help")
  assertEq(item.unit, "m")
end)
