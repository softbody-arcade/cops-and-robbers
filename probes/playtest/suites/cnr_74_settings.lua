local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local randomTime = {key = "timeOfDay", is = "random"}
local changingWeather = {key = "weatherChanges", is = true}
local lightning = {any = {{key = "weather", oneOf = {"thunderstorm", "random"}}, changingWeather}}
local badWeather = {any = {{key = "weather", is = "random"}, changingWeather}}
local helicopter = {key = "helicopter", is = true}
local traffic = {key = "trafficPerPlayer", above = 0}

local groups = {
  {"Round", {{"Head start", true}, {"Time limit", true}, {"Runner countdown"}, {"Next round delay"}}},
  {"Sky", {
    {"Time of day", true}, {"Night chance", true, randomTime}, {"Day length"}, {"Weather", true},
    {"Bad weather chance", true, badWeather}, {"Weather affects driving"}, {"Weather changes"},
    {"Minimum strike interval", false, lightning}, {"Maximum strike interval", false, lightning},
    {"Shortest wait to roll", false, changingWeather}, {"Longest wait to roll", false, changingWeather},
  }},
  {"Traffic", {{"Traffic", true}, {"Traffic for the runner only", true, traffic}}},
  {"Catching", {{"Hold time", true}, {"Catch distance", true}, {"Catch speed"}, {"Explode on catch"}}},
  {"Resets", {{"Reset wait", true}, {"Still speed"}, {"Cop reset distance"}, {"Gas station size"}}},
  {"Crashes", {{"Crash penalty", true}, {"Crash speed loss"}}},
  {"Cops", {
    {"Start distance min"}, {"Start distance max"}, {"Sight range"}, {"Live position every"}, {"Sight grace"},
    {"No route within"}, {"No route minimum"}, {"Assist needs sight"}, {"Cop sirens"},
  }},
  {"Helicopter", {
    {"Police helicopter"}, {"Arrives after", false, helicopter}, {"Time up", false, helicopter},
    {"Refuel", false, helicopter},
  }},
  {"Cars", {{"Include mod cars"}, {"Excluded cars"}}},
}

local prefsRows = {
  {"Auto headlights", "On at night and in bad weather"},
  {"Searchlight beam", "The helicopter's beam in the air; off helps the frame rate"},
  {"Helicopter sound", "The police helicopter's rotor; heard from far off"},
  {"Helicopter model", "The police helicopter's body and lights, seen from far off"},
  {"Lightning flashes", "Show flashes and bolts during thunderstorms. Thunder still plays."},
  {"Siren", "As a cop, once cops are released"},
  {"Route to the runner", "As a cop"},
  {"Runner's position", "As a cop"},
}
local disabledSiren = "Turned off by the host"
local edited = {headStartSeconds = "Head start", catchRadiusMeters = "Catch distance", resetWaitSeconds = "Reset wait"}
local panelSelect = 'tab(".cnr-panel", "Settings")'
local settingsRoot = '.cnr-panel .p-tab'
local prefsRoot = '.cnr-hud .hud-settings'

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function matches(actual, expected)
  if type(actual) ~= "table" then return false end
  for key, value in pairs(expected) do
    if not same(actual[key], value) then return false end
  end
  return true
end

local function holds(when, values)
  if not when then return true end
  if when.any then
    for _, clause in ipairs(when.any) do if holds(clause, values) then return true end end
    return false
  end
  local value = values[when.key]
  if when.above then return type(value) == "number" and value > when.above end
  if when.oneOf then
    for _, option in ipairs(when.oneOf) do if option == value then return true end end
    return false
  end
  return value == when.is
end

local function settingsOrder(values, more)
  local order, moreCount = {}, 0
  local function rows(common, target)
    for _, group in ipairs(groups) do
      local first = true
      for _, row in ipairs(group[2]) do
        if (row[2] == true) == common and holds(row[3], values) then
          if first then target[#target + 1], first = "[" .. group[1] .. "]", false end
          target[#target + 1] = row[1]
          if not common then moreCount = moreCount + 1 end
        end
      end
    end
  end
  local additional = {}
  rows(true, order)
  rows(false, additional)
  order[#order + 1] = "More settings (" .. moreCount .. ")"
  if more then for _, label in ipairs(additional) do order[#order + 1] = label end end
  return order
end

local function pref(key, value)
  arcade.ui({action = "setting", key = key, value = value})
end

local function sitOut(value)
  arcade.ui({action = "sitOut", on = value})
end

local function command(ctx, value)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = value})
end

local function save(ctx, id, values)
  cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = id, values = values})
end

local function saved(ctx, id, values)
  local reply = ctx.state.replies[id]
  if not reply then return false end
  assert(reply.ok, reply.text)
  return matches(ctx.state.panel.settings, values)
end

local function seatedInRound()
  local key = arcade.traffic.roundCar(MPConfig.getPlayerServerID())
  local row = key and MPVehicleGE.getVehicles()[key]
  local id = row and not row.isDeleted and row.isSpawned ~= false and tonumber(row.gameVehicleID)
  local vehicle = id and be:getObjectByID(id)
  return vehicle and vehicle == require("copsAndRobbers/game").ownVehicle()
end

local function readDom(s, script, parameters, once)
  s.token = (s.token or 0) + 1
  s.reading = nil
  local nextRead, token = 0, s.token
  local js = [[(() => {
    const token = ]] .. token .. [[;
    const params = ]] .. (parameters and jsonEncode(parameters) or "{}") .. [[;
    const visible = el => el.getClientRects().length && getComputedStyle(el).visibility === "visible"
    const all = (selector, root = document) => [...root.querySelectorAll(selector)].filter(visible)
    const text = el => el?.innerText.replace(/\s+/g, " ").trim()
    const eq = (a, b) => typeof a === "string" && typeof b === "string" && a.toLowerCase() === b.toLowerCase()
    const report = result => {
      const data = encodeURIComponent(JSON.stringify({value: result}))
      window.bngApi.engineLua("if cnrSettingsReading then cnrSettingsReading(" + token + ",[=[" + data + "]=]) end")
    }
    const button = (root, label) => all(root + " button").find(el => !el.disabled && eq(text(el), label))
    const tab = (root, label) => {
      const item = all(root + " .tab-item").find(el => eq(text(el), label))
      if (!item) return false
      if (item.classList.contains("tab-active-tab")) return true
      item.click()
      return false
    }
    const setting = label => all(".cnr-panel .p-tab .set").find(el => eq(text(el.querySelector(".set-name")), label))
    const cardRow = label => all(".hud-settings .row").find(el => eq(text(el.querySelector(".name")), label))
    const rowTexts = (root, selector) => all(selector, root).map(text)
    const openSettingsCard = () => {
      if (all(".hud-settings").length) return true
      const settings = button(".hud-lobby", "Settings")
      if (settings && performance.now() >= (window.cnr74TryCard || 0)) {
        window.cnr74TryCard = performance.now() + 1500
        settings.click()
      }
      return false
    }
    const selectFilter = (index, label) => {
      const filter = all(".cnr-board .bng-dropdown.b-filter")[index]
      if (!filter) return
      if (eq(text(filter.querySelector(".dropdown-display-label")), label)) return true
      const options = all(".bng-dropdown-content .dropdown-option")
      const choice = options.find(el => eq(text(el), label))
      if (choice) choice.click()
      else if (!options.length && performance.now() >= (window.cnr74TryFilter || 0)) {
        window.cnr74TryFilter = performance.now() + 1500
        filter.click()
      }
    }
    const once = ]] .. tostring(once == true) .. [[;
    const previous = window.cnr74Action
    const result = once && previous?.token === token ? previous.result : (() => { ]] .. script .. [[ })()
    if (result !== undefined) {
      if (once) window.cnr74Action = {token, result}
      report(result)
    }
  })()]]
  return function(t)
    if t >= nextRead then be:queueJS(js); nextRead = t + 0.1 end
    return s.reading
  end
end

local function watchMount(select, root, row)
  return [[
    let mount = window.cnr74Mount
    if (!mount || mount.token !== token) {
      mount?.observer.disconnect()
      mount = window.cnr74Mount = {token}
      const sample = () => {
        if (!(]] .. select .. [[)) return
        const view = all("]] .. root .. [[")[0]
        if (!view) return
        const now = performance.now()
        const rows = all("]] .. row .. [[", view).length
        if (mount.at === undefined) {
          mount.at = now
          mount.empty = !rows
          report({empty: mount.empty})
        }
        if (rows && mount.ms === undefined) {
          mount.ms = now - mount.at
          mount.observer.disconnect()
        }
      }
      mount.observer = new MutationObserver(sample)
      mount.observer.observe(document.body, {subtree: true, childList: true, attributes: true})
      sample()
    }
    if (mount.at !== undefined) return {empty: mount.empty, ms: mount.ms}
  ]]
end

local function reportMount(ctx, label, reading)
  ctx.note(string.format("%s: first DOM sample %s; rows present after %.1f ms",
    label, reading.empty and "empty" or "with rows", reading.ms))
end

local function formatTime(seconds)
  local total = math.floor(seconds)
  return string.format("%d:%02d", math.floor(total / 60), total % 60)
end

return function(h, checkPaging)
  local steps = {required = {you = {}, runner = {}}}
  local function step(role, name, description, enter, poll, timeout)
    steps[#steps + 1] = h.on(role, {name = name, description = description, timeout = timeout or 30,
      fatal = true, enter = enter, poll = poll})
  end
  local function check(role, name, description, enter, poll, timeout)
    local checks = steps.required[role]
    checks[#checks + 1] = name
    step(role, name, description, enter, function(ctx)
      local detail = poll(ctx)
      if detail then ctx.pass(name, detail); return true end
    end, timeout)
  end
  local function dom(role, name, description, script, parameters)
    local read
    step(role, name, description, function(ctx)
      read = readDom(ctx.state, script, parameters and parameters(ctx), true)
    end, function(ctx)
      return read(ctx.t) == true
    end)
  end
  local function apply(name, description, values)
    local target
    step("you", name, description, function(ctx)
      target = type(values) == "function" and values(ctx) or values
      ctx.state.hostDirty = true
      save(ctx, name, target)
    end, function(ctx)
      if not saved(ctx, name, target) then return end
      if target == ctx.state.original then ctx.state.hostDirty = nil end
      return true
    end)
  end

  for _, role in ipairs({"you", "runner"}) do
    step(role, role .. " listens", "Listen for round and ranking updates and record the original client state.", function(ctx)
      local s = ctx.state
      assert(arcade and AddEventHandler and TriggerServerEvent, "Cops and Robbers must be connected")
      assert(not _G.cnrSettingsReading, "another settings playtest is active")
      s.callback = function(token, encoded)
        if token ~= s.token then return end
        local decoded = encoded:gsub("%%(%x%x)", function(byte) return string.char(tonumber(byte, 16)) end)
        local reply = jsonDecode(decoded)
        s.reading = type(reply) == "table" and reply.value or nil
      end
      _G.cnrSettingsReading = s.callback
      local hud = require("copsAndRobbers/hudfeed")
      s.sitOut = hud.sittingOut()
      s.app = role == "you" and "panel" or "board"
      s.wasOpen = arcade.apps.isOpen(s.app)
      s.nick = assert(MPConfig.getNickname())
      ctx.listen("cnr_roundSetup", function(d) s.setup = d end)
      ctx.listen("cnr_roundEnd", function(d) s.ended = d end)
      ctx.listen("cnr_top", function(d) s.top = d.rows end)
      if role == "you" then
        local prefs = arcade.prefs.values()
        s.prefs = {hudHidden = prefs.hudHidden, beam = prefs.beam, sound = prefs.sound, route = prefs.route, siren = prefs.siren}
        s.replies = {}
        ctx.listen("cnr_panelState", function(d) s.panel = d end)
        ctx.listen("cnr_panelReply", function(d) if d.id ~= nil then s.replies[d.id] = d end end)
        cnr_lib.send(ctx, "cnr_panel", {action = "open"})
      else
        ctx.listen("cnr_boardState", function(d) s.board = d end)
        ctx.store.set("74-runner", s.nick)
      end
    end)
  end

  step("you", "capture idle settings", "Capture every original host value before using the reset control.", nil, function(ctx)
    local s, p = ctx.state, ctx.state.panel
    if not p or not ctx.store.get("74-runner") then return end
    assert(p.phase == "idle" and p.can.settings, "an idle host panel is required")
    s.original, s.defaults = p.settings, p.defaults
    for key in pairs(s.defaults) do assert(s.original[key] ~= nil, "missing original " .. key) end
    if not s.sitOut then sitOut(true) end
    return true
  end, 90)

  local viewRead
  step("you", "capture panel view", "Remember the originally open panel tab and More state before closing it.", function(ctx)
    if not ctx.state.wasOpen then return end
    viewRead = readDom(ctx.state, [[
      const active = all(".cnr-panel .tab-active-tab")[0]
      if (!active) return
      const more = all(".cnr-panel .p-sec.more")[0]
      return {tab: text(active), more: !!more?.nextElementSibling?.matches(".p-sec:not(.more)")}
    ]])
  end, function(ctx)
    local s = ctx.state
    if s.wasOpen then
      s.panelView = viewRead(ctx.t)
      if not s.panelView then return end
    end
    arcade.apps.close("panel")
    return true
  end)

  dom("you", "wait for original panel to close", "Wait for the previous panel view to unmount before timing the Settings tab.", [[
    if (!all(".cnr-panel").length) return true
  ]])
  local panelMountRead
  check("you", "Settings tab mount timing", "Open a fresh panel and measure when the Settings rows appear.", function(ctx)
    panelMountRead = readDom(ctx.state, watchMount(panelSelect, settingsRoot, ".set"))
    panelMountRead(ctx.t)
    arcade.apps.open("panel")
  end, function(ctx)
    local result = panelMountRead(ctx.t)
    if result and result.ms then
      reportMount(ctx, "Settings tab", result)
      return "sampled first mount and first rows"
    end
  end)

  local function layout(name, more, extra)
    local read
    check("you", name, "Compare all visible group titles and setting labels with the fixture order.", function(ctx)
      read = readDom(ctx.state, [[
        if (!tab(".cnr-panel", "Settings")) return
        const root = all(".cnr-panel .p-tab").find(el => el.querySelector(".p-sec.more"))
        if (!root) return
        const entries = [...root.children].filter(el => visible(el) && el.matches(".p-sec,.set"))
        const toggle = root.querySelector(".p-sec.more")
        const expanded = !!toggle.nextElementSibling?.matches(".p-sec:not(.more)")
        if (expanded !== params.more) { toggle.click(); return }
        const vehicleTraffic = setting("Traffic")
        return {
          order: entries.map(el => el.matches(".p-sec:not(.more)") ? "[" + text(el) + "]" : text(el.querySelector(".set-name") || el.querySelector(".p-grow") || el)),
          traffic: text(vehicleTraffic?.querySelector(".set-value")),
          help: vehicleTraffic ? rowTexts(vehicleTraffic, ".set-help") : [],
        }
      ]], {more = more})
    end, function(ctx)
      local current = read(ctx.t)
      local p = ctx.state.panel
      if not current then return end
      local expected = settingsOrder(p.settings, more)
      local function upper(list)
        local out = {}
        for i, v in ipairs(list) do out[i] = type(v) == "string" and v:upper() or v end
        return out
      end
      if not same(upper(current.order), upper(expected)) then
        local seen = table.concat(current.order, " | ")
        if ctx.state.lastMismatch ~= seen then
          ctx.state.lastMismatch = seen
          log("W", "cnr74", name .. " saw: " .. seen .. " || expected: " .. table.concat(expected, " | "))
        end
        return
      end
      if extra and (current.traffic ~= "3 for the runner" or not p.trafficNote or current.help[2] ~= p.trafficNote) then return end
      return extra and (current.traffic .. " / " .. p.trafficNote) or table.concat(current.order, " / ")
    end)
  end
  layout("compact settings order", false)
  layout("expanded settings order", true)
  apply("clear conditions", "Set a clear sky, no weather changes, helicopter off and traffic off.", {
    weather = "clear", weatherChanges = false, helicopter = false, trafficPerPlayer = 0, trafficRunnerOnly = false,
  })
  layout("clear sky hides dependent settings", true)
  apply("random weather", "Save Random weather through the host panel.", {weather = "random"})
  layout("random weather reveals chance and strike intervals", true)
  apply("thunderstorm weather and helicopter", "Save Thunderstorm weather and turn the helicopter on.", {
    weather = "thunderstorm", helicopter = true,
  })
  layout("thunderstorm and helicopter dependencies", true)
  apply("runner traffic", "Set three traffic cars and runner-only traffic while turning the helicopter back off.", {
    trafficPerPlayer = 3, trafficRunnerOnly = true, helicopter = false,
  })
  layout("runner traffic label and note", true, true)

  apply("prepare three UI edits", "Set the three numeric controls to their defaults and set the excluded controls away from default.", function(ctx)
    local defaults = ctx.state.defaults
    local values = {autoNextRound = not defaults.autoNextRound, carMode = defaults.carMode == "random" and "evolving" or "random"}
    for key in pairs(edited) do values[key] = defaults[key] end
    ctx.state.excluded = {autoNextRound = values.autoNextRound, carMode = values.carMode}
    return values
  end)
  dom("you", "edit three controls", "Press plus on Head start, Catch distance and Reset wait in one save batch.", [[
    if (!tab(".cnr-panel", "Settings")) return
    if (Object.entries(params).some(([label, value]) => text(setting(label)?.querySelector(".set-value")) !== value)) return
    const controls = Object.keys(params).map(label => setting(label)?.querySelector(".set-control button:last-child"))
    if (controls.some(el => !el || el.disabled)) return
    controls.forEach(el => el.click())
    return true
  ]], function(ctx)
    local s, values = ctx.state, {}
    s.beforeEdits = #ctx.events("cnr_panelReply")
    local shownDefaults = {}
    for key, label in pairs(edited) do
      values[key] = s.defaults[key] + 1
      shownDefaults[label] = s.defaults[key] .. (key == "catchRadiusMeters" and " m" or " s")
    end
    s.edits = values
    return shownDefaults
  end)
  local function acknowledged(ctx, after, values)
    local keys = {}
    for i, event in ipairs(ctx.events("cnr_panelReply")) do
      local reply = event.data
      if i > after and reply.id ~= nil and type(reply.keys) == "table" then
        if reply.ok ~= true then return false end
        for _, key in ipairs(reply.keys) do keys[key] = true end
      end
    end
    for key in pairs(values) do if not keys[key] then return false end end
    return matches(ctx.state.panel.settings, values)
  end
  step("you", "wait for panel save", "Wait for the setting save reply and server readback before closing.", nil, function(ctx)
    local s = ctx.state
    local done = acknowledged(ctx, s.beforeEdits, s.edits)
    if not done then
      local parts = {}
      for i, event in ipairs(ctx.events("cnr_panelReply")) do
        if i > s.beforeEdits then
          local r = event.data
          parts[#parts + 1] = tostring(r.id) .. ":" .. tostring(r.ok) .. ":" .. (type(r.keys) == "table" and table.concat(r.keys, ",") or "-")
        end
      end
      for key, value in pairs(s.edits) do
        parts[#parts + 1] = key .. "=" .. tostring(s.panel.settings[key]) .. "/" .. tostring(value)
      end
      local seen = table.concat(parts, " ")
      if s.lastSaveSeen ~= seen then
        s.lastSaveSeen = seen
        log("W", "cnr74", "panel save: " .. seen)
      end
    end
    return done
  end)
  dom("you", "close edited panel", "Close the host panel and wait for its Vue view to unmount.", [[
    const panel = all(".cnr-panel")[0]
    if (!panel) return true
    panel.querySelector(".cnr-card-close")?.click()
  ]])
  local editRead
  check("you", "edits survive reopen", "Reopen the panel, select Settings and compare all three rendered saved values.", function(ctx)
    local s, labels = ctx.state, {}
    for key, label in pairs(edited) do
      labels[label] = s.edits[key] .. (key == "catchRadiusMeters" and " m" or " s")
    end
    arcade.apps.open("panel")
    editRead = readDom(s, [[
      if (tab(".cnr-panel", "Settings") && Object.entries(params).every(([label, value]) =>
        text(setting(label)?.querySelector(".set-value")) === value)) return true
    ]], labels)
  end, function(ctx) if editRead(ctx.t) then return "three saved values rendered after a fresh mount" end end)

  dom("you", "press Back to default", "Press the changed Head start row's Back to control.", [[
    const row = setting("Head start")
    if (!row?.querySelector(".set-value.changed")) return
    const buttons = row.querySelectorAll(".set-control button")
    if (buttons.length !== 3) return
    buttons[0].click()
    return true
  ]], function(ctx)
    ctx.state.beforeUndo = #ctx.events("cnr_panelReply")
  end)
  local undoRead
  check("you", "single setting reset", "Verify the undo save and the rendered default Head start value.", function(ctx)
    undoRead = readDom(ctx.state, [[
      if (text(setting("Head start")?.querySelector(".set-value:not(.changed)")) === params.value) return true
    ]], {value = ctx.state.defaults.headStartSeconds .. " s"})
  end, function(ctx)
    if undoRead(ctx.t) and acknowledged(ctx, ctx.state.beforeUndo, {headStartSeconds = ctx.state.defaults.headStartSeconds}) then
      return "Head start restored to its default"
    end
  end)
  dom("you", "confirm settings reset", "Press Reset to default and confirm with Click again to reset.", [[
    const confirm = button(".cnr-panel", "Click again to reset")
    if (confirm) { confirm.click(); return true }
    button(".cnr-panel", "Reset to default")?.click()
  ]], function(ctx)
    ctx.state.beforeReset = #ctx.events("cnr_panelReply")
  end)
  check("you", "reset preserves dedicated controls", "Verify the saved reset values and the non-default Auto and Car mode controls.", nil, function(ctx)
    local s, defaults = ctx.state, {}
    for key, value in pairs(s.defaults) do if s.excluded[key] == nil then defaults[key] = value end end
    if not acknowledged(ctx, s.beforeReset, defaults) then return end
    assert(matches(s.panel.settings, s.excluded) and s.panel.auto == s.excluded.autoNextRound, "reset changed Auto or Car mode")
    return "all Settings values reset; Auto and Car mode kept their non-default values"
  end)
  apply("restore after settings tab", "Restore the complete host configuration after the reset check.", function(ctx) return ctx.state.original end)

  local hudViewRead
  step("you", "capture settings card state", "Record whether Your settings was already open before making room for the card check.", function(ctx)
    hudViewRead = readDom(ctx.state, [[
      if (all(".hud-settings").length) return {open: true}
      if (all(".hud-lobby, .hud-tab").length) return {open: false}
    ]])
  end, function(ctx)
    local result = hudViewRead(ctx.t)
    if not result then return end
    ctx.state.cardWasOpen = result.open
    return true
  end)
  dom("you", "make room for settings card", "Close the panel and expand a collapsed Cops and Robbers HUD.", [[
    const panel = all(".cnr-panel")[0]
    if (panel) { panel.querySelector(".cnr-card-close")?.click(); return }
    const expand = button(".cnr-hud .hud-tab", "Cops and Robbers")
    if (expand) { expand.click(); return }
    if (all(".hud-settings").length) {
      all(".hud-settings .cnr-card-close")[0]?.click()
      return
    }
    if (button(".hud-lobby", "Settings")) return true
  ]])
  apply("enable host sirens", "Allow sirens to establish the normal preference-card descriptions.", function(ctx)
    cnr_lib.send(ctx, "cnr_panel", {action = "open"})
    pref("siren", true)
    return {sirensAllowed = true}
  end)

  local cardMountRead
  check("you", "Your settings row timing", "Open Your settings and measure the time until its first rows appear.", function(ctx)
    cardMountRead = readDom(ctx.state, "openSettingsCard()\n" .. watchMount([[all(".hud-settings").length]], prefsRoot, ".row") .. [[
      return {lobby: !!button(".hud-lobby", "Settings"), card: !!all(".hud-settings").length}
    ]])
  end, function(ctx)
    local result = cardMountRead(ctx.t)
    if result and result.ms then
      reportMount(ctx, "Your settings", result)
      return "sampled first card and first rows"
    end
    if ctx.elapsed() >= 2 and not ctx.state.reportedCardWait then
      ctx.state.reportedCardWait = true
      ctx.note(result and ("Waiting for Your settings rows; lobby=" .. tostring(result.lobby) .. "; card=" .. tostring(result.card))
        or "Waiting for the Your settings DOM reading")
    end
  end)
  local function card(name, blocked)
    local read
    check("you", name, "Compare rendered labels and descriptions and read the actual Siren switch.", function(ctx)
      read = readDom(ctx.state, [[
        const shown = openSettingsCard()
        const rows = all(".hud-settings .row")
        const siren = cardRow("Siren")
        const control = siren?.querySelector(".bng-switch-control")
        return {
          card: shown,
          lobby: !!all(".hud-lobby").length,
          rows: rows.map(el => [text(el.querySelector(".name")), text(el.querySelector(".desc"))]),
          present: !!control,
          off: !!control && !control.classList.contains("is-checked"),
          disabled: !!control?.hasAttribute("disabled"),
        }
      ]])
    end, function(ctx)
      local result = read(ctx.t)
      local problem
      if not result then
        if ctx.elapsed() < 1 then return end
        problem = "no DOM reading"
      elseif not result.card then problem = result.lobby and "card closed with lobby visible" or "card and lobby hidden"
      elseif #result.rows ~= #prefsRows then problem = #result.rows .. " rows"
      elseif not result.present then problem = "no siren switch"
      elseif result.disabled ~= blocked then problem = "disabled=" .. tostring(result.disabled)
      elseif result.off ~= blocked then problem = "off=" .. tostring(result.off) end
      for i, row in ipairs(prefsRows) do
        local label, desc = row[1], blocked and row[1] == "Siren" and disabledSiren or row[2]
        if not problem and not same(result.rows[i], {label, desc}) then
          problem = "row " .. i .. " " .. tostring(result.rows[i] and result.rows[i][1]) .. " / " .. tostring(result.rows[i] and result.rows[i][2])
        end
      end
      if problem then
        if ctx.state.lastCardProblem ~= problem then
          ctx.state.lastCardProblem = problem
          ctx.note(name .. ": " .. problem)
        end
        return
      end
      return blocked and disabledSiren or "all preference rows in fixture order"
    end)
  end
  card("Your settings fixture order", false)
  apply("disable host sirens", "Turn off cop sirens through the host panel while the card remains open.", {sirensAllowed = false})
  card("host-disabled siren", true)
  apply("restore host sirens", "Return the host siren setting to its captured value.", function(ctx)
    pref("siren", ctx.state.prefs.siren)
    return {sirensAllowed = ctx.state.original.sirensAllowed}
  end)

  local routes = {always = "Always", sight = "Out of sight", never = "Never"}
  local function preferences(name, restore)
    local read, expected
    check("you", name, "Press the beam, helicopter sound and route controls and verify the resulting local values.", function(ctx)
      local s = ctx.state
      if restore then
        expected = {beam = s.prefs.beam, sound = s.prefs.sound, route = s.prefs.route}
      else
        expected = {beam = not s.prefs.beam, sound = not s.prefs.sound, route = s.prefs.route == "always" and "never" or "always"}
      end
      read = readDom(s, [[
        if (!openSettingsCard()) return
        const beam = cardRow("Searchlight beam")?.querySelector(".bng-switch")
        const sound = cardRow("Helicopter sound")?.querySelector(".bng-switch")
        const route = button(".hud-settings .choices", params.route)
        if (!(beam && sound && route)) return
        if (beam.classList.contains("bng-switch-on") !== params.beam) beam.click()
        if (sound.classList.contains("bng-switch-on") !== params.sound) sound.click()
        if (route.getAttribute("accent") !== "main") route.click()
        return true
      ]], {beam = expected.beam, sound = expected.sound, route = routes[expected.route]}, true)
    end, function(ctx)
      if read(ctx.t) and matches(arcade.prefs.values(), expected) then return "beam, sound and route confirmed" end
    end)
  end
  preferences("card controls change preferences", false)
  preferences("card preferences restored", true)
  dom("you", "close settings card", "Close Your settings before starting the chase.", [[
    const close = all(".hud-settings .cnr-card-close")[0]
    if (close) close.click()
    else if (!all(".hud-settings").length) return true
  ]])

  apply("configure short chase", "Configure a quiet random-car round with no traffic or automatic next round.", {
    autoNextRound = false, carMode = "random", weather = "clear", weatherChanges = false, timeOfDay = "noon",
    helicopter = false, trafficPerPlayer = 0, headStartSeconds = 0, runnerCountdownSeconds = 0,
    roundTimeLimitSeconds = 0, catchHoldSeconds = 3600,
  })
  step("you", "join for normal round", "Rejoin as the cop only for the two-player round.", function(ctx)
    sitOut(false)
    ctx.signal("round-fixture-ready")
  end)
  local boardRead
  local boardRows = [[
    const rows = all(".cnr-board .b-cols-round")
    if (rows.length || all(".cnr-board .b-tab .b-empty").some(el => text(el) === "No rounds yet")) {
      const first = rows[0]
      return {count: rows.length, player: text(first?.querySelector(".b-text b")), time: text(first?.querySelector(".b-right")),
        more: !!button(".cnr-board .b-tab", "Show more"),
        page: params.page && rows.map(el => ({label: text(el), player: text(el.querySelector(".b-text b")), time: text(el.querySelector(".b-right"))}))}
    }
  ]]
  local function setBoard(ctx, filter)
    cnr_lib.send(ctx, "cnr_board", {action = "filter", map = filter.filter, mode = filter.mode, traffic = filter.traffic})
  end
  step("runner", "subscribe before the round", "Wait for the host fixture, then open and subscribe to the leaderboard.", nil, function(ctx)
    if not ctx.signaled("you", "round-fixture-ready") then return end
    local s = ctx.state
    if not s.boardRequested then
      s.boardRequested = true
      sitOut(false)
      arcade.apps.open("board")
      cnr_lib.send(ctx, "cnr_board", {action = "open"})
    end
    if not s.board then return end
    if not s.boardOriginal then
      s.boardOriginal = s.board
      setBoard(ctx, {filter = s.board.map, mode = "all", traffic = "all"})
    end
    return s.board.filter == s.board.map and s.board.mode == "all" and s.board.traffic == "all"
  end, 600)
  local boardTabRead
  step("runner", "capture guest board tab", "Remember the originally selected leaderboard tab before switching to Rounds.", function(ctx)
    if not ctx.state.wasOpen then return end
    boardTabRead = readDom(ctx.state, [[
      const active = all(".cnr-board .tab-active-tab")[0]
      if (active) return text(active)
    ]])
  end, function(ctx)
    local s = ctx.state
    if not s.wasOpen then return true end
    s.boardTab = boardTabRead(ctx.t)
    return s.boardTab ~= nil
  end)
  step("runner", "capture old leaderboard", "Open Rounds and capture the top row and rendered count before the chase.", function(ctx)
    boardRead = readDom(ctx.state, [[
      if (!tab(".cnr-board", "Rounds")) return
      const back = button(".cnr-board", "All rounds")
      if (back) { back.click(); return }
    ]] .. boardRows)
  end, function(ctx)
    local s, read = ctx.state, boardRead(ctx.t)
    local rounds = s.board.rounds or {}
    if not read or read.count ~= #rounds then return end
    if checkPaging then
      assert(s.board.moreRounds and #rounds == 30, "seed at least 31 rounds on this map for the pagination suite")
    end
    s.oldRounds, s.oldBoard = {}, read
    for _, row in ipairs(rounds) do s.oldRounds[row.id] = true end
    ctx.signal("board-ready")
    return true
  end)
  step("you", "start guest chase", "Wait for the guest's board and both players to be participating before starting.", nil, function(ctx)
    if not ctx.signaled("runner", "board-ready") then return end
    local s, runner, present = ctx.state, ctx.store.get("74-runner"), {}
    for _, player in ipairs(s.panel.players) do
      if not player.sitOut then present[player.name] = true end
    end
    if not (present[s.nick] and present[runner]) then return end
    s.started = true
    command(ctx, "start " .. runner)
    return true
  end, 120)
  for _, role in ipairs({"you", "runner"}) do
    step(role, role .. " takes assigned seat", "Wait for the expected role and the registered round car before signaling readiness.", nil, function(ctx)
      local setup = ctx.state.setup
      if not setup then return end
      assert(setup.role == (role == "you" and "cop" or "runner"), "unexpected round role")
      if not seatedInRound() then return end
      ctx.signal("seated")
      return true
    end, 180)
  end
  step("you", "GO with both cars seated", "Start the chase after both clients confirm their round cars.", nil, function(ctx)
    local p = ctx.state.panel
    if ctx.signaled("runner", "seated") and p.can.go and not p.goBlocked and seatedInRound() then
      command(ctx, "go")
      return true
    end
  end, 180)
  step("you", "end short normal chase", "Call End after three seconds of chasing to record a real leaderboard run.", nil, function(ctx)
    local p = ctx.state.panel
    if p.phase == "running" and p.elapsed >= 3 then command(ctx, "end"); return true end
  end, 90)
  for _, role in ipairs({"you", "runner"}) do
    local name = role .. " sees top three in result"
    local read
    steps.required[role][#steps.required[role] + 1] = name
    step(role, name, "Compare the rendered result summary and ordered ranks with the just-finished round.", function(ctx)
      read = readDom(ctx.state, [[
        const root = all(".hud-result")[0]
        if (!root) return
        return {
          title: text(root.querySelector(".cnr-hud-title")),
          summary: text(root.querySelector(".summary")),
          rows: all(".rows .row", root).map(el => [text(el.querySelector(".player")), text(el.querySelector(".cnr-mono"))]),
        }
      ]])
    end, function(ctx)
      local s, result = ctx.state, read(ctx.t)
      if not s.ended or not s.top or not result then return end
      local runner = ctx.store.get("74-runner")
      assert(s.ended.reason == "called" and s.ended.runnerName == runner and s.ended.survivedSeconds >= 3,
        "unexpected round result")
      if result.title ~= "ROUND ENDED" or result.summary ~= runner .. " survived " .. formatTime(s.ended.survivedSeconds) then return end
      if #result.rows ~= #s.top then return end
      for i, row in ipairs(s.top) do
        if row.rank ~= i or not same(result.rows[i], {i .. " · " .. row.player, row.time}) then return end
      end
      ctx.check(name, #s.top == 3, #s.top == 3 and "summary and ranks 1–3 rendered" or
        "only " .. #s.top .. " runners ranked on this map; three are needed for this check")
      return true
    end, 180)
  end
  local function renderedRounds(read, board)
    if not read then return false end
    local rounds = board.rounds or {}
    local first = rounds[1]
    return read.count == #rounds and (not first or
      (read.player == first.player and read.time == formatTime(first.survivedSeconds)))
  end
  check("runner", "open board received the new round", "Read the new run in the already-open Rounds view without refreshing it.", function(ctx)
    boardRead = readDom(ctx.state, boardRows)
  end, function(ctx)
    local s, read = ctx.state, boardRead(ctx.t)
    local newest = s.board.rounds and s.board.rounds[1]
    if newest and not s.oldRounds[newest.id] and newest.player == s.nick and newest.endReason == s.ended.reason
      and renderedRounds(read, s.board) then
      s.newest = newest.id
      return string.format("newest round %s; rendered count %d to %d", newest.id, s.oldBoard.count, read.count)
    end
  end)
  if checkPaging then
    step("runner", "click Show more", "Capture the rendered first page and click its Show more button.", function(ctx)
      local s = ctx.state
      local rounds = s.board.rounds or {}
      s.firstPage = {}
      for i, round in ipairs(rounds) do s.firstPage[i] = round.id end
      boardRead = readDom(s, [[
        const more = button(".cnr-board .b-tab", "Show more")
        const rows = all(".cnr-board .b-cols-round")
        if (!more || rows.length !== params.count) return
        const labels = rows.map(text)
        more.click()
        return labels
      ]], {count = #rounds}, true)
    end, function(ctx)
      local labels = boardRead(ctx.t)
      if not labels then return end
      ctx.state.firstPageLabels = labels
      return true
    end)
    check("runner", "Show more renders additional rounds", "Verify extra rows, retained first-page runs and the updated Show more button.", function(ctx)
      boardRead = readDom(ctx.state, boardRows, {page = true})
    end, function(ctx)
      local s, read = ctx.state, boardRead(ctx.t)
      local rounds = s.board.rounds or {}
      if #rounds <= #s.firstPage or not renderedRounds(read, s.board) or read.more ~= (s.board.moreRounds == true) then return end
      local seen = {}
      for i, round in ipairs(rounds) do
        assert(round.id and not seen[round.id], "missing or duplicate run in the expanded page")
        local row = read.page[i]
        assert(row and row.player == round.player and row.time == formatTime(round.survivedSeconds), "rendered row differs from the expanded page")
        assert(i > #s.firstPage or (round.id == s.firstPage[i] and row.label == s.firstPageLabels[i]),
          "pagination changed the rendered first page")
        seen[round.id] = true
      end
      return string.format("%d to %d rendered rows; first page retained; Show more %s",
        #s.firstPage, read.count, read.more and "offers the next page" or "removed")
    end)
    step("runner", "restore leaderboard page size", "Reopen the seeded board and verify the first page and Show more are restored.", function(ctx)
      local s = ctx.state
      cnr_lib.send(ctx, "cnr_board", {action = "close"})
      setBoard(ctx, s.board)
      boardRead = readDom(s, boardRows)
    end, function(ctx)
      local s, read = ctx.state, boardRead(ctx.t)
      local rounds = s.board.rounds or {}
      if #rounds ~= #s.firstPage or not renderedRounds(read, s.board) or not read.more or not s.board.moreRounds then return end
      s.firstPage = nil
      return true
    end)
  end
  local filterRead
  check("runner", "leaderboard filter excludes random run", "Select Evolving build and verify that the random round leaves the rendered list.", function(ctx)
    filterRead = readDom(ctx.state, [[
      if (!selectFilter(1, "Evolving build")) return
    ]] .. boardRows)
  end, function(ctx)
    local s, read = ctx.state, filterRead(ctx.t)
    if s.board.mode ~= "evolving" or not renderedRounds(read, s.board) then return end
    for _, row in ipairs(s.board.rounds or {}) do
      assert(row.id ~= s.newest and row.mode == "evolving", "filtered board includes a non-evolving run")
    end
    return "Evolving build selected and rendered; random round absent"
  end)
  step("runner", "restore board filter", "Restore the guest's initial map, car mode and traffic filters.", function(ctx)
    setBoard(ctx, ctx.state.boardOriginal)
  end, function(ctx)
    local s, p = ctx.state, ctx.state.boardOriginal
    if matches(s.board, {filter = p.filter, mode = p.mode, traffic = p.traffic}) then
      s.boardRestored = true
      return true
    end
  end)
  step("runner", "restore guest board view", "Return to the guest's original leaderboard tab if the app was already open.", function(ctx)
    local s = ctx.state
    if not s.boardTab then return end
    boardTabRead = readDom(s, [[if (tab(".cnr-board", params.tab)) return true]], {tab = s.boardTab})
  end, function(ctx)
    return not ctx.state.boardTab or boardTabRead(ctx.t) == true
  end)
  local function restoreParticipation(ctx)
    if ctx.state.sitOut ~= require("copsAndRobbers/hudfeed").sittingOut() then sitOut(ctx.state.sitOut) end
  end
  local function participationRestored(ctx)
    return ctx.state.sitOut == require("copsAndRobbers/hudfeed").sittingOut()
  end
  step("runner", "restore guest participation", "Wait for the guest's original sit-out setting before signaling completion.", restoreParticipation, function(ctx)
    if participationRestored(ctx) then
      ctx.signal("board-restored")
      return true
    end
  end)
  step("you", "finish after guest readback", "Keep both clients connected until the guest's board check and filter restoration finish.", nil, function(ctx)
    return ctx.signaled("runner", "board-restored")
  end, 120)
  apply("restore original host configuration", "Send back all captured settings and wait for server confirmation.", function(ctx)
    return ctx.state.original
  end)
  step("you", "restore host participation and preferences", "Restore and read back the host's sit-out state and the original local preferences.", function(ctx)
    restoreParticipation(ctx)
    for key, value in pairs(ctx.state.prefs) do pref(key, value) end
  end, function(ctx)
    return participationRestored(ctx) and matches(arcade.prefs.values(), ctx.state.prefs)
  end)
  step("you", "restore original panel view", "Reopen the original host panel and restore its selected tab and More state.", function(ctx)
    local s = ctx.state
    if not s.panelView then return end
    arcade.apps.open("panel")
    viewRead = readDom(s, [[
      if (!tab(".cnr-panel", params.tab)) return
      if (params.tab === "Settings") {
        const more = all(".cnr-panel .p-sec.more")[0]
        if (!more) return
        if (!!more.nextElementSibling?.matches(".p-sec:not(.more)") !== params.more) { more.click(); return }
      }
      return true
    ]], s.panelView)
  end, function(ctx)
    return not ctx.state.panelView or viewRead(ctx.t) == true
  end)
  step("you", "restore settings card state", "Leave Your settings open only if the card was open when the suite started.", function(ctx)
    if not ctx.state.cardWasOpen then return end
    hudViewRead = readDom(ctx.state, [[
      if (all(".hud-settings").length) return true
      button(".hud-lobby", "Settings")?.click()
    ]])
  end, function(ctx)
    return not ctx.state.cardWasOpen or hudViewRead(ctx.t) == true
  end)

  steps.cleanup = function(ctx)
    local s = ctx.state
    if not s.callback then return end
    if _G.cnrSettingsReading == s.callback then _G.cnrSettingsReading = nil end
    be:queueJS([[
      window.cnr74Mount?.observer.disconnect()
      delete window.cnr74Mount
      delete window.cnr74Action
      delete window.cnr74TryCard
      delete window.cnr74TryFilter
    ]])
    if ctx.role == "you" then
      if s.started and not s.ended then command(ctx, "stop") end
      if s.hostDirty and s.original then save(ctx, "74-cleanup", s.original) end
      for key, value in pairs(s.prefs or {}) do pref(key, value) end
      if s.cardWasOpen == false then be:queueJS('document.querySelector(".hud-settings .cnr-card-close")?.click()') end
    elseif s.boardOriginal and not s.boardRestored then
      if s.firstPage then cnr_lib.send(ctx, "cnr_board", {action = "close"}) end
      setBoard(ctx, s.boardOriginal)
    end
    if s.sitOut ~= nil and s.sitOut ~= require("copsAndRobbers/hudfeed").sittingOut() then sitOut(s.sitOut) end
    if s.wasOpen then arcade.apps.open(s.app) else arcade.apps.close(s.app) end
    cnr_lib.send(ctx, "cnr_" .. s.app, {action = s.wasOpen and "open" or "close"})
  end
  return steps
end
