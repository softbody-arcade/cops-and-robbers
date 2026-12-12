local cnr_lib = require("arcadePlaytest/suites/cnr_lib")()

local COUNTDOWN = 25
local HELP_FILE = "settings/cnr_help_seen.json"
local MIRROR = "covet_mirror_R"
local lastToken = 0

local function command(ctx, text)
  cnr_lib.send(ctx, "cnr_panel", {action = "command", text = text})
end

local function requestPanel(ctx)
  local s = ctx.state
  if ctx.t < (s.nextPanelRequest or 0) then return end
  cnr_lib.send(ctx, "cnr_panel", {action = "open"})
  s.nextPanelRequest = ctx.t + 2
end

local function pref(key, value)
  arcade.ui({action = "setting", key = key, value = value})
end

local function seat()
  local key = arcade.traffic.roundCar(MPConfig.getPlayerServerID())
  local row = key and MPVehicleGE.getVehicles()[key]
  local id = row and not row.isDeleted and row.isSpawned ~= false and tonumber(row.gameVehicleID)
  local vehicle = id and be:getObjectByID(id)
  if vehicle and vehicle == require("copsAndRobbers/game").ownVehicle() then return vehicle end
end

local function openApp(s, name)
  if not arcade.apps.isOpen(name) then
    s.opened[name] = true
    arcade.apps.open(name)
  end
end

local function listenDom(s)
  assert(not _G.cnrPresentationReading, "another presentation probe is active")
  s.callback = function(token, encoded)
    if token ~= s.token then return end
    local decoded = encoded:gsub("%%(%x%x)", function(byte) return string.char(tonumber(byte, 16)) end)
    local reply = jsonDecode(decoded)
    s.reading = type(reply) == "table" and reply.value or nil
  end
  _G.cnrPresentationReading = s.callback
end

local function readDom(s, script, parameters)
  lastToken = lastToken + 1
  s.token = lastToken
  s.reading = nil
  local token, nextRead = s.token, 0
  local js = [[(() => {
    const token = ]] .. token .. [[;
    const params = ]] .. (parameters and jsonEncode(parameters) or "{}") .. [[;
    const visible = el => el.getClientRects().length && getComputedStyle(el).visibility === "visible"
    const all = (selector, root = document) => [...root.querySelectorAll(selector)].filter(visible)
    const text = el => el?.innerText.replace(/\p{Co}/gu, "").replace(/\s+/g, " ").trim()
    const first = selector => all(selector)[0]
    const matchesText = (el, label) => text(el)?.toLowerCase() === label.toLowerCase()
    const button = (root, label) => all(root + " button").find(el => !el.disabled && matchesText(el, label))
    const tab = (root, label) => {
      const item = all(root + " .tab-item").find(el => matchesText(el, label))
      if (!item) return false
      if (item.classList.contains("tab-active-tab")) return true
      item.click()
      return false
    }
    const throttle = (key, action) => {
      const attempts = window.cnr204Attempts ||= {}
      if (performance.now() < (attempts[key] || 0)) return
      attempts[key] = performance.now() + 1000
      action()
    }
    const filter = (index, label, display = label) => {
      const input = all(".cnr-board .bng-dropdown.b-filter")[index]
      if (!input) return
      const selected = text(input.querySelector(".b-filter-text, .dropdown-display-label")) || text(input)
      if (typeof display === "string" ? selected.toLowerCase() === display.toLowerCase() : display.test(selected)) return true
      const options = all(".bng-dropdown-content .dropdown-option")
      const choice = options.find(el => matchesText(el, label))
      if (choice) choice.click()
      else if (!options.length) throttle(label, () => input.click())
    }
    const action = fn => {
      const results = window.cnr204Actions ||= {}
      return results[token] ??= fn()
    }
    const result = (() => { ]] .. script .. [[ })()
    if (result === undefined) return
    const data = encodeURIComponent(JSON.stringify({value: result}))
    window.bngApi.engineLua("if cnrPresentationReading then cnrPresentationReading(" + token + ",[=[" + data + "]=]) end")
  })()]]
  return function(t)
    if t >= nextRead then be:queueJS(js); nextRead = t + 0.15 end
    return s.reading
  end
end

local function rosterPlayer(panel, nick)
  for _, player in ipairs(panel.players or {}) do
    if player.name == nick then return player end
  end
end

local function formatTime(seconds)
  local value = math.floor(seconds)
  return string.format("%d:%02d", math.floor(value / 60), value % 60)
end

local function removeMirror()
  local car = assert(seat(), "runner must still be in the assigned car")
  local manager = core_vehicle_partmgmt
  local cfg = assert(manager.getConfigOfVehicle(car:getID()), "missing Covet configuration")
  local tree = deepcopy(assert(cfg.partsTree, "missing Covet part tree"))
  local function find(node)
    if node.id == MIRROR then return node end
    for _, child in pairs(node.children or {}) do
      local item = find(child)
      if item then return item end
    end
  end
  local slot = assert(find(tree), "seeded Covet needs a right mirror slot")
  assert(slot.chosenPartName == MIRROR and not next(slot.children or {}), "expected the stock right mirror")
  assert(manager.getConfig() == cfg, "vehicle configuration editor targets another vehicle")
  slot.chosenPartName = ""
  manager.setPartsTreeConfig(tree, true, slot)
end

return function(h)
  local steps = {required = {you = {}, runner = {}}}
  local function add(role, step)
    step.fatal = true
    step.description = step.description or step.question or step.name
    steps[#steps + 1] = h.on(role, step)
  end
  local function step(role, name, description, enter, poll, timeout)
    add(role, {name = name, description = description, timeout = timeout or 30, enter = enter, poll = poll})
  end
  local function waitFor(role, name, who, signal, timeout)
    add(role, h.waitFor(name, who, signal, timeout))
  end
  local function look(role, name, question)
    local observedAt
    step(role, "settle " .. name, "Let the observed browser state reach the game frame before capture.", function(ctx)
      observedAt = ctx.t
    end, function(ctx) return ctx.t - observedAt >= 1.25 end)
    add(role, h.look(name, question))
  end
  local function check(role, name, description, enter, poll, timeout)
    local required = steps.required[role]
    required[#required + 1] = name
    step(role, name, description, enter, function(ctx)
      local detail = poll(ctx)
      if not detail then return end
      ctx.pass(name, detail == true and description or detail)
      return true
    end, timeout)
  end
  local function dom(role, name, description, script, ready, params, timeout)
    local read
    check(role, name, description, function(ctx)
      read = readDom(ctx.state, script, params and params(ctx))
    end, function(ctx)
      if not ready or ready(ctx) then return read(ctx.t) == true end
    end, timeout)
  end

  for _, clientRole in ipairs({"you", "runner"}) do
    step(clientRole, clientRole .. " listens", "Join the lobby and listen before any round starts.", function(ctx)
      local s = ctx.state
      assert(arcade and AddEventHandler and TriggerServerEvent, "Cops and Robbers must be connected")
      s.nick, s.opened, s.replies = assert(MPConfig.getNickname()), {}, {}
      s.units = settings.getValue("uiUnitLength")
      local prefs = arcade.prefs.values()
      s.hidden, s.sound = prefs.hudHidden, prefs.sound
      s.sitOut = require("copsAndRobbers/hudfeed").sittingOut()
      if s.hidden then pref("hudHidden", false) end
      if s.sitOut then arcade.ui({action = "sitOut", on = false}) end
      s.helpOpen = arcade.apps.isOpen("howto")
      s.helpFile = FS:fileExists(HELP_FILE) and assert(readFile(HELP_FILE), "could not read original help flag") or false
      listenDom(s)
      for _, event in ipairs({"roundSetup", "roundEnd", "countdown", "release", "queued", "rebuild", "applied", "top", "spectate", "autoNext"}) do
        ctx.listen("cnr_" .. event, function(data) s[event] = data end)
      end
      if clientRole == "you" then
        s.panelOpen, s.boardOpen = arcade.apps.isOpen("panel"), arcade.apps.isOpen("board")
        ctx.listen("cnr_panelState", function(data) s.panel = data end)
        ctx.listen("cnr_panelReply", function(data) if data.id then s.replies[data.id] = data end end)
        ctx.listen("cnr_boardState", function(data) s.board = data end)
        cnr_lib.send(ctx, "cnr_panel", {action = "open"})
      else
        ctx.store.set("presentation-runner", s.nick)
      end
    end)
    local lobbyReading
    check(clientRole, clientRole .. " lobby HUD", "Read the lobby heading and enabled actions on each client.", function(ctx)
      lobbyReading = readDom(ctx.state, [[
        const expand = button(".hud-tab", "Cops and Robbers")
        if (expand) throttle("expand-hud", () => expand.click())
        const actions = all(".hud-lobby .cnr-card-actions button")
        return {
          shown: !!first(".cnr-hud"),
          heading: text(first(".hud-lobby .cnr-card-title")),
          actions: actions.map(text),
          ready: matchesText(first(".hud-lobby .cnr-card-title"), "Cops and Robbers") &&
            !!button(".hud-lobby", "Settings") && !!button(".hud-lobby", "How to play") && !!button(".hud-lobby", "Sit out"),
          labelled: actions.every(el => !el.classList.contains("empty")),
        }
      ]])
    end, function(ctx)
      local s = ctx.state
      if ctx.t >= (s.nextHello or 0) then
        arcade.ui({action = "hello"})
        s.nextHello = ctx.t + 2
      end
      local reading = lobbyReading(ctx.t)
      if reading and reading.ready then
        assert(reading.labelled, "BeamNG treats a labelled lobby button as icon-only")
        return "heading and lobby actions visible"
      end
      local placement = ("placed=%s hud=%s announce=%s"):format(
        tostring(arcade.apps.placed()), tostring(arcade.apps.isOpen("hud")), tostring(arcade.apps.isOpen("announce")))
      local sample = reading and ("%s shown=%s heading=%s actions=%s"):format(
        placement, tostring(reading.shown), tostring(reading.heading), table.concat(reading.actions or {}, ", "))
        or placement .. " waiting for browser readback"
      if sample ~= s.hudSample then
        s.hudSample = sample
        ctx.note(sample)
      end
    end, 90)
    if clientRole == "you" then
      look("you", "HUD lobby", "Compare the lobby heading, online count, action order, placement and contrast.")
    else
      dom("runner", "Help opens on first join", "Verify the fresh managed profile shows Help, the HUD and Announcements.", [[
        if (matchesText(first(".how-to-play .cnr-card-title"), "How to play") && first(".how-to-play .tab-item")) return true
      ]], function() return arcade.apps.placed() and arcade.apps.isOpen("hud") and arcade.apps.isOpen("announce") end, nil, 120)
      look("runner", "How to play first join", "Compare the initially placed Help app and its visible Basics tab.")
      local firstHelpClose
      check("runner", "Close first-join help", "Click Got it and require the actual saved Help marker.", function(ctx)
        firstHelpClose = readDom(ctx.state, [[
          const clicked = action(() => {
            const close = button(".how-to-play", "Got it")
            if (close) { close.click(); return true }
            const open = button(".hud-lobby", "How to play")
            if (open) throttle("reopen-first-help", () => open.click())
          })
          return { clicked: clicked === true, hidden: !first(".how-to-play") }
        ]])
      end, function(ctx)
        local reading = firstHelpClose(ctx.t)
        local data = FS:fileExists(HELP_FILE) and jsonReadFile(HELP_FILE)
        local seen = type(data) == "table" and data.seen == true
        if reading and reading.clicked and reading.hidden and seen then
          ctx.signal("guest-ready")
          return "clicked Got it and read the persisted Help marker"
        end
        local sample = ("clicked=%s hidden=%s seen=%s layout open=%s"):format(
          tostring(reading and reading.clicked), tostring(reading and reading.hidden), tostring(seen),
          tostring(arcade.apps.isOpen("howto")))
        if sample ~= ctx.state.helpSample then
          ctx.state.helpSample = sample
          ctx.note(sample)
        end
      end, 90)
    end
  end

  local fixture = {
    autoNextRound = true, autoNextDelaySeconds = 120, carMode = "evolving", weather = "clear",
    weatherChanges = false, timeOfDay = "noon", helicopter = false, trafficPerPlayer = 0,
    headStartSeconds = 0, runnerCountdownSeconds = COUNTDOWN, roundTimeLimitSeconds = 0,
    catchHoldSeconds = 3600, sirensAllowed = false,
  }
  local function save(ctx, id, values)
    cnr_lib.send(ctx, "cnr_panel", {action = "settings", id = "204-" .. id, values = values})
  end
  local function saved(ctx, id, values)
    local s = ctx.state
    local reply = s.replies["204-" .. id]
    if not reply then return end
    assert(reply.ok, reply.text)
    for key, value in pairs(values) do if s.panel.settings[key] ~= value then return end end
    return true
  end
  step("you", "configure presentation round", "Save original settings and configure the disposable Covet round.", nil, function(ctx)
    local s = ctx.state
    if s.saved then return saved(ctx, "fixture", fixture) end
    if not s.panel or not ctx.signaled("runner", "guest-ready") then return end
    local p = s.panel
    assert(p.phase == "idle" and p.can.settings and p.map == "west_coast_usa", "stage as host on idle West Coast USA")
    assert(p.build and p.build.step == 0 and p.build.label:find("Covet", 1, true), "seed the stock Covet evolving build")
    local host, guest = rosterPlayer(p, s.nick), rosterPlayer(p, ctx.store.get("presentation-runner"))
    if not host or host.sitOut or not guest or guest.sitOut then return end
    s.saved = {}
    for key in pairs(fixture) do
      assert(p.settings[key] ~= nil, "missing original " .. key)
      s.saved[key] = p.settings[key]
    end
    save(ctx, "fixture", fixture)
  end, 120)

  dom("you", "HUD settings rows", "Open Settings from the lobby and read preference row order and the host-disabled siren.", [[
    if (!first(".hud-settings")) {
      const control = button(".hud-lobby", "Settings")
      if (control) throttle("settings", () => control.click())
      return
    }
    const rows = all(".hud-settings .row")
    const labels = rows.map(row => text(row.querySelector(".name")))
    if (JSON.stringify(labels) === JSON.stringify([
      "Auto headlights", "Searchlight beam", "Helicopter sound", "Helicopter model", "Lightning flashes",
      "Siren", "Route to the runner", "Runner's position"
    ]) && text(rows[5]).includes("Turned off by the host")) return true
  ]])
  look("you", "HUD settings", "Compare row alignment, labels, contrast and whether the disabled siren is legible.")
  local soundRead
  check("you", "HUD settings action", "Toggle Helicopter sound through its actual HUD switch and verify the preference.", function(ctx)
    soundRead = readDom(ctx.state, [[
      const row = all(".hud-settings .row").find(el => text(el.querySelector(".name")) === "Helicopter sound")
      const control = row?.querySelector(".bng-switch")
      if (control) return action(() => { control.click(); return true })
    ]])
  end, function(ctx)
    if soundRead(ctx.t) and arcade.prefs.values().sound == not ctx.state.sound then
      pref("sound", ctx.state.sound)
      return true
    end
  end)
  dom("you", "HUD settings close", "Close Your settings using its visible close control.", [[
    if (!first(".hud-settings")) return true
    first(".hud-settings .cnr-card-close")?.click()
  ]])

  step("you", "metric rules", "Use metric units for the first help reading.", function()
    settings.setValue("uiUnitLength", "metric")
  end)
  dom("you", "Help Basics", "Open How to play from the lobby and read the actual host timing values.", [[
    if (!first(".how-to-play")) {
      const control = button(".hud-lobby", "How to play")
      if (control) throttle("help", () => control.click())
      return
    }
    const body = text(first(".how-to-play .htp-tab"))
    if (tab(".how-to-play", "Basics") && body?.includes("runner goes " + params.seconds + " s later.") &&
        body.includes("Cops wait 0 s more.") && !body.includes("There's traffic:")) return true
  ]], nil, function() return {seconds = COUNTDOWN} end)
  for _, unit in ipairs({"metric", "imperial"}) do
    step("you", "Help units " .. unit, "Select " .. unit .. " rule display.", function()
      settings.setValue("uiUnitLength", unit)
    end)
    for _, role in ipairs({"Runner", "Cop"}) do
      dom("you", "Help " .. role .. " " .. unit, "Read unit-aware rules and the absent helicopter section.", [[
        if (!tab(".how-to-play", params.tab)) return
        const body = text(first(".how-to-play .htp-tab"))
        if (body?.includes("rocking back and forth within " + params.distance + " in 4 s") &&
            !body.includes("Police helicopter:")) return true
      ]], nil, function() return {tab = role, distance = unit == "metric" and "3 m" or "10 ft"} end)
    end
  end
  dom("you", "Help Resets", "Read the reset tab and both rule columns.", [[
    if (!tab(".how-to-play", "Resets")) return
    const body = text(first(".how-to-play .htp-tab"))
    if (body?.includes("You may reset") && body.includes("You may not")) return true
  ]])
  look("you", "How to play resets", "Compare rule wrapping, columns, emphasis, spacing and the selected tab.")
  dom("you", "Help Rules", "Read the evolving-car guidance and confirm disabled weather and siren rules are omitted.", [[
    if (!tab(".how-to-play", "Rules")) return
    const body = text(first(".how-to-play .htp-tab"))
    if (body?.includes("Evolving car:") && !body.includes("Changing weather:") && !body.includes("a siren and")) return true
  ]])
  dom("you", "Help close", "Close How to play and verify the app is dismissed.", [[
    if (!first(".how-to-play")) return true
    first(".how-to-play .cnr-card-close")?.click()
  ]], function() return arcade.apps.isOpen("hud") end)

  step("you", "open seeded leaderboard", "Open the saved leaderboard in the host's layout.", function(ctx)
    openApp(ctx.state, "board")
    cnr_lib.send(ctx, "cnr_board", {action = "open"})
  end)
  local roundRows = [[
    return all(".cnr-board .b-tab .b-cols-round").map(el => ({
      label: text(el), player: text(el.querySelector(".b-text b")), time: text(el.querySelector(".b-right")),
    }))
  ]]
  local function renderedRounds(rows, rounds)
    if not rows or #rows ~= #rounds then return end
    for i, round in ipairs(rounds) do
      if rows[i].player ~= round.player or rows[i].time ~= formatTime(round.survivedSeconds) then return end
    end
    return true
  end
  dom("you", "Leaderboard map labels", "Select the staged current map after reading its translated Italy option.", [[
    if (!tab(".cnr-board", "Rounds")) return
    if (!first(".cnr-board .bng-dropdown.b-filter")) return
    const mapped = window.cnr204MappedMaps ||= {}
    if (!mapped[token] && filter(0, "Italy")) mapped[token] = true
    if (mapped[token] && filter(0, "This map", /west coast/i) && filter(1, "All car modes") &&
        filter(2, "All traffic")) return true
  ]], function(ctx)
    local b = ctx.state.board
    if not b then return end
    if not ctx.state.boardOriginal then ctx.state.boardOriginal = b end
    return true
  end)
  local boardRead
  check("you", "Leaderboard first page", "Read the 30 rendered current-map rows in server order.", function(ctx)
    boardRead = readDom(ctx.state, roundRows)
  end, function(ctx)
    local s, rows = ctx.state, boardRead(ctx.t)
    local b = s.board
    if b.filter ~= b.map or b.mode ~= "all" or b.traffic ~= "all" or not renderedRounds(rows, b.rounds or {}) then return end
    assert(#rows == 30 and b.moreRounds, "seed at least 31 rounds on the active map")
    s.page = rows
    return "30 rows in server order"
  end)
  look("you", "Leaderboard rounds", "Compare the date groups, columns, emphasis, filter placement and Show more.")
  dom("you", "Leaderboard Show more", "Click the real Show more control once.", [[
    const more = button(".cnr-board .b-tab", "Show more")
    if (more) return action(() => { more.click(); return true })
  ]])
  check("you", "Leaderboard expanded page", "Verify the larger page preserves the original rows in order and reaches the fixture's end.", function(ctx)
    boardRead = readDom(ctx.state, roundRows)
  end, function(ctx)
    local s, rows = ctx.state, boardRead(ctx.t)
    if not renderedRounds(rows, s.board.rounds or {}) or #rows <= #s.page then return end
    assert(not s.board.moreRounds, "expected the disposable 31–60 round seed")
    for i, previous in ipairs(s.page) do assert(rows[i].label == previous.label, "Show more reordered the first page") end
    return string.format("%d to %d rendered rows", #s.page, #rows)
  end)
  dom("you", "Leaderboard round detail", "Expand a persisted round and verify its runner, duration and hidden filters.", [[
    if (!first(".cnr-board .b-title")) {
      first(".cnr-board .b-tab .b-cols-round.b-click")?.click()
      return
    }
    const heading = text(first(".cnr-board .b-title"))
    if (heading?.includes(params.player) && heading.includes(params.time) &&
        button(".cnr-board", "All rounds") && !first(".cnr-board .b-filters")) return true
  ]], nil, function(ctx)
    local round = ctx.state.board.rounds[1]
    return {player = round.player, time = formatTime(round.survivedSeconds)}
  end)
  look("you", "Leaderboard round detail screenshot", "Compare the round summary and visible detail sections, spacing and hierarchy.")
  step("you", "filter selected round out", "Request the real Italy filter while the detail hides the filter controls.", function(ctx)
    cnr_lib.send(ctx, "cnr_board", {action = "filter", map = "italy", mode = "all", traffic = "all"})
  end)
  dom("you", "Leaderboard filtered detail clears", "Verify the selected current-map round clears and the one Italy fixture row renders.", [[
    if (!first(".cnr-board .b-title") && first(".cnr-board .b-filters") &&
        all(".cnr-board .b-tab .b-cols-round").length === 1 && !button(".cnr-board", "Show more")) return true
  ]], function(ctx)
    local b = ctx.state.board
    return b.filter == "italy" and #(b.rounds or {}) == 1 and b.rounds[1].map == "italy"
  end)
  dom("you", "Leaderboard empty filter", "Select Evolving build for the random-only Italy seed and read its empty state.", [[
    if (filter(1, "Evolving build") && text(first(".cnr-board .b-tab .b-empty")) === "No rounds yet") return true
  ]])
  dom("you", "Leaderboard traffic filter", "Select No traffic and verify it renders the matching Italy round again.", [[
    if (filter(1, "All car modes") && filter(2, "No traffic") &&
        all(".cnr-board .b-tab .b-cols-round").length === 1) return true
  ]])
  for _, tabLabel in ipairs({"Runners", "Cops", "Players"}) do
    dom("you", "Leaderboard " .. tabLabel, "Read the seeded list in the " .. tabLabel .. " tab.", [[
      if (tab(".cnr-board", params.label) && first(".cnr-board .b-tab .b-row")) return true
    ]], nil, function() return {label = tabLabel} end)
  end
  dom("you", "Leaderboard player detail", "Open a player and observe their persisted history and Back control.", [[
    if (button(".cnr-board", "All players") && first(".cnr-board .b-title") &&
        first(".cnr-board .b-tab .b-cols-round")) return true
    const runner = all(".cnr-board .b-tab .b-cols-players.b-click").find(el => Number(text(el.querySelector(".b-right"))) > 0)
    runner?.click()
  ]])
  look("you", "Leaderboard player detail screenshot", "Compare the player summary, statistics and history.")
  step("you", "close board before round", "Remove the leaderboard from view for the HUD and announcement captures.", function()
    arcade.apps.close("board")
  end)

  step("you", "start real evolving round", "Start a two-player round with the guest as the runner.", function(ctx)
    ctx.state.round = true
    command(ctx, "start " .. ctx.store.get("presentation-runner"))
    ctx.signal("round-started")
  end)
  waitFor("runner", "wait for the real round", "you", "round-started", 900)
  for _, clientRole in ipairs({"you", "runner"}) do
    local expected = clientRole == "you" and "cop" or "runner"
    local title = clientRole == "you" and "YOU'RE A COP" or "YOU'RE THE RUNNER"
    dom(clientRole, clientRole .. " preparation and briefing", "Read the preparation HUD and the assigned role briefing.", [[
      const center = first(".hud-center-block")
      if (!center || !first(".hud-prep") || text(center.querySelector(".cnr-hud-title")) !== params.title) return
      if (!/covet/i.test(text(center.querySelector(".kick")))) return
      const subtitle = text(center.querySelector(".runner-line"))
      if (params.runner ? subtitle?.includes(params.runner) : subtitle === undefined) return true
    ]], function(ctx)
      local data = ctx.state.roundSetup
      if not data or not seat() then return end
      assert(data.role == expected and data.phase == "prep" and data.evolving and data.model == "covet", "unexpected round assignment")
      return true
    end, function(ctx) return {title = title, runner = clientRole == "you" and ctx.store.get("presentation-runner") or false} end, 180)
    look(clientRole, "Announcements " .. expected .. " briefing", "Compare the role title, contrast, car and sky, and the runner subtitle on the cop briefing.")
    step(clientRole, clientRole .. " briefing captured", "Keep preparation active until both briefings are captured.", function(ctx)
      ctx.signal("briefing")
    end)
  end
  step("runner", "change the right mirror", "Wait for the production baseline report, then remove the stock right mirror through the native configuration API.", nil, function(ctx)
    if not ctx.signaled("you", "briefing") or not ctx.state.queued then return end
    assert(not next(ctx.state.queued.changes or {}), "expected an unchanged build before the mirror edit")
    local setup = assert(require("copsAndRobbers/vehicles").currentSetup(), "missing evolving setup")
    assert(setup.parts[MIRROR] == MIRROR, "load the seeded stock Covet before changing it")
    removeMirror()
    return true
  end, 90)
  for _, clientRole in ipairs({"you", "runner"}) do
    local queuedRead
    check(clientRole, clientRole .. " sees queued vehicle change", "Read the single server-queued mirror removal and the role's permitted action.", function(ctx)
      queuedRead = readDom(ctx.state, [[
        const root = first(".hud-change")
        const lines = root && all(".line-main", root)
        if (lines?.length === 1) return {
          label: text(lines[0].querySelector(".label")), value: text(lines[0].querySelector(".value")),
          apply: !!button(".hud-change", "Apply change"),
        }
      ]])
    end, function(ctx)
      local s, data = ctx.state, queuedRead(ctx.t)
      local changes = s.queued and s.queued.changes or {}
      if #changes == 0 or not data then return end
      assert(#changes == 1 and changes[1].to == "(none)" and changes[1].from:lower():find("mirror"),
        "expected the genuine stock right mirror removal")
      local change = changes[1]
      if data.label ~= change.label or not data.value:find("−", 1, true)
          or data.apply ~= (clientRole == "runner") then return end
      return change.label .. " removed"
    end, 90)
    if clientRole == "runner" then
      look("runner", "HUD queued change", "Compare the removal label, crossed-out value, Apply change and the host hint.")
    end
    step(clientRole, clientRole .. " queue observed", "Signal that this client observed the queued change.", function(ctx) ctx.signal("queue-observed") end)
  end
  dom("runner", "Apply change", "Click the actual runner Apply change button once after the cop sees the card.", [[
    const apply = button(".hud-change", "Apply change")
    if (apply) return action(() => { apply.click(); return true })
  ]], function(ctx) return ctx.signaled("you", "queue-observed") end)
  for _, clientRole in ipairs({"you", "runner"}) do
    dom(clientRole, clientRole .. " applied change clears", "Confirm the real rebuild and removal of the queued card and action.", [[
      if (!first(".hud-change") && text(first(".hud-prep .waiting")) === "Waiting for the host to press GO") return true
    ]], function(ctx)
      if not ctx.state.rebuild or not ctx.state.applied or not seat() then return end
      if clientRole == "runner" then
        local setup = require("copsAndRobbers/vehicles").currentSetup()
        if not setup or (setup.parts[MIRROR] or "") ~= "" then return end
      end
      return true
    end, nil, 120)
    step(clientRole, clientRole .. " ready for GO", "Signal a completed rebuild and assigned seat.", function(ctx) ctx.signal("applied-ready") end)
  end
  step("you", "open Round panel", "Open the normal host panel for its GO control.", function(ctx) openApp(ctx.state, "panel") end)
  dom("you", "GO from host panel", "Press the visible host-panel GO button after both verified rebuilds.", [[
    if (!tab(".cnr-panel", "Round")) return
    const go = button(".cnr-panel", "GO")
    if (go) return action(() => { go.click(); return true })
  ]], function(ctx)
    local p = ctx.state.panel
    return ctx.signaled("runner", "applied-ready") and
      (ctx.state.countdown ~= nil or (p.phase == "ready" and p.can.go and not p.goBlocked))
  end, nil, 120)
  step("you", "hide host controls for chase", "Close the host panel after the real countdown starts.", nil, function(ctx)
    if not ctx.state.countdown then return end
    arcade.apps.close("panel")
    return true
  end)
  dom("you", "host controls hidden", "Wait for panel unmount before reopening the server-side subscription.", [[
    if (!first(".cnr-panel .p-state")) return true
  ]])
  step("you", "resume panel subscription", "Keep server phase observations without rendering the panel.", function(ctx)
    cnr_lib.send(ctx, "cnr_panel", {action = "open"})
  end)
  for _, clientRole in ipairs({"you", "runner"}) do
    dom(clientRole, clientRole .. " runner countdown", "Read the server-timed countdown while it is active.", [[
      const number = Number(text(first(".hud-center-block .number")))
      if (text(first(".hud-center-block .kick")) === "RUNNER STARTS IN" &&
          Number.isInteger(number) && number > 0 && number <= params.seconds) return true
    ]], function(ctx)
      local data = ctx.state.countdown
      return data and data.seconds == COUNTDOWN
    end, function() return {seconds = COUNTDOWN} end, 40)
    if clientRole == "you" then
      look("you", "Announcements runner countdown", "Compare countdown sizing, contrast and placement at the common size.")
    end
    dom(clientRole, clientRole .. " chase replaces countdown", "Observe the released chase HUD and verify the countdown is gone.", [[
      if (!first(".hud-center-block .number") && !first(".hud-prep") &&
          matchesText(first(".hud-chase .chase-chip"), params.role)) return true
    ]], function(ctx) return ctx.state.release and seat() end,
    function() return {role = clientRole == "you" and "Cop" or "Runner"} end, 70)
    look(clientRole, "HUD " .. clientRole .. " chase", "Compare the chase readouts, role indicator, placement and how the text fits.")
    step(clientRole, clientRole .. " chase captured", "Keep the chase active until both clients capture their chase HUD.", function(ctx)
      ctx.state.capturedAt = ctx.t
      ctx.signal("chase-captured")
    end)
  end
  step("you", "end real round", "Use the normal End command after both clients capture the running HUD.", nil, function(ctx)
    local s = ctx.state
    if s.release and not s.roundEnd and ctx.t - s.capturedAt >= 3 and ctx.signaled("runner", "chase-captured") then
      command(ctx, "end")
      return true
    end
  end, 120)
  for _, clientRole in ipairs({"you", "runner"}) do
    local read
    check(clientRole, clientRole .. " result rows and countdown", "Compare the real result and ordered ranks with the server and read the pending next round.", function(ctx)
      read = readDom(ctx.state, [[
        const root = first(".hud-result")
        if (!root || text(root.querySelector(".cnr-hud-title")) !== "ROUND ENDED") return
        const nextText = text(root.querySelector(".next"))
        if (nextText && /^NEXT ROUND IN [1-9][0-9]*$/.test(nextText)) return {
          summary: text(root.querySelector(".summary")),
          rows: all(".rows .row", root).map(el => [text(el.querySelector(".player")), text(el.querySelector(".cnr-mono"))]),
        }
      ]])
    end, function(ctx)
      local s, screen = ctx.state, read(ctx.t)
      local result, rows = s.roundEnd, s.top and s.top.rows
      if not result or not rows or not screen then return end
      assert(result.reason == "called" and result.autoNextSeconds == fixture.autoNextDelaySeconds and #rows == 3,
        "expected a scored result with three seeded ranks and a next-round countdown")
      if screen.summary ~= result.runnerName .. " survived " .. formatTime(result.survivedSeconds) or #screen.rows ~= #rows then return end
      for i, row in ipairs(rows) do
        if screen.rows[i][1] ~= i .. " · " .. row.player or screen.rows[i][2] ~= row.time then return end
      end
      return "three ranked rows, the scored runner and the next-round timer"
    end, 60)
    if clientRole == "you" then
      look("you", "Announcements ranked result", "Compare the result title, summary, ordered ranks, viewer highlight and next-round countdown.")
    end
    step(clientRole, clientRole .. " result seen", "Keep the timer active until both clients see their result.", function(ctx) ctx.signal("result-seen") end)
  end
  step("you", "cancel next round", "Cancel automatic staging through the host command.", nil, function(ctx)
    if not ctx.signaled("runner", "result-seen") then return end
    command(ctx, "auto off")
    return true
  end)
  for _, clientRole in ipairs({"you", "runner"}) do
    dom(clientRole, clientRole .. " pending countdown clears", "Verify cancellation immediately removes the next-round timer.", [[
      if (!first(".hud-result .next") && !first(".hud-center-block .number")) return true
    ]], function(ctx) return ctx.state.autoNext ~= nil end)
  end

  step("you", "prepare spectator practice", "Switch to random mode, disable Auto for cleanup, then wait for the real lobby.", nil, function(ctx)
    local s = ctx.state
    requestPanel(ctx)
    if s.panel.phase ~= "idle" then return end
    s.round = nil
    if not s.practiceSettings then
      s.practiceSettings = {carMode = "random", runnerCountdownSeconds = 0, autoNextRound = false}
      save(ctx, "practice", s.practiceSettings)
    end
    return saved(ctx, "practice", s.practiceSettings)
  end, 60)
  dom("you", "Sit out from lobby", "Click the actual Sit out action and wait for confirmation.", [[
    if (button(".hud-lobby", "Play")) return true
    const sit = button(".hud-lobby", "Sit out")
    if (sit) throttle("sit-out", () => sit.click())
  ]])
  step("you", "start spectator practice", "Start the normal AI practice while sitting out.", function(ctx)
    assert(require("copsAndRobbers/hudfeed").sittingOut(), "Sit out did not reach gameplay")
    local s = ctx.state
    s.round, s.spectate, s.release = true, nil, nil
    command(ctx, "test runner")
  end)
  step("you", "release AI practice", "Start the practice after the real spectator entry and ready host panel.", nil, function(ctx)
    local s = ctx.state
    requestPanel(ctx)
    if s.spectate and s.panel.can.go and not s.panel.goBlocked then command(ctx, "go"); return true end
  end, 180)
  dom("you", "Spectator HUD", "Read the running spectator HUD and its return-to-play action.", [[
    const root = first(".hud-spectate")
    if (text(root)?.includes("SPECTATING ·") && text(root).includes("Runner: AI runner") &&
        button(".hud-spectate", "Play") && !first(".hud-chase")) return true
  ]], function(ctx) return ctx.state.spectate and ctx.state.release end, nil, 90)
  look("you", "HUD spectator", "Compare the watched label, runner, time readout and action arrangement.")
  step("you", "stop spectator practice", "Stop practice and return the host to the lobby.", function(ctx)
    command(ctx, "stop")
    arcade.ui({action = "sitOut", on = false})
  end, function(ctx)
    if ctx.state.panel.phase == "idle" then ctx.state.round = nil; return true end
  end, 90)

  local reloadRead
  step("you", "record UI before reload", "Mark the existing browser context before using the engine's UI reload.", function(ctx)
    reloadRead = readDom(ctx.state, [[
      if (first(".hud-lobby")) { window.cnr204BeforeReload = true; return true }
    ]])
  end, function(ctx) return reloadRead(ctx.t) end, 60)
  step("you", "reload UI", "Reload the native web UI while leaving the game connected.", function()
    reloadUI()
  end)
  dom("you", "HUD remounts after UI reload", "Require a new browser context, the saved layout and the current lobby HUD.", [[
    if (!window.cnr204BeforeReload && matchesText(first(".hud-lobby .cnr-card-title"), "Cops and Robbers") &&
        button(".hud-lobby", "How to play")) return true
  ]], function() return arcade.apps.placed() end, nil, 90)
  look("you", "HUD after UI reload", "Compare the saved HUD placement after the UI remount.")

  step("runner", "guest ready to rejoin", "Keep the observed Help marker until the managed guest returns.", function(ctx)
    assert(arcade.apps.helpSeen(), "first-join Help close did not persist")
    ctx.state.helpFile, ctx.state.helpOpen = nil, nil
    ctx.state.beforeRejoin = true
    ctx.signal("guest-rejoin-ready")
  end)
  waitFor("you", "wait for guest readiness to rejoin", "runner", "guest-rejoin-ready", 180)
  add("you", h.wait("wait for the guest to publish its completed outcome", 2))
  add("you", h.request("restart guest after closing help", "rejoin", "runner", {resumeAt = "guest rejoin listeners"}, 480))
  step("runner", "guest rejoin listeners", "Read the lobby after the managed restart.", function(ctx)
    if not ctx.state.beforeRejoin then listenDom(ctx.state) end
  end)
  local rejoinRead
  steps.required.runner[#steps.required.runner + 1] = "Help stays closed after rejoin"
  step("runner", "Help stays closed after rejoin", "Verify the real lobby and that How to play does not reopen after closing it.", function(ctx)
    if ctx.state.beforeRejoin then return end
    rejoinRead = readDom(ctx.state, [[
      if (first(".hud-lobby") && !first(".how-to-play")) return true
    ]])
  end, function(ctx)
    if ctx.state.beforeRejoin then return true end
    if ctx.elapsed() < 3 or not arcade.apps.placed() or not arcade.apps.isOpen("hud")
      or not arcade.apps.isOpen("announce") or not arcade.apps.helpSeen() or arcade.apps.isOpen("howto") then return end
    if rejoinRead(ctx.t) then
      ctx.pass("Help stays closed after rejoin", "lobby HUD visible and the persisted first-join preference retained")
      ctx.signal("second-help-observed")
      return true
    end
  end, 120)
  waitFor("you", "wait for guest rejoin observation", "runner", "second-help-observed", 120)
  step("you", "restore host settings", "Restore the confirmed host settings before the suite ends.", function(ctx)
    save(ctx, "restore", ctx.state.saved)
  end, function(ctx)
    requestPanel(ctx)
    if saved(ctx, "restore", ctx.state.saved) then ctx.state.saved = nil; return true end
  end)

  steps.cleanup = function(ctx)
    local s = ctx.state
    if s.round then command(ctx, "stop") end
    if s.saved then
      command(ctx, "auto off")
      save(ctx, "cleanup", s.saved)
    end
    if s.units then settings.setValue("uiUnitLength", s.units) end
    if s.hidden ~= nil then pref("hudHidden", s.hidden) end
    if s.sound ~= nil then pref("sound", s.sound) end
    if s.sitOut ~= nil then arcade.ui({action = "sitOut", on = s.sitOut}) end
    if s.boardOriginal then
      local b = s.boardOriginal
      cnr_lib.send(ctx, "cnr_board", {action = "close"})
      cnr_lib.send(ctx, "cnr_board", {action = "filter", map = b.filter, mode = b.mode, traffic = b.traffic})
    end
    for name in pairs(s.opened or {}) do arcade.apps.close(name) end
    for _, name in ipairs({"panel", "board", "howto"}) do
      local shouldOpen = name == "howto" and s.helpOpen or s[name .. "Open"]
      if shouldOpen and not arcade.apps.isOpen(name) then
        if name == "howto" then require("copsAndRobbers/hudfeed").help(true) end
        arcade.apps.open(name)
      end
      if ctx.role == "you" and name ~= "howto" and s.opened then
        cnr_lib.send(ctx, "cnr_" .. name, {action = arcade.apps.isOpen(name) and "open" or "close"})
      end
    end
    if s.helpOpen == false and arcade.apps.isOpen("howto") then
      require("copsAndRobbers/hudfeed").help(false)
      arcade.apps.close("howto")
    end
    if s.helpFile ~= nil then
      local original = s.helpFile
      if type(original) == "string" then
        writeFile(HELP_FILE, original)
        assert(readFile(HELP_FILE) == original, "could not restore the guest help flag")
      elseif original == false and FS:fileExists(HELP_FILE) then
        FS:removeFile(HELP_FILE)
        assert(not FS:fileExists(HELP_FILE), "could not restore the absence of the guest help flag")
      end
    end
    if _G.cnrPresentationReading == s.callback then _G.cnrPresentationReading = nil end
  end
  return steps
end
