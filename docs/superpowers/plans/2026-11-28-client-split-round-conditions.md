# Split step 3: client manager and round conditions — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Round conditions (sky, weather, climate, wind, rain, grip, lightning, street lights, units, the roof check) become manager services on the server (`arcade.*`) and the client (`arcade/*`, in a new `arcade` extension that loads `copsAndRobbers`), with no change players can see, hear or feel.

**Architecture:**
- **Pinned first:** client traces pin every engine effect before anything moves. The test runner learns to tell client and server modules apart by the form of the name.
- **The server goes first:**
  - the four condition modules move with the round's timeline as an input;
  - helicopter grounding stays in the game;
  - a `ctx.conditions` service takes over the sky's lifecycle and the lightning clock.
- **Then the client:**
  - the condition modules move under `arcade/`;
  - a manager extension owns them and loads the game;
  - the game calls the manager at today's points;
  - each extension owns its BeamMP handlers;
  - the game's lifecycle hooks never throw.

**Tech Stack:** BeamMP server Lua 5.3 (`server/CopsAndRobbers/`), BeamNG GE Lua / LuaJIT (`client/lua/ge/extensions/`), the repo's Lua test runner (`tests/run.lua`, `make test`), bash release tests.

**Spec:** [docs/superpowers/specs/2026-11-28-client-split-round-conditions-design.md](../specs/2026-11-28-client-split-round-conditions-design.md) (approved at 453f64b; decisions on #73). Read it before any task: its tables are the source for every call this plan moves.

## Global Constraints

- **Golden traces:**
  - The server golden traces in `tests/traces/*.txt` stay byte-identical. Gate after every change: `git diff --exit-code <task BASE> -- tests/traces`.
  - The client traces recorded in Task 3 (`tests/client_traces/*.txt`) stay byte-identical from Task 4 on. A mismatch is a bug in the task, never a reason to re-record.
- **Events and payloads keep their `cnr_` names.** Settings files, player settings and data files keep their paths and formats.
- **Dependency direction:**
  - `server/CopsAndRobbers/arcade/` never requires a `cnr.*` module.
  - `client/lua/ge/extensions/arcade/` and `arcade.lua` never require a `copsAndRobbers/*` module.
  - Game code may require manager modules.
- **Module names:** client requires use a slash (`arcade/sky`), server requires a dot (`arcade.sky`).
- **Lua versions:** server Lua stays within 5.3. Game-side Lua is checked with `luajit -bl <file> >/dev/null`.
- **Style:** no source comments. Version numbers stay out of commits.
- **Behaviour changes:** only those the spec lists: sorted ground-model writes, handler removal on unload, and the game's lifecycle hooks catching their own errors. Any other obvious bug a task touches is fixed, tested, and reported in that task's report for the release notes.
- **Local checks** before each commit: `make test`. Tasks that touch packaging or the UI also run `make package` and `make vuecheck`.

## Review Focus

1. **A New sky during a thunderstorm.** Strikes and thunder already in flight keep going after the re-apply, and only handles to objects that no longer exist are dropped. Pinned in Task 9 by `a mid-round new sky keeps lightning in flight`.
2. **A game reloaded in the same session.** Each server event reaches exactly one handler, and the game's module state is fresh: `strikeClock` serial, sky state and lightning state. Pinned in Task 9 by `a reloaded game is fresh and has one handler per event`.
3. **A practice with a thunderstorm.** Only the practising player gets `cnr_lightningPositions` and a clock reply, and a second player's clock request gets no answer. Pinned in Task 6 by the existing `test_main.lua` clock tests, plus `a spectator's clock request during practice gets no reply`.
4. **Mission end during a locked-sky restore blend.** The saved environment is written back exactly once, whichever extension's hook runs first. Pinned in Task 9 by `mission end during a locked blend writes the saved environment once in both hook orders`.
5. **A round with weather changes off and a time limit of 0.** The temperature curve and window equal today's (`endAt` = `releaseAt` + 10800). Pinned in Task 5 by `window: zero limit means the horizon`.

---

### Task 1: Engine probe for loading and unloading (maintainer-run)

The spec's engine assumption 1 has to hold before any code depends on it. The controller runs this task with the maintainer; it produces no repo commit.

**Files:**
- Create (game user folder, not the repo):
  - `~/.local/share/BeamNG/BeamNG.drive/current/lua/ge/extensions/cnrProbeMgr.lua`
  - `~/.local/share/BeamNG/BeamNG.drive/current/lua/ge/extensions/cnrProbeGame.lua`

**Interfaces:**
- Produces: a probe result comment on #73, which decides between the main path (Tasks 7 to 9 as written) and the authority's dormant-game fallback.

- [ ] **Step 1:** Write the two probe extensions. `cnrProbeMgr`:
  - `onExtensionLoaded`: `extensions.load("cnrProbeGame")`, then `setExtensionUnloadMode("cnrProbeGame", "manual")`;
  - `onExtensionUnloaded`: `setExtensionUnloadMode("cnrProbeGame", "auto")`, then `pcall(extensions.unload, "cnrProbeGame")`, then log `isExtensionLoaded("cnrProbeGame")`.

  `cnrProbeGame`:
  - registers `AddEventHandler("cnrProbePing", fn, "cnrProbeGame")`, where `fn` logs `[cnr-probe] ping n=<instance counter>`;
  - removes it with `RemoveEventHandler` in `onExtensionUnloaded`;
  - throws in `onExtensionUnloaded` when the global `CNR_PROBE_THROW` is true;
  - logs `[cnr-probe] game loaded instance=<random id>` in `onExtensionLoaded`.
- [ ] **Step 2:** With the maintainer in game on the local test server and `cnrMcpPump` loaded, drive these through MCP `run_lua` and `get_logs`:
  1. Load the manager. Expect `game loaded` once.
  2. Fire the BeamMP dispatch for `cnrProbePing` once. Expect one ping.
  3. Unload the manager. Expect `isExtensionLoaded=false`.
  4. Fire the ping. Expect none.
  5. Load the manager again. Expect a new instance id and one ping per fire.
  6. Set `CNR_PROBE_THROW = true` and unload the manager. Record whether `cnrProbeGame` is still registered.
  7. Load again. Record whether a new instance appears.
  8. Activate any mod (or call `loadManualUnloadExtensions()`) after the manager is unloaded. Expect `cnrProbeGame` not loaded.
  9. Record what a mod script's `load(...)` resolves to: `tostring(load)` while a mod script runs, read from the `modmanager` wrapper.
- [ ] **Step 3:** Record the results on #73 with `scripts/board decide`.
  - **Main path:** steps 1 to 5 and 8 behave as expected. Steps 6 and 7 only inform; the design makes game hooks non-throwing.
  - **Any of steps 1 to 5 or 8 failing:** stop, and bring the maintainer the result and the authority's dormant-game fallback.
- [ ] **Step 4:** Ask the maintainer to delete the two probe files, per the AGENTS.md rule.

### Task 2: Test infrastructure: module searcher, BeamMP handler list, extensions fake, mission teardown

**Files:**
- Modify: `tests/run.lua`, `tests/client_stubs.lua`, `tests/env_stubs.lua`
- Create: `tests/test_harness.lua`
- Modify: the thunder fixture in `tests/test_client.lua:5746-5902`, moving its fakes into `tests/env_stubs.lua`

**Interfaces:**
- **Produces, in `tests/run.lua`:** a searcher inserted at `package.searchers[2]` (before the path searcher). It routes names whose first segment is `arcade`, `cnr` or `copsAndRobbers`: slash names to `client/lua/ge/extensions/<name>.lua`, dot names to `server/CopsAndRobbers/<name with . as />.lua`. Other names fall through.
- **Produces, in `tests/client_stubs.lua`, on `env`:**
  - `env.dispatch(event, data)` calls every handler registered for the event, in order, and returns the count;
  - `env.handlerCount(event)`.
- **Produces, as fakes in `tests/client_stubs.lua`:**
  - BeamMP: `AddEventHandler(event, fn, source)` and `RemoveEventHandler(event, source)`, modelled on BeamMP's `MPGameNetwork.lua:305-383`. A matching source's entry is replaced, except for an event with only one entry, where the new one is appended. Removal takes the first match.
  - BeamNG's `extensions`: `load(name)` loads `client/lua/ge/extensions/<name>.lua` once and calls its `onExtensionLoaded`; an already registered name is returned without the hook. `unload(name)` calls `onExtensionUnloaded` unprotected, then removes the extension. `isExtensionLoaded(name)` and `setExtensionUnloadMode(name, mode)` keep a manual list.
- **Produces, in `tests/env_stubs.lua`:**
  - `fake.endMission(hooks)` calls each `onClientEndMission` in `hooks` (a list), then deletes every object added to `MissionGroup`;
  - scene objects as proxies whose field writes go through `__newindex` to a separate store;
  - `fake.findObjectById(id)` returns nil after an object is deleted.
- **Kept:** `env.fire(ev, data)` stays as a wrapper over `env.dispatch` that asserts exactly one handler ran.

- [ ] **Step 1: Write the failing tests in `tests/test_harness.lua`:**
  - `slash and dot names resolve to their own side`: requiring `"cnr/round"` errors with "module not found", `require("cnr.round")` returns a table, and `require("copsAndRobbers/game")` returns a table. All in one test. These modules stay where they are through this plan. Task 4 adds the `arcade` pair.
  - `unrelated names fall through`: `require("tests.fake_game")` returns a table.
  - `beammp keeps an old single handler when re-added`: add A under source s, add B under s, dispatch → count 2.
  - `beammp remove then add leaves one handler`: add A, remove s, add B, dispatch → count 1, and B ran.
  - `removing one source keeps another`: add A under s1 and B under s2 on the same event, remove s1 → count 1.
  - `extensions unload leaves a throwing extension registered`: a fake extension whose `onExtensionUnloaded` errors; `pcall(extensions.unload, name)` returns false, and `isExtensionLoaded` is true.
  - `field writes are recorded`: an object with `numDrops` written twice shows both writes in `fake.fieldWrites`.
  - `end mission deletes mission objects after the hooks`.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_harness.lua`. Expect FAIL for each new test.
- [ ] **Step 3:** Implement the searcher, the fakes and the proxies, and move the thunder fixture's material, draw and runtime fakes (`loadJsonMaterialsFile`, `debugDrawer`/`utils/debugDraw`, `Engine.Platform.getRuntime`) into `tests/env_stubs.lua`. `getRuntime` returns a value advanced only by the harness.
- [ ] **Step 4:** Run `make test`. Expect all pass, including every existing client test (`env.fire` keeps its meaning), and the server traces unchanged.
- [ ] **Step 5:** Commit: `Tests: per-side module searcher, BeamMP handler list, extensions and mission fakes`.

### Task 3: Client traces recorded against today's code

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers/surfaces.lua` (sorting only)
- Create: `tests/client_trace.lua`, `tests/test_client_traces.lua`, `tests/client_traces/*.txt` (8 files)
- Test: `tests/test_surfaces.lua`

**Interfaces:**
- Consumes: Task 2's stubs.
- **Produces, in `tests/client_trace.lua`:**
  - `clientTraceRun(scenario) -> string[]`, which boots through `scenario.entry`: `"copsAndRobbers"` today, `"arcade"` from Task 8;
  - `clientTraceCheck(name, scenario)`, which compares with `tests/client_traces/<name>.txt` and writes the file only when `RECORD_CLIENT_TRACES=1`.
- **What's recorded,** one line per effect, numbers to 4 decimals, in call order:
  - every effect listed under the spec's "What's recorded";
  - proxy field writes;
  - method calls on created objects, including `play`, `setVolumePitchCT`, emitter fields and debug draws.
- **Scenario names:** `clear_day`, `rain_night`, `thunderstorm`, `new_sky`, `spectator`, `mission_end`, `server_leave`, `unload`, matching the spec's eight.

- [ ] **Step 1: Write the failing test** `surfaces restore writes parents and aliases in sorted order` in `tests/test_surfaces.lua`:
  - models `b`, `a` and `c`, where `a` has aliases `a2` and `a1`;
  - blend wet, then `restore()`;
  - assert the `be:setGroundModel` names in order: `a`, `a1`, `a2`, `b`, `c`.
- [ ] **Step 2:** Run it three times in fresh processes. Expect at least one FAIL (the order varies between processes).
- [ ] **Step 3:** Sort the names in `surfaces.restore` and in `pushModels`'s alias loop (`surfaces.lua:50-58`, `:67-84`). `drop` stays discard-only.
- [ ] **Step 4:** Run `make test`. Expect PASS.
- [ ] **Step 5:** Write `tests/client_trace.lua` and the eight scenarios in `tests/test_client_traces.lua`, each per the spec's list:
  - `new_sky` includes a setup with no sky, followed by `cnr_sky`;
  - `unload` covers mid-round and during the round-end blend;
  - `thunderstorm` covers flashes on, then off through the settings action.
- [ ] **Step 6:** Check the traces are deterministic: run `RECORD_CLIENT_TRACES=1 lua tests/run.lua tests/test_client_traces.lua` three times in fresh processes, and diff the files between runs. Expect no difference. A difference is an ordering bug to fix with the same sorting approach before recording; report each one.
- [ ] **Step 7:** Record once, then run `make test`. Expect PASS, with `test_client_traces` comparing against the files.
- [ ] **Step 8:** Commit: `Client traces: eight condition scenarios recorded before the split`.

### Task 4: Server condition modules move to `arcade/`, grounding stays in the game

**Files:**
- Move: `server/CopsAndRobbers/cnr/{sky,weather,climate,strikeSchedule}.lua` → `server/CopsAndRobbers/arcade/`
- Create: `server/CopsAndRobbers/cnr/grounding.lua`
- Modify: `cnr/round.lua`, `cnr/game.lua`, `cnr/helicopter.lua`
- Modify the client symlink `client/lua/ge/extensions/copsAndRobbers/strikeSchedule.lua`: its target becomes `../../../../../server/CopsAndRobbers/arcade/strikeSchedule.lua`
- Modify: `tests/test_sky.lua`, `test_weather.lua`, `test_climate.lua`, `test_client.lua:5737`, `test_harness.lua`, `tests/release_test.sh:251-253`

**Interfaces:**
- **Produces:**
  - `arcade.sky.pick(cfg, random, window, year) -> s`
  - `arcade.weather.build(s, cfg, random, window)`
  - `arcade.weather.climate(s, cfg, random, window)`
  - `arcade.weather.endAt(window) -> seconds`
  - `arcade.weather.releaseAt(window) -> window.releaseAt`
- **Window:** `window = { releaseAt = number, limit = number|nil }`.
- **`cnr.grounding.at(s, t) -> weatherKey|nil`:** today's `weather.groundedAt` body, using `arcade.weather.at` and `arcade.weather.CHANGE_SECONDS`.
- **`cnr.game` builds the window** as `{ releaseAt = cfg.runnerCountdownSeconds + cfg.headStartSeconds, limit = cfg.roundTimeLimitSeconds }`.

- [ ] **Step 1: Write the failing tests:**
  - `window: zero limit means the horizon` (`test_weather.lua`):
    - `endAt({releaseAt = 10, limit = 0}) == 10810`;
    - `nil` → `10810`;
    - `600` → `610`;
    - `604800` → `10810`;
    - `-5` → `10810`.
  - `grounding moved to the game keeps today's cases` (`test_weather.lua`): today's `groundedAt` cases, run against `require("cnr.grounding").at`. Fog to snow grounds at once; storm to rain keeps `storm` for 60 s.
  - `arcade sky and weather pick the same sky as before` (`test_sky.lua`):
    - before moving anything, run today's `cnr.sky.pick(cfg, weather.seeded(42), 2026)` once, with a weather-changes config and a 600 s limit;
    - paste its result (time, weather, date, changes, temps, gameStart, releaseAt, seeds) into the test as literal expectations;
    - the test asserts that `require("arcade.sky").pick(cfg, weather.seeded(42), window, 2026)` equals them;
    - add a second case with weather changes off and a limit of 0 (Review Focus 5).
  - In `test_harness.lua`: `require("arcade.sky").pick` is a function; requiring `"arcade/sky"` errors with "module not found" until Task 7.
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Move the modules with `git mv`, then:
  - thread `window` through `pick`, `build`, `climate`, `releaseAt` and `endAt`, keeping the `(limit and limit > 0)` check;
  - take the lightning defaults from `require("arcade.settings").GLOBAL.DEFAULTS`;
  - move `groundedAt` to `cnr/grounding.lua`, and point `round.lua:430` and `:466` at it.
- [ ] **Step 4:** Update `tests/release_test.sh` into two pairs:
  - `copsAndRobbers/strikeSchedule.lua` ↔ `server/.../arcade/strikeSchedule.lua`;
  - `copsAndRobbers/groundingWeather.lua` ↔ `server/.../cnr/groundingWeather.lua`.
- [ ] **Step 5:** Run `make test`, `make package`, `grep -rn 'require("cnr' server/CopsAndRobbers/arcade/`, and the golden gate. Expect all pass, the grep empty, and the traces identical, server and client.
- [ ] **Step 6:** Commit: `Server round conditions move to arcade with the timeline as input; grounding stays in the game`.

### Task 5: `ctx.conditions`, the server conditions service

**Files:**
- Create: `server/CopsAndRobbers/arcade/conditions.lua`
- Modify: `server/CopsAndRobbers/main.lua` (construction and the `cnr_lightningClock` registration), `arcade/cycle.lua` (`ctx.round:finish` drops the round's sky), `cnr/game.lua`
- Test: `tests/test_arcade_conditions.lua`, plus the existing clock tests in `tests/test_main.lua:782-841`

**Interfaces:**
- Consumes: `arcade.sky`, `arcade.strikeSchedule`, `ctx.roster`, `ctx.messages`, `ctx.clock`, and the cycle's state.
- **Produces, in `arcade/conditions.lua`:** `conditions.new(services) -> c`, where `services = { messages, roster, clock, state = function() -> "lobby"|"round"|"results" }`, with:
  - `c:pick(cfg, window, year?) -> s`
  - `c:payload(s, cfg, clock) -> table`
  - `c:reroll(s, cfg, window) -> s2`: one draw plus up to 10 retries for a different time or weather
  - `c:startLightning(s, audience)`: sets the timer and cursor, and stores `s` and `audience` as the current round's
  - `c:tickLightning(s, runnerPos, gridPos, audience)`: the origin order is `runnerPos`, `s.lastOrigin`, `gridPos`, `{0,0,0}`, and only a non-nil `runnerPos` updates `lastOrigin`; it sends `cnr_lightningPositions` to `audience`
  - `c:onClockRequest(pid, data)`: today's checks, in order; the active-round check is `services.state() == "round"`, and the practice check is `audience ~= -1 and pid ~= audience`
  - `c:finish()`: drops the stored sky and audience
- **`main.lua`:** `MP.RegisterEvent("cnr_lightningClock", "cnrOnLightningClock")`, calling `ctx.conditions:onClockRequest`. `cnr.game`'s manifest drops `cnr_lightningClock`.
- **`ctx.round:finish`** calls `ctx.conditions:finish()` before `roundFinished`.

- [ ] **Step 1: Write the failing tests in `tests/test_arcade_conditions.lua`:**
  - `tick uses the runner, then the last origin, then the grid`:
    - runner at (100, 0, 0) → strikes around (100, 0, 0);
    - next tick with a nil runner → still (100, 0, 0);
    - fresh state with a nil runner and grid (5, 5, 0) → (5, 5, 0).
  - `the clock reply needs the round state, roster, audience, seed and finite id`: one case each for state results, a pid not in the roster, the practice audience 3 with pid 4, a wrong seed, and an id of `math.huge`. Each gets no send. A valid request gets `{seed, id, elapsed}`.
  - `finish drops the round so a late request gets no reply`.
  - `reroll returns a different sky within eleven draws`.
  - `a spectator's clock request during practice gets no reply` (`test_main.lua`, Review Focus 3).
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Implement the service. Then switch `cnr/game.lua` to it at the spec's table points:
  - `game:start`;
  - the setup and spectate effects;
  - the countdown effect;
  - `game:tick`;
  - `gameCommands.sky`, which stores `current.sky = ctx.conditions:reroll(...)` before sending `cnr_sky`.

  Delete `game:announceLightning` and `clientEvents.cnr_lightningClock`.
- [ ] **Step 4:** Run `make test` and the golden gate. Expect all pass, the clock tests in `test_main.lua:782-841` unchanged, and the traces identical.
- [ ] **Step 5:** Commit: `The manager runs the round's sky and answers the lightning clock`.

### Task 6: Pure client condition modules move to `arcade/`

**Files:**
- Move to `client/lua/ge/extensions/arcade/`: `skyChanges`, `wind`, `surfaces`, `rain`, `strikes`, `thunderClips`, `lightningScene`, `streetLights` and `units`, plus the `strikeSchedule` symlink. Its target becomes `../../../../../server/CopsAndRobbers/arcade/strikeSchedule.lua`, at the same depth.
- Create: `client/lua/ge/extensions/arcade/roof.lua`, holding `roofed`, `new`, `step`, `RANGE`, `SPREAD` and `CHECKS_TO_SWITCH`, moved from `copsAndRobbers/shelter.lua`
- Modify: `copsAndRobbers/shelter.lua` (keeps `inSight`; requires `arcade/roof` for `new` and `step`), `copsAndRobbers/hudfeed.lua` (the helicopter forecast text), `hud.lua`, `copsAndRobbers/sky.lua` and `lightning.lua` (their requires only), and `copsAndRobbers.lua` (its requires)
- Modify: the 18 test files under the spec's "Tests: one module name, two sides"; `tests/release_test.sh` (the `strikeSchedule` pair now reads `arcade/strikeSchedule.lua`)

**Interfaces:**
- **Produces:** `arcade/skyChanges.forecast(p, t) -> { {at, from, to, text}... }`, without helicopter text and without `M.GROUNDED`.
- **`copsAndRobbers/hudfeed`** builds today's lines by adding "(helicopter grounded)" or "(helicopter returns)" from `copsAndRobbers/groundingWeather`, using each entry's `from` and `to`.
- **Every other function** keeps its name and signature under the new module name.

- [ ] **Step 1: Move the forecast assertions:**
  - keep `from` and `to` cases in `tests/test_sky_changes.lua`;
  - move the grounded, returning and helicopter-off text cases from `test_sky_changes.lua:105` and `test_sky_client.lua:1159` into a new `hudfeed forecast adds the helicopter text` in `tests/test_client.lua`.

  Run it. Expect FAIL, because `hudfeed` doesn't add the text yet.
- [ ] **Step 2:** Make the moves with `git mv`, recreate the symlink, split `shelter`, and update every require. Have `hudfeed` add the text.
- [ ] **Step 3:** Run `make test`, `make package`, `luajit -bl` on each moved or changed client file, and `grep -rn 'require("copsAndRobbers/' client/lua/ge/extensions/arcade/`. Expect all pass, the grep empty, and the traces identical, server and client.
- [ ] **Step 4:** Commit: `Pure client condition modules move to arcade; the forecast's helicopter text moves to the HUD`.

### Task 7: The `arcade` client extension owns the sky and lightning services

**Files:**
- Move: `copsAndRobbers/sky.lua`, `lightning.lua` and `strikeClock.lua` → `arcade/`
- Create: `client/lua/ge/extensions/arcade.lua`, `client/scripts/arcade/modScript.lua`
- Delete: `client/scripts/copsAndRobbers/modScript.lua`
- Modify: `copsAndRobbers.lua`, `copsAndRobbers/{traffic,hudfeed,sightConditions,groundSight}.lua` (requires), `tests/client_trace.lua` (the `"arcade"` entry), `tests/client_stubs.lua` (`bootClient` loads `arcade`)
- Test: `tests/test_arcade_client.lua`

**Interfaces:**
- **Produces the `arcade` extension** (global `arcade`), with `M.conditions`:
  - `apply(p, prep)`, `startClock(seconds)` and `update(dt) -> change|nil`; `update` reads the visual tail from its own lightning state;
  - `lightningStep(flashes)`: today's `lightningFrame` plus `lightning.tick`;
  - `hideLightning()`, `clearLightning()`, `restore(immediate)`, `drop()` and `reset()`. `reset()` clears lightning, then calls `restore(true)`;
  - the readers `label`, `prepLabel`, `weather`, `weatherBlend`, `isNight`, `isBadWeather`, `forecast`, `WEATHER` and `roofedAt`;
  - `setGameHooks({ gate = fn() -> bool, onSky = fn(payload) })` and `clearGameHooks()`.
- **The manager registers** `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock` with the source `"arcade"`. `cnr_sky` calls `gate` under `pcall` and applies only when it returns true, then calls `onSky(decoded)` under `pcall`. With no hooks registered, nothing is applied.
- **`strikeClock`** sends through `TriggerServerEvent` directly.
- **`arcade.onExtensionLoaded`** runs `extensions.load("copsAndRobbers")`, then `setExtensionUnloadMode("copsAndRobbers", "manual")`.
- **The game calls `arcade.conditions`** at each point of the spec's client table, in the same order and with the same gates. `onSky` keeps today's traffic weather, prep line and "New sky" event.

- [ ] **Step 1: Write the failing tests in `tests/test_arcade_client.lua`:**
  - `arcade loads the game`: `bootClient()` → `extensions.isExtensionLoaded("copsAndRobbers")`.
  - `a sky with no gate is not applied`, and `a sky whose gate throws is not applied and is logged`.
  - `the gate and listener see today's state`: a setup with no sky, then `cnr_sky` snow → applied, and the listener's payload has `weather == "snow"`.
  - `strike clock requests go straight to the server`.
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Implement. Switch `tests/client_trace.lua` scenarios to `entry = "arcade"`.
- [ ] **Step 4:** Run `make test`, `make package` and `luajit -bl` on the changed files. Expect all pass, and the client traces identical through the new entry point.
- [ ] **Step 5:** Commit: `The arcade client extension owns the sky and lightning and loads the game`.

### Task 8: Handler ownership and lifecycle hooks that never throw

**Files:**
- Modify: `copsAndRobbers.lua` (its 41 `AddEventHandler` calls at `:1193-1277` get the source `"copsAndRobbers"`; `onExtensionUnloaded`, `onClientEndMission`, `onBeamMPServerLeave`), `arcade.lua` (`onExtensionUnloaded`, `onClientEndMission`)
- Test: `tests/test_arcade_client.lua`

**Interfaces:**
- **The game's three hooks:**
  1. `RemoveEventHandler` for each of its events with the source `"copsAndRobbers"`;
  2. `arcade.conditions.clearGameHooks()`;
  3. today's body under `pcall`, logging an error with the tag `cnr`.
- **`arcade.onExtensionUnloaded`:**
  1. `setExtensionUnloadMode("copsAndRobbers", "auto")`;
  2. `pcall(extensions.unload, "copsAndRobbers")`;
  3. log if `isExtensionLoaded` is still true;
  4. clear `^copsAndRobbers/` from `package.loaded`;
  5. `conditions.reset()`;
  6. `clearGameHooks()`;
  7. remove its own handlers;
  8. clear `^arcade/`.
- **`arcade.onClientEndMission`:** `conditions.drop()`.

- [ ] **Step 1: Write the failing tests:**
  - `after the game unloads no game handler answers`: fire each of the game's events → count 0. A `cnr_sky` before the reload isn't applied.
  - `a reloaded game is fresh and has one handler per event` (Review Focus 2): reload arcade; every game event → count 1; `strikeClock` serial starts from 0.
  - `unloading with a throwing game cleanup still resets the conditions`, during a thunderstorm round:
    - the game is unregistered;
    - the environment equals the saved state;
    - grip is dry;
    - no `cnr_precipitation`, `cnr_rain_sound`, `cnr_lightning_flash`, `cnr_lightning_bolt_*` or `cnr_thunder_*` object is left.
  - `the game's hooks catch their own errors`: each of the three, with an injected error, returns normally.
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `make test`. Expect all pass and the traces identical. The `unload` scenario is identical too, because handler calls aren't recorded effects.
- [ ] **Step 5:** Commit: `Each extension owns its BeamMP handlers; the game's lifecycle hooks never throw`.

### Task 9: Mission end and stale lightning handles

**Files:**
- Modify: `arcade/lightning.lua`, `arcade/sky.lua` (on a new round's apply, the lightning service drops dead handles), `arcade.lua`
- Test: `tests/test_arcade_client.lua`, `tests/test_lightning.lua`

**Interfaces:**
- **Produces:** `lightning.dropDead(state)` removes handles for which `scenetree.findObjectById(id)` is nil, keeping each object's id at creation.
- **The manager's `apply`** calls it when it starts a new round, not on a mid-round re-apply.
- **`arcade.onClientEndMission` and `arcade.onExtensionUnloaded`** also call `streetLights.clear()`. The game's `groundSight.leaveMission` keeps calling it, as today.

- [ ] **Step 1: Write the failing tests:**
  - `mission end during a locked blend writes the saved environment once in both hook orders` (Review Focus 4): run `fake.endMission({game, arcade})`, then the reverse, and expect the same effect lines.
  - `a game that throws at mission end leaves no lightning on the next map`: a thunderstorm with live bolts; the game's cleanup body throws; `fake.endMission` deletes the `MissionGroup` objects; a new round's apply → no stale handle is touched and no object is left.
  - `a mid-round new sky keeps lightning in flight` (Review Focus 1): bolts alive; `cnr_sky`; the same bolts remain and thunder still plays.
  - `the manager clears the street-light index at mission end and unload`.
- [ ] **Step 2:** Run them. Expect FAIL where behaviour is missing. Pins that already pass are reported as pins.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `make test`. Expect all pass and the traces identical.
- [ ] **Step 5:** Commit: `Mission end resets the sky from either extension; lightning drops dead handles on a new round`.

### Task 10: Acceptance checks, packaging and docs

**Files:**
- Modify: `tests/release_test.sh`, `docs/DEPENDENCIES.md` (the client manager, its services, handler ownership), `docs/FEATURES.md` (the three behaviour changes)
- Create: `tests/condition_names_test.sh`, run by `make test`

**Interfaces:**
- Consumes: the spec's "Automated acceptance" lists.

- [ ] **Step 1: Write the failing checks:**
  - **`tests/condition_names_test.sh`** greps the moved condition modules for `cnr`. These are server `arcade/{sky,weather,climate,strikeSchedule,conditions}.lua`, client `arcade/{sky,skyChanges,rain,surfaces,wind,lightning,lightningScene,strikes,strikeClock,thunderClips,streetLights,units,roof}.lua` and `arcade.lua`. It fails on any match outside the spec's allowed list.
  - **`tests/release_test.sh`** checks that:
    - the ZIP has `scripts/arcade/modScript.lua` and no `scripts/copsAndRobbers/modScript.lua`;
    - it has `lua/ge/extensions/arcade.lua` and `copsAndRobbers.lua`;
    - `arcade/strikeSchedule.lua` and `copsAndRobbers/groundingWeather.lua` are regular files equal to their server sources.
- [ ] **Step 2:** Run them, fix what they find, and write the docs.
- [ ] **Step 3:** Run `make test`, `make vuecheck`, `make package` and `make privacy`. Expect all pass, with both trace sets identical.
- [ ] **Step 4:** Commit: `Acceptance checks for names and packaging; docs for the client manager`.

### Controller wrap-up (not a task)

- Each task gets its counterpart task review. The whole-branch review is run by both Codex and Claude, in parallel (maintainer rule for big changes).
- The PR body gets a "Release notes" section listing the three behaviour changes.
- The playtest runs the spec's six in-game checks, driven through MCP with one client. Merge after the maintainer's go.
