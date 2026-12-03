# Split step 4a: the leaderboard store and settings as game data — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the leaderboard store to a manager service, and make the panel's Settings tab and the player settings card draw from declared data shared by server and client, with no visible or traced change.

**Architecture:** Server: a new `arcade.leaderboard` service owns `leaderboard.json`, its envelope, the lock and the board subscriptions; the game supplies `boardSubscription` and `boardView` hooks. Settings: the declarations move into two pure-data Lua files (`arcade/settingsGlobal.lua`, `cnr/settingsGame.lua`) that the server requires and the client reads through symlinks; the client manager builds the panel's list on request (`ArcadeSettingsList`) and the card's rows (`ArcadePrefsList`).

**Tech Stack:** Lua 5.3 (server), LuaJIT (client), Vue 3 apps, `tests/run.lua` harness, `tools/vuecheck` node tests.

**Spec:** [docs/superpowers/specs/2026-12-03-split-step-4a-design.md](../specs/2026-12-03-split-step-4a-design.md) (approved 2026-12-03, 5d1f30ec). Read it with this plan.

## Global Constraints

- Golden traces in `tests/traces/` and `tests/client_traces/` are never re-recorded or edited. A mismatch is a bug in the task.
- Events keep their `cnr_` names and payloads; `cnr_panelState`, `cnr_board`, `cnr_boardState`, `CnRPanel`, `CnRHud`, `CnRBoard` unchanged.
- Players see nothing different: same Settings tab (labels, help, units, steps, ranges, groups, order, compact/"More" split, conditional rows) and same player settings card (rows, order, look).
- `data/leaderboard.json` keeps its path and format 2.
- An `arcade.*` module never requires a `cnr.*` module. Client `arcade/*.lua` files contain no game words (`tests/condition_names_test.sh`).
- Server Lua within Lua 5.3; client Lua within LuaJIT (`luajit -bl <file> >/dev/null` on each changed client file). No source comments. No version numbers in commits.
- The new UI events are sent only in answer to a request; never on attach, detach or unload.
- Local checks before each commit: `make test`; also `make vuecheck` for tasks touching `client/ui`. A single Lua test file runs with `$(command -v lua5.3 || command -v lua) tests/run.lua <file>` (the Makefile's interpreter choice); `make test` is the gate.
- Tests that already pass before the code changes are regression pins: write them, see them pass, and say so in the task report. Only the tests marked **fails first** must fail before the implementation.

## Review Focus

1. **A board viewer on another map.** First `open`, and a first `filter` without a map, show only the current map's runs; this is invisible in the empty-board golden. Pinned in Task 2.
2. **A run while saving is locked.** The run still appears on open boards and in the top-three line, but the file isn't written. Pinned in Task 1 (service) and kept by `tests/test_main.lua`.
3. **The panel opened before the game attaches, or across a game reload.** The list arrives once connected and is cleared on the empty `CnRPanel`. Pinned in Tasks 5 and 6.
4. **"Reset to default" and "Other".** Never reset or list `autoNextRound` / `carMode`; an unknown server key still shows under "Other". Pinned in Task 6.
5. **Siren while the host forbids it.** Disabled, shown off, saved choice kept; allowing sirens shows it on with no save. Pinned in Task 7.

---

### Task 1: The manager's leaderboard service

**Files:**
- Create: `server/CopsAndRobbers/arcade/leaderboard.lua`
- Modify: `server/CopsAndRobbers/cnr/leaderboard.lua` (remove `FORMAT`, `load`, `add`, `validShape`)
- Modify: `server/CopsAndRobbers/cnr/game.lua` (only the three envelope calls, Step 5)
- Create: `tests/test_arcade_leaderboard.lua`
- Modify: `tests/test_leaderboard.lua` (build boards with `arcade.leaderboard.document`/`append` instead of `cnr.leaderboard.load`/`add`, and point its `validShape` assertions, legacy-format cases included, at `arcade.leaderboard.validShape`)

**Interfaces:**
- Produces, in `arcade.leaderboard`:
  - `M.FORMAT = 2`, `M.document(decoded) -> { format = 2, runs = {...} }` (today's `load`), `M.append(doc, run)` (today's `add`), `M.validShape(decoded) -> boolean` (unchanged).
  - `M.new{ path, store, clock, log, roster, send } -> service`. The service never needs the map: the game's `boardSubscription` sets it.
  - `service:attach(hooks)` — `hooks` is the game instance (or any table); `boardSubscription` and `boardView` are optional methods on it.
  - `service:load()` — today's `game:loadLeaderboard` branches and log lines, verbatim.
  - `service:add(run)` — append first, then write via `store.writeJson(path, doc)` or log `"leaderboard not saved: " .. reason` while locked; a write error logs `"could not save leaderboard.json: " .. err`.
  - `service:document() -> doc`.
  - `service:push()` — `cnr_boardState` to every subscriber.
  - `service:onBoard(pid, data)` — decodes JSON with `pcall(Util.JsonDecode, data)`; ignores non-tables.
- Subscriptions live in `roster:perPlayer("boardSubs", "early")`.

- [ ] **Step 1: Write the failing tests** (fails first: the module doesn't exist) in `tests/test_arcade_leaderboard.lua`. Use `serverBoot.fakes` for `FS`/`Util` as `tests/test_contract.lua:4` does, the real `arcade.roster`, a recording `send`/`log`, and a stub `store` table (`decode`, `writeJson`, `archiveSavingBackup`) so each load branch can be forced:
  - `load: missing file` → no lock, empty doc, no log.
  - `load: read error` (store.decode returns `readErr`, `code ~= 2`) → logs `could not read leaderboard.json: <err>; runs are not saved until the server restarts`; a later `add` logs `leaderboard not saved: the old file could not be read` and doesn't write.
  - `load: corrupt`, `load: empty`, `load: wrong shape` → file renamed to `<path>.corrupt-<unixTime>` (or `-2` when taken), backup archived via `store.archiveSavingBackup`, log `leaderboard.json was unreadable, moved to <aside>; starting a fresh one`.
  - `load: move fails` → log `leaderboard.json was unreadable but could not be moved to <aside> (<err>): runs are not saved until the server restarts`; locked.
  - `add while locked keeps the run in the document` → `#service:document().runs == 1`, no write.
  - `onBoard open asks the hooks and sends` → `boardSubscription(nil, {action="open"})` called; `cnr_boardState` sent with `boardView`'s result.
  - `onBoard more without a subscription sends nothing`, and `push()` afterwards doesn't send to that player.
  - `onBoard close drops the subscription`.
  - `a throwing view logs and others still get theirs` → log `board update failed: <err>`; the other subscriber receives a state.
  - `no hooks: cnr_board ignored` → nothing sent.
  - `leave drops the subscription` → after `roster:leaveEarly(pid)`, `push()` sends nothing to it.

- [ ] **Step 2: Run** `make test` — expected: FAIL, `module 'arcade.leaderboard' not found`.

- [ ] **Step 3: Implement `arcade/leaderboard.lua`.** Copy (the game keeps its own until Task 2) the load body from `cnr/game.lua:86-115` and `saveLeaderboard`/`sendBoard`/`pushBoard`/`updateBoard` (`:117-194`) here. `onBoard`: `close` → clear; `open`/`filter` → `sub = hooks:boardSubscription(subs[pid], msg)`, store, send; `more` → only if `subs[pid]`, same call. Send = `pcall(hooks.boardView, hooks, sub, roster:key(pid), doc)`.

- [ ] **Step 4: Move the envelope.** Delete `FORMAT`, `load`, `add`, `validShape` from `cnr/leaderboard.lua`; update `tests/test_leaderboard.lua` to require `arcade.leaderboard` for `document`/`append`.

- [ ] **Step 5: Bridge the game.** In `cnr/game.lua`, point its three envelope calls (`:92`, `:114`, `:118`) at `require("arcade.leaderboard")`'s `validShape`, `document` and `append`. The game keeps its own store until Task 2.

- [ ] **Step 6: Run** `make test` — expected: PASS, traces unchanged.

- [ ] **Step 7: Commit** `git commit -m "Add the manager's leaderboard service (#74)"`.

### Task 2: Wire the service; the game keeps only its board rules

**Files:**
- Modify: `server/CopsAndRobbers/main.lua` (create the service, pass it as `leaderboard` in the cycle's services, `attach(game)`, `load()` instead of `game:loadLeaderboard()`, register `cnr_board` → `cnrOnBoard` → `leaderboardService:onBoard`)
- Modify: `server/CopsAndRobbers/cnr/game.lua` (remove the store code, `cnr_board` from `manifest.clientEvents` and `clientEvents.cnr_board`; add hooks; use `ctx.leaderboard`)
- Test: `tests/test_main.lua`, `tests/test_contract.lua` (its `buildRace` builds the cycle by hand: construct a leaderboard service there, attach the fake game, and call `service:onBoard` directly)

**Interfaces:**
- Consumes: Task 1's service.
- Produces, on the game instance:
  - `game:boardSubscription(sub, msg) -> sub` — today's rules: no `sub` → `{ map = self.mapName }`; `filter` → `{ map = string msg.map or sub.map, mode = string msg.mode or nil, traffic = string msg.traffic or nil, rounds = sub.rounds }`; `more` → `rounds = min((rounds or 30) + 30, 300)`.
  - `game:boardView(sub, viewerKey, doc) -> state` — today's `boardState` with `board` replaced by `doc`.
- The game calls `ctx.leaderboard:add(run)`, `ctx.leaderboard:push()` (after a run, and in `settingsChanged` after `ctx.panel:push()`), and `ctx.leaderboard:document()` for the `cnr_top` rows.

- [ ] **Step 1: Write the tests** in `tests/test_main.lua` (next to the board tests at `:1247-1510`). The manifest test fails first; the others pin today's behaviour and pass before and after:
  - `first board open and first filter show only the current map` — seed `leaderboard.json` with one run on `west_coast_usa` and one on `italy`, map `west_coast_usa`; `cnr_board {"action":"open"}` → runners only `west_coast_usa`; fresh player 2 `{"action":"filter"}` → same; fresh player 3 `{"action":"filter","map":"all"}` → both.
  - `more before open sends nothing` → no `cnr_boardState`; after a finished round no push to that player.
  - `cnr_board is the manager's event` (fails first) — `manifest(CNR_VERSION).clientEvents` doesn't contain `"cnr_board"`.
  - `a locked run still reaches open boards and the result line` — make `leaderboard.json` unreadable as `test_main.lua:1488` does, open a board for player 2 before the round, finish a round: player 2's `cnr_boardState` after the run has the new runner row, every player's `cnr_top` includes it, and the file's bytes are unchanged.
  - In `tests/test_contract.lua`: the fake game without board hooks ignores `cnr_board` (nothing sent, no error log).

- [ ] **Step 2: Run** `make test` — expected: only the manifest test fails.

- [ ] **Step 3: Implement the wiring and hooks** as in Interfaces. `main.lua` creates the service before `cycle` with `send = messages.send` and passes it in the cycle's services as `leaderboard`; after `gameModule.new(ctx)` it calls `leaderboardService:attach(game)`.

- [ ] **Step 4: Run** `make test` — expected: PASS, including `tests/test_traces.lua` unchanged and the existing locked-board and settings-save board tests (`test_main.lua:1488`, `:1503`).

- [ ] **Step 5: Commit** `git commit -m "Move the leaderboard store to the manager (#74)"`.

### Task 3: Capture today's panel as fixtures

Done before any panel change, so the fixtures record 2.19.0's behaviour.

**Files:**
- Create: `tools/vuecheck/capture-settings.mjs` (one-time script, committed for traceability)
- Create: `tests/fixtures/panel_settings_2_19.json`
- Create: `tests/fixtures/setting_conditions.json`

**Interfaces:**
- Produces `panel_settings_2_19.json`: `{ groups: [{ title, items: [{ key, label, unit?, step?, min?, max?, common?, offAtZero?, duration?, zeroText?, kind?, options?, help }] }], cases: [{ values: {...}, visible: { <groupTitle>: [keys] }, varied: { <key>: { unit, help } } }], modeItem: MODE_ITEM }`. Function fields (`when`, `vary`) are omitted; their effect is in `cases`.
- Cases, each a full `values` table: the defaults case is `{ timeOfDay = "random", weather = "random", weatherChanges = true, helicopter = true, trafficPerPlayer = 0, trafficRunnerOnly = false }` (today's server defaults for every key a condition reads); the other cases change it as follows: `weather` thunderstorm, random and clear, each crossed with `weatherChanges` false and true (6 cases); `timeOfDay` `random` and `noon`; `helicopter` false and true; `trafficPerPlayer` 0 and 3, each crossed with `trafficRunnerOnly` false and true.
- Produces `setting_conditions.json`: `[{ cond, values, expect }]` covering `is`, `oneOf`, `above` (including a non-number value → false), `any`, and `canThunder` for its four combinations.

- [ ] **Step 1:** Write `capture-settings.mjs` (it reads `settings.js` as it is before Task 6, which removes `GROUPS`; it is kept only as a record of how the fixture was made): import `GROUPS` and `MODE_ITEM` from `client/ui/modules/apps/CopsAndRobbersPanel/settings.js` through `tools/vuecheck/mount-ui.mjs`'s loader (it resolves `vue` and the relative `format.js`); for each case build `valueOf = k => values[k]`, record visible keys per group (`!item.when || item.when(valueOf)`) and `vary` results.
- [ ] **Step 2:** Run `mkdir -p tests/fixtures && cd tools/vuecheck && npm ci --silent --no-audit --no-fund && node --experimental-vm-modules capture-settings.mjs > ../../tests/fixtures/panel_settings_2_19.json`; check the file has 9 groups and 42 items.
- [ ] **Step 3:** Write `setting_conditions.json` by hand from the spec's condition shapes (at least 12 cases).
- [ ] **Step 4: Commit** `git commit -m "Record the existing settings panel as test fixtures (#74)"`.

### Task 4: The shared declaration files

**Files:**
- Create: `server/CopsAndRobbers/arcade/settingsGlobal.lua`, symlink `client/lua/ge/extensions/arcade/settingsGlobal.lua` → `../../../../../server/CopsAndRobbers/arcade/settingsGlobal.lua`
- Create: `server/CopsAndRobbers/cnr/settingsGame.lua`, symlink `client/lua/ge/extensions/copsAndRobbers/settingsGame.lua` → `../../../../../server/CopsAndRobbers/cnr/settingsGame.lua`
- Modify: `server/CopsAndRobbers/arcade/settings.lua` (`M.GLOBAL = require("arcade.settingsGlobal")`; `combine` asserts), `server/CopsAndRobbers/cnr/config.lua` (`GAME = require("cnr.settingsGame")`)
- Create: `server/CopsAndRobbers/arcade/settingsList.lua` and symlink `client/lua/ge/extensions/arcade/settingsList.lua` (pure functions, no requires)
- Test: `tests/test_arcade_settings.lua`, new `tests/test_settings_list.lua`
- Create: `tests/fixtures/settings_list_4a.json` (written by the test in Step 3)
- Modify: `tests/release_test.sh` (add `shared_module_matches` lines for the three new symlinks, next to `strikeSchedule` at `:259-265`)

**Interfaces:**
- `settingsGlobal.lua` returns today's `GLOBAL` fields plus `SHOW = { <key> = entry }` for the 15 global settings that `settings.js` shows (all but `autoNextRound`), and `OWN_CONTROLS = { autoNextRound = "round" }`. Neutral help for `timeOfDay`, `dayLength`, `weatherChanges`, `weatherChangeMinMinutes` (no "chase", no "cop").
- `settingsGame.lua` returns today's `GAME` fields plus `SHOW` (game settings), `SHOW_EXTRA = { trafficPerPlayer = { vary = ..., note = "trafficNote" }, timeOfDay = { help = <2.19 text> }, dayLength = {...}, weatherChanges = {...}, weatherChangeMinMinutes = {...} }`, `OWN_CONTROLS = { carMode = "car" }`, `LAYOUT` = today's nine groups (Round, Sky, Traffic, Catching, Resets, Crashes, Cops, Helicopter, Cars) in order with their keys.
- Entry fields and condition shapes: exactly the spec's "What a setting's display entry says". `options` = `{ { "sunrise", "Sunrise" }, ... }`.
- `settingsList.build(global, game) -> { groups = { { title, items = { entry + key } } }, own = { <key> = true } }` — layout groups first, then a trailing `{ title = "More settings", items }` for unplaced global `SHOW` keys that aren't own controls, in ascending key order (omitted when empty), `SHOW_EXTRA` merged; no "Other" (the panel builds it).
- `settingsList.holds(cond, valueOf) -> boolean` and `settingsList.live(item, valueOf) -> item` (applies `vary`).
- `settings.combine` asserts: `"Unknown display setting " .. key` for a `SHOW`/`SHOW_EXTRA`/`LAYOUT` key not in `DEFAULTS`; `"Choices differ for " .. key` when `options` values ≠ `CHOICES` keys; `"Invalid display extra " .. field .. " for " .. key` for a `SHOW_EXTRA` field other than `help`, `vary`, `note`; `"Unknown display setting " .. key` also for an `OWN_CONTROLS` key and for any `key` inside a `when` or `vary.when` condition, including conditions nested in `any`. `note` names a panel-state field and isn't checked.

- [ ] **Step 1: Write the failing tests:**
  - `tests/test_settings_list.lua`: `built list equals the committed list fixture` — `serverBoot.encode(build(GLOBAL, GAME), true)` equals `tests/fixtures/settings_list_4a.json`; when the environment variable `CNR_WRITE_SETTINGS_LIST=1` is set the test writes that file instead (run once in Step 3, then commit the file; Task 6 reads it).
  - `built list matches the 2.19 panel` — `build(GLOBAL, GAME)` groups equal the fixture's titles, keys and static fields; for every fixture case, visible keys via `holds` and varied `unit`/`help` via `live` equal the fixture. `conditions match the shared cases` over `setting_conditions.json`. `own controls` == `{ autoNextRound = true, carMode = true }`. `trailing group` — a synthetic global declaration with two `SHOW` keys missing from a synthetic layout (`zeta`, `alpha`) and one own control with a `SHOW` entry: the trailing group holds `alpha, zeta` once each and not the own control.
  - `tests/test_arcade_settings.lua`: each new `combine` assert (unknown display key, unknown `OWN_CONTROLS` key, unknown key in a nested `any` condition, differing choices, invalid extra field); `combine` returns today's defaults (the file's existing literal defaults fixture at `:7`) and today's choice sets, written out as literals in the test.
  - Ranges: for each numeric item with `min`/`max`, `settings.setValue({ <companion> = <allowing value> }, key, tostring(endpoint), decl)` is not `nil`; `copSpawnMaxMeters = "0"` is rejected with `copSpawnMinMeters` 50 and accepted with 0.
- [ ] **Step 2: Run** `make test` — expected: the new tests fail.
- [ ] **Step 3: Implement** the four files and symlinks (`ln -s`, relative, like `strikeSchedule.lua`). Copy every label, help, unit and option text from the fixture verbatim. Then run `CNR_WRITE_SETTINGS_LIST=1 $(command -v lua5.3 || command -v lua) tests/run.lua tests/test_settings_list.lua` once to write `tests/fixtures/settings_list_4a.json`.
- [ ] **Step 4: Run** `make test` (includes `tests/condition_names_test.sh` and the package tests) — expected: PASS. Run `luajit -bl` on the three client paths.
- [ ] **Step 5: Commit** `git commit -m "Describe settings in shared declaration files (#74)"`.

### Task 5: The client manager answers the list request

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua` (`M.ui`: `settingsList` action), `client/lua/ge/extensions/copsAndRobbers.lua` (`attachGame` hook `settingsDisplay = function() return settingsGame end`, requiring `copsAndRobbers/settingsGame`)
- Test: `tests/test_arcade_client.lua`

**Interfaces:**
- Consumes: Task 4's `arcade/settingsGlobal`, `arcade/settingsList`, the game's `copsAndRobbers/settingsGame`.
- Produces: `arcade.ui({ action = "settingsList" })` → `guihooks.trigger("ArcadeSettingsList", settingsList.build(global, gameDisplay))` when attached and the game hook returns a table; nothing otherwise. The action is not passed on to the game's `ui` hook.

- [ ] **Step 1: Write the failing tests** in `tests/test_arcade_client.lua`: `settings list answers a request` (attached game → one `ArcadeSettingsList` with 9 groups and `own.carMode`); `settings list before attach sends nothing`; `attach and unload send no list` (no `ArcadeSettingsList` during attach, detach, unload); `a game without settingsDisplay gets no answer`.
- [ ] **Step 2: Run** `make test` — expected: the new tests fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `make test` — expected: PASS, `tests/client_traces` unchanged. `luajit -bl` on changed client files.
- [ ] **Step 5: Commit** `git commit -m "Answer the panel's settings list request (#74)"`.

### Task 6: The panel draws the list

**Files:**
- Modify: `client/ui/modules/apps/CopsAndRobbersPanel/settings.js` (remove `GROUPS`, `KNOWN`; add `holds`, list state), `PanelSettings.vue`, `app.vue`
- Create: `tools/vuecheck/settings-data.test.mjs`; add it to the `vuecheck` target in `Makefile`
- Modify: `tools/vuecheck/hud-settings.test.mjs` (its `PanelSettings` mount at `:49-103` passes the list from `tests/fixtures/settings_list_4a.json`)
- Modify: `tools/vuecheck/panel-tabs.test.mjs` (emit `ArcadeSettingsList` with the fixture after the connecting `CnRPanel`, before it expects "Runner countdown" and "Reset to default")

**Interfaces:**
- Consumes: `ArcadeSettingsList` payload `{ groups, own }`.
- `settings.js` exports: `holds(cond, valueOf) -> boolean`, `liveItem(item, valueOf)` (applies data `vary`), `settingGroups(list, settings) -> groups` (list groups + "Other" from `settings` keys not in the list and not in `list.own`), `MODE_ITEM` unchanged, `shown`, `same`, `listText`, `useSettings(state, send, beforeSend, list)` — `list` is a Vue ref holding the `ArcadeSettingsList` payload or `null`; `itemFor` and `resetAll` read it, and `resetAll` skips `list.own` keys instead of the two literals.
- `PanelSettings.vue` gets a `list` prop of type `SettingsList | null` (the plain payload; `app.vue` passes `:list="list"`, which Vue unwraps), while `useSettings` takes the `Ref<SettingsList | null>` itself. Direct mounts in tests pass the plain payload as the prop.
- One `settingsList` request per connection: the first `CnRPanel` with a `phase` after mounting or after an empty `CnRPanel` sends it; later snapshots before the answer don't.
- `app.vue`: `listRequested` flag; on each `CnRPanel` with a `phase` while no list is held, call `arcade.ui({ action: "settingsList" })` via `api.engineLua(\`if arcade then arcade.ui(...) end\`)`; on `ArcadeSettingsList` store it; on an empty `CnRPanel` clear it. "Other" and "Reset to default" render only when the list is held.
- `PanelSettings.vue`: `item.note` → `state[item.note]` under the help line (replaces the `trafficPerPlayer` literal); `when` via `holds`.

- [ ] **Step 1: Write the failing test** `settings-data.test.mjs`: `holds` over `tests/fixtures/setting_conditions.json`; for every case in `panel_settings_2_19.json`, the mounted Settings tab (with the list, the case's values as `state.settings`) shows the case's visible rows in today's render order — common rows of each group first, then, after pressing More, the non-common rows — and the case's varied help, and the case's varied unit wherever the value is shown with a unit (traffic 0 shows `off`, as today); with traffic 3, changing `trafficRunnerOnly` through the store (before any server reply) shows `3 for the runner` and the runner help, and toggling back restores `3 per player`; two `CnRPanel` snapshots before the answer make exactly one bridge call; mounting the panel with a `CnRPanel` state requests the list once; after `ArcadeSettingsList` with `tests/fixtures/settings_list_4a.json` (Task 4) the Settings tab shows the fixture's labels in order; an unknown key `fooBar` shows under "Other"; `autoNextRound` and `carMode` don't; `resetAll` sends no `autoNextRound`/`carMode`; an empty `CnRPanel` clears and the next connect requests again (in `panel-tabs.test.mjs`, deliver the second list before checking that "Runner countdown" stays folded away); `trafficPerPlayer` shows `state.trafficNote`.
- [ ] **Step 2: Run** `make vuecheck` — expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `make vuecheck` and `make test` — expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Draw the Settings tab from the declared list (#74)"`.

### Task 7: The player settings card from declarations

**Files:**
- Modify: `client/lua/ge/extensions/arcade/prefs.lua` (display fields kept with each spec; `M.rows() -> rows`), `client/lua/ge/extensions/arcade.lua` (`prefsList` action → `ArcadePrefsList`), `client/lua/ge/extensions/copsAndRobbers.lua` (display data in its `prefs.declare` call)
- Modify: `client/ui/modules/copsAndRobbers/hud.js` (subscribes to `ArcadePrefsList`, exposes `prefsRows` ref and `requestPrefs()`; clears `prefsRows` when the HUD state becomes not visible), `client/ui/modules/apps/CopsAndRobbersHud/HudSettings.vue` (rows prop), `client/ui/modules/apps/CopsAndRobbersHud/app.vue` (calls `requestPrefs()` whenever `settingsShown` becomes true, including after a reconnect while the card stays open)
- Test: `tests/test_arcade_client.lua`, `tools/vuecheck/hud-settings.test.mjs`

**Interfaces:**
- Pref spec fields: `default`, `choices` (unchanged) plus `label`, `desc`, `kind` (`"bool"`/`"choice"`), `options` (ordered `{ value, label }`), `order` (number), `disabled = { when = <condition>, desc }`. Global: `headlights` (order 10, "Auto headlights", "On at night and in bad weather"), `lightning` (50, "Lightning flashes", "Show flashes and bolts during thunderstorms. Thunder still plays."); `hudHidden` has no `label` and is not a row. Game: `beam` 20, `sound` 30, `model` 40, `siren` 60 (`disabled = { when = { key = "sirensAllowed", is = false }, desc = "Turned off by the host" }`, desc "As a cop, once cops are released"), `route` 70 (options Always/Out of sight/Never, desc "As a cop"); texts verbatim from `HudSettings.vue:25-90`.
- `prefs.rows() -> { { key, label, desc, kind, options?, disabled? } }` sorted by `order`, only specs with a `label`.
- `arcade.ui({ action = "prefsList" })` → `guihooks.trigger("ArcadePrefsList", { rows = prefs.rows() })` when attached; not passed to the game.
- Card: rows drawn in order after the colour section; a `disabled` row while its condition holds against the HUD `settings` is disabled, shows off and uses the disabled `desc`; otherwise shows the saved value.

- [ ] **Step 1: Write the failing tests:** Lua — `prefs rows equal the committed fixture`: the whole `{ rows }` payload (keys `headlights, beam, sound, model, lightning, siren, route` in that order, every label, desc, kind, the route options `always`/`sight`/`never` with their labels, the siren `disabled` rule) equals `tests/fixtures/prefs_rows_4a.json`, written by hand from `HudSettings.vue:25-103`; `hudHidden is not a row`; `prefsList answers only when asked`. JS — a new unmocked mount in `settings-data.test.mjs` of the HUD with the real `hud.js`, using the bridge and events fakes `panel-tabs.test.mjs:23-32` uses: opening Your settings sends `arcade.ui({ action = "prefsList" })`; delivering the fixture through `ArcadePrefsList` draws the rows; hiding the HUD clears them and showing it with the card still open sends the request again. JS (`hud-settings.test.mjs`, whose `hud.js` mock gains `prefsRows` and `requestPrefs`; the existing five-state loop sets rows before clicking Settings) — opening the card requests `prefsList`; with the rows the card shows today's names and descriptions in today's order; hiding and showing the HUD with the card open requests again; `siren` saved true with `sirensAllowed: false` → switch disabled and off, desc "Turned off by the host"; set `sirensAllowed: true` → on, no `setting` action sent.
- [ ] **Step 2: Run** `make test` and `make vuecheck` — expected: new tests FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `make test`, `make vuecheck`, `luajit -bl` on changed client files — expected: PASS, client traces unchanged.
- [ ] **Step 5: Commit** `git commit -m "Draw the player settings card from declared preferences (#74)"`.

### Task 8: Architecture doc and full checks

**Files:**
- Modify: `docs/ARCHITECTURE.md` — also bring it up to step 3b first (#205: the 3b client manager modules under `client/lua/ge/extensions/arcade/` and the game's hooks; the PR says `Fixes #205`). For this step: (server table: `arcade/leaderboard.lua`, `arcade/settingsGlobal.lua`, `arcade/settingsList.lua`, `cnr/settingsGame.lua`; `cnr/leaderboard.lua` now "ranks runs"; contract: hooks `boardSubscription`, `boardView`, client hook `settingsDisplay`, service `leaderboard`; client rows for the list and prefs rows; "Shared Lua files" lists the new symlinks; the Since cell for this step's rows reads `next`; whoever releases replaces it with the version, as the plan keeps version numbers out)

- [ ] **Step 1:** Update the doc with only what this branch makes true.
- [ ] **Step 2: Run** `make test`, `make vuecheck`, `make package`, `make privacy` — expected: all pass; `git diff develop -- tests/traces tests/client_traces` prints nothing.
- [ ] **Step 3: Commit** `git commit -m "Update the architecture for split step 4a (#74)"`.

## In-game checks (after the whole-branch review)

The spec's six checks, staged with `make start-test SHA=<head>` from the develop checkout. Checks 1-3 one client. Check 4 with two clients: no existing suite opens a board on the second client, so it is run by hand with the second client on this machine after `make start-test SHA=<full reviewed head>`, or by a new `cnr_lib` area suite run with `make playtest SUITE=<suite> SHA=<full reviewed head>` if the coordinator writes one. Checks 5 and 6 replace the staging server's leaderboard, so with the server stopped the coordinator first moves the installed `data/leaderboard.json` and its `.saving-backup` aside (noting which were absent), seeds a board of at least 31 runs on the map for 5, then corrupts only that seeded file for 6 on a fresh start; afterwards, whether the checks passed or not, the server is stopped, every file the checks created (the seeded board, `leaderboard.json.corrupt-*`, a new backup) is removed and the originals are put back, or left absent if they were.
