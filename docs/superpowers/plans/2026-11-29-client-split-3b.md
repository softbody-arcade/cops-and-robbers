# Split step 3b: the rest of the client moves to the manager — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Traffic, spectating, locks, name tags, app placement, round cars, headlights, the player settings file and every world change move from the game extension `copsAndRobbers` to the client manager extension `arcade`. Players notice no difference apart from the cleanup gaps confirmed in game.

**Architecture:**
- **Check first, then pin:**
  - the in-game gap suite runs on today's code;
  - the confirmed gap fixes and the vehicle-Lua forwarders land on today's code;
  - then new client traces pin every engine effect.
- **Then the contract:**
  - the lifecycle service `arcade.game` with the game's hooks and clock;
  - services only, with no `require("arcade/...")` in game code;
  - the manager owns mission end, server leave and the engine vehicle callbacks;
  - the UI bridge `arcade.ui`.
- **Then one service per task:** `world`, the helicopter through `world`, `traffic`, `tags`, `locks`, `spectate`, `cars` (in two tasks), the light bar, `prefs`, `lights` and `apps`. Each task moves a module with its tests, adds the module's two reset levels, and keeps every trace byte-identical.
- **Last:**
  - the "no direct world changes" test;
  - the safety-net tests;
  - the release suite `cnr_110`.

**Tech Stack:**
- BeamNG GE Lua / LuaJIT, in `client/lua/ge/extensions/`;
- the repo's Lua test runner (`tests/run.lua`, `make test`) with the client fakes in `tests/client_stubs.lua` and `tests/env_stubs.lua`;
- #73's client trace recorder (`tests/client_trace.lua`);
- the shared playtest runner (arcade-base#44) for suites in `probes/playtest/suites/`;
- Vue apps checked by `make vuecheck`.

**Spec:** [docs/superpowers/specs/2026-11-28-client-split-3b-design.md](../specs/2026-11-28-client-split-3b-design.md), approved at 73a26d9. The decisions are on #110. Read the spec before any task. Its tables (hooks, ownership, reset levels, frame and events) are the source for every call this plan moves. `main:N` below means `client/lua/ge/extensions/copsAndRobbers.lua` line N at 2.18.0, and bare module names are under `copsAndRobbers/`, as in the spec.

## Global Constraints

- **Server golden traces:** `tests/traces/*.txt` stay byte-identical in every task.
- **Client traces:**
  - #73's eight files in `tests/client_traces/` stay byte-identical in every task;
  - the files Task 6 records stay byte-identical from Task 7 on;
  - the gate after every task from Task 7 on is `git diff --exit-code <task BASE> -- tests/traces tests/client_traces`;
  - a mismatch is a bug in the task. Never re-record.
- **Names:**
  - events, payloads, scene-object names, file paths and formats, app ids, action groups and log tags keep their current names;
  - new names under `arcade` carry no game words (runner, cop, heli or helicopter). Moved internal names that carry one are renamed, for example `runnerOut` becomes "traffic held";
  - each task that moves a module into `client/lua/ge/extensions/arcade/` adds exactly that module's names from the spec's "Automated acceptance" list to `allowed_names` in `tests/condition_names_test.sh`, together with self-test cases. Nothing else is added.
- **Dependency direction:**
  - `arcade.lua` and `arcade/*` never require a `copsAndRobbers/*` module;
  - from Task 8 on, no `copsAndRobbers/*` file or `copsAndRobbers.lua` requires an `arcade/*` module. Game code reaches the manager only through the tables `arcade.lua` publishes (`arcade.<service>`), passed in at load or read at call time.
- **Module names:** client requires use a slash (`arcade/traffic`), server requires use a dot (`arcade.traffic`).
- **Code:**
  - game-side Lua passes `luajit -bl <file> >/dev/null` for every changed file;
  - no source comments;
  - every hook call goes through the lifecycle module's protected call (Task 7) and uses the fallback from the spec's hooks table;
  - manager resets run only manager code and registry data, never a hook.
- **Behaviour changes:** only those in the spec's "Behaviour change" section. Any other obvious bug a task touches is fixed, tested, and named in the task's report, for the release notes.
- **Tests:**
  - a step marked **pin** tests behaviour that already holds, and is expected to pass before the change. The report says so;
  - every other test step is expected to fail first;
  - never weaken a test. A test whose module moves moves with it and keeps its assertions. Only its require changes, from `copsAndRobbers/x` to `arcade/x`, or its entry point, from `env.M.ui` to `arcade.ui`.
- **Local checks before each commit:** `make test`. Tasks that touch `client/ui` also run `make vuecheck`. Tasks 24 and 26 also run `make package`.
- **Commits:** one per task, with the message given in its last step. Never rewrite pushed history.

## Interface summary

Task interfaces repeat what they consume. This table is the single list of names, so neighbouring tasks agree.

| Table on `arcade` | Functions the game calls | Added in |
|---|---|---|
| `game` | `attach(hooks)`, `detach()`, `unloaded()`, `setClock(now)` | Task 7 |
| `conditions` | today's functions; `lightningStep()` reads the setting itself from Task 21; adds `units`, `streetLights` (`beginMissionIndex`, `advance`, `strength`, `clear`) and `roof` (`new`, `step`) | Task 8 |
| `ui`, `requestReset`, `vehicleModes` | functions on `arcade` itself, for the apps and vehicle Lua | Tasks 4 and 11 |
| `world` | `createObject`, `warmObject`, `removeObject`, `setVehicle`, `clearVehicle`, `undoVehicles`, `forgetVehicles`, `writeFile`, `sweepFiles` | Task 12 |
| `traffic` | `release()`, `removeOwn()`, `stop()`, `setWeather(key)`, `weather()`, `objects()`, `step()`, `roundCar(pid)`, `roundCarOwners()`, `isTraffic(key)` | Task 14 |
| `tags` | `set(target)`, `tick()` | Task 15 |
| `locks` | `lock(on, freeCam, spectator, aiCars)`, `setResetKey()`, `setPartsMenu(allowed)`, `setLightbarKeys(locked)`, `lockEditing(mode)`, `lockSpawns(on)`, `enforceEditLock()`, `unlockAll()`, `resetIsBound()`, `patchStep() -> due` | Task 16 |
| `spectate` | `park()`, `restore() -> allBack`, `drop()`, `parked()`, `spot()`, `personalCar()`, `hitchStep(dt)`, `watchStep()`, `watched()`, `watchedName()`, `bystanderParking()` | Task 17 |
| `cars` | `placeRound(model, opt, pos, rot, initialGrid, current) -> id`, `placementStep() -> event`, `pending()`, `placing()`, `roundCar()`, `retire(id, schedule)`, `freeze(on)`, `frozen()`, `teleport(veh, pos, rot)`, `ownCarStep()`, `modesStep()`, `spawn(model, opt, lifetime) -> veh`, `delete(id)`, `queue(car, cmd)`, `enter(veh)`, `scheduleCleanup()`, `cancelCleanup()`, `cleanupPending()`, `cleanupStep(practice)`, `removeExtras(roundId)` | Tasks 18 and 19 |
| `prefs` | `declare(keys)`, `values()` | Task 21 |
| `lights` | `startRound()`, `stop()`, `headlightStep()`, `syncStep(cars)` | Task 22 |
| `apps` | `open(name)`, `close(name)`, `toggle(name)`, `isOpen(name)`, `dismissed(name)`, `placed()`, `update()`, `helpSeen()`, `setRoute(target)`, `clearRoute()` | Task 23 |

**Hooks** (`arcade.game.attach(hooks)`), named as in the spec's table:
- `active()`, `spectating()`, `onSky(payload)`, `trafficHeld()`, `onRoundCars(previousOwners)`, `requestReset(kind)`, `ui(msg, changed)`, `notify(text, tone)`, `watchable()`, `carName(id)`, `missionEnd()`, `serverLeave()` and `vehicleDestroyed(id)`;
- **transitional hooks** for the game's part of the other engine callbacks, until their service moves: `vehicleSpawned(id)`, `vehicleReplaced(id)`, `vehicleResetted(id)` and `vehicleCycled(dir, player, vehId)`. Task 10 adds them. Tasks 17 and 18 remove them, and Task 24 checks that none remain.

**Two reset levels:** each service module exports `leave()` and `reset()`, and is idle when it holds nothing at that level. `arcade/resets.lua` (Task 9) runs them in this order, then the condition steps:

`tags`, `cars`, `spectate`, `world`, `lights`, `traffic`, `locks`, `apps`

This follows today's cleanup (`hiding.unload`, then `endRound(true)`, then `apps.leave`). The round-car list is reset by `traffic`, which holds it.

**The frame after this step** (spec, "The frame"). The game's `onUpdate` keeps today's order (`main:1062-1103`), with each step split like this:

| # | Step | Game | Manager |
|---|---|---|---|
| 1 | Hitches | calls the step with `dtSim` | `spectate.hitchStep(dt)` |
| 2 | Clock, conditions, traffic weather | advances `clock`, calls `arcade.game.setClock(clock)`, then `conditions.update`, then `traffic.setWeather(conditions.weather())` while active or spectating, and posts the change notice | stores the clock |
| 3 | Placement, car cleanup | handles the placement event (`missing`: its notice; `registered`: pending AI setup, then `cnr_myVehicle`), then calls `cars.cleanupStep(drivingPractice)` | `cars.placementStep()`; `cars.cleanupStep` runs the `spectate` parking branch or the extra-car removal |
| 4 | Reset lock | `updateResetLock`, unchanged | none |
| 5 | Own car | calls the step | `cars.ownCarStep()` |
| 6 | AI tick | `ai.tick`, with commands through `cars.queue` | none |
| 7 | Traffic | calls the step | `traffic.step()`, which also sends `cnr_trafficCars` |
| 8 | Patch and light bar | `local due = locks.patchStep()`; when due, its light-bar signal through `world`/`cars.queue`, then `ai.lightsOn` and `ai.holdInputs` | `locks.patchStep()` |
| 9 | Headlights, light sync | calls both, passing its AI objects to the sync | `lights.headlightStep()`, `lights.syncStep(cars)` |
| 10 | Watched car | calls the step | `spectate.watchStep()` |
| 11 | Lightning | calls `conditions.lightningStep()` while active or spectating | reads the lightning setting from `prefs` |
| 12 | Ground sight | `groundSight.update`, unchanged | none |
| 13 | Hiding | builds the target as today, calls `tags.set(target)` and `tags.tick()` | writes tags and wraps the minimap |
| 14 | Helicopter | unchanged; objects through `world` | registry calls |
| 15 | Build, modes | `updateBuild`, then calls the step | `cars.modesStep()` |
| 16 | Edit lock | calls `locks.enforceEditLock()` while active or spectating | the wraps |
| 17 | HUD | `hudfeed.update`, which calls `arcade.apps.update()` | placement checks |

## Review Focus

1. **A game cleanup that throws at mission end** on one map, then the first frames on the next map. There must be no effect, no HUD publish, and no round state coming back. Pinned in Task 9 by `a throwing mission-end cleanup brings no round back on the next map`.
2. **A reload with apps placed and a layout removal failing.** The failed removal stays pending and is retried on the next reset, and a layout the player edited since counts as done. Pinned in Task 23 by `a failed layout removal is retried at the next reset` and `an edited layout counts as removed`.
3. **A car id reused by the engine after a car is destroyed.** No light-bar undo, recovery unpatch or AI command reaches the new car. Pinned in Task 12 by `a vehicle undo never reaches a replacement car`, in Task 16 by `unpatch skips a replaced car`, and in Task 9 by `endRound detaches the AI records first`.
4. **A settings write before the game declares its keys**, or while no game is attached. The game's values survive. Pinned in Task 21 by `a global-only write before declare keeps the game's values`.
5. **Re-attaching a game after a long session.** Placement, the tags tick and the light sync run on the first frames, because the clock and every clock-relative timer reset at attach. Pinned in Task 25 by `re-attach after a long session runs every timer on its first frames`.

---

## Part A: before anything moves

### Task 1: The gap suite `cnr_110_gaps`

**Files:**
- Create: `probes/playtest/suites/cnr_110_gaps.lua`
- Modify: `tests/playtest_suites_test.lua` (add the suite to the loaded list, plus its own checks), `probes/playtest/README.md` (one paragraph on running it on both clients)

**Interfaces:**
- **Consumes:**
  - the runner helpers `action`, `wait` and `ask`;
  - step fields `enter`, `poll`, `onTimeout` and `timeout`;
  - `ctx.check`, `ctx.pass`, `ctx.note`, `ctx.skip`, `ctx.fail`, `ctx.send` and `ctx.state`, as `cnr_step3.lua` uses them;
  - today's game: `copsAndRobbers.ui`, `require("copsAndRobbers/traffic")`, `copsAndRobbers/inputs` and `copsAndRobbers/spectator` (the suite runs on develop at 2.18.0).
- **Produces:** PASS, FAIL, SKIP and NOTE lines per check, each naming its precondition and its observation. "inconclusive" NOTE lines give the reason.

The suite runs on both clients. On the second client the maintainer starts it with the console line `CNR_110_CLIENT = "second"; extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_110_gaps")`. Every step reads `rawget(_G, "CNR_110_CLIENT")` and skips itself on the other client. The maintainer's client is the runner, and the second client is the cop who rejoins (spec, "In-game checks").

- [ ] **Step 1: Write the suite test cases in `tests/playtest_suites_test.lua`.**
  - The suite loads with no global access, has unique step names and positive timeouts, and has `steps.cleanup`. Add it to the existing loop at line 42.
  - **`gaps: second-client steps skip on the first client`** and the reverse, driven by setting `CNR_110_CLIENT` in the fake environment.
  - **`gaps: an unmet precondition is a NOTE, not a pass`:** check 1's observation step, run with the fake light-bar signal never raised by the player, records a NOTE containing "inconclusive" and no `ctx.check` result.
  - **`gaps: 3b records each removeTraffic target and whether it is own`:** a fake `gameplay_traffic.removeTraffic` and `MPVehicleGE.isOwn`. After the step's `enter`, a call with an other-player id is recorded as `own=false`. Cleanup restores the original function.
  - **`gaps: cleanup restores every wrapped function and setting`:** run `steps.cleanup(ctx)` after a partial run, and check that `gameplay_traffic.removeTraffic` and any changed setting are back.
- [ ] **Step 2:** Run `lua tests/playtest_suites_test.lua`. Expect FAIL, because the suite file is missing.
- [ ] **Step 3: Write `cnr_110_gaps.lua`**, one step group per spec check, each with the spec's precondition and observation:
  1. **Light bar (first client).** Practice as runner. Wait for the placed round car (`main:140` replaces the start car), then ask the human to turn the light bar on with their own key. The precondition is that the signal on that car reads above 0 within 5 s of the ask. Read it with `electrics.values.lightbar` through a vehicle Lua query that calls back into the GE console. Observe the signal on the same car id at round end and 2 s later. An unmet precondition is a NOTE "inconclusive: light-bar keys locked for the runner (main:325) and forced off (main:879-880)".
  2. **Seat (second client).** The route from the spec: a normal round, the second client disconnects after vehicle selection and rejoins as a late joiner. Check `MPVehicleGE.getOwnMap()` is empty (precondition: no own car to park). Ask the human to cycle to the runner's car. Observe at round end the seated id, whether it's own, and `commands.isFreeCamera()`.
  3. **`isTraffic`:**
     - **3a (first client):** practice with traffic, in a lobby traffic car the player switched into. Ask the human to turn on `trafficEnableSwitching` and switch into a traffic car. The precondition is that the seated car is in `gameplay_traffic.getTrafficData()` before the round. Observe that the round car's id survives traffic start and stop.
     - **3b (second client):** the same route, non-evolving. During prep the late joiner cycles into the runner's car, then the runner presses New car (asked on the first client). Wrap `gameplay_traffic.removeTraffic`, and record each target id with `MPVehicleGE.isOwn(id)`. Observe whether a non-own target was passed, and whether that car still exists 2 s later.
  4. **Recovery patch (first client).** A round as cop. The precondition is that the patched own car survives a seat change made with the player's own input, checked by the same car id existing after the human switches cars. Observe `cnrOrig ~= nil` and the light-bar signal on that car after round end, through vehicle Lua queries. If the locks make the switch impossible (the id never changes), NOTE "inconclusive".

  Each observation that can't confirm it reads the same car id, or the state it set, is a NOTE "inconclusive". `steps.cleanup` restores every wrapped function, stops any round, and turns `trafficEnableSwitching` back to its saved value.
- [ ] **Step 4:** Run `lua tests/playtest_suites_test.lua`, then `make test`. Expect PASS.
- [ ] **Step 5: Commit** `Playtest: cnr_110_gaps suite for the four cleanup gaps`.

### Task 2: Run the gap suite and record the results (controller with the maintainer)

No repo commit. The controller runs this with the maintainer. Agents keep the CPU free while the maintainer plays.

**Interfaces:**
- **Produces:** one result comment on #110, recorded with `scripts/board decide 110 --file F` from the maintainer's checkout of `develop`. It gives each gap's verdict: confirmed, not confirmed, or inconclusive. For each gap it quotes the suite's precondition and observation lines. **Gap 4's verdict** sets `GAP4_CONFIRMED` for Tasks 3, 16 and 20.

- [ ] **Step 1:** Stage `develop` on the local test server as `AGENTS.md` says ("`develop` itself"), and give the maintainer the install line from `probes/playtest/README.md` and the two console lines (first and second client).
- [ ] **Step 2:** Read `settings/arcade-playtest/cnr_110_gaps.txt` from both clients' user folders.
- [ ] **Step 3: Record the verdicts on #110.**
  - **Not confirmed:** recorded with the observation that rules it out.
  - **Inconclusive:** `scripts/board new` files an issue with the unmet precondition and the code reading, linked from #110 and added to #110's Links.
  - **A confirmed gap whose fix needs a maintainer decision:** filed the same way, and asked with AskUserQuestion before Task 3.

### Task 3: Confirmed gap fixes on today's code

Do only the subtasks for gaps Task 2 confirmed, each test-first. A subtask for a gap that wasn't confirmed is ticked with "not confirmed, see #110" and does nothing. #73's trace files don't record vehicle commands, so they stay byte-identical.

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers.lua`, `copsAndRobbers/traffic.lua`, `copsAndRobbers/inputs.lua` (only the confirmed ones)
- Test: `tests/test_client.lua`, `tests/test_traffic.lua`
- Modify: `docs/superpowers/specs/2026-11-28-client-split-3b-design.md` ("Behaviour change": one line per fix, naming the gap)

**Interfaces:**
- **Produces:** the fixed behaviour, which Task 6's traces then record.

- [ ] **3.1 Gap 1 (runner's light bar).** Test `round end switches off a runner's light bar`: after a runner round, the own car's commands contain `electrics.set_lightbar_signal(0)` after `cnr_roundEnd`. Fix: `endRound` sends `LIGHTS_OFF` for an active runner as well as a cop (`main:684`).
- [ ] **3.2 Gap 2 (seat after cycling).** Test `round end leaves a watched car for the free camera`: a spectator with no parked car cycles into another player's car. After `cnr_roundEnd`, `commands.setFreeCamera` was called once. Fix: in `endRound`, when the player was spectating and `spectator.restore()` re-seated nobody, call `commands.setFreeCamera()` if the seated car isn't own. If the maintainer asked for a different fix in Task 2, follow that instead.
- [ ] **3.3 Gap 3 (`isTraffic` on another player's car).** Test `traffic cleanup never writes isTraffic on another player's car`: seat the player in a car with `MPVehicleGE.isOwn` false, call `traffic.removeOwn()`. Neither `removeTraffic` nor `setDynDataFieldbyName` reached that car. Test (pin) `traffic cleanup still protects the own car`. Fix: `deleteTraffic` (`traffic.lua:101-104`) acts on the seated car only when `MPVehicleGE.isOwn(id)`.
- [ ] **3.4 Gap 4 (recovery patch on other cars).** Test `unlock removes the recovery patch from every patched car`: two own cars, the first patched, then the player changes seat and the second is patched. After `inputs.unlockAll()` both got `VEHICLE_UNPATCH`. Test `unpatch skips a replaced car`: a recorded id whose object is gone, or was destroyed and reused (`onVehicleDestroyed` fired), gets nothing. Fix: `inputs` records each car id it patched (the patch step moves from `main:878` into `inputs.patch(veh)`). `hookResetButtons(false)` unpatches every recorded car that still exists, and `M.forget(id)` drops an id, called from `onVehicleDestroyed` and `onBeforeVehicleReplaced`. Also switch off the light bar on those cars at round end for a cop.
- [ ] **Step 5:** Run `make test` and `git diff --exit-code HEAD -- tests/traces tests/client_traces`. Expect PASS and no diff.
- [ ] **Step 6: Commit** `Client: fix confirmed cleanup gaps <list>`, or skip the commit if no gap was confirmed.

### Task 4: Vehicle-Lua forwarders

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers/inputs.lua:41,43`, `copsAndRobbers/modes.lua:8`
- Test: `tests/test_arcade_client.lua`, `tests/test_client.lua:1470-1472`

**Interfaces:**
- **Produces:**
  - `arcade.requestReset(kind)`. Until Task 7 it forwards to `copsAndRobbers.requestReset(kind)` when `extensions.isExtensionLoaded("copsAndRobbers")`, and does nothing otherwise;
  - `arcade.vehicleModes(data)`, forwarding to `copsAndRobbers.vehicleModes(data)` the same way;
  - the command strings become `if arcade then arcade.requestReset("place") end`, `if arcade then arcade.requestReset("road") end` and `if arcade then arcade.vehicleModes(...) end`.

  The game name appears only as the manager's `GAME_EXTENSION` constant argument, which `tests/condition_names_test.sh` allows.

- [ ] **Step 1: Write the tests.**
  - **`vehicle Lua calls reach the game through arcade`:** `arcade.requestReset("place")` with an active round and reset allowed teleports the own car, as `copsAndRobbers.requestReset` does.
  - **`forwarders do nothing with no game loaded`:** after `extensions.unload("copsAndRobbers")`, `arcade.requestReset("road")` and `arcade.vehicleModes({})` raise no error and make no engine call.
  - Change `tests/test_client.lua:1470-1472` to look for `arcade.vehicleModes`.
  - **`the recovery patch calls arcade`:** `inputs.VEHICLE_PATCH` contains `arcade.requestReset(\"place\")` and `arcade.requestReset(\"road\")`, and doesn't contain `copsAndRobbers`.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_arcade_client.lua tests/test_client.lua`. Expect FAIL.
- [ ] **Step 3:** Add the two forwarders to `arcade.lua` and switch the three command strings.
- [ ] **Step 4:** Run `make test`. Expect PASS, with traces unchanged (`git diff --exit-code HEAD -- tests/traces tests/client_traces`).
- [ ] **Step 5: Commit** `Client: vehicle Lua calls arcade.requestReset and arcade.vehicleModes`.

### Task 5: Trace harness — effect sets, new effects and fakes

**Files:**
- Modify: `tests/client_trace.lua`, `tests/client_stubs.lua`, `tests/env_stubs.lua`
- Test: `tests/test_client_traces.lua` (harness cases only; scenarios are Task 6)

**Interfaces:**
- **Consumes:** `clientTraceRun(scenario)`, `clientTraceCheck(name, scenario)` and `bootClient(opts)`, as they are.
- **Produces:**
  - `scenario.effects`, either `"conditions"` (the default, today's set, used by #73's eight files) or `"full"`.
  - The full set records, one line per call in today's format (`name arg arg`, values through `formatValue`):
    - `veh:queueLuaCommand <car> <cmd>`, where `<car>` is a stable label (`car#<n>` in order of first appearance, or `missing` for a nil object);
    - `core_vehicles.spawnNewVehicle`, `core_vehicles.replaceVehicle`, `spawn.safeTeleport`, `veh:setClusterPosRelRot`, `veh:delete`;
    - `be:enterVehicle`, `commands.setFreeCamera`, `commands.setGameCamera`;
    - `core_input_actionFilter.setGroup`, `core_input_actionFilter.addAction`;
    - `replace <global path>` and `restore <global path>` for writes to `resetGameplay`, `spawn.teleportToLastRoad`, `freeroam_bigMapMode.teleportToPoi`, `ui_apps_minimap_vehicles.drawOtherVehicles`, `activeVehiclesIterator`, and each wrapped `core_vehicle_partmgmt`, `core_vehicle_colors` and `core_vehicles` function. A write is a `replace` when the new value isn't the value stored at boot, otherwise a `restore`. Detect writes with a proxy `__newindex` on those tables, set up in `attach`;
    - `hideNametag <key> <value>` on `MPVehicleGE.getVehicles()` entries, through a proxy;
    - `gameplay_traffic.<fn>` for `spawnTraffic`, `deleteVehicles`, `removeTraffic` and `setTrafficVars`, and `veh:setDynDataFieldbyName`;
    - `ui_appLayouts.<fn>` for `saveLayout`, `setCurrentLayout` and `resetLayout`, and `extensions.hook`;
    - `jsonWriteFile`, `writeFile`, `FS:removeFile` and `FS:directoryCreate`;
    - `core_groundMarkers.setPath`.
  - `env.cars(n)`, a test helper to make `n` own fake cars, and fakes for `MPVehicleGE.getOwnMap`, `MPVehicleGE.getPlayers`, `commands.isFreeCamera`, `core_vehicles.attachedCouplers` and `vehsCouplerCache`, `gameplay_parking`, and `ui_apps_minimap_vehicles`, each a no-op or an empty table by default.

- [ ] **Step 1: Write harness tests in `tests/test_client_traces.lua`.**
  - **`full effects record a vehicle command with a stable car label`:** a scenario that queues two commands on one car gives `veh:queueLuaCommand "car#1" ...` twice.
  - **`conditions effects ignore vehicle commands` (pin of today's set):** the same scenario with the default set records neither line.
  - **`a replaced global and its restore are recorded`:** writing `resetGameplay` then the original back gives `replace "resetGameplay"` then `restore "resetGameplay"`.
  - **`#73's files are unchanged` (pin):** all eight existing checks pass.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_client_traces.lua`. Expect the new cases to FAIL and the pins to PASS.
- [ ] **Step 3:** Implement `scenario.effects`, the full set's wrappers and proxies, and the new fakes. A fake that changes a current default return breaks an existing test: keep defaults as today.
- [ ] **Step 4:** Run `make test`. Expect PASS, and `git diff --exit-code HEAD -- tests/client_traces` to show no diff.
- [ ] **Step 5: Commit** `Tests: client trace effect sets and recorded engine effects for step 3b`.

### Task 6: Record the new client traces

**Files:**
- Modify: `tests/test_client_traces.lua` (eleven scenarios with `effects = "full"`)
- Create: `tests/client_traces/3b_*.txt` (recorded once)

**Interfaces:**
- **Consumes:** Task 5's harness. The code under test is today's code plus Tasks 3 and 4.
- **Produces:** eleven golden files that every later task keeps byte-identical:
  - `3b_cop_traffic`, `3b_runner_evolving`, `3b_spectator`, `3b_bystander`, `3b_tags`, `3b_helicopter`;
  - `3b_apps`, `3b_settings`, `3b_unload`, `3b_no_car`, `3b_explosion`.

- [ ] **Step 1: Write the eleven scenarios,** one per spec item under "Client traces", "New scenarios". Each drives the game only through server events (`env.fire`), `env.tick`, the UI entry point and engine callbacks, never internal functions, so later tasks can't change what a scenario does. Scenario 9 (`3b_unload`) unloads `arcade` mid-round with everything from scenarios 1, 5 and 6 live and the game's cleanup succeeding, then calls `env.endMission()`. The UI entry point is `env.M.ui` at this point. Task 11 switches the drivers to `arcade.ui` without changing a line of output.
- [ ] **Step 2: Check the order doesn't vary between runs.** Run `for i in 1 2 3 4 5; do RECORD_CLIENT_TRACES=1 lua tests/run.lua tests/test_client_traces.lua && sha256sum tests/client_traces/3b_*.txt; done`. Every run must give the same hashes. If one differs, find the `pairs` iteration behind it and make it deterministic in the test fakes, as #73 did for ground models. Fix the fakes, never the game code, unless the order also varies in game, which would be a bug to name in the report.
- [ ] **Step 3: Record once:** `RECORD_CLIENT_TRACES=1 lua tests/run.lua tests/test_client_traces.lua`. Then check that `git diff --stat tests/client_traces` lists only new `3b_*` files.
- [ ] **Step 4: Read each new file** and confirm it shows the scenario's key effects: freeze commands, the traffic spawn, the action groups, `hideNametag` writes, the three helicopter objects and the model copy, the layout saves, the settings file write, and the explosion command. Add one `effect(lines, ...)` assertion per key effect, as #73's scenarios do.
- [ ] **Step 5:** Run `make test`. Expect PASS.
- [ ] **Step 6: Commit** `Tests: record step 3b client traces`.

## Part B: the contract

### Task 7: Lifecycle service, hooks and the clock

**Files:**
- Create: `client/lua/ge/extensions/arcade/game.lua`, `client/lua/ge/extensions/arcade/clock.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`, `client/lua/ge/extensions/copsAndRobbers.lua:1062-1064,1173-1187,1358-1371`
- Test: `tests/test_arcade_client.lua`, `tests/test_reload.lua`

**Interfaces:**
- **Produces, in `arcade/clock.lua`:** `set(now)`, `now() -> number` (0 before any set) and `reset()`.
- **Produces, in `arcade/game.lua`:**
  - `attach(hooks)`: runs `resets.reset()` (Task 9; until then `conditions.reset()`), then `clock.reset()`, then stores the hooks;
  - `detach()`: drops the hooks;
  - `unloaded()`: runs the `reset()` level (Task 9), then drops the hooks;
  - `setClock(now)`;
  - `attached() -> boolean`;
  - `call(name, fallback, ...) -> result`: returns `fallback` when no hooks are attached or the hook is missing. When the hook throws, it logs `log("E", "arcade", name .. " hook failed: " .. err)` and returns `fallback`. Otherwise it returns the hook's first result.
- **Produces on `arcade`:** `M.game = { attach, detach, unloaded, setClock }`.
- `conditions.setGameHooks` and `conditions.clearGameHooks` are removed, and their tests move to `arcade.game`.
- **`cnr_sky`:** ignored unless `call("active", false) or call("spectating", false)` is true. After `conditions.apply`, the manager runs the game's `onSky(payload)` through `call`. Task 14 adds the traffic weather before it.
- **The game:**
  - attaches `{ active = function() return active end, spectating = function() return spectating end, onSky = onSky }` where it calls `setGameHooks` today (`main:1187`);
  - calls `arcade.game.setClock(clock)` right after `clock = clock + (dtReal or 0)` (`main:1064`);
  - ends its `onExtensionUnloaded` with `pcall(arcade.game.unloaded)`;
  - its own `onSky` keeps `traffic.setWeather` first until Task 14.
- **Stale reload:** `arcade.onExtensionLoaded` checks `extensions.isExtensionLoaded(GAME_EXTENSION)` first. If true, it runs the same steps as its own game unload (`setExtensionUnloadMode` auto, `pcall(extensions.unload)`, clear modules), then loads the game fresh.

- [ ] **Step 1: Write the tests.**
  - **`a missing hook gives its fallback`** and **`a throwing hook gives its fallback and logs with the arcade tag`**, for `call`.
  - **`cnr_sky is ignored without hooks`**, **`cnr_sky is ignored when active and spectating are false`**, **`cnr_sky applies when spectating`**, and **`a throwing onSky still leaves the sky applied`**.
  - **`attach resets conditions before storing hooks` (PR #111 deferred):** attach while a sky is applied restores it first.
  - **`attach resets the clock`:** `setClock(500)`, attach, then `clock.now() == 0`.
  - **`the game's own unload calls unloaded`:** `extensions.unload("copsAndRobbers")` from outside leaves `arcade.game` detached.
  - **`a stale game is unloaded before a fresh load` (PR #111 deferred, `tests/test_reload.lua`):** make the fake engine keep `copsAndRobbers` registered after `arcade` unloads, then load `arcade` again. The game's unload hook ran once, the loaded instance is a new table, and each event has exactly one handler.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_arcade_client.lua tests/test_reload.lua`. Expect FAIL.
- [ ] **Step 3:** Implement `arcade/clock.lua`, `arcade/game.lua`, the `arcade.lua` changes and the game's attach, clock and unload calls.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: lifecycle service arcade.game with protected hooks and the game's clock`.

### Task 8: Services only (decision 5)

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers/sightConditions.lua`, `hudfeed.lua`, `hud.lua`, `groundSight.lua`, `shelter.lua`
- Test: `tests/condition_names_test.sh` (the require rule, both directions), `tests/test_sight_conditions.lua`, `tests/test_hud.lua`, `tests/test_shelter.lua`

**Interfaces:**
- **Produces on `arcade.conditions`:**
  - `units = { unit, read, temperatureUnit, temperature, distance }`;
  - `streetLights = { beginMissionIndex, advance, strength, clear }`;
  - `roof = { new, step }`;
  - `forecast` and `WEATHER` are already there.
- **The game:**
  - `sightConditions` reads `arcade.conditions.weatherBlend` and `WEATHER`;
  - `hudfeed` reads `forecast` and `units.read`;
  - `hud` reads `units.distance`;
  - `groundSight` reads `streetLights`;
  - `shelter` reads `roof`.

  Each module reads `arcade.conditions` at call time, or gets it once from `copsAndRobbers.lua` at load. The builder chooses which. A module required at load time must not read `arcade` while it loads.
- **The check:** `tests/condition_names_test.sh` gains a game-side rule. No file under `client/lua/ge/extensions/copsAndRobbers/`, and not `copsAndRobbers.lua`, matches `require_forbidden + "arcade/"`, in the six require forms the self-tests cover.

- [ ] **Step 1:** Add the game-side check and its self-tests (one accepted `arcade.conditions.units` read, six rejected require forms). Run `bash tests/condition_names_test.sh`. Expect FAIL on the seven sites.
- [ ] **Step 2:** Publish the read functions and switch the five modules.
- [ ] **Step 3:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 4: Commit** `Client: game modules reach conditions only through arcade.conditions`.

### Task 9: Cleanup ownership and the two reset levels

**Files:**
- Create: `client/lua/ge/extensions/arcade/resets.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`, `arcade/game.lua`, `client/lua/ge/extensions/copsAndRobbers.lua:660-706,1153-1163,1372-1376`, `copsAndRobbers/ai.lua`
- Test: `tests/test_arcade_client.lua`, `tests/test_client.lua`, `tests/test_reload.lua`

**Interfaces:**
- **Produces, in `arcade/resets.lua`:**
  - `add(name, service)`, where `service` has `leave()` and `reset()`;
  - `leave()` and `reset()`, each running every service in the order from "Two reset levels" under its own `pcall`, logging failures with the `arcade` tag.

  The list is empty in this task. Each service task adds its entry.
- **The manager owns the reset points** (spec, "Where the resets run"):
  - **`onClientEndMission`:** `call("missionEnd")`, then `conditions.drop` and `streetLights.clear`, then `resets.leave()`. No condition reset, as #73.
  - **`onBeamMPServerLeave`:** `call("serverLeave")`, then `resets.leave()`, then `conditions.reset()`.
  - **Unloading the game:** after `pcall(extensions.unload)`, run `resets.reset()` and then the condition reset. Hooks are dropped.
  - **`game.unloaded()`:** `resets.reset()`, then `conditions.reset()`, then the hooks are dropped. No hook runs inside.
  - **`game.attach`:** `resets.reset()` before the clock reset.
- **The game:**
  - stops exporting `onClientEndMission` and `onBeamMPServerLeave`;
  - attaches `missionEnd` (`pcall(conditions.drop)`, then `pcall(leaveServer)`) and `serverLeave` (`pcall(leaveServer)`);
  - `leaveServer` runs each of its steps (`main:1154-1162`) under its own `pcall`, in today's order.
- **`endRound(leaving)`** starts with plain assignments only, with no call that can throw:
  - capture `wasActive = active` and `wasRole = role`;
  - detach the AI records: `local aiCars = ai.detach()`, which returns the car list and sets the module's list to `{}` and `aiOnly` to false in plain assignments;
  - clear `active`, `spectating`, `role`, `runnerOut`, `statusActive`, `pendingAISetup`, `parkingBystander`, `nextCarCleanup`, the build tracking, `resetLockUntil`, `resetAllowed`, `serverResetAllowed`, `pendingPlacement` and `personalCarId`.

  Then today's steps, in today's order, using the captured values. `ai.remove()` becomes `ai.removeCars(aiCars)`, with the same commands and deletions in the same order. The light-bar line looks up `ownVehicle()` at its own point (`main:683`) and uses `wasActive` and `wasRole`.

- [ ] **Step 1: Write the tests.**
  - **`mission end calls the game's missionEnd, then the drop, then leave`:** order checked with a spy service added through `resets.add`.
  - **`the manager's mission end leaves lightning alone` (PR #111 deferred):** with a storm running, `env.endMission()` makes no lightning delete before the mission teardown.
  - **`server leave runs the condition reset after leave`:** with the game's `serverLeave` hook throwing before `endRound`, the sky is restored and rain removed.
  - **`a game that unloads itself runs the reset level once and calls no hook`.**
  - **`endRound clears its round flags before any call`:** make `groundSight.configure` throw inside `endRound`. Afterwards the hook `active()` returns false and `spectating()` returns false.
  - **`endRound detaches the AI records first`:** make the first deletion throw. `ai.objects()` is then empty, and a later `ai.tick` sends nothing to a car that reuses the id.
  - **`leaveServer disconnects the HUD even when endRound throws`:** `hudfeed.connect(false)` and `hudfeed.leave()` still ran.
  - **`a throwing mission-end cleanup brings no round back on the next map`:** a cop round with traffic, tags and the helicopter. `endRound` throws midway, then `env.endMission()`, then 10 s of `env.tick`. No `cnr_change`, no `hideNametag` write, no helicopter object, and no `CnRHud` payload with `active = true`.
  - **The trace gate:** the `mission_end`, `server_leave` and `unload` traces stay byte-identical.
- [ ] **Step 2:** Run the new tests. Expect FAIL.
- [ ] **Step 3:** Implement `resets.lua`, the manager's reset points, the game's `missionEnd` and `serverLeave` hooks, `leaveServer`'s protected steps, `ai.detach` and `ai.removeCars`, and the new start of `endRound`.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: manager owns mission end and server leave; endRound clears its flags first`.

### Task 10: Engine vehicle callbacks dispatched by the manager

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers.lua:1384-1392`
- Test: `tests/test_arcade_client.lua`, `tests/test_client.lua`

**Interfaces:**
- **Produces in `arcade.lua`:** `onVehicleSpawned`, `onBeforeVehicleReplaced`, `onVehicleDestroyed`, `onVehicleResetted` and `onVehicleCycleSwitchPerformedByUser`. Each calls the game's part through `call`, in today's order, using these hooks:
  - **spawned:** `vehicleSpawned(id)` (today: `spectator.vehicleSpawned`);
  - **replaced:** `vehicleReplaced(id)` (`spectator.forgetVehicle`);
  - **destroyed:** `vehicleDestroyed(id)` (today's three lines, `main:1387-1389`, as one game function);
  - **resetted:** `vehicleResetted(id)` (`onVehicleResetted`);
  - **cycle:** `vehicleCycled(dir, player, vehId)`.

  Tasks 17 and 18 move the parts in, and remove the transitional hooks.
- **The game:** stops exporting the five callbacks and attaches the hooks.

- [ ] **Step 1: Write the tests.**
  - **`each engine vehicle callback reaches the game once through arcade`.**
  - **`without hooks the callbacks change nothing`.**
  - **`the game no longer exports engine vehicle callbacks`:** `copsAndRobbers.onVehicleDestroyed == nil`, and the same for the other four, `onClientEndMission` and `onBeamMPServerLeave`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement the dispatch and the game's hooks.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: manager dispatches the engine vehicle callbacks`.

### Task 11: The UI bridge `arcade.ui`

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers.lua:1306-1337`, `client/ui/modules/copsAndRobbers/hud.js:13`, `client/ui/modules/apps/CopsAndRobbersPanel/app.vue:161`, `probes/playtest/suites/cnr_step3.lua:6,10`, `tests/playtest_suites_test.lua:66`
- Test: `tests/test_client.lua` (the 59 `M.ui(` calls become `arcade.ui(`), `tests/test_client_traces.lua` (drivers), `tests/test_arcade_client.lua`

**Interfaces:**
- **Produces:** `arcade.ui(msg)`:
  - does nothing unless a game is attached and `msg` is a table;
  - runs the manager's part, which is empty in this task (Task 21 adds `setting`, Task 23 adds `toggleApp` and `help`);
  - then `call("ui", nil, msg, changed)`, with `changed = false` until Task 21.
- **The game's `ui(msg, changed)` hook:** today's `M.ui` body. `M.ui` is no longer exported.
- **The apps:**
  - `hud.js` sends `if arcade then arcade.ui(...) end`;
  - `app.vue:161` sends `if arcade then arcade.ui(...) end`;
  - `cnr_step3.lua` calls `arcade.ui`;
  - the suite test's fake environment gets `arcade = { ui = ... }`.

- [ ] **Step 1: Write the tests.**
  - **`arcade.ui with no game attached does nothing`:** no file write, no layout call, no trigger.
  - **`arcade.ui reaches the game's ui hook with today's effects`:** a pin, through the existing `M.ui` tests switched to `arcade.ui`.
  - **`the apps call arcade.ui`:** a grep test over `client/ui` that finds no `copsAndRobbers.ui`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement the bridge, and switch the two app call sites, the suite and the trace drivers.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: apps and suites call arcade.ui, which ends in the game's ui hook`.

## Part C: the services

Each service task does the following:
- moves the module with `git mv` into `client/lua/ge/extensions/arcade/`, so its history follows;
- moves its unit tests and changes only their requires;
- adds its names to `tests/condition_names_test.sh`;
- registers its `leave()` and `reset()` with `resets.add` in the fixed order;
- publishes its table on `arcade`;
- switches every game call site to `arcade.<service>`.

Every service test file covers these, in addition to the task's own tests:
- **`<service> leave undoes what it holds`** and **`<service> reset also clears its timestamps`**, using the spec's reset table row for that service;
- **`<service> leave and reset are idle when nothing is held`:** no engine call, checked with the full trace effect set;
- the trace gate after the change.

### Task 12: The world-change registry `arcade.world`

**Files:**
- Create: `client/lua/ge/extensions/arcade/world.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`
- Test: create `tests/test_world.lua`

**Interfaces:**
- **Produces:**
  - **`createObject(class, name, setup, opts) -> obj | nil, err`:** `opts` keeps each module's exact sequence:
    - `upcast = true` calls `Sim.upcast(obj)` straight after creation, when `Sim.upcast` exists;
    - `after(obj)` runs after the `MissionGroup` add (the emitter's `setPosition`/`play`, the van's `setScale`);
    - `checkMessage` is the error text when the registration check fails.

    The sequence is `createObject(class)`, then `pcall(setup, obj)`, where the game's `setup` sets fields, `canSave` and `registerObject(name)` in its own order. Then the check `scenetree.findObject(name)`, then `scenetree.MissionGroup:addObject(obj)`, then the entry is recorded under the object's id. A throw or a failed check deletes the object under `pcall`, and the entry stays pending while the delete throws or the object is still found.
  - **`warmObject(class, name, setup)`:** create, `pcall(setup)`, then `pcall(delete)`. No add, no check. A failed delete leaves a pending entry.
  - **`removeObject(handleOrName) -> gone`:** deletes the recorded object, or an unlisted object found by that name. It drops the entry only when the object is gone, and it's safe when already gone.
  - **`setVehicle(car, key, command, undo)`, `clearVehicle(car, key, final)`, `undoVehicles(key)` and `forgetVehicles(key)`:** as the spec says. Entries are keyed by car id and key.
  - **`vehicleGone(id)`:** drops that car's vehicle entries. The manager's destroyed and replaced callbacks call it last.
  - **`writeFile(path, text, opts) -> ok`** (`opts.keep`, `opts.dir`, `opts.pattern`, `opts.mkdir`) and **`sweepFiles(dir, pattern, keep)`:** both record the folder and pattern, and the kept names.
  - **`leave()` and `reset()`:** both run the spec's registry cleanup. File entries survive, and `reset()` adds nothing more.

- [ ] **Step 1: Write the tests in `tests/test_world.lua`.**
  - **`create records and returns the object`.**
  - **`a create that throws in setup leaves no object`.**
  - **`a create whose registration check fails leaves no object`.**
  - **`an object that survives its delete stays pending and is retried at reset`.**
  - **`the warm-up keeps its sequence`:** create, the setup's fields, then delete, with no `MissionGroup` add.
  - **`removeObject by name removes an unlisted leftover`.**
  - **`a lookup that throws counts as alive`.**
  - **`a vehicle undo never reaches a replacement car`.**
  - **`clearVehicle sends final without an entry`.**
  - **`undoVehicles makes no engine call without entries`.**
  - **`a kept cache file survives reset and a stray variant does not`.**
  - **`reset with empty lists makes no engine call`.**
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_world.lua`. Expect FAIL.
- [ ] **Step 3:** Implement `arcade/world.lua`, publish `arcade.world`, register it with `resets.add("world", world)`, and call `world.vehicleGone(id)` at the end of the destroyed and replaced callbacks.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: world-change registry arcade.world`.

### Task 13: Helicopter objects and files through `world`

**Files:**
- Modify: `copsAndRobbers/heli.lua:100-104,168-190`, `heliSound.lua:42-80,144-163`, `heliVan.lua:40-50,82-103,121-159`, `copsAndRobbers.lua` (pass `arcade.world` in at load)
- Test: `tests/test_heli_client.lua`, `tests/test_heli_sound.lua`, `tests/test_heli_van.lua`

**Interfaces:**
- **Consumes:** Task 12's `world`.
- **Produces:**
  - the light, the emitter and the van are created with `world.createObject`, in each module's sequence (the emitter with `upcast = true`, then `after = setPosition, play`);
  - the warm-up copy uses `world.warmObject`;
  - every delete and leftover sweep uses `world.removeObject(name)`, and the van's fresh-load sweep also removes `cnr_heli_van_warm`;
  - the model copy uses `world.writeFile(path, text, { keep = true, mkdir = M.DIR })`, and the sweep uses `world.sweepFiles(dir, pattern, keep)` for `.dae` in `/temp/cnr` and `.cdae` in `/temp/temp/cnr`;
  - field writes and method calls on the objects stay in the modules.

- [ ] **Step 1: Write the tests.**
  - **`the rotor sound's repeated failed delete keeps its retry` (pin, `tests/test_heli_sound.lua:469`).**
  - **`a fresh load sweeps the warm-up name`:** an object named `cnr_heli_van_warm` left from before is removed on the van's first leftover sweep.
  - **`after the registry reset no helicopter object remains`:** start a helicopter round, then run `world.reset()` without the game's cleanup. No `cnr_heli_*` object remains.
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pin.
- [ ] **Step 3:** Switch the three modules.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_helicopter` byte-identical.
- [ ] **Step 5: Commit** `Client: helicopter objects and model files through arcade.world`.

### Task 14: `traffic` and the round-car list

**Files:**
- Move: `copsAndRobbers/traffic.lua` → `client/lua/ge/extensions/arcade/traffic.lua`
- Create: `client/lua/ge/extensions/arcade/carUtil.lua` (`serverVid`, `ownVehicle` and `uprightRotation`, copied from `copsAndRobbers/game.lua:9-26`)
- Modify: `arcade.lua`, `copsAndRobbers.lua:343,382,388,419-424,440,678,746,883,893,907,921,926,939,959,1038,1066,1076-1077,1107,1201-1217`
- Test: move `tests/test_traffic.lua`'s client cases, `tests/test_client.lua` traffic cases; create `tests/test_two_sided_names.lua`

**Interfaces:**
- **Produces, on `arcade.traffic`:** `release()`, `removeOwn()`, `stop()`, `setWeather(key)`, `weather()`, `objects()`, `step()`, `roundCar(pid)`, `roundCarOwners()` and `isTraffic(key)`.
  - `step()` runs today's `tick(clock.now())`, and sends `TriggerServerEvent("cnr_trafficCars", jsonEncode({ vids = vids }))` itself when it returns vids.
  - Notices go through `call("notify", nil, text, "warn")`.
- **The manager handles:**
  - **`cnr_trafficStart`:** ignored unless attached. `local held = call("trafficHeld", nil)`. When `held == nil`, the event is ignored. Otherwise `start(count, held, clock.now())`.
  - **`cnr_roundCars`:** ignored unless attached. Copy the previous owners, set the list, then `call("onRoundCars", nil, previous)`.
  - **`cnr_sky`:** `traffic.setWeather(conditions.weather())` after `conditions.apply`, before `onSky`.
- **The game:**
  - attaches `trafficHeld = function() return not runnerOut end`;
  - attaches `onRoundCars(previous)`: today's comparisons (`main:1206-1216`), reading the previous runner and own keys from `previous`;
  - attaches `notify = function(text, tone) hudfeed.event(text, clock, tone) end`;
  - stops registering the two events and stops sending `cnr_trafficCars`;
  - its `onSky` drops its `setWeather` line;
  - `traffic.label` becomes a local `trafficLabel` in `copsAndRobbers.lua`'s board code, and its tests move with it.
- **Renames:** none needed. `traffic.lua` has no game words once `label` leaves.
- **Names test:** add `cnr_trafficStart`, `cnr_roundCars` and `cnr_trafficCars`.
- **Resets:**
  - `leave()` is today's `stop()`, which deletes traffic, clears tags and empties the round-car list, plus `held = false`;
  - `reset()` adds clearing `lastHold`, `lastReport`, `lastLights`, `lastTags`, `startedAt` and `cleanupUntil` to their initial values.

- [ ] **Step 1: Write the tests.**
  - **`cnr_trafficStart is ignored without hooks`.**
  - **`a missing or throwing trafficHeld ignores the event`.**
  - **`cnr_roundCars is ignored without hooks`:** an empty list then clears no tags.
  - **`onRoundCars gets the previous owners`.**
  - **`the manager sends cnr_trafficCars at the traffic step`.**
  - **`the board shows the traffic label` (pin, moved).**
  - In `tests/test_two_sided_names.lua`, **`arcade.traffic and arcade/traffic are different modules`:** both requires run in one process, and each returns a table from its own side's folder, checked through `debug.getinfo` on one of its functions. Task 18 adds the same case for `cars`.
  - **Traffic leave and reset**, as the Part C list says.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module, add `carUtil`, the handlers and the hooks, and switch the call sites.
- [ ] **Step 4:** Run `make test`, `bash tests/condition_names_test.sh` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: traffic and the round-car list move to arcade.traffic`.

### Task 15: `tags`

**Files:**
- Move: `copsAndRobbers/hiding.lua` → `client/lua/ge/extensions/arcade/tags.lua`
- Modify: `arcade.lua`, `copsAndRobbers.lua:950-973,679-680,1368`
- Test: move `tests/test_hiding.lua` to `tests/test_tags.lua`; `tests/test_arcade_client.lua` hiding cases

**Interfaces:**
- **Produces:** `arcade.tags = { set(target), tick() }`. `tick` reads `clock.now()`. `target` is `{ keys, vids }` or nil.
- **Resets:**
  - `leave()` is today's `clear()`, and keeps the pass-through wrapper;
  - `reset()` is today's `unload()`, plus `lastTick = -math.huge`.
- **The game:** keeps `copHidingSets`, `hidingTarget`, `hidingBuiltAt` and the `runnerShown` rule. `endRound` calls `arcade.tags.set(nil)` where it calls `hiding.clear()` today, which has the same effect. The game's unload no longer calls `hiding.unload`, because the manager's `reset()` does that.
- **Names test:** add `cnr_hiding`.

- [ ] **Step 1: Write the tests.** The moved tests stay, plus **`tags reset unwraps the minimap`** and **`tags leave keeps the wrapper installed`**, as the reset table says.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_tags` and `3b_unload` byte-identical.
- [ ] **Step 5: Commit** `Client: name tags and the minimap wrapper move to arcade.tags`.

### Task 16: `locks`

**Files:**
- Move: `copsAndRobbers/inputs.lua` → `client/lua/ge/extensions/arcade/locks.lua`
- Modify: `arcade.lua` (`requestReset` now calls the hook), `copsAndRobbers.lua` (every `inputs.` site, `updateLightsAndPatch` at `main:874-885`, `checkBinding`, the `setNotify` call at `main:1183`)
- Test: `tests/test_resets.lua`, `tests/test_client.lua` input cases, create `tests/test_locks.lua`

**Interfaces:**
- **Produces:** `arcade.locks` with the functions in the interface summary.
  - `lock(on, freeCam, spectator, aiCars)` drops the `requestReset` argument. The reset hooks call `call("requestReset", nil, kind)`.
  - **`patchStep() -> due`:**
    - returns false unless `call("active", false) or call("spectating", false)`, and the 2 s interval (`VEHICLE_PATCH_INTERVAL`) has passed;
    - when due and `active()`, it sends `VEHICLE_PATCH` to the seated own car (`carUtil.ownVehicle()`), and records the id;
    - returns `due`.
  - Notices go through `call("notify", nil, text, "warn")`, with today's texts.
  - **Unlock:** with `GAP4_CONFIRMED`, unlock unpatches every recorded car that still exists. Otherwise it unpatches the seated car, as today, and forgets the rest.
  - **`leave()`:** releases the four groups, restores every wrapped function and replaced global, and unpatches every recorded car still existing. It's idle when `held()` is false.
  - **`reset()`:** adds `lastVehiclePatch = -math.huge`.
  - **`held() -> boolean`:** whether a group is locked, a function is wrapped or a car is patched.
- **`arcade.requestReset(kind)`:** `call("requestReset", nil, kind)`. Nothing happens without hooks.
- **The game:**
  - attaches `requestReset = requestReset`, with today's body;
  - its patch and light-bar step becomes `local due = arcade.locks.patchStep()`, then, when `due`, today's light-bar lines (`main:879-881`) and `ai.lightsOn`/`ai.holdInputs`.
- **Names test:** add `cnr_locked`, `cnr_resetKey`, `cnr_parts`, `cnr_lightbar`, `cnrOrig`, and the texts "Teleporting is disabled during a Cops and Robbers round", "You can't spawn a car while watching the AI" and "You can't remove a car while watching the AI".

- [ ] **Step 1: Write the tests in `tests/test_locks.lua`.**
  - **`a reset button calls the game's requestReset hook`.**
  - **`without hooks a reset button changes nothing`.**
  - **`a throwing requestReset hook refuses the reset and logs`.**
  - **`patchStep is due every two seconds while spectating but patches only while active`.**
  - **`unpatch skips a replaced car`.**
  - **`locks leave releases groups, globals and patches`.**
  - **`locks leave is idle when nothing is held`.**
  - **`resetIsBound is published` (pin).**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module and switch every call site.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_runner_evolving` byte-identical.
- [ ] **Step 5: Commit** `Client: action locks, reset hooks and the recovery patch move to arcade.locks`.

### Task 17: `spectate`

**Files:**
- Move: `copsAndRobbers/spectator.lua` → `client/lua/ge/extensions/arcade/spectate.lua`
- Modify: `arcade.lua`, `copsAndRobbers.lua:163-191,299,366-417,400-404,667-669,1049-1058,1063,1081-1084,1100,1105-1120`
- Test: create `tests/test_spectate.lua`; `tests/test_client.lua` spectator, hitch and cycling cases

**Interfaces:**
- **Produces:** `arcade.spectate` with the functions in the interface summary.
  - **`restore()`:** calls `call("notify", nil, "Your car could not be put back", "warn")` itself when a car fails. The game's `restoreParkedCars` becomes a plain `spectate.restore()` call at its two sites.
  - **`watchStep()`:** while `spectating()`, keeps the watched id, as `main:1081-1084` does.
  - **`watchedName()`:** uses `call("carName", nil, id)` in place of `ai.nameOf`.
  - **`bystanderParking() -> boolean`.**
- **The manager handles:**
  - **`cnr_parkBystanderCars`:** today's body (`main:406-417`). It's ignored unless attached, and does nothing while `call("active", nil)` or `call("spectating", nil)` is true, or either returns nil (missing or throwing). The cleanup timer stays the game's until Task 19. The manager sets and clears it through two transitional hooks, `scheduleCleanup()` and `cancelCleanup()`, which Task 19 removes.
  - **Camera cycling:** today's `onVehicleCycleSwitchPerformedByUser` (`main:1113-1120`), with `call("watchable", {})` for the ids and the manager's `watched()`. It acts only for player 0 while `spectating()`. The transitional `vehicleCycled` hook is removed.
  - **Spawned and replaced callbacks:** `spectate.vehicleSpawned` and `spectate.forgetVehicle` directly. The transitional `vehicleSpawned` and `vehicleReplaced` hooks are removed. `onVehicleDestroyed` calls `spectate.forgetVehicle(id)` first, then the game's `vehicleDestroyed`.
- **The game:**
  - attaches `watchable = roundCarIds`, which keeps its sort, and `carName = ai.nameOf`;
  - calls `spectate.hitchStep(dtSim or dtReal or 0)` at `main:1063`, and `spectate.watchStep()` at `main:1081`;
  - its car-cleanup branch reads `spectate.bystanderParking() or spectating`;
  - `parkingBystander` leaves the game.
- **Resets:**
  - `leave()` drops the parked record and the hitch restore, and clears the bystander flag;
  - `reset()` adds `hitchWait = 0` and clears the watched id.
- **Names test:** add `cnr_spectate`.

- [ ] **Step 1: Write the tests.**
  - **`cnr_parkBystanderCars is ignored while active, spectating or with a missing hook`.**
  - **`bystander parking on then off restores and warns through notify`.**
  - **`cycling uses watchable and leaves the free camera on an empty list`.**
  - **`cycling ignores other local players`.**
  - **`spectate leave drops parked cars without restoring them`.**
  - **The destroyed order:** spectate forgets, then the game hook runs.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module, add the handler, cycling and hooks, and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_spectator` and `3b_bystander` byte-identical.
- [ ] **Step 5: Commit** `Client: parked cars, hitches and camera cycling move to arcade.spectate`.

### Task 18: `cars` — the car tools

**Files:**
- Create: `client/lua/ge/extensions/arcade/cars.lua`
- Move: `copsAndRobbers/modes.lua` → `client/lua/ge/extensions/arcade/carModes.lua`
- Modify: `arcade.lua` (`vehicleModes` now calls `cars`, and `onVehicleResetted` calls `cars.nativeReset`), `copsAndRobbers.lua:98-107,118-155,816-845,853-872,1122-1127,1176-1177,1273-1278`
- Test: create `tests/test_cars.lua`; `tests/test_client.lua` placement, freeze, pose, reset and mode cases; `tests/test_two_sided_names.lua` (add the `cars` case)

**Interfaces:**
- **Produces, on `arcade.cars`:**
  - **`placeRound(model, opt, pos, rot, initialGrid, current) -> id | nil`:** today's `placeVehicle` from `local veh` on (`main:136-154`), without `groundSight`, `retireRoundCar` or the HUD text:
    - it replaces `current`, or spawns when `current` is nil;
    - it teleports at once when `initialGrid`;
    - it records the round car with lifetime `"round"` and the pending placement `{ at = now + 0.5, pos, rot, id, model }`;
    - it clears the retired record;
    - it returns nil on failure, and the game then runs its own failure path.
  - **`placementStep() -> nil | { kind = "missing", id } | { kind = "registered", id, vid }`:** today's `updatePendingPlacement` (`main:816-845`):
    - on first due, it teleports, restores modes (`carModes.restoreCommand(carModes.forModel(state, model))`) and sets the modes hold;
    - when the server id appears, it ends the placement and returns `registered`;
    - `missing` means the car is gone. The step has already retired it.
  - **Pending and the round car:** `pending()` is a placement pending, `placing()` is pending and not yet teleported, and `roundCar()` is today's `roundVehicle()`.
  - **`retire(id, schedule)`:** today's `retireRoundCar`. When `schedule`, it records `retired = { id, key = traffic.roundCar(own pid) }` and the cleanup timer. Task 19 moves the timer here.
  - **`freeze(on)` and `frozen()`:** today's `setFreeze`, and the freeze flag.
  - **`teleport(veh, pos, rot)`:** today's, with the 2 s suppression and the last pose.
  - **`ownCarStep()`:** today's `updateOwnCar`, gated by `call("active", false)`.
  - **`nativeReset(id)`:** today's `onVehicleResetted`, gated by `active()`.
  - **`modesStep()`:** today's `updateModes`, gated by `active()`.
  - **`vehicleModes(data)`:** today's `M.vehicleModes`, with the same file path and write.
  - **`spawn(model, opt, lifetime) -> veh | nil`:** `lifetime` is `"round"` or `"disposable"`. It records disposable ids.
  - **`delete(id)`:** a deletion the game asked for. It drops the record, and the engine callback reaches the game's hook.
  - **`queue(car, cmd)`:** `car` is an object or an id, and nothing happens if it's gone. No check against the round-car list.
  - **`enter(veh)`:** today's `enterCar`.
- **Manager-made deletions:** `leave()` deletes disposable cars and records their ids in `selfDeleted`. `onVehicleDestroyed` skips the game's `vehicleDestroyed` hook for an id in `selfDeleted`, and drops it from the set.
- **Resets:**
  - `leave()` unfreezes and forgets the round car (never deletes it), deletes disposable cars, and clears the pending placement and the retired record;
  - `reset()` adds `suppressResetUntil = 0`, `lastFreezeAssert = 0`, `modesHoldUntil = 0` and `lastModesCapture = 0`.
- **The game:**
  - keeps `rebuildId`, `role`, `drivingPractice`, `roundModel`, `roundConfig` and `roundColor`;
  - its `placeVehicle` keeps `groundSight.replaced(role)` and the options, calls `cars.placeRound`, and on nil runs its retire and the "Could not spawn your round car" notice;
  - its placement completion handles `registered` (`removeExtras`, the timer, the pending AI setup, then `cnr_myVehicle` with its `rebuildId` captured at placement) and `missing` (its notice);
  - `vehicleResetted` and the game's `M.vehicleModes` are removed;
  - `vehicleDestroyed` keeps `ai.destroyed(id)`. `cars` retires its round car after the hook, in today's order.

  Today's `placeVehicle` stores `rebuild = rebuildId` in the pending record. The game now keeps that value in its own `pendingRebuild` beside the `placeRound` call, and reads it at `registered`.
- **Names test:** add `settings/cnr_vehicle_modes.json`.

- [ ] **Step 1: Write the tests in `tests/test_cars.lua`.**
  - **`a round car is unfrozen and kept on leave`.**
  - **`a disposable car is deleted on leave and the game's destroyed hook is skipped`,** including when the engine callback arrives after `leave` returns.
  - **`a deletion the game asked for reaches its destroyed hook`.**
  - **`queue reaches a car that is no longer a round car`.**
  - **`teleport suppresses a native reset for two seconds` (pin).**
  - **`vehicle modes are captured and restored per model` (pin, moved).**
  - **`arcade.vehicleModes changes nothing without hooks`.**
  - **`placement reports missing when the car disappears`.**
  - **`arcade.cars and arcade/cars are different modules`**, in `tests/test_two_sided_names.lua`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement `cars`, move `modes.lua`, and switch the game's placement, freeze, teleport, pose and mode code.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_cop_traffic`, `3b_runner_evolving` and `3b_no_car` byte-identical.
- [ ] **Step 5: Commit** `Client: round car tools move to arcade.cars`.

### Task 19: `cars` — users: cleanup timer, extra cars, AI practice and the explosion

**Files:**
- Modify: `client/lua/ge/extensions/arcade/cars.lua`, `arcade/spectate.lua` (`removeExtras` and `ownCars` exclude disposable cars), `arcade.lua` (bystander parking calls `cars`), `copsAndRobbers.lua:59,124-130,151,187-219,384,412-414,661,713-722,1037-1060`, `copsAndRobbers/ai.lua`
- Test: `tests/test_cars.lua`, `tests/test_client.lua` AI, cleanup and catch cases

**Interfaces:**
- **Consumes:** Task 18's `cars`.
- **Produces, on `arcade.cars`:**
  - `scheduleCleanup()` (timer = now + 1), `cancelCleanup()` and `cleanupPending() -> boolean`;
  - **`cleanupStep(practice)`:** today's `updateCarCleanup` (`main:1045-1060`). The parking branch runs when `spectate.bystanderParking()` or `spectating()`. The active branch uses `replacementRoundId` (moved in) and `removeExtras`. With `practice` and no round car, it stops the timer;
  - `removeExtras(roundId)`.
  - Placing a round car cancels the timer, as `main:151` does.
- **The transitional hooks `scheduleCleanup` and `cancelCleanup`** from Task 17 are removed. The manager calls `cars` directly.
- **`ai.lua`:** every `queueLuaCommand`, `spawnNewVehicle` and `delete` goes through `cars.queue`, `cars.spawn(model, opt, "disposable")` and `cars.delete(id)`, in the same order. It gets `cars` from `arcade.cars` at call time, or passed in at load.
- **The explosion:** `onRoundEnd` resolves `caughtCar` before `endRound`, as today, then calls `arcade.cars.queue(caughtCar, "fire.explodeVehicle()")` at `main:722`.
- **The game:** `nextCarCleanup` leaves the game. `onSetupAI` reads `not cars.cleanupPending()`, spectator entry calls `cars.scheduleCleanup()`, and `endRound` calls `cars.cancelCleanup()` at today's point.
- **Resets:** `leave()` also cancels the timer, as the spec's `spectate` row says. `reset()` has no new timestamps.

- [ ] **Step 1: Write the tests.**
  - **`AI practice cars are deleted by the manager's leave when the game's cleanup throws`.**
  - **`the explosion reaches the runner's car after endRound` (pin).**
  - **`AI setup waits while a cleanup is pending` (pin).**
  - **`extra own cars are removed and AI cars are kept` (pin).**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement the timer and cleanup step, and switch `ai.lua`, the explosion and the game's timer uses.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_spectator`, `3b_explosion` and `3b_bystander` byte-identical.
- [ ] **Step 5: Commit** `Client: AI cars, the explosion and car cleanup go through arcade.cars`.

### Task 20: The light bar through `world`

**Files:**
- Modify: `copsAndRobbers.lua:25,683-684,874-885`
- Test: `tests/test_client.lua`, `tests/test_lightbar.lua`

**Interfaces:**
- **Consumes:** `world.setVehicle`, `clearVehicle`, `undoVehicles` and `forgetVehicles`, and `cars.queue`.
- **Produces:**
  - **In the patch step (when `due`):** a cop's signal goes through `world.setVehicle(own, "lightbar", cmd, "electrics.set_lightbar_signal(0)")`, where `cmd` is `SIREN_ON` or `LIGHTS_ONLY`, as today. The runner's forced off is `cars.queue(own, LIGHTBAR_OFF)`, with no entry.
  - **In `endRound`:**
    - for a cop (or for any active role, if Task 3.1 confirmed gap 1), `world.clearVehicle(own, "lightbar", "electrics.set_lightbar_signal(0)")` at today's point;
    - then `world.undoVehicles("lightbar")` with `GAP4_CONFIRMED`, otherwise `world.forgetVehicles("lightbar")`.

    If Task 3.4 added a separate light-bar switch-off for gap 4, it's replaced by this.

- [ ] **Step 1: Write the tests.**
  - **`a cop's light bar is recorded and switched off by the registry reset`:** a failed cleanup, then `world.reset()`, sends the undo.
  - **`the runner's forced off leaves no registry entry`.**
  - **`round end sends the switch-off unconditionally for a cop` (pin).**
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pin.
- [ ] **Step 3:** Switch the light-bar sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_cop_traffic` byte-identical.
- [ ] **Step 5: Commit** `Client: the light bar goes through arcade.world`.

### Task 21: `prefs`

**Files:**
- Move: `copsAndRobbers/playerSettings.lua` → `client/lua/ge/extensions/arcade/prefs.lua`
- Modify: `arcade.lua` (`ui` setting part, `lightningStep`), `copsAndRobbers.lua:81,1088,1178-1180,1315-1321`
- Test: move `tests/test_player_settings.lua` to `tests/test_prefs.lua`; `tests/test_client.lua` settings cases

**Interfaces:**
- **Produces, on `arcade.prefs`:**
  - **`declare(keys)`:** `keys` maps each name to `{ default = v }` or `{ default = v, choices = { ... } }`. The game declares `siren`, `beam`, `sound` and `model` (booleans, defaults false, true, true and true) and `route` (`always`, `sight` or `never`, default `sight`).
  - **`values() -> table`:** the live flat table with today's eight keys. Undeclared keys read nil until declared.
- **Manager-only functions:** `set(key, value) -> changed` validates as today and writes the file. `load()` reads the file at manager load.
- **Raw values:**
  - keys present in the file but not declared or global are kept as raw values, and written back unchanged;
  - a declared key's raw value is validated at `declare`, falling back to its default as today;
  - the write is today's `jsonWriteFile(FILE, table, true)`, where the table is the eight known keys plus the raw unknown keys. With no unknown keys, the bytes match today's.
- **`arcade.ui`'s setting part:** when `prefs.set(msg.key, msg.value)` changes something, it writes the file, and calls `conditions.hideLightning()` when `lightning` turns off. Then the game's hook runs with `changed = true`.
- **`conditions.lightningStep()`** reads `prefs.values().lightning ~= false`. The game calls it without an argument.
- **The game:**
  - declares its keys at attach, before reading `values()`;
  - its `ui` hook's setting branch keeps `hudfeed.settings(prefs)`, the model prepare and `pushNow`, gated on `changed` as today;
  - `prefs` in the game is `arcade.prefs.values()`.
- **Resets:** none. `prefs` outlives a game unload. Its `leave()` and `reset()` are empty and idle, and it isn't added to `resets`.
- **Names test:** add `settings/cnr_settings.json`.

- [ ] **Step 1: Write the tests in `tests/test_prefs.lua`.**
  - **`a file written by today's code reads back the same values`.**
  - **`a change writes the same bytes today's code writes`:** compare with a fixture produced by today's `playerSettings` and `jsonWriteFile` fake.
  - **`a global-only write before declare keeps the game's values`.**
  - **`a write with no game attached keeps the game's values`.**
  - **`a bad value falls back to its default` (pin, moved).**
  - **`an unchanged setting still ends in the HUD push` (pin through `arcade.ui`).**
  - **`prefs outlive a game unload`.**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move and extend the module, and add the bridge part and the lightning read.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_settings` and `thunderstorm` byte-identical.
- [ ] **Step 5: Commit** `Client: the player settings file moves to arcade.prefs`.

### Task 22: `lights`

**Files:**
- Create: `client/lua/ge/extensions/arcade/lights.lua`, from `copsAndRobbers/ownLights.lua` (the headlight and sync parts; the light-bar constants stay in the game's `ownLights.lua`)
- Modify: `arcade.lua`, `arcade/cars.lua` (calls `lights.placed()` on first placement), `copsAndRobbers.lua:85-86,341-342,676,887-908,1079-1080`
- Test: `tests/test_own_lights.lua` (split: headlight and sync cases move to `tests/test_lights.lua`)

**Interfaces:**
- **Produces, on `arcade.lights`:**
  - `startRound()`: `state = new(prefs.values().headlights)`, and `placedFlag = false`;
  - `stop()`: `state = nil`;
  - `headlightStep()`: today's `updateOwnLights`, gated by `active()` and `not cars.pending()`;
  - `syncStep(extraCars)`: today's `updateLightSync`, gated by `active()` or `spectating()`. It sends to the seated own car only while `active()`, then to each car in `extraCars` (the game passes its AI objects as `{ obj = ... }`), then to traffic.
- **Manager-only:** `placed()`, called by `cars` at first placement in place of the game's `lightsPlaced = true`.
- **Resets:**
  - `leave()` forgets the state;
  - `reset()` adds `lastLightsCheck = 0`, `lastLightSync = 0` and `lightSyncCount = 0`.
- **Names test:** add `cnrLightSync`.

- [ ] **Step 1: Write the tests.**
  - **`headlights follow the global setting at night` (pin, moved).**
  - **`the light sync order is own car, the passed cars, then traffic` (pin).**
  - **`lights reset clears the sync timestamps`.**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Create the module and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_cop_traffic` byte-identical.
- [ ] **Step 5: Commit** `Client: own headlights and the light sync move to arcade.lights`.

### Task 23: `apps`

**Files:**
- Move: `copsAndRobbers/apps.lua` → `client/lua/ge/extensions/arcade/apps.lua`, and `copsAndRobbers/placement.lua` → `client/lua/ge/extensions/arcade/placement.lua`
- Modify: `arcade.lua` (`onGameStateUpdate`, `onWorldReadyState`, attach start-up, `ui` parts for `toggleApp` and `help`), `copsAndRobbers.lua:35,80,303,557-576,605-622,695-696,1160,1181-1182,1322-1332,1377-1382`, `copsAndRobbers/hudfeed.lua` (its `apps` uses), `copsAndRobbers/game.lua:33-35` (`clearRoute` removed)
- Test: move `tests/test_placement.lua`, plus the `tests/test_client.lua` app cases; create `tests/test_apps.lua`

**Interfaces:**
- **Produces, on `arcade.apps`:** the functions in the interface summary.
  - `update()` reads `clock.now()`.
  - `helpSeen()` reads `settings/cnr_help_seen.json` once and caches the result, as `main:614-616` does.
  - `setRoute(target)` and `clearRoute()` wrap `pcall(core_groundMarkers.setPath, target or nil)`, and record whether a route is drawn.
- **Manager-only:** `refreshApps()`, `start()`, `layoutChanged()` and `markHelpSeen()` (writes `{ seen = true }`).
- **Start-up:** `game.attach(hooks)` runs the reset, then the clock reset, stores the hooks, then calls `apps.refreshApps()` and `apps.start()`, matching today's order at `main:1181-1182`. The engine hooks `onGameStateUpdate` and `onWorldReadyState` (state 2) live in `arcade.lua`, and act only while attached.
- **Pending layout operations:**
  - `placement.leave` returns a list of failed operations, `{ kind = "remove" | "resetCopy" | "removeUserFile", layout, data }`. Today's checks decide each one, and a throw or a write that didn't take counts as failed.
  - `apps.leave()` keeps that list per layout, and the next `leave()` or `reset()` retries each operation with today's checks.
  - A comparison that fails because the player edited the layout counts as done.
  - `removeUserFile` reports its result instead of swallowing it.
- **`arcade.ui` parts:**
  - `toggleApp`: `apps.toggle(msg.name)`;
  - `help`: `apps.open("howto")` when `msg.open == true`, otherwise `apps.close("howto")` and `apps.markHelpSeen()`.

  Then the game's hook does `hudfeed.help(...)` and `pushNow`.
- **Resets:**
  - `leave()` is today's `apps.leave()`, plus clearing a drawn route. It's idle when not loaded, no route is drawn and nothing is pending;
  - `reset()` adds `lastPlacementCheck = 0` and `forcedCheckAt = nil`.
- **The game:**
  - its `cnr_mode` handler uses `arcade.apps.helpSeen()` and `open("howto")`;
  - `onLastSeen` and `endRound` use `setRoute` and `clearRoute`;
  - `leaveServer` no longer calls `apps.leave` (the manager's `leave()` does), and the trace gate proves the order is unchanged;
  - the game no longer exports `onGameStateUpdate` or `onWorldReadyState`.
- **Names test:** add the five app ids, their folder names, `cnrAutoPlaced`, `settings/cnr_app_placements.json` and `settings/cnr_help_seen.json`.

- [ ] **Step 1: Write the tests in `tests/test_apps.lua`.**
  - **`a failed layout removal is retried at the next reset`.**
  - **`an edited layout counts as removed`.**
  - **`a failed user-file removal stays pending`.**
  - **`apps leave is idle with nothing placed and nothing pending`.**
  - **`attach places the apps after the reset`:** an attach during a session with apps placed takes them out first, then places them once.
  - **`arcade.ui help closes How to play and writes the seen flag before the HUD push` (pin through the trace).**
  - **`the route is cleared by apps leave`.**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the modules, add the pending list, the start-up, the engine hooks and the bridge parts, and switch the call sites.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and the trace gate. Expect PASS, with `3b_apps`, `3b_unload` and `server_leave` byte-identical.
- [ ] **Step 5: Commit** `Client: app placement, layouts, the help flag and the route move to arcade.apps`.

## Part D: checks, safety net and release

### Task 24: No direct world changes, contract and packaging checks

**Files:**
- Create: `tests/test_no_world_changes.lua`
- Modify: `tests/condition_names_test.sh` (final list), `tests/test_contract.lua` or a new client contract file, `scripts/package*` / `Makefile` (only if the ZIP's file list is explicit)

**Interfaces:**
- **Produces:** a test that reads every file under `client/lua/ge/extensions/copsAndRobbers/` and `copsAndRobbers.lua`, with comments and strings stripped by the same masking idea as `condition_names_test.sh`, and fails on each direct call the spec lists under "No direct world changes":
  - `createObject`, `registerObject`, `MissionGroup` and `delete`;
  - `queueLuaCommand` and `queueAllObjectLua`;
  - the spawn, replace, clone and remove functions of `core_vehicles`, `spawn.safeTeleport`, `setClusterPosRelRot` and `be:enterVehicle`;
  - `setFreeCamera` and `setGameCamera`;
  - `core_input_actionFilter`, and assignments to `resetGameplay`, `teleportToLastRoad` and `teleportToPoi`;
  - `hideNametag`, `drawOtherVehicles` and `activeVehiclesIterator`;
  - `gameplay_traffic` and `setDynDataFieldbyName`;
  - `ui_appLayouts`, `saveLayout`, `setCurrentLayout`, `resetLayout` and `core_groundMarkers`;
  - `extensions.hook`;
  - `writeFile`, `jsonWriteFile`, `FS:removeFile`, `FS.removeFile` and `directoryCreate`;
  - `require("arcade/`.

  A call reached through a service table (`world.createObject`, `arcade.cars.queue`) passes.
- **Allowed:** `extensions.load("freeroam_facilities")` and `extensions.load("freeroam_gasStations")`, field writes and method calls on registry objects (`setField`, `setPosition`, `play`, `setVolumePitchCT`, `setScale`), `debugDrawer`, `loadJsonMaterialsFile`, `guihooks.trigger`, `TriggerServerEvent`, and the reads listed in the spec.
- **No transitional hooks remain:** the attached hook table has no `vehicleSpawned`, `vehicleReplaced`, `vehicleResetted`, `vehicleCycled`, `scheduleCleanup` or `cancelCleanup`.

- [ ] **Step 1: Write the test's self-cases:** one rejected case per listed call, including `pcall(FS.removeFile, FS, path)` (`apps.lua:80` form), and one accepted `world.createObject` case. Then run it over the real files. Expect PASS if Tasks 12 to 23 were complete. Any FAIL names a call to move through its service before this task ends.
- [ ] **Step 2: Contract checks:**
  - no `copsAndRobbers/` file requires `arcade/`, and `arcade/` requires no `copsAndRobbers/` (already in `condition_names_test.sh`; confirm both directions run over the final file set);
  - the transitional-hook check.
- [ ] **Step 3:** Run `make package`, then `unzip -l` the client ZIP. The new `arcade/` modules are present (`world`, `traffic`, `tags`, `locks`, `spectate`, `cars`, `carModes`, `carUtil`, `prefs`, `lights`, `apps`, `placement`, `game`, `clock` and `resets`), and none of the moved `copsAndRobbers/` modules (`traffic`, `hiding`, `inputs`, `spectator`, `modes`, `playerSettings`, `apps` and `placement`) remain. Add this as an assertion in `tests/install_local_test.sh` or the package test if one lists ZIP contents.
- [ ] **Step 4:** Run `make test` and `make package`. Expect PASS.
- [ ] **Step 5: Commit** `Tests: no direct world changes from game code, and the final contract checks`.

### Task 25: Safety-net tests

**Files:**
- Create: `tests/test_safety_net.lua`

**Interfaces:**
- **Consumes:** every service's `leave()` and `reset()`, and the reset points from Task 9.
- **Produces:** the spec's safety-net assertions. Each one makes the game's cleanup body throw at its first statement (a test-only factory wraps the real game and replaces its `endRound` with `error("cleanup")`).

- [ ] **Step 1: Write the tests.**
  - **`unloading arcade with a throwing game cleanup leaves nothing`:** a cop round with traffic, the helicopter, hidden tags, a drawn route and the cop's light bar. Afterwards:
    - no registry object remains, and the light-bar undo was sent;
    - no traffic remains, no tag is hidden, and the minimap is unwrapped;
    - every action group is released, every replaced global and wrapped function is restored, and each patched car got the unpatch;
    - no route is drawn, and no auto-placed app remains;
    - the round car is unfrozen and still exists;
    - the conditions are reset.
  - **`the same while spectating with a parked car`:** the parked record is dropped and nothing is restored (#124).
  - **`the same while watching AI practice`:** the AI cars are deleted, and the game's destroyed hook isn't called for them.
  - **`mission end with a throwing missionEnd runs leave and the next map stays clean`.**
  - **`server leave with a throwing serverLeave runs leave and the condition reset`.**
  - **`a game that unloads itself with a throwing cleanup runs the reset level`.**
  - **`re-attach after a long session runs every timer on its first frames`:** run 10 000 s of `env.tick`, unload and reload `arcade`, then start a round. Placement, the tags tick and the light sync each make their effect within the first 3 s.
- [ ] **Step 2: Show that the checks fail on today's code.** Make a throwaway checkout of the commit before Task 7 with `git worktree add` in the scratchpad, copy the test file in, and run it there. Record which assertions fail there in the task report. On this branch, run `lua tests/run.lua tests/test_safety_net.lua`. Expect PASS. A FAIL here is a bug in the service task that owns it, fixed in that service's module.
- [ ] **Step 3:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 4: Commit** `Tests: the manager's safety net after a failed game cleanup`.

### Task 26: The release suite `cnr_110`, docs and release notes

**Files:**
- Create: `probes/playtest/suites/cnr_110.lua`
- Modify:
  - `tests/playtest_suites_test.lua`;
  - `probes/playtest/README.md`;
  - `docs/DEPENDENCIES.md`, where the upstream APIs move to `arcade/` modules (the `isTraffic` note at line 234 points at `arcade/traffic.lua`);
  - `docs/superpowers/specs/2026-11-28-client-split-3b-design.md`, "Behaviour change", with the final gap list from Task 2.

**Interfaces:**
- **Produces:** the spec's twelve `cnr_110` checks, each with setup, action and pass condition. `ask` is used only for what needs a human: something to see or hear, or what the second client shows.
  - The suite calls `arcade.ui` for settings, `arcade.game` and `extensions.unload("arcade")` for check 11, and `require` only for reads.
  - `steps.cleanup` reloads `arcade` if unloaded, stops any round, restores changed settings, and restores any wrapped function.
  - Check 12 lists the gaps Task 2 confirmed, and re-runs the matching `cnr_110_gaps` observations.

- [ ] **Step 1: Write the suite test cases:**
  - load, unique names, positive timeouts and `cleanup`;
  - **`cnr_110: check 11 reloads arcade in cleanup when it was unloaded`;**
  - **`cnr_110: settings are restored in cleanup`.**
- [ ] **Step 2:** Run `lua tests/playtest_suites_test.lua`. Expect FAIL.
- [ ] **Step 3:** Write the suite, the README paragraph, the `DEPENDENCIES.md` moves and the final "Behaviour change" lines.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and `make package`. Expect PASS.
- [ ] **Step 5: Commit** `Playtest: cnr_110 release suite; docs for the step 3b move`.

After Task 26, the controller follows the repo's flow:
1. the whole-branch review by Codex and Claude in parallel (spec rule for split steps);
2. `needs-playtest` on PR #121;
3. staging the reviewed head, and the maintainer's `cnr_110` run;
4. `board result`;
5. merge on the maintainer's go.

The release notes take the "Behaviour change" lines.

## Progress checklist for #110

The controller copies this list into a `## Progress` section on #110 when the build starts, and ticks each line as its task is merged into the branch:

- [ ] Task 1: gap suite `cnr_110_gaps`
- [ ] Task 2: gap results on #110
- [ ] Task 3: confirmed gap fixes
- [ ] Task 4: vehicle-Lua forwarders
- [ ] Task 5: trace harness
- [ ] Task 6: new traces recorded
- [ ] Task 7: lifecycle service and hooks
- [ ] Task 8: services only
- [ ] Task 9: cleanup ownership and reset levels
- [ ] Task 10: engine vehicle callbacks
- [ ] Task 11: UI bridge
- [ ] Task 12: `world`
- [ ] Task 13: helicopter through `world`
- [ ] Task 14: `traffic`
- [ ] Task 15: `tags`
- [ ] Task 16: `locks`
- [ ] Task 17: `spectate`
- [ ] Task 18: `cars` tools
- [ ] Task 19: `cars` users
- [ ] Task 20: light bar through `world`
- [ ] Task 21: `prefs`
- [ ] Task 22: `lights`
- [ ] Task 23: `apps`
- [ ] Task 24: no direct world changes
- [ ] Task 25: safety net
- [ ] Task 26: `cnr_110`, docs
