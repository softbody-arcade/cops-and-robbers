# Split step 3: client manager and round conditions — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Round conditions (sky, weather, climate, wind, rain, grip, lightning, street lights, units, the roof check) become manager services on the server (`arcade.*`) and the client (`arcade/*`, in a new `arcade` extension that loads `copsAndRobbers`), with no change players can see, hear or feel.

**Architecture:**
- **Pin first:** test fakes behave like the installed BeamMP and BeamNG code, and client traces pin every engine effect before anything moves.
- **Then the server:**
  - the four condition modules move, with the round's timeline as an input;
  - grounding stays in the game;
  - `ctx.conditions` takes the round's sky and the lightning clock.
- **Then the client, in small moves:**
  - the forecast's helicopter text moves to the HUD;
  - modules without state move to `arcade/`;
  - then sky, lightning and the strike clock;
  - then the `arcade` extension, which loads the game;
  - then handler ownership, protected hooks and the unload sequence;
  - then mission end.

**Tech Stack:** BeamMP server Lua 5.3 (`server/CopsAndRobbers/`), BeamNG GE Lua / LuaJIT (`client/lua/ge/extensions/`), the repo's Lua test runner (`tests/run.lua`, `make test`), bash tests listed in the `Makefile`'s `test` target.

**Spec:** [docs/superpowers/specs/2026-11-28-client-split-round-conditions-design.md](../specs/2026-11-28-client-split-round-conditions-design.md), approved; decisions on #73. Read it before any task: its tables are the source for every call this plan moves.

## Global Constraints

- **Server golden traces:** `tests/traces/*.txt` stay byte-identical. Gate after every change: `git diff --exit-code <task BASE> -- tests/traces`.
- **Client traces:** recorded in Task 5 as `tests/client_traces/*.txt`, they stay byte-identical from Task 6 on. A mismatch is a bug in the task, never a reason to re-record.
- **Names, files and settings:** events and payloads keep their `cnr_` names. Settings files, player settings and data files keep their paths and formats.
- **Dependency direction:**
  - `server/CopsAndRobbers/arcade/` never requires a `cnr.*` module.
  - `client/lua/ge/extensions/arcade/` and `arcade.lua` never require a `copsAndRobbers/*` module. Task 14 checks both automatically.
  - Game code may require manager modules.
- **Module names:** client requires use a slash (`arcade/sky`), server requires a dot (`arcade.sky`).
- **Code:**
  - Server Lua stays within 5.3.
  - Game-side Lua passes `luajit -bl <file> >/dev/null`.
  - No source comments.
  - No game words (runner, cop, helicopter) in new names under `arcade`.
- **Behaviour changes:** only those the spec lists. Those are sorted ground-model writes, handler removal on unload, and the game's lifecycle hooks catching their own errors. Any other obvious bug a task touches is fixed, tested, and named in its report for the spec's "Behaviour change" section and the release notes.
- **Tests:**
  - A step marked **pin** is a test of behaviour that already holds. It is expected to pass before the change, and the report says so.
  - Every other test step is expected to fail first.
  - Never weaken an existing test. A test whose ownership moves is moved, not deleted.
- **Local checks** before each commit: `make test`. Packaging tasks also run `make package`.

## Review Focus

1. **A player who leaves the server or the map and plays again with the same extension instances** gets every server event, once. Pinned in Task 12 by `leave and rejoin keeps one handler per event` and `map change then round setup keeps one handler per event`.
2. **A game reloaded in the same session** gets fresh module state, and each event reaches exactly one handler. Pinned in Task 12 by `a reloaded game is fresh and has one handler per event`.
3. **A practice with a thunderstorm:** only the practising player gets `cnr_lightningPositions` and a clock reply. Pinned in Task 7 by the existing `tests/test_main.lua:807` practice clock test, kept unchanged.
4. **Mission end during a restore blend**, locked or unlocked, writes the saved environment the expected number of times, whichever hook runs first. Pinned in Task 13.
5. **A round with weather changes off and a time limit of 0:** the temperature curve and window equal today's. Pinned in Task 6 by `window: zero limit means the horizon` and the literal capture case.

---

### Task 1: Engine probe for loading and unloading (maintainer-run)

The controller runs this with the maintainer before any code. It produces no repo commit.

**Files:**
- Create in the game user folder, not the repo: `~/.local/share/BeamNG/BeamNG.drive/current/lua/ge/extensions/cnrProbeMgr.lua` and `cnrProbeGame.lua`.

**Interfaces:**
- **Produces:** a probe result comment on #73, which decides between the main path and the authority's dormant-game fallback.

- [ ] **Step 1: Write the probe extensions.**
  - **`cnrProbeMgr`:**
    - `onExtensionLoaded`: `extensions.load("cnrProbeGame")`, then `setExtensionUnloadMode("cnrProbeGame", "manual")`.
    - `M.unloadGame()`: `setExtensionUnloadMode("cnrProbeGame", "auto")`, then `pcall(extensions.unload, "cnrProbeGame")`, then log `extensions.isExtensionLoaded("cnrProbeGame")`.
    - `onExtensionUnloaded`: calls `M.unloadGame()`.
    - `onExtensionUnloaded` hook of any other module: none exists. The probe instead logs from `onUpdate`, once a second, whether `extensions.isExtensionLoaded("cnrProbeGame")` changed.
  - **`cnrProbeGame`:**
    - `onExtensionLoaded`: logs `[cnr-probe] game loaded instance=<math.random(1e9)>`, and registers `AddEventHandler("cnrProbePing", fn, "cnrProbeGame")`. `fn` logs `[cnr-probe] ping instance=<id>`.
    - `onExtensionUnloaded`: `RemoveEventHandler("cnrProbePing", "cnrProbeGame")` first, then `error("probe")` if the global `CNR_PROBE_THROW` is true.
- [ ] **Step 2: Run these in order through MCP `run_lua`, reading `get_logs`.** The maintainer is in game on the local test server with `cnrMcpPump` loaded. Each numbered case expects the result after the arrow.
  1. `extensions.load("cnrProbeMgr")` → one `game loaded`.
  2. `TriggerClientEvent("cnrProbePing", "")` → one ping.
  3. `extensions.unload("cnrProbeMgr")` → the log shows `isExtensionLoaded=false`.
  4. Ping → none.
  5. `loadManualUnloadExtensions()` → `cnrProbeGame` is still not loaded.
  6. Load the manager again, then ping → a new instance id and exactly one ping.
  7. Outside unload, from the console: `extensions.unload("cnrProbeGame")` while the manager stays loaded. Record whether the manager's `onUpdate` log sees the change, and that a ping gives none.
  8. `extensions.unload("cnrProbeMgr")`, then `extensions.load("cnrProbeMgr")`, and confirm `game loaded` with a new id and `isExtensionLoaded("cnrProbeGame") == true`. Then set `CNR_PROBE_THROW = true` and unload the manager. Record whether `cnrProbeGame` is still registered. Then set `CNR_PROBE_THROW = false`, call `extensions.unload("cnrProbeGame")` once more, and record the result.

  The mod script's loading is not probed here (spec, engine assumption 1). Task 11 copies today's two-line mod script pattern, which is proven, and in-game check 5 confirms that `arcade` and the game survive a map change.
- [ ] **Step 3: Record the results on #73 with `scripts/board decide`.**
  - **Main path:** cases 1 to 6 behave as expected. Cases 7 and 8 only inform, because the design makes game hooks non-throwing.
  - **Any of cases 1 to 6 failing:** stop. Bring the maintainer the result, together with the authority's dormant-game fallback.
- [ ] **Step 4: Ask the maintainer to delete the two probe files.**

### Task 2: Test runner and client fakes behave like the installed engine

**Files:**
- Modify: `tests/run.lua`, `tests/client_stubs.lua`, `tests/test_client.lua:16-20` (the handler assertion)
- Create: `tests/test_harness.lua`

**Interfaces:**
- **Produces, in `tests/run.lua`:** a searcher inserted at `package.searchers[2]`.
  - It owns names whose first segment is `arcade`, `cnr` or `copsAndRobbers`.
  - Slash names resolve to `client/lua/ge/extensions/<name>.lua`, and dot names to `server/CopsAndRobbers/<name with . → />.lua`.
  - When an owned name's file is missing, it raises `error("module '<name>' not found on its side", 2)`. Other names return nothing, so the stock searchers run.
- **Produces, in `tests/client_stubs.lua`, the BeamMP handler list,** copied from the installed `MPGameNetwork.lua:305-383`:
  - **Adding:** `AddEventHandler(event, fn, source)`. A missing `source` defaults to `debug.getinfo(2).source`, the caller's file, as BeamMP does, for both add and remove. A matching source's entry is replaced by swapping it with the last entry, removing the last and appending the new one. When the event has only one entry, the new one is appended and the old one kept.
  - **Removing:** `RemoveEventHandler(event, source)` swaps the first match with the last entry and removes the last.
  - **`env.dispatch(event, data) -> count`** calls the handlers in list order, each under `pcall`, as BeamMP does, so later handlers still run after an error. `env.dispatchErrors` collects the errors.
  - **`env.handlerCount(event)`** and **`env.handlerSources(event) -> {source...}`**.
  - **`env.fire(event, data)`** calls `env.dispatch`, asserts a count of exactly 1, then rethrows the first handler error it caught, as today's `env.fire` lets errors through. Existing tests that expect `pcall(env.fire, ...)` to return false keep working (`tests/test_client.lua:5306`, `:361-363`).
- **Produces, in `tests/client_stubs.lua`, BeamNG's `extensions`:**
  - **`extensions.load(name)`:** returns nothing, as the public engine function does. When `name` is already loaded, it does nothing. Otherwise it loads `env.extensionFiles[name]` (a factory, for test-only extensions) or `client/lua/ge/extensions/<name>.lua` if that file exists, sets `_G[name]`, then calls `onExtensionLoaded` and counts the call in `env.loadHookCalls[name]`. A name with neither is a no-op, which keeps `freeroam_facilities` and similar names working.
  - **`extensions.unload(name)`:** marks the name as unloading, then calls `onExtensionUnloaded` unprotected, then clears `_G[name]` and the registration. If the name is already marked, it skips the hook and only clears, which is the engine's second-unload path (`common/extensions.lua:237-247`).
  - **`extensions.isExtensionLoaded(name)`**, **`extensions.hook`** (unchanged) and **`setExtensionUnloadMode(name, mode)`**, which keeps the manual list in `env.manualExtensions`.
- **Produces, in `bootClient(opts)`:**
  - it clears the client's names from `package.loaded`: `copsAndRobbers`, `copsAndRobbers/...`, `arcade` and `arcade/...`. Dotted server names such as `arcade.settings` stay, because the mixed integration test in `tests/test_main.lua:3616` keeps a live server next to its clients;
  - it resets the fake extension registry;
  - after installing the fakes and before loading anything, it calls `opts.beforeLoad(env)` if given;
  - it loads `opts.entry or "copsAndRobbers"` through `extensions.load`, and sets `env.M = _G.copsAndRobbers`;
  - `env.tick` calls `onUpdate` on each loaded extension, in load order;
  - `env.endMission()` and `env.serverLeave()` call `onClientEndMission` and `onBeamMPServerLeave` on each loaded extension, in load order, and `env.endMission` then deletes the `MissionGroup` objects (Task 3).
  - **Hook order:** the real engine doesn't run hooks in load order. It walks a dependency-resolved list, which is likely to give `copsAndRobbers` its hooks before `arcade` (Task 2 review). The fake's load order is only a default. No task depends on the order: the manager has no `onUpdate` in 2.x, and Task 13 runs mission end in both orders.

- [ ] **Step 1: Write the tests in `tests/test_harness.lua`.**
  - **`owned names resolve to their own side`:** in one test, `require("cnr.round")` and `require("copsAndRobbers/game")` return tables, and `require("cnr/round")` raises an error containing "not found on its side".
  - **`unrelated names fall through` (pin):** `require("tests.fake_game")` returns a table.
  - **`beammp keeps an old single handler when re-added`:** add A under source `s`, then add B under `s`. Dispatch gives a count of 2, in the order A, B.
  - **`beammp replace and remove keep its order`:** add A under `s1`, B under `s2` and C under `s3`, then add D under `s1`. The sources dispatch in the order `s3`, `s2`, `s1`. Then remove `s3`: the order is `s1`, `s2`.
  - **`remove then add leaves one handler`.**
  - **`a throwing unload leaves the extension registered, and a second unload removes it`:** use a factory in `env.extensionFiles`. The first `pcall(extensions.unload, name)` returns false and `isExtensionLoaded` stays true. The second removes it without calling the hook.
  - **`a second load keeps the instance and doesn't run its hook again`:** `_G[name]` is the same table and `env.loadHookCalls[name] == 1`.
  - **`a handler error doesn't stop later handlers`,** and **`fire rethrows a handler error after dispatch`.**
  - **`boot loads the game through extensions and ticks it`:** `extensions.isExtensionLoaded("copsAndRobbers")` is true after `bootClient()`, and `env.tick` reaches its `onUpdate`.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_harness.lua`. Expect FAIL for each new test, except the pin.
- [ ] **Step 3:** Implement the searcher, the fakes and the new `bootClient`. Change the assertion at `tests/test_client.lua:16-20` to `env.handlerCount(ev) == 1`.
- [ ] **Step 4:** Run `make test`. Expect all tests to pass and the traces to be unchanged.
- [ ] **Step 5: Commit** `Tests: per-side module searcher, BeamMP handler list and BeamNG extensions as installed`.

### Task 3: Scene objects as recorded proxies, and mission teardown

**Files:**
- Modify: `tests/env_stubs.lua`, `tests/client_stubs.lua` (its `loadJsonMaterialsFile` counter stays, and `env_stubs` must not overwrite it), `tests/test_client.lua:5746-5902` (the thunder fixture's fakes move out)
- Test: `tests/test_harness.lua`

**Interfaces:**
- **Produces, in `tests/env_stubs.lua`:**
  - **Proxies:** `createObject(class)` returns a proxy whose `getID()` returns 0 until `registerObject`, then a stable id from `fake.nextObjectId`. It keeps its fields in separate storage. The fake's own bookkeeping (`playing`, `volume`, `pos`, `name`, `inMission`) uses `rawset` on that storage, so it never reaches the effect hook. Every field write goes through `__newindex` to `fake.onEffect("field", obj, key, value)`. Every method call except getters goes through `fake.onEffect("call", obj, method, ...)`. Getters are `getID`, `getName`, `getPosition` and `getField`, and they are never reported.
  - **Deletion:** after `delete()` or `deleteAllObjects()`, an object is marked deleted. Any later field write or method call on it increments `fake.deadTouches` and does nothing else. `scenetree.findObjectById(id)` and `scenetree.findObject(name)` return nil for it.
  - **`fake.endMission(hooks)`** calls each function in `hooks`, then deletes every object added to `MissionGroup`.
  - **`fake.onEffect`** defaults to a no-op; Task 4's recorder sets it.
  - **The thunder fixture's fakes move here:** `loadJsonMaterialsFile`, the debug draw (`utils/debugDraw` / `debugDrawer`) and `Engine.Platform.getRuntime`, which returns `fake.runtime` and is advanced only by the harness.
  - **Spies installed before boot are kept.** `fakeEnvironment` installs the debug draw only when `package.loaded["utils/debugDraw"]` isn't already set. Three helicopter tests install their own spies before `bootClient` (`tests/test_client.lua:3145`, `:3568`, `:3596`) and keep observing quads, triangles and spheres.

- [ ] **Step 1: Write the tests.**
  - **`field writes reach the effect hook in order`:** write `numDrops` twice on one proxy. `fake.onEffect` sees two calls in order.
  - **`deleted objects count touches`:** delete an object, write a field and call a method. `fake.deadTouches` is 2, and `findObjectById` returns nil.
  - **`end mission runs the hooks before deleting the mission objects`.**
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Implement the proxies, deletion and `endMission`, and move the thunder fakes. Existing tests that read fields from fake objects keep working, because reads go to the separate storage.
- [ ] **Step 4:** Run `make test`. Expect all tests to pass.
- [ ] **Step 5: Commit** `Tests: scene objects as proxies with stable ids, dead-object touches and mission teardown`.

### Task 4: Sorted ground-model writes and the client trace recorder

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers/surfaces.lua:50-58` and `:67-84`, `tests/env_stubs.lua` (a second alias). `tests/client_stubs.lua` needs no change, because Task 2 gave it `beforeLoad`.
- Create: `tests/client_trace.lua`
- Test: `tests/test_surfaces.lua`, `tests/test_harness.lua`

**Interfaces:**
- **Produces, in `tests/client_trace.lua`:**
  - **`clientTraceRun(scenario) -> string[]`.** It calls `bootClient({ entry = scenario.entry, beforeLoad = attach })`, where `attach` sets `fake.onEffect` and wraps the global fakes, so recording starts before the extension loads.
  - **Booting and ticking:** `scenario.entry` is `"copsAndRobbers"` until Task 11. Ticking and lifecycle hooks go through Task 2's `env.tick`, `env.endMission` and `env.serverLeave`, so every loaded extension appears.
  - **Lines:** one per effect, in call order, with numbers formatted `%.4f`. The effects are:
    - `core_environment` setters and `enableChanges`;
    - `be:setGroundModel`, `be:setGroundWind` and `be:queueAllObjectLua`;
    - `createObject`, `MissionGroup:addObject`, `registerObject` and deletes;
    - proxy field writes and calls;
    - debug draws;
    - `TriggerServerEvent`, `guihooks.trigger` and `ui_message`.
- **Produces `clientTraceCheck(name, scenario)`:** it compares against `tests/client_traces/<name>.txt`, and writes the file only when `RECORD_CLIENT_TRACES=1`.

- [ ] **Step 1: Write the tests.**
  - **`surfaces restore writes parents and aliases in sorted order`:**
    - add a second alias `ASPHALT_SMOOTH` of `ASPHALT` to the fake models;
    - blend rain, then clear the recorded writes;
    - call `restore()`;
    - assert the `setGroundModel` names come in this order: each parent in ascending name order, and each parent followed by its aliases in ascending name order;
    - in particular, `ASPHALT` comes directly before `ASPHALT_SMOOTH`, then `CONCRETE`;
    - the list is non-empty and contains `ASPHALT`.

    It may pass by chance before the change. Run it in three fresh processes and report each result.
  - **`the recorder writes two numDrops writes as two lines`:** with a proxy, through `clientTraceRun`.
- [ ] **Step 2:** Run them. Expect the recorder test to fail. Report the sorted test's results.
- [ ] **Step 3:** Sort the parent names in `restore`, and each parent's alias names in `pushModels`. `drop` stays discard-only.
- [ ] **Step 4:** Run `make test`. Expect all tests to pass.
- [ ] **Step 5: Commit** `Sorted ground-model writes; a client trace recorder over the engine fakes`.

### Task 5: The eight client traces, recorded against today's code

**Files:**
- Create: `tests/test_client_traces.lua`, `tests/client_traces/{clear_day,rain_night,thunderstorm,new_sky,spectator,mission_end,server_leave,unload}.txt`

**Interfaces:**
- **Consumes:** Task 4's recorder.
- **Scenarios:** as in the spec's list. In `mission_end` and `server_leave`, nothing is dispatched after the hook.

- [ ] **Step 1: Write the eight scenarios.** Each scenario also asserts that its trace contains its key effects, so an empty recording fails:
  - **`thunderstorm`:**
    - an outgoing `cnr_lightningClock` request. The scenario then dispatches the matching reply, and the next frame shows a synchronized strike;
    - a bolt object (`cnr_lightning_bolt_`);
    - a glow draw;
    - after the `lightning` setting is turned off, a `play` call on a `cnr_thunder_` emitter.
  - **`rain_night`:** two `numDrops` writes with different values, and a roof-covered volume change.
  - **`new_sky`:** a setup with no sky, then `cnr_sky` snow, applied.
  - **`unload`:** effects from `leaveServer()` (an environment write and rain deletes), once mid-round and once during the round-end blend. Each half is a separate boot, and each unloads through `extensions.unload(scenario.entry)`.
- [ ] **Step 2:** Record: run `RECORD_CLIENT_TRACES=1 lua tests/run.lua tests/test_client_traces.lua` three times in fresh processes, and diff the files between runs.
  - **Expected:** no difference.
  - **A difference** is an ordering bug. Fix it with the same sorting approach, report it as a fix, and record again.
- [ ] **Step 3:** Run `make test`. Expect all tests to pass, with the traces compared.
- [ ] **Step 4: Commit** `Client traces: eight condition scenarios recorded before the split`.

### Task 6: Server condition modules move to `arcade/`; grounding stays in the game

**Files:**
- Move: `server/CopsAndRobbers/cnr/{sky,weather,climate,strikeSchedule}.lua` → `server/CopsAndRobbers/arcade/`
- Create: `server/CopsAndRobbers/cnr/grounding.lua`
- Modify: `cnr/round.lua:430` and `:466`, `cnr/game.lua`
- Modify the symlink `client/lua/ge/extensions/copsAndRobbers/strikeSchedule.lua`: its target becomes `../../../../../server/CopsAndRobbers/arcade/strikeSchedule.lua`
- Modify: `tests/test_sky.lua`, `test_weather.lua`, `test_climate.lua`, `test_client.lua:5737`, `test_harness.lua`, `tests/release_test.sh:251-253`

**Interfaces:**
- **Produces, in `arcade.sky` and `arcade.weather`:**
  - `arcade.sky.pick(cfg, random, window, year) -> s`;
  - `arcade.weather.build(s, cfg, random, window)`;
  - `arcade.weather.climate(s, cfg, random, window)`;
  - `arcade.weather.releaseAt(window) -> window.releaseAt`;
  - `arcade.weather.endAt(window) -> releaseAt + min((limit and limit > 0) and limit or HORIZON_SECONDS, HORIZON_SECONDS)`.
- **The window:** `window = { releaseAt = number, limit = number|nil }`. `weather.build` keeps seeding its own source from `s.weatherSeed`.
- **Produces `cnr.grounding.at(s, t) -> weatherKey|nil`:** today's `weather.groundedAt`, using `arcade.weather.at` and `CHANGE_SECONDS`.
- **The game's window:** `cnr.game` builds it as `{ releaseAt = cfg.runnerCountdownSeconds + cfg.headStartSeconds, limit = cfg.roundTimeLimitSeconds }`.

- [ ] **Step 1: Before moving anything, capture today's results.**
  - **Source of randomness:** use `rng` from `tests/test_sky.lua:5-11`, which honours `random(m, n)`.
  - **Config A:** merged defaults with `timeOfDay = "noon"`, `weather = "rain"`, `weatherChanges = true` and `roundTimeLimitSeconds = 600`. Assert after merging that `timeOfDay` is still `"noon"`.
  - **Config B:** merged defaults with `timeOfDay = "night"`, `weather = "clear"`, `weatherChanges = false` and `roundTimeLimitSeconds = 0`.
  - **Capture:** run today's `cnr.sky.pick(cfg, rng(0.5, 2), 2026)` for each, and paste each result into the test as a literal table.
  - **Sanity check:** for A, the captured `weather` is `"rain"`, `#changes > 0` and `temps` isn't nil.
- [ ] **Step 2: Write the failing tests.**
  - **`arcade sky picks the same sky as before`:** a deep equality of `require("arcade.sky").pick(cfg, rng(0.5, 2), window, 2026)` with each literal.
  - **`window: zero limit means the horizon`:** for `releaseAt = 10`, the limits `0`, `nil`, `600`, `604800` and `-5` give `10810`, `10810`, `610`, `10810` and `10810`.
  - **`grounding moved to the game keeps today's cases`:** today's `groundedAt` cases from `test_weather.lua`, run against `require("cnr.grounding").at`.
  - **In `test_harness.lua`:** `require("arcade.sky").pick` is a function.
- [ ] **Step 3:** Run them. Expect FAIL.
- [ ] **Step 4: Make the move.**
  - `git mv` the four modules.
  - Thread `window` through `pick`, `build`, `climate`, `releaseAt` and `endAt`.
  - Take the lightning defaults from `require("arcade.settings").GLOBAL.DEFAULTS`.
  - Create `cnr/grounding.lua`, and point `round.lua:430` and `:466` at it.
  - Retarget the symlink.
  - Turn `tests/release_test.sh` into two pairs: the ZIP's `copsAndRobbers/strikeSchedule.lua` against `server/CopsAndRobbers/arcade/strikeSchedule.lua`, and the ZIP's `copsAndRobbers/groundingWeather.lua` against `server/CopsAndRobbers/cnr/groundingWeather.lua`.
- [ ] **Step 5:** Run `make test` and `make package`, and the golden gate. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 6: Commit** `Server round conditions move to arcade with the timeline as input; grounding stays in the game`.

### Task 7: `ctx.conditions`: the round's sky and the lightning clock on the server

**Files:**
- Create: `server/CopsAndRobbers/arcade/conditions.lua`
- Modify: `server/CopsAndRobbers/main.lua`, `arcade/cycle.lua` (`ctx.round:finish`), `cnr/game.lua`, `tests/test_arcade_cycle.lua` (its fixture), `tests/test_contract.lua` (its cycle construction)
- Test: `tests/test_arcade_conditions.lua`, `tests/test_main.lua:782-841` (unchanged)

**Interfaces:**
- **Produces `conditions.new(services) -> c`.** `services = { messages, roster, clock, state = function() -> "lobby"|"round"|"results" }`. It has these methods:
  - `c:pick(cfg, window, year?) -> s`;
  - `c:payload(s, cfg, clock) -> table`;
  - `c:reroll(s, cfg, window, random?) -> s2`: one draw plus up to 10 retries while time and weather both equal `s`'s. It returns the last draw;
  - `c:startLightning(s, audience)`: sets `s.lightningTimer` and `s.strikeCursor`, and stores `s` and `audience` as the current round's;
  - `c:tickLightning(s, focusPos, startPos, audience)`: today's `announceLightning`. The origin order is `focusPos`, `s.lastOrigin`, `startPos`, `{x=0,y=0,z=0}`; only a non-nil `focusPos` updates `s.lastOrigin`. It sends `cnr_lightningPositions` to `audience`;
  - `c:onClockRequest(pid, data)`: today's checks, in this order:
    1. the stored sky has a timer;
    2. `services.state() == "round"`;
    3. `roster:players()[pid]`;
    4. `audience == -1` or `pid == audience`;
    5. the seed matches;
    6. the id is finite.

    The reply is `cnr_lightningClock {seed, id, elapsed}`;
  - `c:finish()`: drops the stored sky and audience.
- **`main.lua`:**
  1. `local cycle`;
  2. `local conditions = require("arcade.conditions").new({ messages = messages, roster = roster, clock = clock, state = function() return cycle:state() end })`;
  3. `conditions` is added to the cycle's services;
  4. `cycle = ...`;
  5. `MP.RegisterEvent("cnr_lightningClock", "cnrOnLightningClock")`, calling `ctx.conditions:onClockRequest`.

  `cnr.game`'s manifest drops `cnr_lightningClock`.
- **`ctx.round:finish`** calls `ctx.conditions:finish()` before `roundFinished`. The cycle test fixture and `test_contract.lua` pass a conditions service built the same way.

- [ ] **Step 1: Write the failing tests in `tests/test_arcade_conditions.lua`.** They use a fixed timer (`elapsed = 10`) and `lightningSeed = 7`. A controlled `strikeSchedule.between` stub returns one new strike on every call, with ids 1, 2, 3…, `at = elapsed + 0.5`, `bearing = 90` and `range = 100`. Each assertion looks the strike up by its id, and compares `x` exactly and `y` with `assertNear(…, 1e-9)`, since `100 * cos(rad(90))` isn't exactly 0.
  - **`tick uses the focus, then the last origin, then the start, then the origin`:**
    - focus (1000, 0, 0) → the strike is at (1100, 0, 0);
    - the next tick with a nil focus → (1100, 0, 0);
    - a fresh sky with a nil focus and start (500, 500, 0) → (600, 500, 0);
    - with neither → (100, 0, 0).
  - **`the clock reply needs each check`:** one rejected case per check, plus a valid request that gets `{seed = 7, id = 3, elapsed = 10}`.
  - **`finish drops the round so a late request gets no reply`.**
  - **`reroll stops at the first different sky` and `reroll returns the eleventh draw when all match`:** with a controlled `random` sequence.
  - **Pin:** the existing practice clock tests at `tests/test_main.lua:782-841`, and the practice position-recipient assertion at `tests/test_main.lua:3828`, keep passing unchanged.
  - **`a round without a start grid falls back to the world origin`:** through `game:tick`, with no `current.startGrid`. No error, and the strike is around (0, 0, 0).
  - **`a clear round never starts the lightning clock` (pin):** a clock request gets no reply.
- [ ] **Step 2:** Run them. Expect FAIL, except the pins.
- [ ] **Step 3: Implement the service.** Move `announceLightning`'s body into `tickLightning`, and the clock handler's checks into `onClockRequest`. Then switch `cnr/game.lua` at the spec's server table points:
  - `game:start`: `ctx.conditions:pick`;
  - the setup and spectate effects: `payload`;
  - the countdown effect: `startLightning` and `tickLightning`, before `cnr_countdown` is sent;
  - `game:tick`: `tickLightning`, with `focusPos` = the runner's position and `startPos = current.startGrid and current.startGrid[1] and current.startGrid[1].pos`, which keeps today's guards;
  - the countdown effect keeps today's `sky.hasThunderstorm` check before `startLightning`;
  - `gameCommands.sky`: `current.sky = ctx.conditions:reroll(...)`, then send `cnr_sky`.

  Delete `game:announceLightning` and `clientEvents.cnr_lightningClock`.
- [ ] **Step 4:** Run `make test` and the golden gate. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 5: Commit** `The manager runs the round's sky and answers the lightning clock`.

### Task 8: The forecast's helicopter text moves to the HUD

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers/skyChanges.lua:56-83`, `copsAndRobbers/sky.lua` (`forecast`), `copsAndRobbers/hudfeed.lua:209`
- Test: `tests/test_sky_changes.lua`, `tests/test_sky_client.lua:1159`, `tests/test_client.lua`

**Interfaces:**
- **Produces:** `skyChanges.forecast(p, t) -> { text, from, to } | nil`, with today's selection and suppression rules. There is no `heli` field and no `heliOn` parameter. `M.GROUNDED` leaves `skyChanges`.
- **`hudfeed`** builds `heli` from `copsAndRobbers/groundingWeather`, using `from` and `to`, when the helicopter is on. The result is today's text.

- [ ] **Step 1: Write the failing test** `the forecast gives from and to without helicopter text` in `tests/test_sky_changes.lua`. For today's rain-to-storm fixture it returns `text`, `from == "rain"`, `to == "storm"` and no `heli`. Today's `nil` cases are kept.
- [ ] **Step 2: Move the helicopter cases.** Take the grounded, returning and helicopter-off cases from `test_sky_changes.lua` (around `:105`) and `test_sky_client.lua:1159`. They become `hudfeed adds the helicopter text to the forecast` in `tests/test_client.lua` (pin: the HUD text is today's).
- [ ] **Step 3:** Run them. Expect the new forecast test to fail and the pins to pass.
- [ ] **Step 4:** Implement.
- [ ] **Step 5:** Run `make test`. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 6: Commit** `The forecast gives from and to; the HUD adds the helicopter text`.

### Task 9: Client modules without state move to `arcade/`

**Files:**
- Move to `client/lua/ge/extensions/arcade/`: `skyChanges`, `wind`, `surfaces`, `rain`, `strikes`, `thunderClips`, `lightningScene`, `streetLights`, `units`, and the `strikeSchedule` symlink. The symlink's target becomes `../../../../../server/CopsAndRobbers/arcade/strikeSchedule.lua`.
- Create: `client/lua/ge/extensions/arcade/roof.lua`, holding `roofed`, `new`, `step`, `RANGE`, `SPREAD` and `CHECKS_TO_SWITCH`, moved from `copsAndRobbers/shelter.lua`
- Modify:
  - `copsAndRobbers/shelter.lua` keeps `inSight`, and requires `arcade/roof` for `new` and `step`;
  - the requires in `copsAndRobbers/{sky,lightning,hud,hudfeed,groundSight,heli}.lua` and `copsAndRobbers.lua`;
  - `tests/release_test.sh`: the `strikeSchedule` pair now reads the ZIP's `lua/ge/extensions/arcade/strikeSchedule.lua`.
- Modify tests: every require and `package.loaded` name of a module this task moves, in every test file. Today that is:
  - `test_rain.lua`, `test_surfaces.lua`, `test_wind.lua`, `test_strikes.lua`, `test_thunder_clips.lua`, `test_lightning_scene.lua`, `test_street_lights.lua`, `test_units.lua`, `test_sky_changes.lua`, `test_shelter.lua` and `test_heli_client.lua`;
  - `test_sky_client.lua:4`, `:841`, `:854` and `:875` (`rain`, `surfaces`, `wind`);
  - `test_lightning.lua:3`, `:17-18`, `:69-70`, `:82-83` and `:393` (`strikes`, `lightningScene`, `rain`);
  - `test_client.lua:5748-5749` and `:5761` (`lightningScene`, `strikes`), plus its `units` and `streetLights` requires.

**Interfaces:**
- **Every function** keeps its name and signature under its new module name.

- [ ] **Step 1:** Make the moves with `git mv`. Recreate the symlink, split out `roof.lua`, and update every require and `package.loaded` name listed above.
- [ ] **Step 2:** Run these checks:
  - `make test`;
  - `make package`;
  - `luajit -bl` on each moved or changed client file;
  - `grep -rn 'copsAndRobbers/' client/lua/ge/extensions/arcade/`;
  - `grep -rnE 'copsAndRobbers/(skyChanges|wind|surfaces|rain|strikes|thunderClips|lightningScene|streetLights|units|strikeSchedule)\b' tests/ client/`.

  Expect everything to pass, both greps to be empty, and both trace sets to be identical.
- [ ] **Step 3: Commit** `Client condition modules without state move to arcade`.

### Task 10: Sky, lightning and the strike clock move to `arcade/`

**Files:**
- Move: `copsAndRobbers/{sky,lightning,strikeClock}.lua` → `client/lua/ge/extensions/arcade/`
- Modify:
  - `strikeClock`'s sender;
  - the requires in `copsAndRobbers.lua`, `copsAndRobbers/{traffic,hudfeed,sightConditions}.lua`;
  - `tests/test_harness.lua`, which gets the spec's pair test.
- Modify tests: every require and `package.loaded` name of `sky`, `lightning` and `strikeClock` in every test file. Today that is `test_sky_client.lua:4`, `test_lightning.lua:16-18`, `:69-70` and `:82-84`, `test_sight_conditions.lua:2`, `test_rain.lua:9`, and `test_client.lua:2649`, `:5724` and `:5747`. Step 4's grep `grep -rnE 'copsAndRobbers/(sky|lightning|strikeClock)\b' tests/ client/` must come out empty.

**Interfaces:**
- **`arcade/strikeClock`** sends through a local sender: `if TriggerServerEvent then TriggerServerEvent("cnr_lightningClock", jsonEncode(payload)) end`. That is today's `game.sendServer` behaviour.

- [ ] **Step 1: Write the tests.**
  - **`slash and dot arcade modules are each side's own`,** in `test_harness.lua`, in one test: `require("arcade/sky").apply` and `.restore` are functions, and `require("arcade.sky").pick` and `.payload` are functions.
  - **`the strike clock sends an encoded request and nothing when offline`:** with `jsonEncode` stubbed to add a marker, the sent data carries the marker. With `TriggerServerEvent` nil, no error is raised.
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3:** Make the moves with `git mv`, and update the requires and the sender.
- [ ] **Step 4:** Run `make test`, `make package`, `luajit -bl` and the empty grep. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 5: Commit** `Sky, lightning and the strike clock move to arcade`.

### Task 11: The `arcade` extension loads the game and owns the condition services

**Files:**
- Create: `client/lua/ge/extensions/arcade.lua`, `client/scripts/arcade/modScript.lua` (exactly two lines: `load("arcade")` and `setExtensionUnloadMode("arcade", "manual")`, the pattern today's mod script uses)
- Delete: `client/scripts/copsAndRobbers/modScript.lua`
- Modify:
  - `copsAndRobbers.lua`, which calls `arcade.conditions` at the spec's points;
  - `tests/client_stubs.lua`: `bootClient`'s default `entry` becomes `"arcade"`. `env.M` stays the game (`_G.copsAndRobbers`, for existing tests), and `env.manager = _G.arcade`;
  - `tests/client_trace.lua`: `entry = "arcade"`.
- Test: `tests/test_arcade_client.lua`

**Interfaces:**
- **Produces `arcade.conditions`:**
  - **Round calls:** `apply(p, prep)`, `startClock(seconds)` and `update(dt) -> change|nil`. `update` gets the visual tail from its own lightning state.
  - **Lightning:** `lightningStep(flashes)` is today's `lightningFrame` plus `lightning.tick`, on the manager's own lightning state. Also `hideLightning()` and `clearLightning()`.
  - **Cleanup:** `restore(immediate)` and `drop()`. `reset()` does nothing when nothing is applied. Otherwise it calls `clearLightning()`, then `restore(true)`.
  - **Readers:** `label`, `prepLabel`, `weather`, `weatherBlend`, `isNight`, `isBadWeather`, `forecast`, `WEATHER` and `roofedAt`.
  - **Game hooks:** `setGameHooks({ gate, onSky })` and `clearGameHooks()`.
- **The manager's own handlers:** it registers `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock` with the source `"arcade"`.
  - **`cnr_sky`:** calls `gate` under `pcall`, and applies only if it returns true. Then it calls `onSky(decoded)` under `pcall`. With no hooks registered, nothing is applied. An error is logged with the tag `arcade`.
  - **The game drops those three registrations.**
- **`arcade.onExtensionLoaded`:** `extensions.load("copsAndRobbers")`, then `setExtensionUnloadMode("copsAndRobbers", "manual")`.
- **`arcade.onExtensionUnloaded`,** at its minimum in this task:
  1. `setExtensionUnloadMode("copsAndRobbers", "auto")`;
  2. `pcall(extensions.unload, "copsAndRobbers")`;
  3. clear `^arcade/` from `package.loaded`.

  The game's own unload hook still runs `leaveServer()`, so the `unload` trace stays identical.
- **The game's calls into `arcade.conditions`** follow the spec's client table, with the same order and gates. Its `onSky` listener does today's traffic weather update, prep line and "New sky" event.

- [ ] **Step 1: Write the failing tests in `tests/test_arcade_client.lua`.**
  - **`arcade loads the game and marks it manual`:** after `bootClient()`, `extensions.isExtensionLoaded("copsAndRobbers")` is true and `env.manualExtensions` contains it.
  - **`a sky with no hooks is not applied`.**
  - **`a sky whose gate throws is not applied and is logged`.**
  - **`after a setup with no sky a new sky is applied and the listener gets the payload`:** the listener's `weather` is `"snow"`.
  - **`reset does nothing when nothing is applied`:** on an idle manager, `reset()` makes no `scenetree.findObject` call (counted directly) and the recorder sees no effect lines.
- [ ] **Step 2:** Run them. Expect FAIL.
- [ ] **Step 3: Implement.**
  - Build `arcade.conditions` as a thin layer over `arcade/sky` and `arcade/lightning`. It holds the lightning state, which used to be created by the game at `copsAndRobbers.lua:278`.
  - Replace each `sky.` and `lightning.` call in `copsAndRobbers.lua` with the matching `arcade.conditions` call, at the same point.
  - Register the gate (`active or spectating`) and the listener in the game's `onExtensionLoaded`.
  - Swap the mod script, `bootClient` and the trace entry.
- [ ] **Step 4:** Run `make test`, `make package` and `luajit -bl`. Expect everything to pass, and both trace sets to be identical through the new entry point.
- [ ] **Step 5: Commit** `The arcade client extension owns the condition services and loads the game`.

### Task 12: Handler ownership, protected game hooks and the full unload sequence

**Files:**
- Modify: `copsAndRobbers.lua` (its 38 remaining `AddEventHandler` calls in the registration block, and its `onExtensionUnloaded`, `onClientEndMission` and `onBeamMPServerLeave`), `arcade.lua`
- Test: `tests/test_arcade_client.lua`

**Interfaces:**
- **The game's events, listed independently in the test:**
  - 38 events: the 41 at today's `copsAndRobbers.lua:1193-1277`, less `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock`;
  - all registered with the source `"copsAndRobbers"`.
- **Registration without BeamMP:** both extensions register only when `AddEventHandler` exists (today's guard at `copsAndRobbers.lua:1192`), record which events they registered, and remove only those, only when `RemoveEventHandler` exists.
- **The game's `onExtensionUnloaded`:**
  1. `RemoveEventHandler(event, "copsAndRobbers")` for each event it registered;
  2. `arcade.conditions.clearGameHooks()`;
  3. today's body under `pcall`, logging an error with the tag `cnr`.
- **The game's `onClientEndMission` and `onBeamMPServerLeave`:** today's body under `pcall`, logging an error. They don't detach anything.
- **`arcade.onExtensionUnloaded`:**
  1. `setExtensionUnloadMode("copsAndRobbers", "auto")`;
  2. `pcall(extensions.unload, "copsAndRobbers")`;
  3. log if `extensions.isExtensionLoaded("copsAndRobbers")` is still true;
  4. clear `^copsAndRobbers` from `package.loaded`;
  5. `conditions.reset()`;
  6. `clearGameHooks()`;
  7. `RemoveEventHandler` for its own three events;
  8. clear `^arcade/`.

- [ ] **Step 1: Write the failing tests.** Same-session reloads go through `extensions.unload("arcade")`, then a check that both extensions are absent, then `extensions.load("arcade")`, without calling `bootClient` again.
  - **`after the manager unloads no game handler answers`:** each of the 38 game events has a count of 0.
  - **`an outside unload of the game leaves the sky untouched`:**
    - with the manager loaded and a round running, make `hiding.unload` throw, so the game's `active` stays true;
    - call `extensions.unload("copsAndRobbers")`;
    - dispatch `cnr_sky` with a spy wrapped around the gate the game registered.
    - Expect a count of 1 (the manager's handler), the spy never called, and no effect lines.
    - Removing `clearGameHooks()` from the game's unload makes this test fail.
  - **`a reloaded game is fresh and has one handler per event`:**
    - each of the 41 events has a count of 1;
    - `env.handlerSources` shows `"copsAndRobbers"` for 38 of them and `"arcade"` for 3;
    - `_G.copsAndRobbers` is a new table;
    - the first strike-clock request after the reload has id 1.
  - **`leave and rejoin keeps one handler per event` (pin):** after `onBeamMPServerLeave` on the same instances, `cnr_mode` gets the lobby working and each event has a count of 1.
  - **`map change then round setup keeps one handler per event` (pin):** after `onClientEndMission`, then `cnr_roundSetup`.
  - **`unloading with a throwing game cleanup still resets the conditions`:**
    - inject the error at the first call of the game's unload body, by making `hiding.unload` throw, so the game's own `leaveServer()` never runs; do it once mid-round in a thunderstorm, and once during the round-end blend of a locked sky;
    - the game ends up unregistered, with `pcall` and the engine's flow both finishing;
    - the environment equals the saved state, and grip is dry;
    - no `cnr_precipitation`, `cnr_rain_sound`, `cnr_lightning_flash`, `cnr_lightning_bolt_*` or `cnr_thunder_*` object is left.
  - **`each game hook returns normally when its body throws`.**
  - **`unloading without BeamMP doesn't throw`:** boot with `AddEventHandler` and `RemoveEventHandler` absent, then `extensions.unload("arcade")` completes and both extensions are gone.
- [ ] **Step 2:** Run them. Expect FAIL, except the pins.
- [ ] **Step 3: Implement.**
  - Add the source argument to each registration.
  - Put each hook body in a local function called through `pcall`.
  - Extend `arcade.onExtensionUnloaded` to the full sequence.
- [ ] **Step 4:** Run `make test`. Expect everything to pass and both trace sets to be identical; handler calls aren't recorded effects.
- [ ] **Step 5: Commit** `Each extension owns its BeamMP handlers; the game's lifecycle hooks never throw`.

### Task 13: Mission end from either extension, and dead lightning handles

**Files:**
- Modify: `arcade/lightning.lua`, `arcade/lightningScene.lua` (each bolt segment keeps its object id), `arcade/sky.lua` (`apply` returns `newRound`), `arcade.lua` (`onClientEndMission`, `conditions.apply`)
- Test: `tests/test_arcade_client.lua`, `tests/test_lightning.lua`, `tests/test_lightning_scene.lua` (its own `createObject` fake gets `getID` and `registerObject` ids, like Task 3's)

**Interfaces:**
- **`arcade/sky.apply(p, prep) -> newRound`:** true when no round is applied. It is decided at the top of `apply`, before its early returns at `sky.lua:231-234`, so a setup with no sky still counts as a new round.
- **`lightning.dropDead(state)`:** drops every handle in `state` whose id no longer resolves through `scenetree.findObjectById`: the flash, the bolt segments and the emitter slots. Ids are read after `registerObject`. It calls nothing on them, and a lookup is a getter, so it records nothing.
- **`lightning.clear` calls `dropDead` first,** so the seed-change cleanup in `lightning.tick` (`lightning.lua:212`) never touches a deleted object. A frame that runs between mission end and the next setup is therefore safe.
- **A new round's state starts empty:** on a new round, `conditions.apply` drops the old round's pending thunder arrivals, the strikes still awaiting a position (`awaiting`, matched at `lightning.lua:232`) and the strike schedule cursor.
- **`conditions.apply`:** calls `lightning.dropDead` when `newRound` is true.
- **`arcade.onClientEndMission`:** `conditions.drop()`, then `arcade/streetLights.clear()`.
- **`arcade.onExtensionUnloaded`:** also calls `streetLights.clear()`. The game's `groundSight.leaveMission` keeps calling it.

- [ ] **Step 1: Write the failing tests.**
  - **Hook order at mission end.** For each of three fixtures, build two fresh, equivalent copies, and run `fake.endMission({game.onClientEndMission, arcade.onClientEndMission})` on one and the reverse order on the other. The fixtures are:
    - rain applied;
    - an unlocked restore blend;
    - a locked restore blend.

    For each fixture, assert:
    - both orders give the same effect lines;
    - the count of `core_environment.setState` writes: 0 for rain, 0 for the unlocked blend, 1 for the locked blend;
    - for the locked blend, the saved state written;
    - the final `canChange()`: true, true and false.

    Pin where today's code already does this, and report which.
  - **`a game that throws at mission end leaves no lightning on the next map`:**
    1. a thunderstorm with live bolts, the flash, a playing thunder emitter, a pending thunder arrival and a strike still awaiting its position;
    2. the game's mission-end body throws at `ai.remove`, before `endRound` reaches `lightning.clear`;
    3. `env.endMission()` deletes the `MissionGroup` objects;
    4. one ordinary `env.tick` runs before the next setup;
    5. a new round with the *same* lightning seed is applied, and a `cnr_lightningPositions` packet arrives with a position matching the old awaiting strike;
    6. `update` and `lightningStep` run until past the old arrival's due time.

    `fake.deadTouches` must be 0, no thunder from the old round plays, and no new arrival is queued for the old strike.
  - **The same with a next round whose setup has no sky:** `fake.deadTouches` is 0.
  - **`the manager clears the street-light index at mission end and unload`.**
- [ ] **Step 2:** Run them. Expect FAIL where the behaviour is missing.
- [ ] **Step 3: Implement.**
  - Record each object's id when it is created, in `lightning.lua` and `lightningScene.lua`.
  - Add `dropDead`.
  - Return `newRound` from `apply`.
  - Wire the manager's hooks.
- [ ] **Step 4:** Run `make test`. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 5: Commit** `Mission end resets the sky from either extension; lightning drops dead handles on a new round`.

### Task 14: Acceptance checks, packaging and docs

**Files:**
- Create: `tests/condition_names_test.sh`
- Modify: `Makefile` (add `bash tests/condition_names_test.sh` to `test`), `tests/release_test.sh`, `docs/DEPENDENCIES.md`, `docs/FEATURES.md`

**Interfaces:**
- **Consumes:** the spec's "Automated acceptance" lists.

- [ ] **Step 1: Write the checks.**
  - **`tests/condition_names_test.sh`,** on the moved condition modules:
    - **The modules:** server `arcade/{sky,weather,climate,strikeSchedule,conditions}.lua`. Client `arcade/{sky,skyChanges,rain,surfaces,wind,lightning,lightningScene,strikes,strikeClock,thunderClips,streetLights,units,roof}.lua` and `arcade.lua`.
    - **Names:** every `cnr` match outside the spec's allowed list fails.
    - **Game words:** each identifier is split into its words at camelCase and non-letter boundaries (so `lastRunnerPos` gives `last`, `runner`, `pos`). Any word equal to `runner`, `cop`, `cops`, `heli` or `helicopter`, case-insensitively, fails. `deepcopy` and `scope` pass.
    - **The one exception:** `arcade.lua` may name the game extension `"copsAndRobbers"` in its `extensions.load`, `extensions.unload`, `extensions.isExtensionLoaded` and `setExtensionUnloadMode` calls and in its `package.loaded` prefix, and nowhere else.
    - **The checker tests itself first,** on a temporary file containing `lastRunnerPos` (must fail), `deepcopy` and `scope` (must pass), and an allowed `extensions.isExtensionLoaded("copsAndRobbers")` line in a file named `arcade.lua` (must pass).
    - **Requires:** any `require("cnr` in server `arcade/` fails, and any `require("copsAndRobbers` in client `arcade/` or `arcade.lua` fails.
  - **`tests/release_test.sh`** checks that:
    - the ZIP has `scripts/arcade/modScript.lua`, and no `scripts/copsAndRobbers/modScript.lua`;
    - it has `lua/ge/extensions/arcade.lua` and `copsAndRobbers.lua`;
    - `lua/ge/extensions/arcade/strikeSchedule.lua` and `copsAndRobbers/groundingWeather.lua` equal their server sources.
- [ ] **Step 2:** Run them, then fix what they find.
- [ ] **Step 3: Docs.**
  - **`docs/DEPENDENCIES.md`:** the client manager, its services, and handler ownership.
  - **`docs/FEATURES.md`:** the behaviour changes, from the spec's list and the task reports.
- [ ] **Step 4:** Run `make test`, `make vuecheck`, `make package` and `make privacy`. Expect everything to pass and both trace sets to be identical.
- [ ] **Step 5: Commit** `Acceptance checks for names, dependencies and packaging; docs for the client manager`.

### Controller wrap-up (not a task)

- **Reviews:**
  - each task gets its counterpart task review;
  - the whole-branch review is run by both Codex and Claude, in parallel, in rounds until no meaningful issue remains (the maintainer's rule for big changes).
- **Release notes:** the PR body gets a "Release notes" section listing every behaviour change in the spec, plus the fixes reported by the tasks.
- **Playtest and merge:**
  - the playtest runs the spec's six in-game checks, driven through MCP with one client;
  - merge after the maintainer's go.
