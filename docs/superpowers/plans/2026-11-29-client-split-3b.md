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
- **Then one service per task:**
  - the services: `world`, the helicopter through `world`, `traffic`, `tags`, `locks`, `spectate`, `cars` (in two tasks), the light bar, `prefs`, `lights` and `apps`;
  - each task moves a module with its tests and adds the module's two reset levels;
  - the game keeps calling each operation at today's point in its own cleanup, so the manager's resets stay idle after a normal cleanup and every trace stays byte-identical.
- **Last:**
  - the "no direct world changes" test;
  - the safety-net tests;
  - the release checks, added to the `cnr_lib` playtest areas, with a two-client release phase in `cnr_110_gaps`.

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
  - the `3b_*` files Task 6 records stay byte-identical from Task 7 on;
  - the gate after every task from Task 7 on is `git diff --exit-code <task BASE> -- tests/traces tests/client_traces` plus `git status --porcelain tests/client_traces` printing nothing;
  - a mismatch is a bug in the task. Never re-record, and never run the recorder after Task 6.
- **Names:**
  - events, payloads, scene-object names, file paths and formats, app ids, action groups and log tags keep their current names;
  - new names under `arcade` carry no game words (runner, cop, heli or helicopter). Moved internal names that carry one are renamed, for example `runnerOut` becomes "traffic held";
  - each task that moves a module into `client/lua/ge/extensions/arcade/` adds exactly that module's names from the spec's "Automated acceptance" list to `allowed_names` in `tests/condition_names_test.sh`, with self-tests. Nothing else is added.
- **Dependency direction:**
  - `arcade.lua` and `arcade/*` never require a `copsAndRobbers/*` module;
  - from Task 8 on, no `copsAndRobbers/*` file or `copsAndRobbers.lua` requires an `arcade/*` module. Game code reaches the manager only through the tables `arcade.lua` publishes (`arcade.<service>`), read at call time or passed in from `copsAndRobbers.lua`'s `onExtensionLoaded`;
  - a game module must not read `arcade` while it is being required, and `copsAndRobbers.lua` creates no manager-dependent state at module level. `heliState`, `soundState` and `vanState` (`main:274-276`) move into `onExtensionLoaded` in Task 8;
  - **without the manager:** every game call into the manager goes through a local `manager()` returning `rawget(_G, "arcade")`, and is skipped when that's nil. This replaces today's `if conditions then` guards (`main:674,677,1367,1373`). The lifecycle call at the end of unload is `local m = manager(); if m and m.game then pcall(m.game.unloaded) end`.
- **Module names:** client requires use a slash (`arcade/traffic`), server requires use a dot (`arcade.traffic`).
- **Code:**
  - game-side Lua passes `luajit -bl <file> >/dev/null` for every changed file;
  - no source comments;
  - every hook call goes through `arcade/game.lua`'s `call` (Task 7). The consumer applies the fallback from the spec's hooks table when `call` reports the hook unavailable;
  - manager resets run only manager code and registry data, never a hook.
- **Behaviour changes:**
  - only those in the spec's "Behaviour change" section;
  - an obvious bug in code a task moves is fixed, tested, and named in the task's report for the release notes;
  - any other finding becomes a new issue (`scripts/board new` from the maintainer's checkout of `develop`), made a sub-issue of #110 with `scripts/board parent <n> 110` when it belongs to this step.
- **Tests:**
  - a step marked **pin** tests behaviour that already holds, and is expected to pass before the change. The report says so;
  - every other test step is expected to fail first;
  - never weaken a test. A test whose code moves keeps every observable assertion. It may change only these:
    - its require, from `copsAndRobbers/x` to `arcade/x`;
    - its entry point, as follows:
      - `env.M.ui` becomes `arcade.ui`;
      - `env.M.requestReset` and `env.M.vehicleModes` become `arcade.requestReset` and `arcade.vehicleModes`;
      - `env.M.<engine hook>` becomes `env.engineHook(<name>, ...)` (Task 5). That covers the vehicle callbacks, `onClientEndMission`, `onBeamMPServerLeave`, `onGameStateUpdate` and `onWorldReadyState`. `env.endMission()` deletes every `MissionGroup` object (`tests/env_stubs.lua:123-126`), which would hide a cleanup that deleted nothing, so it's used only where a test already uses it;
      - `conditions.setGameHooks` and `clearGameHooks` become `arcade.game.attach` and `detach`;
    - the expected handler source of an event that moves, from `copsAndRobbers` to `arcade`, keeping the one-handler and source assertions. This applies in `tests/test_arcade_client.lua` and in the ownership table of `checkHandlers` in `probes/playtest/suites/cnr_lib.lua` (its `gameEvents` list);
    - fixture setup and call arguments, where the moved API changes them, as long as the observable assertions stay. This covers:
      - a dropped `clock` argument, which becomes a `clock.set(...)` before the call;
      - a manager-owned state argument, such as `prefs` in `set(prefs, key, value)`;
      - a `world` or other service handed to a module under test;
      - an object fake that gains `getID()`;
      - a failure injection that follows its renamed function, for example `ai.remove` → `ai.removeCars`;
      - a module used as a probe that moves, which is replaced by another game module.

    Each task lists the test files it migrates. A moved module makes no engine lookup beyond today's, so existing tests that bound lookups, such as `scenetree.findObject` counts, keep their bounds.
  - **The no-manager gate:** `tests/test_arcade_client.lua:355-367` loads the game without `arcade`, unloads it, and requires zero `cnr` errors and the board reset. It runs unchanged as a gate in Tasks 7, 8 and 14 to 23.
- **Local checks before each commit:** `make test`. Tasks that touch `client/ui` also run `make vuecheck`. Tasks 24 and 26 also run `make package`.
- **Commits:** one per task, with the message given in its last step. Never rewrite pushed history.

## Interface summary

Task interfaces repeat what they consume. This table is the single list of names, so neighbouring tasks agree.

| Table on `arcade` | Functions the game calls | Added in |
|---|---|---|
| `game` | `attach(hooks)`, `detach()`, `unloaded()`, `setClock(now)` | Task 7 |
| `conditions` | today's functions; `lightningStep()` reads the setting itself from Task 21; adds `isNight`/`isBadWeather` callers, `units` (`unit`, `read`, `temperatureUnit`, `temperature`, `distance`), `streetLights` (`beginMissionIndex`, `advance`, `strength`, `clear`) and `roof` (`new`, `step`) | Task 8 |
| `ui`, `requestReset`, `vehicleModes` | functions on `arcade` itself, for the apps and vehicle Lua | Tasks 4, 7 and 11 |
| `world` | `createObject(class, name, setup, opts)`, `warmObject(class, name, setup)`, `removeObject(handleOrName)`, `setVehicle`, `clearVehicle`, `undoVehicles`, `forgetVehicles`, `writeFile(path, text, opts)`, `sweepFiles(dir, glob, pattern, keep)` | Task 12 |
| `traffic` | `release()`, `removeOwn()`, `stop()`, `setWeather(key)`, `weather()`, `objects()`, `step()`, `roundCar(pid)`, `roundCarOwners()`, `isTraffic(key)` | Task 14 |
| `tags` | `set(target)`, `tick()`, `unload()` | Task 15 |
| `locks` | `lock(on, freeCam, spectator, aiCars)`, `setResetKey()`, `setPartsMenu(allowed)`, `setLightbarKeys(locked)`, `lockEditing(mode)`, `lockSpawns(on)`, `enforceEditLock()`, `unlockAll()`, `resetIsBound()`, `patchStep() -> due` | Task 16 |
| `spectate` | `park(exclude)`, `restore() -> allBack`, `drop()`, `parked()`, `spot()`, `personalCar()`, `removeExtras(roundId, exclude)`, `carIds(owners, vehicles, exists)`, `leaveWatched(isGameCar)`, `seatAfterRound(wasSpectating)` (only if gap 2 was fixed), `hitchStep(dt)`, `watchStep()`, `watched()`, `watchedName()`, `bystanderParking()`, `stopBystander()`. `exclude` is dropped in Task 19. | Task 17 |
| `cars` | `placeRound(model, opt, pos, rot, initialGrid, current, opts) -> id`, `placementStep() -> events`, `pending()`, `placing()`, `roundCar()`, `cancelPlacement()`, `adoptReplacement() -> id`, `retire(id, practice)`, `endRound()`, `freeze(on)`, `frozen()`, `teleport(veh, pos, rot)`, `ownCarStep()`, `modesStep()`, `spawn(model, opt, lifetime) -> veh`, `delete(id)`, `queue(car, cmd)`, `enter(veh)`, `scheduleCleanup()`, `cancelCleanup()`, `cleanupPending()`, `cleanupStep(practice)` | Tasks 18 and 19 |
| `prefs` | `declare(keys)`, `values()` | Task 21 |
| `lights` | `startRound()`, `stop()`, `headlightStep()`, `syncStep(cars)` | Task 22 |
| `apps` | `open(name)`, `close(name, dismissed)`, `toggle(name)`, `isOpen(name)`, `dismissed(name)`, `placed()`, `update()`, `helpSeen()`, `setRoute(target)`, `clearRoute()`, `leave()` | Task 23 |

**Hooks** (`arcade.game.attach(hooks)`), named as in the spec's table:
- `active()`, `spectating()`, `onSky(payload)`, `trafficHeld()`, `onRoundCars(previousOwners)`, `requestReset(kind)`, `ui(msg, changed)`, `notify(text, tone)`, `watchable()`, `carName(id)`, `missionEnd()`, `serverLeave()` and `vehicleDestroyed(id)`;
- **transitional hooks** for game parts whose service hasn't moved yet:
  - `vehicleModes(data)` (Task 7, removed in Task 18);
  - `vehicleSpawned(id)`, `vehicleReplaced(id)`, `vehicleResetted(id)` and `vehicleCycled(dir, player, vehId)` (Task 10, removed in Tasks 17 and 18);
  - `scheduleCleanup()` and `cancelCleanup()` (Task 17, removed in Task 19).

  Task 24 checks that none remain.

**`call(name, ...) -> ok, result, reason`** (in `arcade/game.lua`, not published to the game):
- `reason` is `"detached"` when no game is attached, `"missing"` when the hook isn't in the table, and `"error"` when it throws. In those cases `ok` is false;
- a throw is logged by `call`, as `log("E", "arcade", name .. " hook failed: " .. tostring(err))`. `tostring` matters: `error(nil)` or `error({})` would make a plain concatenation throw inside the handler, and skip the resets after it. Detached and missing aren't logged by `call`, because `active()` and `spectating()` are asked every frame;
- otherwise `ok` is true, `result` is the hook's first return value, and `reason` is nil.

A `false` result is therefore distinct from an unavailable hook. Boolean consumers accept only `result == true`, as `cnr_sky`'s gate does today (`arcade.lua:79`). Where the spec's table says a fallback is logged, the consumer logs it. Every manager notice goes through one helper, `game.notify(text, tone)`: it calls the `notify` hook, and when that's unavailable it logs `notice dropped: <text>` with the `arcade` tag.

**Two reset levels:**
- Each service module exports `leave()` and `reset()`, and is idle when it holds nothing at that level.
- `arcade/resets.lua` (Task 9) runs them in this order: `tags`, `cars`, `spectate`, `world`, `lights`, `traffic`, `locks`, `apps`. The condition steps follow.
- The order follows today's cleanup (`hiding.unload`, then `endRound(true)`, then `apps.leave`). The round-car list is reset by `traffic`, which holds it.
- After a normal game cleanup every level is idle, because the game itself calls each operation at today's point: `tags.unload()` first in its unload, `traffic.stop()`, `locks.unlockAll()` and the others in `endRound`, and `apps.leave()` in `leaveServer`. The levels act only after a cleanup that threw.

**The frame after this step** (spec, "The frame"). The game's `onUpdate` keeps today's order (`main:1062-1103`), with each step split like this:

| # | Step | Game | Manager |
|---|---|---|---|
| 1 | Hitches | calls the step with `dtSim` | `spectate.hitchStep(dt)` |
| 2 | Clock, conditions, traffic weather | advances `clock`, calls `arcade.game.setClock(clock)`, then `conditions.update`, then `traffic.setWeather(conditions.weather())` while active or spectating, and posts the change notice | stores the clock |
| 3 | Placement, car cleanup | handles each of the frame's placement events in order (`missing`: its notice; `registered`: `spectate.removeExtras`, pending AI setup, then `cnr_myVehicle`), then calls `cars.cleanupStep(drivingPractice)` | `cars.placementStep()` returns the frame's events, so first placement and registration still happen in one frame; `cars.cleanupStep` runs the `spectate` parking branch or the extra-car removal |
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

1. **A game cleanup that throws at mission end** on one map, then the first frames on the next map. No effect may follow, no HUD may publish, and no round state may come back. Pinned in Task 9 by `a throwing mission-end cleanup brings no round back on the next map`, and in Task 25 with every service.
2. **A reload with apps placed and a layout removal failing.** The failed removal stays pending, is retried on the next reset, and is logged if the manager itself unloads with it unresolved. A layout the player edited since counts as done. Pinned in Task 23 by `a failed layout removal is retried at the next reset`, `an edited layout counts as removed` and `an unresolved layout removal is logged when the manager unloads`.
3. **A car id reused by the engine after a car is destroyed.** No light-bar undo, recovery unpatch, disposable delete or AI command reaches the new car. Pinned in Task 12 by `a vehicle undo never reaches a replacement car`, in Task 16 by `unpatch skips a replaced car`, in Task 19 by `a disposable record is dropped when its car is destroyed`, and in Task 9 by `endRound detaches the AI records first`.
4. **A settings write before the game declares its keys**, or while no game is attached. The game's values survive. Pinned in Task 21 by `a global-only write before declare keeps the game's values`.
5. **Re-attaching a game after a long session with the manager still loaded.** Placement, the tags tick and the light sync run at their first eligible time, because the clock and every clock-relative timer reset at attach. Pinned in Task 25 by `re-attach after a long session runs every timer at its first eligible time`.

---

## Part A: before anything moves

### Task 1: The gap suite `cnr_110_gaps`

**Files:**
- Create: `probes/playtest/suites/cnr_110_gaps.lua`
- Modify: `tests/playtest_suites_test.lua` (add the suite to the loaded list at line 42, plus its own checks), `probes/playtest/README.md` (one paragraph on running it on both clients)

**Interfaces:**
- **Consumes:**
  - the runner helpers `action`, `wait` and `ask`;
  - step fields `enter`, `poll`, `onTimeout` and `timeout`;
  - `ctx.check`, `ctx.pass`, `ctx.note`, `ctx.skip`, `ctx.fail`, `ctx.send` and `ctx.state`, as `cnr_71.lua` uses them;
  - today's game: `copsAndRobbers.ui`, `require("copsAndRobbers/traffic")`, `copsAndRobbers/inputs` and `copsAndRobbers/spectator` (the suite runs on develop at 2.18.0).
- **Produces:**
  - PASS, FAIL, SKIP and NOTE lines per check, each naming its precondition and its observation;
  - "inconclusive" NOTE lines give the reason.

The suite runs on both clients:
- **The second client:** an extra guest client started by the multi-client playtest tooling (arcade-base#43, cops-and-robbers#137), declared in `cnr_110_gaps.clients.json` as role `second`; the maintainer's game is role `first`.
- **Telling them apart:** every step reads `ctx.role` and skips itself on the other client. The suite rejoins the second client with `h.request`, coordinates with `ctx.signal` and `h.waitFor`, presses the vehicle switch, light-bar key and New car itself, and lists checks 1–4 in `steps.required`. (Changed from the console-line design once the tooling merged.)
- **Roles:** the maintainer's client is the runner. The second client is the cop who rejoins as a late joiner (spec, "In-game checks").
- **Order on the two-client route:** within one normal round:
  1. check 3b runs during prep, through the New car re-pick;
  2. check 2 observes at that round's end.

  No second round is needed.

- [ ] **Step 1: Write the suite test cases in `tests/playtest_suites_test.lua`.**
  - The suite loads with no global access, has unique step names and positive timeouts, and has `steps.cleanup`.
  - **`gaps: second-client steps skip on the first client`** and the reverse, driven by `ctx.role`.
  - **`gaps: an unmet precondition is a NOTE, not a pass`:** check 1's observation step, run with the fake light-bar signal never raised by the player, records a NOTE containing "inconclusive" and no `ctx.check` result.
  - **`gaps: 3b records each removeTraffic target and whether it is own`:**
    - fake `gameplay_traffic.removeTraffic` and `MPVehicleGE.isOwn`;
    - after the step's `enter`, a call with an other-player id is recorded as `own=false`;
    - cleanup restores the original function.
  - **`gaps: check 4 records the patch before the seat change`:** the observation step refuses to conclude (NOTE "inconclusive") when no `cnrOrig` reading was taken on the first car before the switch.
  - **`gaps: cleanup restores every wrapped function and setting`:** run `steps.cleanup(ctx)` after a partial run. `gameplay_traffic.removeTraffic` and any changed setting are back.
- [ ] **Step 2:** Run `lua tests/playtest_suites_test.lua`. Expect FAIL, because the suite file is missing.
- [ ] **Step 3: Write `cnr_110_gaps.lua`**, one step group per spec check, each with the spec's precondition and observation:
  1. **Light bar (first client).**
     - **Setup:** practice as runner. Wait for the placed round car (`main:140` replaces the start car).
     - **Precondition:** ask the human to turn the light bar on with their own key. The signal on that car must read above 0 within 5 s of the ask. Read it with a vehicle Lua query of `electrics.values.lightbar` that calls back into GE through `obj:queueGameEngineLua` into a suite-local global.
     - **Observation:** the signal on the same car id at round end and 2 s later.
     - **Unmet precondition:** NOTE "inconclusive: light-bar keys locked for the runner (main:325) and forced off (main:879-880)".
  2. **Seat (second client).**
     - **Precondition:**
       - `MPVehicleGE.getOwnMap()` is empty at spectator entry, so the late joiner has no own car to park;
       - right before round end, `require("copsAndRobbers/spectator").spot() == nil`, because a parked car would re-seat the player on restore;
       - right before round end, the seated car is the runner's current round car, after check 3b's re-pick.

       If any of these fails, NOTE "inconclusive".
     - **Setup:** ask the human to cycle to the runner's car.
     - **Observation:** at the round's end, the seated id, whether it's own, and `commands.isFreeCamera()`.
  3. **`isTraffic`:**
     - **3a (first client):**
       - **Setup:** practice with traffic. Ask the human to turn on `trafficEnableSwitching` and switch into a traffic car in the lobby.
       - **Precondition:** the seated car is in `gameplay_traffic.getTrafficData()` before the round.
       - **Observation:** the round car's id survives traffic start and stop.
     - **3b (second client):**
       - **Setup:** the two-client route, non-evolving. During prep the late joiner cycles into the runner's car, then the runner presses New car (asked on the first client).
       - **How it's observed:** wrap `gameplay_traffic.removeTraffic`, and record each target id with `MPVehicleGE.isOwn(id)`.
       - **Observation:** whether a non-own target was passed, and whether that car still exists 2 s later.
  4. **Recovery patch (first client).**
     - **Setup:** a round as cop. Record the seated car id, and read `cnrOrig ~= nil` on it once the first patch interval has passed. That reading is the patch precondition.
     - **Seat change:** ask the human to switch cars. The precondition is met when the seated id changes and the first car id still exists.
     - **Observation:** `cnrOrig ~= nil` and the light-bar signal on the first car after round end, read through vehicle Lua queries.
     - **Inconclusive:** if either precondition fails (no patch reading, or the id never changes because the locks block it), NOTE "inconclusive".

  Each observation that can't confirm it reads the same car id, or the state it set, is a NOTE "inconclusive". `steps.cleanup` restores every wrapped function, stops any round, and turns `trafficEnableSwitching` back to its saved value.
- [ ] **Step 4:** Run `lua tests/playtest_suites_test.lua`, then `make test`. Expect PASS.
- [ ] **Step 5: Commit** `Playtest: cnr_110_gaps suite for the four cleanup gaps`.

### Task 2: Run the gap suite and record the results (controller with the maintainer)

No repo commit. The controller runs this with the maintainer. Agents keep the CPU free while the maintainer plays.

**Interfaces:**
- **Produces:**
  - an `In-game check` issue for the session, as `AGENTS.md` says for `develop` ("`develop` itself");
  - an **Event** comment on #110 giving each gap's verdict: confirmed, not confirmed, or inconclusive. Each verdict quotes the suite's precondition and observation lines;
  - **gap 4's verdict** sets `GAP4_CONFIRMED` for Tasks 3, 16 and 20.

- [ ] **Step 1: Stage `develop`** on the local test server, as `AGENTS.md` says ("`develop` itself": `make start-test` from the maintainer's checkout of `develop`):
  - `scripts/board new in-game-check High "cnr_110_gaps on develop" --body-file F`, listing the four checks;
  - `scripts/board move <n> playtest`;
  - run `make playtest SUITE=cnr_110_gaps SHA=<develop head>` from the maintainer's checkout of `develop`, with `ARCADE_BASE` set (`probes/playtest/README.md`). The tooling stages the server, starts both clients and rejoins the second one itself; the maintainer only turns on traffic switching for check 3a.
- [ ] **Step 2:** Read the merged `report.txt` in the run's `.playtest/cnr_110_gaps-*` folder, and tick the in-game assumptions it confirms on arcade-base#61.
- [ ] **Step 3: Record the results.**
  - Post the verdicts on #110 with `gh issue comment 110 --body-file F`, headed `**Event (YYYY-MM-DD):** cnr_110_gaps results`.
  - Ask the maintainer for the session result, and record exactly what they report with `scripts/board result <n> pass|fail`. The suite running is not itself a result.
- [ ] **Step 4: Follow up on each verdict.**
  - **Not confirmed:** the observation in the Event comment is the record.
  - **Inconclusive:** `scripts/board new` files an issue with the unmet precondition and the code reading, then `scripts/board parent <issue> 110`.
  - **A confirmed gap whose fix needs a decision:** file it as its own issue the same way, as the spec requires. Then ask the maintainer before Task 3, and record the answer with `scripts/board decide 110 --file F`. Gap 2's fix in Task 3 is the default if the maintainer has no other preference.

### Task 3: Confirmed gap fixes on today's code

Do only the subtasks for gaps Task 2 confirmed, each test-first. A subtask for a gap that wasn't confirmed is ticked with "not confirmed, see #110" and does nothing. #73's trace files don't record vehicle commands or cameras, so they stay byte-identical.

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers.lua`, `copsAndRobbers/traffic.lua`, `copsAndRobbers/inputs.lua` (only the confirmed ones)
- Test: `tests/test_client.lua`, `tests/test_traffic.lua`
- Modify: `docs/superpowers/specs/2026-11-28-client-split-3b-design.md` ("Behaviour change": one line per fix, naming the gap)

**Interfaces:**
- **Produces:** the fixed behaviour, which Task 6's traces then record.

- [ ] **3.1 Gap 1 (runner's light bar).**
  - **Test** `round end switches off a runner's light bar`: after a runner round, the own car's commands contain `electrics.set_lightbar_signal(0)` after `cnr_roundEnd`.
  - **Fix:** `endRound` sends `LIGHTS_OFF` for an active runner as well as a cop (`main:684`).
- [ ] **3.2 Gap 2 (seat after cycling).**
  - **Test** `round end leaves a watched car for the free camera`: a spectator with no parked car cycles into another player's car. After `cnr_roundEnd`, `commands.setFreeCamera` was called once.
  - **Test (pin)** `round end with a parked car re-seats the player and keeps the game camera`.
  - **Fix:**
    - `endRound` captures `local wasSpectating = spectating` before `main:661` clears it;
    - it also captures `local hadParked = spectator.spot() ~= nil` before `restoreParkedCars()`. `parked()` can't tell, because `spectator.park()` creates an empty list before it checks for cars (`spectator.lua:114-118`), and `restore()` returns true for an empty list;
    - after the restore, when `wasSpectating` is true, `hadParked` is false, and the seated car isn't own, call `commands.setFreeCamera()`.

    The test drives real spectator entry (`cnr_spectate`) with an empty own map.
  - If the maintainer asked for a different fix in Task 2, follow that instead.
- [ ] **3.3 Gap 3 (`isTraffic` on another player's car).**
  - **Test** `traffic cleanup never writes isTraffic on another player's car`: seat the player in a car with `MPVehicleGE.isOwn` false, call `traffic.removeOwn()`. Neither `removeTraffic` nor `setDynDataFieldbyName` reached that car.
  - **Test (pin)** `traffic cleanup still protects the own car`.
  - **Fix:** `deleteTraffic` (`traffic.lua:101-104`) acts on the seated car only when `MPVehicleGE.isOwn(id)`.
- [ ] **3.4 Gap 4 (recovery patch on other cars).**
  - **Test** `unlock removes the recovery patch from every patched car`: two own cars, the first patched, then the player changes seat and the second is patched. After `inputs.unlockAll()` both got `VEHICLE_UNPATCH`.
  - **Test** `unpatch skips a replaced car`: a recorded id whose object is gone, or was destroyed and reused (`onVehicleDestroyed` fired), gets nothing.
  - **Fix:**
    - `inputs` records each car id it patched: the patch line moves from `main:878` into `inputs.patch(veh)`;
    - `hookResetButtons(false)` unpatches every recorded car that still exists;
    - `M.forget(id)` drops an id. It's called from `onVehicleDestroyed` and `onBeforeVehicleReplaced`;
    - `endRound` switches off the light bar on every recorded car for a cop;
    - **the order:** the own car gets `LIGHTS_OFF` once, at `main:684`, then the other recorded cars in ascending id. The unpatch follows the same order. Task 20's `undoVehicles` and Task 16's unlock keep this order.
- [ ] **Step 5:** Run `make test`, then `git diff --exit-code HEAD -- tests/traces tests/client_traces`. Expect PASS and no diff.
- [ ] **Step 6: Commit** `Client: fix confirmed cleanup gaps <list>`, or skip the commit if no gap was confirmed.

### Task 4: Vehicle-Lua forwarders

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers/inputs.lua:41,43`, `copsAndRobbers/modes.lua:8`
- Test: `tests/test_arcade_client.lua`, `tests/test_client.lua:1470-1472`

**Interfaces:**
- **Produces:**
  - `arcade.requestReset(kind)` and `arcade.vehicleModes(data)`;
  - until Task 7, each forwards with `local g = rawget(_G, GAME_EXTENSION)`, then `if g and g.requestReset then g.requestReset(kind) end` (and the same for `vehicleModes`). The constant is used only as a call argument, which `tests/condition_names_test.sh` allows (`_G[GAME_EXTENSION]` would be rejected);
  - the command strings become `if arcade then arcade.requestReset("place") end`, `if arcade then arcade.requestReset("road") end` and `if arcade then arcade.vehicleModes(...) end`.

- [ ] **Step 1: Write the tests.**
  - **`vehicle Lua calls reach the game through arcade`:** `arcade.requestReset("place")` with an active round and reset allowed teleports the own car, as `copsAndRobbers.requestReset` does.
  - **`forwarders do nothing with no game loaded`:** after `extensions.unload("copsAndRobbers")`, `arcade.requestReset("road")` and `arcade.vehicleModes({})` raise no error and make no engine call.
  - Change `tests/test_client.lua:1470-1472` to look for `arcade.vehicleModes`.
  - **`the recovery patch calls arcade`:** `inputs.VEHICLE_PATCH` contains `arcade.requestReset(\"place\")` and `arcade.requestReset(\"road\")`, and doesn't contain `copsAndRobbers`.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_arcade_client.lua tests/test_client.lua`. Expect FAIL.
- [ ] **Step 3:** Add the two forwarders to `arcade.lua` and switch the three command strings.
- [ ] **Step 4:** Run `make test` and `bash tests/condition_names_test.sh`. Expect PASS, with traces unchanged (`git diff --exit-code HEAD -- tests/traces tests/client_traces`).
- [ ] **Step 5: Commit** `Client: vehicle Lua calls arcade.requestReset and arcade.vehicleModes`.

### Task 5: Trace harness — effect sets, new effects and fakes

**Files:**
- Modify: `tests/client_trace.lua`, `tests/client_stubs.lua`, `tests/env_stubs.lua`
- Test: `tests/test_client_traces.lua` (harness cases only; scenarios are Task 6)

**Interfaces:**
- **Consumes:** `clientTraceRun(scenario)`, `clientTraceCheck(name, scenario)` and `bootClient(opts)`, as they are.
- **Produces:**
  - **`scenario.effects`:** `"conditions"` (the default, today's set, used by #73's eight files) or `"full"`.
  - **`scenario.boot`:** a table merged into the `bootClient` options. It's how a scenario turns on the layout fake.
  - **`env.engineHook(name, ...)`:** calls hook `name` on each loaded extension in load order, the way `runHooks` does (`tests/client_stubs.lua:144`). Tests and scenario drivers use it for engine callbacks, so they keep working when Task 10 moves the callbacks to `arcade`.
  - **Drivers** for effects that need a stimulus no server event gives:
    - `env.drawMinimap()` calls `ui_apps_minimap_vehicles.drawOtherVehicles()` once;
    - `env.pressReset(kind)` calls the current `resetGameplay()` for `"place"`, or `spawn.teleportToLastRoad()` for `"road"`;
    - `env.unload(name)` calls `extensions.unload(name)`.
  - **Formatting:** `formatValue` writes a vehicle object as its car label, and a table with function fields (the fake quaternion's `setFromDir`, `tests/client_stubs.lua:175`) as its data fields only. A recorder test formats a real `replaceVehicle` call.
  - **Recording:**
    - `RECORD_CLIENT_TRACES=3b` writes only files whose name starts with `3b_`;
    - any other value of `RECORD_CLIENT_TRACES` is refused with an error;
    - `CLIENT_TRACE_DIR=<dir>` redirects reads and writes of `3b_*` files only, for determinism runs. #73's eight files are always read from `tests/client_traces`.
  - **The full set records** one line per call, in today's format (`name arg arg`, values through `formatValue`):
    - **Vehicles:**
      - `veh:queueLuaCommand <car> <cmd>`, where `<car>` is a stable label (`car#<n>` in order of first appearance, or `missing` for a nil object);
      - `core_vehicles.spawnNewVehicle`, `core_vehicles.replaceVehicle`, `spawn.safeTeleport`, `veh:setClusterPosRelRot` and `veh:delete`.
    - **Seat and camera:** `be:enterVehicle`, `commands.setFreeCamera` and `commands.setGameCamera`.
    - **Input:** `core_input_actionFilter.setGroup` and `core_input_actionFilter.addAction`.
    - **Replaced and restored engine functions:**
      - `replace <path>` and `restore <path>` for writes to `resetGameplay`, `spawn.teleportToLastRoad`, `freeroam_bigMapMode.teleportToPoi`, `ui_apps_minimap_vehicles.drawOtherVehicles` and `activeVehiclesIterator`, and to each wrapped `core_vehicle_partmgmt`, `core_vehicle_colors` and `core_vehicles` function;
      - a write is a `restore` when the new value is the one stored at boot, otherwise a `replace`;
      - table fields are observed through a proxy `__newindex`. Globals are observed by wrapping `rawset` for the duration of the run, because `inputs.lua:170,179` write `resetGameplay` with `rawset(_G, ...)`, and through a metatable on `_G` for plain assignments such as `activeVehiclesIterator` (`hiding.lua:41,53`).
    - **Name tags:** `hideNametag <key> <value>` on `MPVehicleGE.getVehicles()` entries, through a proxy.
    - **Traffic:** `gameplay_traffic.<fn>` for `spawnTraffic`, `deleteVehicles`, `removeTraffic` and `setTrafficVars`, and `veh:setDynDataFieldbyName`.
    - **Layouts and hooks:** `ui_appLayouts.<fn>` for `saveLayout`, `setCurrentLayout` and `resetLayout`, and `extensions.hook`.
    - **Files:** `jsonWriteFile`, `writeFile`, `FS:removeFile` and `FS:directoryCreate`.
    - **Route:** `core_groundMarkers.setPath`.
  - **New fakes, off unless a scenario turns them on through `scenario.boot` or the full set:**
    - a working `ui_appLayouts`: the layout fake local to `tests/test_client.lua:417` moves into `tests/client_stubs.lua`, and is the full-set default;
    - `freeroam_bigMapMode = { teleportToPoi = fn }`;
    - `core_groundMarkers = { setPath = fn }`;
    - `commands = { setFreeCamera, setGameCamera, isFreeCamera }`, with `isFreeCamera` reflecting the last call;
    - `ui_apps_minimap_vehicles = { drawOtherVehicles = fn }`;
    - `FS.findFiles` and `FS.directoryCreate`, over an in-memory file list, so the model copy's sweep and mkdir can appear;
    - `core_vehicles.attachedCouplers`, `vehsCouplerCache`, `vehsCouplerTags`, `vehsCouplerOffset` and `couplerTagsOptions`;
    - `gameplay_parking`;
    - `env.cars(n)`, which makes `n` own fake cars, filling the existing `MPVehicleGE.getOwnMap` and `getPlayers` fakes (`tests/client_stubs.lua:222-234`).

  Defaults for `"conditions"` runs stay as today, so no existing test changes.

- [ ] **Step 1: Write harness tests in `tests/test_client_traces.lua`.**
  - **`full effects record a vehicle command with a stable car label`:** a scenario that queues two commands on one car gives `veh:queueLuaCommand "car#1" ...` twice.
  - **`conditions effects ignore vehicle commands` (pin of today's set):** the same scenario with the default set records neither line.
  - **`the real reset hooks are recorded`:** a full-set scenario fires `cnr_roundSetup` as cop, then `cnr_roundEnd`. The lines contain `replace "resetGameplay"`, `replace "spawn.teleportToLastRoad"`, `replace "freeroam_bigMapMode.teleportToPoi"`, then the three `restore` lines.
  - **`the minimap iterator swap is recorded`:** a runner round with a hidden cop and one minimap draw gives `replace "activeVehiclesIterator"` then `restore "activeVehiclesIterator"`.
  - **`recording refuses a value other than 3b`:** `RECORD_CLIENT_TRACES=1` raises an error and writes nothing. Run it through `os.execute` with a temp `CLIENT_TRACE_DIR`.
  - **`#73's files are unchanged` (pin):** all eight existing checks pass.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_client_traces.lua`. Expect the new cases to FAIL and the pins to PASS.
- [ ] **Step 3:** Implement `scenario.effects`, `scenario.boot`, `env.engineHook`, the recording rules, the full set's wrappers and proxies, and the new fakes.
- [ ] **Step 4:** Run `make test`. Expect PASS. `git diff --exit-code HEAD -- tests/client_traces` and `git status --porcelain tests/client_traces` must print nothing.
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

- [ ] **Step 1: Write the eleven scenarios,** one per spec item under "Client traces", "New scenarios".
  - **Drivers:** each scenario drives the game only through these, never internal functions, so later tasks can't change what a scenario does:
    - server events (`env.fire`) and `env.tick`;
    - the UI entry point;
    - `env.engineHook`, `env.endMission` and `env.serverLeave`;
    - Task 5's `env.drawMinimap`, `env.pressReset` and `env.unload`.
  - **Scenario 1 (`3b_cop_traffic`)** also fires one `cnr_lastSeen` with a position, so the route is drawn and then cleared at round end.
  - **Scenario 9 (`3b_unload`)** unloads `arcade` mid-round with everything from scenarios 1, 5 and 6 live and the game's cleanup succeeding, then calls `env.endMission()`.
  - **The UI entry point** is `env.M.ui` at this point. Task 11 switches the drivers to `arcade.ui` without changing a line of output.
- [ ] **Step 2: Check the order doesn't vary between runs.**
  - Run the recorder five times, each in a fresh process with its own temp directory, stopping at the first failure: `set -e; for i in 1 2 3 4 5; do d=$(mktemp -d); CLIENT_TRACE_DIR=$d RECORD_CLIENT_TRACES=3b lua tests/run.lua tests/test_client_traces.lua; (cd $d && sha256sum 3b_*.txt); done`.
  - Every run must give the same hashes. If one differs, find the `pairs` iteration behind it:
    - **in a test fake:** make it deterministic there, as #73 did for ground models;
    - **in game code** (for example `hiding.lua:81-95`, `traffic.lua:115,131`, or `ai.lua`'s car table): iterate in sorted key order. That's behaviour-neutral, because the engine gives no order there either. Commit it separately on the branch before recording, named in the report, with a test that the order is sorted.
- [ ] **Step 3: Record once:** `RECORD_CLIENT_TRACES=3b lua tests/run.lua tests/test_client_traces.lua`. Then:
  - `git status --porcelain tests/client_traces` lists exactly the eleven new `3b_*.txt` files, as untracked;
  - `git diff --exit-code HEAD -- tests/client_traces` prints nothing, so #73's eight files are unchanged.
- [ ] **Step 4: Assert the effect families.** For each new file, add one `effect(lines, ...)` assertion per effect family the scenario covers, as #73's scenarios do. Together the eleven files must show every family in Task 5's full set:
  - the vehicle command, spawn, replace, teleport, hitch placement and delete lines;
  - seat and both camera calls;
  - action groups;
  - each `replace` and `restore` path;
  - `hideNametag`;
  - the traffic calls and `setDynDataFieldbyName`;
  - layout saves and `extensions.hook`;
  - the settings and help-flag writes, and the model copy write and sweep;
  - `core_groundMarkers.setPath`.

  A family with no line in any file is a gap in the scenarios. Fix it before recording.
- [ ] **Step 5:** Run `make test`. Expect PASS.
- [ ] **Step 6: Commit** `Tests: record step 3b client traces`.

## Part B: the contract

### Task 7: Lifecycle service, hooks and the clock

**Files:**
- Create: `client/lua/ge/extensions/arcade/game.lua`, `client/lua/ge/extensions/arcade/clock.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`, `client/lua/ge/extensions/copsAndRobbers.lua:1062-1064,1173-1187,1273-1278,1358-1371`
- Test:
  - `tests/test_arcade_client.lua`: migrate the `setGameHooks` and `clearGameHooks` cases at lines 36-60 and their neighbours. The module-searcher assertion at line 23 identifies the game by `onUpdate` instead of `requestReset`;
  - `tests/test_client.lua`: the ten `env.M.requestReset` calls (`:173-248`, `:1170`) and three `env.M.vehicleModes` calls (`:1478`, `:1493`, `:1507`) become `arcade.requestReset` and `arcade.vehicleModes`.

**Interfaces:**
- **Produces, in `arcade/clock.lua`:** `set(now)`, `now() -> number` (0 before any set) and `reset()`.
- **Produces, in `arcade/game.lua`:**
  - `attach(hooks)`: runs `conditions.reset()`, then `clock.reset()`, then stores the hooks. Task 9 puts `resets.reset()` before the condition reset;
  - `detach()`: drops the hooks;
  - `unloaded()`: runs `conditions.reset()`, then drops the hooks. Task 9 adds `resets.reset()` before the condition reset;
  - `setClock(now)`;
  - `attached() -> boolean`;
  - `call(name, ...) -> ok, result`, as in the interface summary.
- **Published on `arcade`:** `M.game = { attach, detach, unloaded, setClock }`. `conditions.setGameHooks` and `clearGameHooks` are removed.
- **`cnr_sky`:**
  - `local okA, a, whyA = call("active")`. When `a == true`, apply. Otherwise `local okS, s, whyS = call("spectating")`, and apply only when `s == true`;
  - when neither returned true and both reasons are `"detached"` or `"missing"`, log `cnr_sky received without a game gate`, as today. A throw is already logged by `call`, so `active` throwing with `spectating` missing gives exactly one error;
  - after `conditions.apply`, run `call("onSky", decoded)`. Task 14 adds the traffic weather before it.
- **Forwarders:** `arcade.requestReset(kind)` becomes `call("requestReset", kind)`, and `arcade.vehicleModes(data)` becomes `call("vehicleModes", data)` (a transitional hook).
- **The game:**
  - where it calls `setGameHooks` today (`main:1187`), it attaches `{ active, spectating, onSky, requestReset = requestReset, vehicleModes = M.vehicleModes's body }`. `active` and `spectating` are functions returning the locals;
  - stops exporting `M.requestReset` and `M.vehicleModes`;
  - calls `arcade.game.setClock(clock)` right after `clock = clock + (dtReal or 0)` (`main:1064`), through `manager()`;
  - ends its `onExtensionUnloaded` with the guarded lifecycle call from the Global Constraints;
  - adds the local `manager()`, and replaces the `if conditions then` guards with it;
  - its own `onSky` keeps `traffic.setWeather` first until Task 14.
- **Stale reload:** `arcade.onExtensionLoaded` checks `extensions.isExtensionLoaded(GAME_EXTENSION)` first. If true, it runs the same steps as its own game unload: `setExtensionUnloadMode` auto, `pcall(extensions.unload)`, clear modules. Then it loads the game fresh.

- [ ] **Step 1: Write the tests.**
  - **Migrated (keep assertions and error counts):**
    - `a sky with no hooks is not applied` becomes `arcade.game.detach()`, still 1 error;
    - `a sky whose gate throws is not applied and is logged` attaches `active` throwing and no `spectating`. Still 1 error, naming the failure;
    - the strict-boolean case (`1` is not permission) is kept, through `active` returning 1.
  - **`call reports detached, missing and error reasons`:** detached and missing aren't logged, and a throw is logged once with the `arcade` tag.
  - **`call distinguishes false from unavailable`.**
  - **`the game without the manager unloads cleanly` (pin, `tests/test_arcade_client.lua:355-367`).**
  - **`cnr_sky applies when spectating`** and **`a throwing onSky still leaves the sky applied`**.
  - **`attach resets conditions before storing hooks` (PR #111 deferred):** attaching while a sky is applied restores it first.
  - **`attach resets the clock`:** `setClock(500)`, attach, then `clock.now() == 0`.
  - **`the game's own unload calls unloaded`:** `extensions.unload("copsAndRobbers")` from outside leaves `arcade.game` detached and the conditions reset.
  - **`forwarders do nothing for a detached but loaded game`:** `arcade.game.detach()` while the game stays loaded. `arcade.requestReset("place")` then changes nothing.
  - **`a stale game is unloaded before a fresh load` (PR #111 deferred, in `tests/test_arcade_client.lua` beside the client reload cases at `:290-312`, using the fixture at `:480`):** make the fake engine keep `copsAndRobbers` registered after `arcade` unloads, then load `arcade` again. The game's unload hook ran once, the loaded instance is a new table, and each event has exactly one handler.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_arcade_client.lua`. Expect FAIL.
- [ ] **Step 3:** Implement `arcade/clock.lua`, `arcade/game.lua`, the `arcade.lua` changes and the game's attach, clock and unload calls.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: lifecycle service arcade.game with protected hooks and the game's clock`.

### Task 8: Services only (decision 5)

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, and the six game modules with `arcade/` requires: `copsAndRobbers/sightConditions.lua`, `traffic.lua`, `hudfeed.lua`, `hud.lua`, `groundSight.lua` and `shelter.lua`; plus `copsAndRobbers.lua` (passing services in at load)
- Test: `tests/condition_names_test.sh` (game-side require rule), `tests/test_sight_conditions.lua`, `tests/test_traffic.lua`, `tests/test_hud.lua`, `tests/test_shelter.lua`

**Interfaces:**
- **Produces on `arcade.conditions`:**
  - `units = { unit, read, temperatureUnit, temperature, distance }`;
  - `streetLights = { beginMissionIndex, advance, strength, clear }`;
  - `roof = { new, step }`;
  - `forecast`, `WEATHER`, `weatherBlend`, `isNight` and `isBadWeather` are already there.
- **The game, one site per module:**
  - `sightConditions` reads `weatherBlend` and `WEATHER`;
  - `traffic` reads `isBadWeather` and `isNight`;
  - `hudfeed` reads `forecast` and `units.read`;
  - `hud` reads `units.distance` and `units.unit`;
  - `groundSight` reads `streetLights`;
  - `shelter` exposes `M.new` and `M.step` as functions that call `arcade.conditions.roof` at call time.
- **Load-time timing:**
  - `shelter.new()` is called while `copsAndRobbers.lua` is evaluated, through `heli.new()` at `main:274`;
  - this task moves `heliState`, `soundState` and `vanState` into `onExtensionLoaded`, created right after the manager read (`conditions = arcade.conditions`, `main:1175`). So no manager read happens during module evaluation;
  - with the manager absent, the load still fails at that read with an error naming `arcade`, as the gate expects (`tests/test_arcade_client.lua:358-359`), and the three states stay nil. `endRound`, `setHeli` and `updateHeli` skip their helicopter calls while `heliState` is nil, a plain nil check, so the gate's unload logs no `cnr` error;
  - tests that require a game module directly set a fake `arcade.conditions` first, as `tests/playtest_suites_test.lua:62-67` does;
  - the no-manager gate (`tests/test_arcade_client.lua:355-367`) runs unchanged.
- **The check:** `tests/condition_names_test.sh` gains a game-side rule. No file under `client/lua/ge/extensions/copsAndRobbers/`, and not `copsAndRobbers.lua`, may match `require_forbidden + "arcade/"`, in the six require forms the self-tests cover.

- [ ] **Step 1:** Add the game-side check and its self-tests (one accepted `arcade.conditions.units.read()` call, six rejected require forms). Run `bash tests/condition_names_test.sh`. Expect FAIL on the seven sites in six modules.
- [ ] **Step 2:** Publish the read functions and switch the six modules.
- [ ] **Step 3:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 4: Commit** `Client: game modules reach conditions only through arcade.conditions`.

### Task 9: Cleanup ownership and the two reset levels

**Files:**
- Create: `client/lua/ge/extensions/arcade/resets.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`, `arcade/game.lua`, `client/lua/ge/extensions/copsAndRobbers.lua:660-706,1153-1163,1372-1376`, `copsAndRobbers/ai.lua`
- Test:
  - `tests/test_arcade_client.lua` (migrate the cleanup-logging case at lines 344-352, and the two-extension mission-end and leave cases at 445-456 and 515-545, to the manager-owned sequence);
  - `tests/test_client.lua`: the `env.M.onClientEndMission` and `env.M.onBeamMPServerLeave` calls become `env.engineHook("onClientEndMission")` and `env.engineHook("onBeamMPServerLeave")`, never `env.endMission()`, which would delete the objects the tests check for (`tests/test_client.lua:3284`).

**Interfaces:**
- **Produces, in `arcade/resets.lua`:**
  - `add(name, service)`, where `service` has `leave()` and `reset()`;
  - `leave()` and `reset()`, each running every service in the order from "Two reset levels" under its own `pcall`, and logging failures with the `arcade` tag.

  The list is empty in this task. Each service task adds its entry.
- **The manager owns the reset points** (spec, "Where the resets run"):
  - **`onClientEndMission`:** `call("missionEnd")`, then `conditions.drop` and `streetLights.clear`, then `resets.leave()`. No condition reset, as #73.
  - **`onBeamMPServerLeave`:** `call("serverLeave")`, then `resets.leave()`, then `conditions.reset()`.
  - **Unloading the game:** after `pcall(extensions.unload)`, `resets.reset()`, then the condition reset, then the hooks are dropped.
  - **`game.unloaded()` and `game.attach`:** `resets.reset()` runs first, then the condition reset. `attach` then resets the clock and stores the hooks.
- **The game:**
  - stops exporting `onClientEndMission` and `onBeamMPServerLeave`;
  - attaches `missionEnd` and `serverLeave`;
  - `missionEnd` runs `protectedCleanup(conditions.drop)`, then `protectedCleanup(leaveServer)`. `serverLeave` runs `protectedCleanup(leaveServer)`. `protectedCleanup` is the existing helper that logs with the `cnr` tag (`main:1353-1356`);
  - `leaveServer` runs each of its steps (`main:1154-1162`) through `protectedCleanup`, in today's order, so each error is still logged.
- **`endRound(leaving)`** starts with plain assignments only, with no call that can throw:
  - capture `wasActive = active`, `wasRole = role`, `wasSpectating = spectating`, `wasFrozen = frozen`, and the round car id `roundId = pendingPlacement and pendingPlacement.gameId or personalCarId`;
  - detach the AI records: `local aiCars = ai.detach()`, which returns the car list and sets the module's list to `{}` and `aiOnly` to false, in plain assignments;
  - clear `active`, `spectating`, `role`, `runnerOut`, `statusActive`, `pendingAISetup`, `parkingBystander`, `nextCarCleanup`, the build tracking, `resetLockUntil`, `resetAllowed`, `serverResetAllowed`, `pendingPlacement` and `personalCarId`.

  Then today's steps, in today's order, using the captured values:
  - `ai.remove()` becomes `ai.removeCars(aiCars)`, with the same commands and deletions in the same order;
  - the light-bar line looks up `ownVehicle()` at its own point (`main:683`), with `wasActive` and `wasRole`;
  - the unfreeze at `main:700` becomes `if wasFrozen then` send `controller.setFreeze(0)` to `getObjectByID(roundId)` and set `frozen = false`;
  - Task 3.2's gap-2 line, if present, uses `wasSpectating`.

- [ ] **Step 1: Write the tests.**
  - **`mission end calls the game's missionEnd, then the drop, then leave`:** order checked with a spy service added through `resets.add`.
  - **`the manager's mission end leaves lightning alone` (PR #111 deferred):**
    - make `missionEnd` inert at registration: a `beforeLoad` wraps `arcade.game.attach` so the stored hook table has `missionEnd = function() end`. Attaching later would reset the conditions and delete the storm first;
    - start a storm, and assert a live flash and emitter exist;
    - call `env.engineHook("onClientEndMission")`, which doesn't delete `MissionGroup`;
    - no lightning object was deleted.

    A separate pin keeps the normal sequence, where the game's `endRound` clears lightning.
  - **`server leave runs the condition reset after leave`:** with the game's `serverLeave` hook throwing before `endRound`, the sky is restored and rain removed.
  - **`a game that unloads itself runs the reset level once and calls no hook`.**
  - **`endRound clears its round flags before any call`:** make `require("copsAndRobbers/groundSight").configure` throw, since it's the first call after the prelude. The hooks `active()` and `spectating()` then return false.
  - **`round end during prep unfreezes the round car` (pin):** two cases, a car already placed and one still waiting for placement. Each gets `controller.setFreeze(0)`.
  - **`endRound detaches the AI records first`:** make the first AI deletion throw. `ai.objects()` is then empty, and a later `ai.tick` sends nothing to a car that reuses the id.
  - **Migrated:** the failure injection at `tests/test_arcade_client.lua:631-635` follows `ai.remove` to `ai.removeCars`, and still expects one error. The case at `:323` is checked to still exercise its path.
  - **`leaveServer disconnects the HUD even when endRound throws`:** `hudfeed.connect(false)` and `hudfeed.leave()` still ran, and the error was logged with the `cnr` tag.
  - **`a throwing mission-end cleanup brings no round back on the next map`:**
    - **Setup:** an evolving runner in prep, past its build baseline, with a pending part change, so `updateBuild` would send `cnr_change` (`main:312`, `main:487-504`). Also set the helicopter phase. Assert both are live before the failing call;
    - **The failure:** `groundSight.configure` throws inside `endRound`, then `env.endMission()`, then 10 s of `env.tick`;
    - **Pass:** no `cnr_change` is sent, no `createObject` is called, and no `CnRHud` payload with `mode == "round"` is emitted after the mission cleanup. The HUD payload has no `active` field (`hud.lua:263`).
  - **The same for a cop:** a separate fixture with the helicopter flying. No helicopter effect follows.

    Traffic and tags aren't asserted here, because their services don't exist yet. Task 25 extends this test.
  - **The trace gate:** `mission_end`, `server_leave`, `unload` and every `3b_*` trace stay byte-identical.
- [ ] **Step 2:** Run the new tests. Expect FAIL, except the pins.
- [ ] **Step 3:** Implement `resets.lua`, the manager's reset points, the game's `missionEnd` and `serverLeave` hooks, `leaveServer`'s protected steps, `ai.detach` and `ai.removeCars`, and the new start of `endRound`.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: manager owns mission end and server leave; endRound clears its flags first`.

### Task 10: Engine vehicle callbacks dispatched by the manager

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers.lua:1384-1392`
- Test: `tests/test_arcade_client.lua`, `tests/test_client.lua` (the `env.M.onVehicle*` calls, such as at line 4509, become `env.engineHook(...)`)

**Interfaces:**
- **Produces in `arcade.lua`:** `onVehicleSpawned`, `onBeforeVehicleReplaced`, `onVehicleDestroyed`, `onVehicleResetted` and `onVehicleCycleSwitchPerformedByUser`. Each calls the game's part through `call`, in today's order:
  - **spawned:** `vehicleSpawned(id)` (today: `spectator.vehicleSpawned`);
  - **replaced:** `vehicleReplaced(id)` (`spectator.forgetVehicle`, plus `inputs.forget` if Task 3.4 added it);
  - **destroyed:** `vehicleDestroyed(id)` (today's three lines, `main:1387-1389`, as one game function);
  - **resetted:** `vehicleResetted(id)` (`onVehicleResetted`);
  - **cycle:** `vehicleCycled(dir, player, vehId)`.

  Tasks 17 and 18 move the parts in, and remove the transitional hooks.
- **The game:** stops exporting the five callbacks, and attaches the hooks.

- [ ] **Step 1: Write the tests.**
  - **`each engine vehicle callback reaches the game once through arcade`.**
  - **`without hooks the callbacks change nothing`.**
  - **`a throwing vehicleDestroyed hook is logged and the manager's part still runs`.** The manager's part is empty now. The test is extended in Tasks 17 and 18.
  - **`the game no longer exports engine callbacks`:** `copsAndRobbers.onVehicleDestroyed == nil`, and the same for the other four callbacks, `onClientEndMission` and `onBeamMPServerLeave`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement the dispatch and the game's hooks.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: manager dispatches the engine vehicle callbacks`.

### Task 11: The UI bridge `arcade.ui`

**Files:**
- Modify: `client/lua/ge/extensions/arcade.lua`, `copsAndRobbers.lua:1306-1337`, `client/ui/modules/copsAndRobbers/hud.js:13`, `client/ui/modules/apps/CopsAndRobbersPanel/app.vue:161`, `probes/playtest/suites/cnr_lib.lua:6,10,83` (the `flashes`, `sitOut` and reload-route calls), and the fake `copsAndRobbers.ui` in `tests/playtest_suites_test.lua`
- Test: `tests/test_client.lua` (the 59 `M.ui(` calls become `arcade.ui(`), `tests/test_client_traces.lua` (drivers), `tests/test_arcade_client.lua`

**Interfaces:**
- **Produces:** `arcade.ui(msg)`:
  - does nothing unless a game is attached and `msg` is a table;
  - runs the manager's part, which is empty in this task. Task 21 adds `setting`, and Task 23 adds `toggleApp` and `help`;
  - then `call("ui", msg, changed)`, with `changed = false` until Task 21.
- **The game's `ui(msg, changed)` hook** is today's `M.ui` body. `M.ui` is no longer exported.
- **The apps:**
  - `hud.js` sends `if arcade then arcade.ui(...) end`;
  - `app.vue:161` sends `if arcade then arcade.ui(...) end`;
  - `cnr_lib.lua` calls `arcade.ui`;
  - the suite test's fake environment gets `arcade = { ui = ..., conditions = ... }`.

- [ ] **Step 1: Write the tests.**
  - **`arcade.ui with no game attached does nothing`:** no file write, no layout call, no trigger.
  - **`a throwing ui hook is logged and nothing else runs`.**
  - **`arcade.ui reaches the game's ui hook with today's effects`:** a pin, through the existing `M.ui` tests switched to `arcade.ui`.
  - **`the apps call arcade.ui`:** a test over `client/ui` that finds no `copsAndRobbers.ui`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement the bridge, and switch the two app call sites, the suite and the trace drivers.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: apps and suites call arcade.ui, which ends in the game's ui hook`.

## Part C: the services

Each service task does the following:
- moves the module with `git mv` into `client/lua/ge/extensions/arcade/`, so its history follows;
- moves its unit tests, changing only what the Global Constraints allow;
- adds its names to `tests/condition_names_test.sh`;
- registers its `leave()` and `reset()` with `resets.add` in the fixed order;
- publishes its table on `arcade`;
- switches every game call site to `arcade.<service>`, keeping each call at today's point.

Every service test file covers these, in addition to the task's own tests:
- **`<service> leave undoes what it holds`** and **`<service> reset also clears its timestamps`**, using the spec's reset table row for that service;
- **`<service> leave and reset are idle when nothing is held`:** no engine call, checked with the full trace effect set;
- **`<service> leave is idle after the game's normal cleanup`:** run a round, end it normally, then call the service's `leave()`. No effect.
  - For `apps`, the normal cleanup is `leaveServer`, because a normal round end keeps the HUD and results apps placed, as the spec requires.
  - `test_apps.lua` also asserts that a normal round end leaves the apps in the layout.

Then the trace gate after the change.

### Task 12: The world-change registry `arcade.world`

**Files:**
- Create: `client/lua/ge/extensions/arcade/world.lua`
- Modify: `client/lua/ge/extensions/arcade.lua`
- Test: create `tests/test_world.lua`

**Interfaces:**
- **Produces:**
  - **`createObject(class, name, setup, opts) -> obj | nil, err`**, one fixed sequence:
    1. `local obj = createObject(class)`, under its own `pcall`. A throw or a nil object returns `nil, err` or `nil, "no " .. class`;
    2. with `opts.upcast` and `Sim.upcast` present, `obj = Sim.upcast(obj)`;
    3. `setup(obj)`, which sets fields only;
    4. `obj.canSave = false`;
    5. `obj:registerObject(name)`;
    6. the check `scenetree.findObject(name)`, failing with `opts.checkMessage`;
    7. `scenetree.MissionGroup:addObject(obj)`;
    8. record the entry under `obj:getID()`, and return `obj`.

    Steps 2 to 5 run inside one `pcall`, matching today's sites (`heli.lua:168-174`, `heliSound.lua:64-70`, `heliVan.lua:140-149`). Steps 6 to 8 run inside a second `pcall`, so a throwing `findObject` or `getID()` can't escape before the entry is recorded.

    On any failure:
    - the original handle is deleted under `pcall`. It's the handle, not a lookup by id, since the engine assigns the id during registration;
    - `nil, err` is returned;
    - the handle is kept as a pending entry while the delete throws, or while `findObject(name)` still finds it afterwards. A lookup that throws counts as still found.
  - **`warmObject(class, name, setup)`:**
    - create under its own `pcall` (a throw or nil returns), then under one `pcall` the setup, `canSave = false` and `registerObject(name)`, then `pcall(delete)`. No add, no check;
    - afterwards `findObject(name)` must find nothing. A delete that throws, or one that returns while the object is still found, leaves a pending entry.
  - **`removeObject(handleOrName) -> gone`:** deletes the recorded object, or an unlisted object found by that name. It drops the entry only once the object is gone, and it's safe when the object is already gone.
  - **Vehicle entries:** `setVehicle(car, key, command, undo)`, `clearVehicle(car, key, final)`, `undoVehicles(key)` and `forgetVehicles(key)`, as the spec says. Entries are keyed by car id and key.
  - **`vehicleGone(id)`:** drops that car's vehicle entries. The manager's destroyed and replaced callbacks call it last.
  - **`writeFile(path, text, opts) -> ok`:** `opts.keep`, `opts.mkdir`, `opts.dir` and `opts.pattern`.
  - **`sweepFiles(dir, glob, pattern, keep)`:** `glob` is passed to `FS:findFiles` (today `M.PREFIX .. "*." .. ext`), and `pattern` is the Lua pattern each name must match (`heliVan.lua:40-46`). Both record the folder, the glob, the pattern and the kept names.
  - **`leave()` and `reset()`:** both run the spec's registry cleanup. File entries survive. `reset()` adds nothing more.
  - **`pending() -> list`:** unresolved object entries, each with its name or class.
- **Manager unload:** after its last reset and before clearing modules, `arcade.onExtensionUnloaded` logs each `world.pending()` entry with the `arcade` tag.

- [ ] **Step 1: Write the tests in `tests/test_world.lua`.**
  - **`create records and returns the object`.**
  - **`a create that fails leaves no object`,** one case per step: `createObject` throwing, `createObject` returning nil, upcast throwing, setup throwing, `registerObject` throwing, `findObject` throwing, the check failing, `addObject` throwing, and `getID()` throwing. The same for `warmObject`: a throwing allocator and a nil one.
  - **`a warm-up whose delete silently fails stays pending`.**
  - **`a failed create before registration is deleted by its handle`.**
  - **`an object that survives its delete stays pending and is retried at reset`.**
  - **`the warm-up keeps its sequence`:** create, the setup's fields, `canSave`, register, then delete, with no `MissionGroup` add.
  - **`removeObject by name removes an unlisted leftover`.**
  - **`a lookup that throws counts as alive`.**
  - **`a vehicle undo never reaches a replacement car`.**
  - **`clearVehicle sends final without an entry`.**
  - **`undoVehicles makes no engine call without entries`.**
  - **`a kept cache file survives reset and a stray variant does not`.**
  - **`reset with empty lists makes no engine call`.**
  - **`unresolved objects are logged when the manager unloads`,** two cases: an object that survives its delete, and a failed create whose delete threw before registration.
- [ ] **Step 2:** Run `lua tests/run.lua tests/test_world.lua`. Expect FAIL.
- [ ] **Step 3:** Implement `arcade/world.lua`, publish `arcade.world`, register it with `resets.add("world", world)`, call `world.vehicleGone(id)` at the end of the destroyed and replaced callbacks, and log pending entries at manager unload.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: world-change registry arcade.world`.

### Task 13: Helicopter objects and files through `world`

**Files:**
- Modify: `copsAndRobbers/heli.lua:100-104,168-190`, `heliSound.lua:42-80,144-163`, `heliVan.lua:40-50,82-103,121-159`, `copsAndRobbers.lua` (passes `arcade.world` in at load)
- Test: `tests/test_heli_client.lua`, `tests/test_heli_sound.lua`, `tests/test_heli_van.lua`
  - their object fakes gain `getID()` (`tests/test_heli_sound.lua:8-33` and the matching van and light fakes);
  - each test hands the module a real `arcade/world` instance, through the module's service setter, over the same fakes;
  - the `scenetree.findObject` call bounds (`test_heli_sound.lua:419`, `test_heli_van.lua:397`, `test_heli_client.lua:494`) stay as they are. The registry's own check and leftover sweeps replace the modules' calls one for one.

**Interfaces:**
- **Consumes:** Task 12's `world`.
- **Produces, in each module:** `M.setWorld(world)`, which `copsAndRobbers.lua` calls in `onExtensionLoaded`.
- **Produces:**
  - **Objects:**
    - the light, the emitter (with `upcast = true`) and the van are created with `world.createObject`. Each module's `setup` writes only its fields (`heli.lua`'s `FIELDS` and `flareType`, `heliSound.lua`'s `FIELDS`, `heliVan.lua`'s shape, paint, collision and decal fields);
    - the emitter's `setPosition` and `play`, and the van's `setScale`, are called by the module on the returned object, right after `createObject` returns, as today;
    - the warm-up copy uses `world.warmObject`;
    - every delete and leftover sweep uses `world.removeObject(name)`. The van's fresh-load sweep also removes `cnr_heli_van_warm`.
  - **Files:**
    - the model copy uses `world.writeFile(path, text, { keep = true, mkdir = M.DIR })`;
    - the sweep uses `world.sweepFiles(dir, M.PREFIX .. "*." .. ext, "^" .. M.PREFIX .. "[%d_]+%." .. ext .. "$", keep)` for `.dae` in `/temp/cnr` and `.cdae` in `/temp/temp/cnr`.
  - Other field writes and method calls on the objects stay in the modules.

- [ ] **Step 1: Write the tests.**
  - **`the rotor sound's repeated failed delete keeps its retry` (pin, `tests/test_heli_sound.lua:469`).**
  - **`a fresh load sweeps the warm-up name`:** an object named `cnr_heli_van_warm` left from before is removed on the van's first leftover sweep.
  - **`after the registry reset no helicopter object remains`:** start a helicopter round, then run `world.reset()` without the game's cleanup. No `cnr_heli_*` object remains.
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pin.
- [ ] **Step 3:** Switch the three modules.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_helicopter` and `3b_unload` byte-identical.
- [ ] **Step 5: Commit** `Client: helicopter objects and model files through arcade.world`.

### Task 14: `traffic` and the round-car list

**Files:**
- Move: `copsAndRobbers/traffic.lua` → `client/lua/ge/extensions/arcade/traffic.lua`
- Create: `client/lua/ge/extensions/arcade/carUtil.lua` (`serverVid`, `ownVehicle` and `uprightRotation`, copied from `copsAndRobbers/game.lua:9-26`)
- Modify: `arcade.lua`, `copsAndRobbers.lua:343,382,388,419-424,440,678,746,883,893,907,921,926,939,959,1038,1066,1076-1077,1107,1201-1217`, `tests/condition_names_test.sh`
- Test:
  - move the client cases of `tests/test_traffic.lua`;
  - migrate the `tests/test_client.lua` traffic cases and the event-ownership case at `tests/test_arcade_client.lua:185`, where `cnr_trafficStart` and `cnr_roundCars` move to source `arcade`;
  - move `trafficStart` and `roundCars` to `arcade` in the `gameEvents` list of `checkHandlers` in `probes/playtest/suites/cnr_lib.lua` (`:162`), with a case in `tests/playtest_suites_test.lua` that runs that check against the new owners;
  - create `tests/test_two_sided_names.lua`.

**Interfaces:**
- **Produces, on `arcade.traffic`:** `release()`, `removeOwn()`, `stop()`, `setWeather(key)`, `weather()`, `objects()`, `step()`, `roundCar(pid)`, `roundCarOwners()` and `isTraffic(key)`.
  - `step()` runs today's `tick(clock.now())`. When that returns vids, it sends `cnr_trafficCars`, guarded like today's `sendServer` (`if TriggerServerEvent then TriggerServerEvent("cnr_trafficCars", jsonEncode({ vids = vids })) end`).
  - Notices go through `game.notify(text, "warn")`.
- **The manager handles:**
  - **`cnr_trafficStart`:**
    - ignored unless attached;
    - `local ok, held = call("trafficHeld")`;
    - when `ok` is false, the event is ignored;
    - otherwise `start(count, held == true, clock.now())`.
  - **`cnr_roundCars`:**
    - ignored unless attached;
    - copy the previous owners, then set the list;
    - then `call("onRoundCars", previous)`. The list stays updated even when the hook throws.
  - **`cnr_sky`:** `traffic.setWeather(conditions.weather())` after `conditions.apply`, before `onSky`.
- **The game:**
  - attaches these hooks:
    - `trafficHeld = function() return not runnerOut end`;
    - `onRoundCars(previous)`: today's comparisons (`main:1206-1216`). It reads `previous[tostring(pid)]` and `previous[tostring(runnerId)]`, because the owner map uses string keys (`traffic.lua:148-151`);
    - `notify = function(text, tone) hudfeed.event(text, clock, tone) end`;
  - stops registering the two events and stops sending `cnr_trafficCars`;
  - its `onSky` drops its `setWeather` line;
  - `traffic.label` becomes a local `trafficLabel` in `copsAndRobbers.lua`'s board code, and its tests move with it.
- **The names checker:**
  - scanning for game words now uses the masked remainder (with allowed literals removed), the same masking the `cnr` scan uses;
  - a new self-test shows that a forbidden identifier beside an allowed literal is still rejected (`log("cnr_trafficCars", runnerState)`).

  This doesn't weaken the check. It makes the spec's allowed literals, such as the app ids and the teleport notice, usable, while every identifier is still checked.
- **Names test:** add `cnr_trafficStart`, `cnr_roundCars` and `cnr_trafficCars`.
- **Resets:**
  - `leave()` is today's `stop()`, which deletes traffic, clears tags and empties the round-car list, plus `held = false`;
  - `reset()` adds clearing `lastHold`, `lastReport`, `lastLights`, `lastTags`, `startedAt` and `cleanupUntil` to their initial values.

- [ ] **Step 1: Write the tests.**
  - **`cnr_trafficStart is ignored without hooks`.**
  - **`a missing or throwing trafficHeld ignores the event`.**
  - **`cnr_roundCars is ignored without hooks`:** an empty list then clears no tags.
  - **`onRoundCars gets the previous owners`.**
  - **`a throwing onRoundCars still updates the list`.**
  - **`a missing notify drops the notice and logs it`.**
  - **`the manager sends cnr_trafficCars at the traffic step`.**
  - **`the board shows the traffic label` (pin, moved).**
  - **`arcade.traffic and arcade/traffic are different modules`,** in `tests/test_two_sided_names.lua`: both requires run in one process, and each returns a table from its own side's folder, checked through `debug.getinfo` on one of its functions.
  - **The names-checker self-test** above.
  - **Traffic leave and reset,** as in the Part C list.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module, add `carUtil`, the handlers and hooks, and the checker change, then switch the call sites.
- [ ] **Step 4:** Run `make test`, `bash tests/condition_names_test.sh` and the trace gate. Expect PASS and no diff.
- [ ] **Step 5: Commit** `Client: traffic and the round-car list move to arcade.traffic`.

### Task 15: `tags`

**Files:**
- Move: `copsAndRobbers/hiding.lua` → `client/lua/ge/extensions/arcade/tags.lua`
- Modify: `arcade.lua`, `copsAndRobbers.lua:950-973,679-680,1368`
- Test: move `tests/test_hiding.lua` to `tests/test_tags.lua`; migrate the hiding cases in `tests/test_arcade_client.lua`. The fresh-module probe at `tests/test_arcade_client.lua:293-310` and the no-manager gate's `copsAndRobbers/hiding` check (`:364`) switch to `copsAndRobbers/hudfeed`, which stays a game module.

**Interfaces:**
- **Produces:** `arcade.tags = { set(target), tick(), unload() }`.
  - `tick` reads `clock.now()`.
  - `target` is `{ keys, vids }` or nil.
  - `unload()` is today's `hiding.unload()`: clear, unwrap, and reset `drawFailed`.
- **The game keeps calling at today's points:**
  - `arcade.tags.unload()` first in its unload (`main:1368`), where `hiding.unload` runs today;
  - `arcade.tags.set(nil)` in `endRound`, where `hiding.clear()` runs today (same effect).

  It keeps `copHidingSets`, `hidingTarget`, `hidingBuiltAt` and the `runnerShown` rule.
- **Resets:**
  - `leave()` is today's `clear()`, and keeps the pass-through wrapper;
  - `reset()` is today's `unload()`, plus `lastTick = -math.huge`.

  Both are idle after the game's calls.
- **Names test:** add `cnr_hiding`.

- [ ] **Step 1: Write the tests.** The moved tests stay, plus:
  - **`tags reset unwraps the minimap`**;
  - **`tags leave keeps the wrapper installed`**;
  - **`tags reset is idle after the game's unload`**.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_tags` and `3b_unload` byte-identical.
- [ ] **Step 5: Commit** `Client: name tags and the minimap wrapper move to arcade.tags`.

### Task 16: `locks`

**Files:**
- Move: `copsAndRobbers/inputs.lua` → `client/lua/ge/extensions/arcade/locks.lua`
- Modify: `arcade.lua`, `copsAndRobbers.lua` (every `inputs.` site, `updateLightsAndPatch` at `main:874-885`, `checkBinding`, the `setNotify` call at `main:1183`)
- Test: create `tests/test_locks.lua`; migrate the input, reset and patch cases in `tests/test_client.lua`

**Interfaces:**
- **Produces:** `arcade.locks`, with the functions in the interface summary.
  - **`lock(on, freeCam, spectator, aiCars)`:** drops the `requestReset` argument. The reset hooks call `call("requestReset", kind)`. When `ok` is false, the reset is refused (nothing happens), and a throw is logged by `call`.
  - **`patchStep() -> due`:**
    - returns false unless `active()` or `spectating()` returns true and the 2 s interval (`VEHICLE_PATCH_INTERVAL`) has passed;
    - when due and `active()` is true, it sends `VEHICLE_PATCH` to the seated own car (`carUtil.ownVehicle()`) and records the id;
    - returns `due`.
  - **Notices:** through `game.notify(text, "warn")`, with today's texts.
  - **`forget(id)`:** drops a recorded patched car. The manager's destroyed and replaced callbacks always call it, whatever gap 4's verdict.
  - **Unlock:** with `GAP4_CONFIRMED`, unlock unpatches every recorded car that still exists. Otherwise it unpatches the seated car as today, and forgets the rest.
  - **`leave()`:** releases the four groups, restores every wrapped function and replaced global, and unpatches every recorded car still existing. It's idle when `held()` is false.
  - **`reset()`:** adds `lastVehiclePatch = -math.huge`.
  - **`held() -> boolean`:** whether a group is locked, a function is wrapped, or a car is patched.
- **The game:** its patch and light-bar step becomes `local due = arcade.locks.patchStep()`. When `due`, it runs today's light-bar lines (`main:879-881`), then `ai.lightsOn` and `ai.holdInputs`. The `requestReset` hook is already attached (Task 7).
- **Names test:** add `cnr_locked`, `cnr_resetKey`, `cnr_parts`, `cnr_lightbar` and `cnrOrig`, and the texts "Teleporting is disabled during a Cops and Robbers round", "You can't spawn a car while watching the AI" and "You can't remove a car while watching the AI".

- [ ] **Step 1: Write the tests in `tests/test_locks.lua`.**
  - **`a reset button calls the game's requestReset hook`.**
  - **`without hooks a reset button changes nothing`.**
  - **`a throwing requestReset hook refuses the reset and logs`.**
  - **`patchStep is due every two seconds while spectating but patches only while active`.**
  - **`unpatch skips a replaced car`.**
  - **`a destroyed car is forgotten whatever gap 4's verdict`.**
  - **`locks leave releases groups, globals and patches`.**
  - **`resetIsBound is published` (pin).**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module and switch every call site.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_runner_evolving` and `3b_cop_traffic` byte-identical.
- [ ] **Step 5: Commit** `Client: action locks, reset hooks and the recovery patch move to arcade.locks`.

### Task 17: `spectate`

**Files:**
- Move: `copsAndRobbers/spectator.lua` → `client/lua/ge/extensions/arcade/spectate.lua`
- Modify: `arcade.lua`, `copsAndRobbers.lua:163-191,297,299,366-417,400-404,661,667-669,836,1049-1058,1063,1081-1084,1100,1105-1120`
- Test: create `tests/test_spectate.lua`; migrate the `tests/test_client.lua` spectator, hitch, cycling and bystander cases, the event-ownership case for `cnr_parkBystanderCars`, and `parkBystanderCars` in `cnr_lib.lua`'s `gameEvents` list (with its suite-test case)

**Interfaces:**
- **Produces:** `arcade.spectate`, with the functions in the interface summary.
  - **`park(exclude)` and `removeExtras(roundId, exclude)`** keep today's `aiCars` argument as `exclude`, until Task 19.
  - **`carIds(owners, vehicles, exists)`** is today's.
  - **`seatAfterRound(wasSpectating)`**, only if Task 3.2 landed: the gap-2 line moves here. `restore()` records whether a parked car existed. When `wasSpectating` is true, none existed, and the seated car isn't own, this calls `commands.setFreeCamera()`. The game calls it at Task 3.2's point, right after `spectate.restore()`.
  - **`leaveWatched(isGameCar)`:** today's `leaveWatchedAI` (`main:187-191`). When `isGameCar(seatedId)` is true, it calls `commands.setFreeCamera()`.
  - **`restore()`:** calls `game.notify("Your car could not be put back", "warn")` itself when a car fails. The game's `restoreParkedCars` becomes a plain `spectate.restore()` call at its two sites.
  - **`restore()` and `drop()`** also clear the watched id, as `endRound` does today (`main:662`).
  - **`watchStep()`:** while `spectating()` returns true, keeps the watched id, as `main:1081-1084` does.
  - **`watchedName()`:** uses `call("carName", id)` in place of `ai.nameOf`.
  - **`bystanderParking() -> boolean`.**
  - **`stopBystander()`:** a plain flag clear, called where the game clears `parkingBystander` today (`main:297`, `main:661`).
- **The manager handles:**
  - **`cnr_parkBystanderCars`:** today's body (`main:406-417`).
    - It's ignored unless attached.
    - It does nothing unless `active()` and `spectating()` both return `ok` with `false`. A true or unavailable result does nothing.
    - The cleanup timer stays the game's until Task 19. The manager sets and clears it through the transitional hooks `scheduleCleanup()` and `cancelCleanup()`.
  - **Camera cycling:** today's `onVehicleCycleSwitchPerformedByUser` (`main:1113-1120`).
    - It uses `call("watchable")`, with `{}` when unavailable, and the manager's `watched()`.
    - It acts only for player 0 while `spectating()` returns true.
    - The transitional `vehicleCycled` hook is removed.
  - **The spawned and replaced callbacks** call `spectate.vehicleSpawned` and `spectate.forgetVehicle` directly, then `locks.forget` and `world.vehicleGone` for replaced. The transitional `vehicleSpawned` and `vehicleReplaced` hooks are removed.
  - **`onVehicleDestroyed`:** `spectate.forgetVehicle(id)` first, then the game's `vehicleDestroyed`, then `locks.forget` and `world.vehicleGone`.
- **The game:**
  - attaches `watchable = roundCarIds` (which keeps its sort and calls `arcade.spectate.carIds`), `carName = ai.nameOf`, and the two transitional cleanup hooks;
  - calls `spectate.hitchStep(dtSim or dtReal or 0)` at `main:1063` and `spectate.watchStep()` at `main:1081`;
  - calls `spectate.leaveWatched(ai.nameOf)` where it calls `leaveWatchedAI()` today;
  - its car-cleanup branch reads `spectate.bystanderParking() or spectating`;
  - its placement completion calls `spectate.removeExtras(p.gameId, ai.objects())`;
  - `parkingBystander` leaves the game.
- **Resets:**
  - `leave()` drops the parked record and the hitch restore, and clears the bystander flag;
  - `reset()` adds `hitchWait = 0` and clears the watched id.
- **Names test:** add `cnr_spectate` and `cnr_parkBystanderCars`.

- [ ] **Step 1: Write the tests.**
  - **`cnr_parkBystanderCars is ignored while active, spectating, or with a missing or throwing hook`.**
  - **`bystander parking on then off restores and warns through notify`.**
  - **`cycling uses watchable and leaves the free camera on an empty list`.**
  - **`cycling ignores other local players`.**
  - **`leaving a watched AI car switches to the free camera` (pin).**
  - **`a missing or throwing watchable cycles through an empty list`:** the free camera is still left.
  - **`a missing or throwing carName falls back to the owner's name`.**
  - **`a dropped spectate notice is logged`.**
  - **`round end clears the watched id` (pin).**
  - **`spectate leave drops parked cars without restoring them`.**
  - **`the destroyed callback runs spectate, the game hook, locks, then world, in that order`.**
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Move the module, add the handler, cycling and hooks, and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_spectator` and `3b_bystander` byte-identical.
- [ ] **Step 5: Commit** `Client: parked cars, hitches and camera cycling move to arcade.spectate`.

### Task 18: `cars` — the car tools

**Files:**
- Create: `client/lua/ge/extensions/arcade/cars.lua`
- Move: `copsAndRobbers/modes.lua` → `client/lua/ge/extensions/arcade/carModes.lua`
- Modify: `arcade.lua` (`vehicleModes`, `onVehicleResetted`, the destroyed callback and the `cnr_roundCars` handler call `cars`), `copsAndRobbers.lua:98-107,118-155,662,700-704,816-845,853-872,1122-1127,1176-1177,1215,1273-1278`
- Test: create `tests/test_cars.lua`; migrate the `tests/test_client.lua` placement, freeze, pose, reset and mode cases; add the `cars` case to `tests/test_two_sided_names.lua`
- **Playtest dependency:**
  - `probes/playtest/suites/cnr_lib.lua` places the player's car in its own round, straight after release, and relies on today's reset guard: the last pose, `POSE_JUMP` and the 2 s suppression after a teleport;
  - `settle` fails a leg with "placement did not hold" when a car ends up more than 5 m from its spot;
  - `cars.teleport`, `cars.nativeReset` and the pose tracking keep that guard and its timing exactly.

**Interfaces:**
- **Produces, on `arcade.cars`:**
  - **`placeRound(model, opt, pos, rot, initialGrid, current, opts) -> id | nil`:** today's `placeVehicle` from `local veh` on (`main:136-154`), without `groundSight`, the HUD text or the game's retire. It keeps today's two branches exactly:
    - **with `current`:** `rot = rot or carUtil.uprightRotation(current)`, `opt.rot = rot`, `core_vehicles.replaceVehicle(model, opt)`, then `teleport(veh, pos, rot)` only when `initialGrid and veh and pos`;
    - **without:** when `initialGrid`, `opt.pos, opt.rot = pos, rot`. Then `core_vehicles.spawnNewVehicle(model, opt)`, with no teleport.

    On success it cancels the cleanup timer (through the `cancelCleanup` hook until Task 19), records the round car with lifetime `"round"` and `opts.practice`, clears the retired record, and records the pending placement `{ at = now + 0.5, pos, rot, id, model }`. When `initialGrid`, `pos` and `rot` are nil, as at `main:153`. It returns nil on failure.
  - **`placementStep() -> events`:** today's `updatePendingPlacement` (`main:816-845`), returning a list (possibly empty) of the events that happened in this one call, in order:
    - **first due:** it teleports to the pending pose, restores modes (`carModes.restoreCommand(carModes.forModel(state, model))`) through `queue`, sets the modes hold, and adds `{ kind = "placed", id }`;
    - **server id present** (in the same call when BeamMP already has it, as it always does in the fakes): it ends the placement and adds `{ kind = "registered", id, vid }`;
    - **car gone:** it calls `retire(id)` and returns `{ { kind = "missing", id } }`.

    The game handles every event in the list in order, within the same frame, so `cnr_myVehicle` stays in today's frame.
  - **`pending()`, `placing()` and `roundCar()`:** a placement is pending; pending and not yet teleported; and today's `roundVehicle()`.
  - **`cancelPlacement()`:** one plain assignment that drops the pending placement, and can't throw.
    - The round car's id stays recorded (`placeRound` records it as soon as the spawn returns), so `endRound()` can still unfreeze that car.
    - From this task, `endRound`'s prelude calls `cars.cancelPlacement()` in place of `pendingPlacement = nil` and `personalCarId = nil`.
    - Task 9's `wasFrozen`, `roundId` and unfreeze lines give way to `cars.endRound()` at `main:700`.
  - **`retire(id, practice)`:** today's `retireRoundCar` (`main:124-130`):
    - forget the round car and the pending placement;
    - when `active()` returns true and `practice` isn't true, record `retired = { id, key = traffic.roundCar(own pid) }` and schedule cleanup (through the `scheduleCleanup` hook until Task 19);
    - `practice` defaults to the flag recorded by `placeRound`. The game passes its current `drivingPractice` after a failed spawn, as today (`main:126`, `main:147`).
  - **`adoptReplacement() -> id | nil`:** today's `replacementRoundId` (`main:1037-1043`), with the retired check. When it finds an id, it records that car as the round car. The game's cleanup loop calls it in place of `personalCarId = replacementRoundId()` until Task 19 moves the loop.
  - **`endRound()`:** today's `main:700-704` and the retired clear at `main:662`. Unfreeze the round car if frozen, then forget the round car, the pending placement, the last pose and the retired record. The game calls it at `main:700`.
  - **Freeze, teleport and the per-frame steps:**
    - `freeze(on)` is today's `setFreeze`, and `frozen()` reads the flag;
    - `teleport(veh, pos, rot)` is today's, with the 2 s suppression and the last pose;
    - `ownCarStep()` is today's `updateOwnCar`, gated by `active()`;
    - `nativeReset(id)` is today's `onVehicleResetted`, gated by `active()`;
    - `modesStep()` is today's `updateModes`, gated by `active()`;
    - `vehicleModes(data)` is today's `M.vehicleModes`, writing `/settings/cnr_vehicle_modes.json` (with the leading slash, `modes.lua:3`). The game's `roundModel` reaches it as the model recorded by `placeRound`. `cars` reads the file once, when the manager loads. Today the game reads it at its load (`main:1176-1177`). The read makes no effect, and the state now outlives a game unload, as the spec's ownership table says.
  - **`spawn(model, opt, lifetime) -> veh | nil`:** `lifetime` is `"round"` or `"disposable"`. It records disposable ids.
  - **`delete(id)`:** a deletion the game asked for. It drops the record, and the engine callback reaches the game's hook.
  - **`queue(car, cmd)`:** `car` is an object or an id. Nothing happens if the car is gone. No check against the round-car list.
  - **`enter(veh)`:** today's `enterCar`.
- **The manager:**
  - `onVehicleResetted` calls `cars.nativeReset`. The transitional `vehicleResetted` hook is removed;
  - `arcade.vehicleModes` calls `cars.vehicleModes`. The transitional `vehicleModes` hook is removed;
  - the destroyed callback runs `spectate`, then the game hook (`ai.destroyed` only), then `cars.retire(id)` if `id` is the round car, then `locks` and `world`;
  - the `cnr_roundCars` handler clears the retired record when the own round-car key changed (today's `main:1215`), before calling `onRoundCars`.
- **Resets:**
  - `leave()` unfreezes and forgets the round car (never deletes it), deletes disposable cars, and clears the pending placement and the retired record;
  - `reset()` adds `suppressResetUntil = 0`, `lastFreezeAssert = 0`, `modesHoldUntil = 0` and `lastModesCapture = 0`.
- **The game:**
  - keeps `rebuildId`, `role`, `drivingPractice`, `roundModel`, `roundConfig`, `roundColor` and `lightsPlaced` (until Task 22);
  - its `placeVehicle` keeps `groundSight.replaced(role)` and the options. It records `pendingRebuild = rebuildId`, calls `cars.placeRound(..., { practice = drivingPractice })`, and on nil calls `cars.retire(previousId)` and posts "Could not spawn your round car";
  - its placement handling loops over the events in order:
    - **`placed`:** sets `lightsPlaced = true`;
    - **`registered`:** `spectate.removeExtras`, the cleanup timer, the pending AI setup, then `cnr_myVehicle` with `pendingRebuild`;
    - **`missing`:** posts its notice;
  - its car-cleanup loop uses `cars.roundCar()` and `cars.adoptReplacement()`, keeping its own timer until Task 19;
  - `onRoundCars` drops its `retiredCar` line;
  - `M.vehicleModes` and the game's `onVehicleResetted` are removed.
- **Names test:** add `/settings/cnr_vehicle_modes.json`.

- [ ] **Step 1: Write the tests in `tests/test_cars.lua`.**
  - **`initial-grid placement teleports a replaced car and spawns a new one at its pose` (pin):** the exact calls for both branches, as in `3b_no_car`.
  - **`a round car is unfrozen and kept on leave`.**
  - **`round end unfreezes and forgets the round car` (pin).**
  - **`a practice round car is not retired with a cleanup` (pin).**
  - **`queue reaches a car that is no longer a round car`.**
  - **`teleport suppresses a native reset for two seconds` (pin).**
  - **`vehicle modes are captured and restored per model` (pin, moved).**
  - **`arcade.vehicleModes changes nothing without hooks`.**
  - **`placement reports placed and registered in one call when the server id is already known`,** and **`placement reports registered on a later call when the server id arrives late`**.
  - **`placement reports missing when the car disappears`.**
  - **`a destroyed round car is replaced by the next round car` (pin, `tests/test_client.lua:5572`).**
  - **`a changed own round-car key clears the retired record` (pin).**
  - **`arcade.cars and arcade/cars are different modules`,** in `tests/test_two_sided_names.lua`.
- [ ] **Step 2:** Run the tests. Expect FAIL.
- [ ] **Step 3:** Implement `cars`, move `modes.lua`, and switch the game's placement, freeze, teleport, pose and mode code.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_cop_traffic`, `3b_runner_evolving` and `3b_no_car` byte-identical.
- [ ] **Step 5: Commit** `Client: round car tools move to arcade.cars`.

### Task 19: `cars` — users: cleanup timer, AI practice and the explosion

**Files:**
- Modify: `client/lua/ge/extensions/arcade/cars.lua`, `arcade/spectate.lua` (`park` and `removeExtras` lose `exclude` and skip disposable cars), `arcade.lua` (bystander parking calls `cars`), `copsAndRobbers.lua:59,151,193-219,384,412-414,661,713-722,1037-1060`, `copsAndRobbers/ai.lua`
- Test: `tests/test_cars.lua`; migrate the `tests/test_client.lua` AI, cleanup and catch cases

**Interfaces:**
- **Consumes:** Task 18's `cars`.
- **Produces, on `arcade.cars`:**
  - `scheduleCleanup()` (timer = now + 1), `cancelCleanup()` and `cleanupPending() -> boolean`;
  - **`cleanupStep(practice)`:** today's `updateCarCleanup` (`main:1045-1060`).
    - The parking branch runs when `spectate.bystanderParking()` or `spectating()` returns true.
    - The active branch uses `adoptReplacement()` and `spectate.removeExtras`.
    - With `practice` and no round car, it stops the timer.
  - `placeRound`, `retire` and the manager call the timer directly. The transitional `scheduleCleanup` and `cancelCleanup` hooks are removed.
- **Disposable records:**
  - the destroyed and replaced callbacks drop a disposable id when its car goes, so a later reset can't delete a different car that reuses the id;
  - only reset-time deletions of disposable cars skip the game's hook. `leave()` records those ids in `selfDeleted`. When the destroyed callback sees an id in `selfDeleted`, now or after the reset returns, it drops the id and skips `vehicleDestroyed`;
  - every other deletion reaches the hook as today: parking, extra-car removal, and `cars.delete` asked for by the game;
  - the game's own AI records keep a car id that was replaced in place, as today. That's existing behaviour, filed as [#132](https://github.com/softbody-arcade/cops-and-robbers/issues/132), and isn't changed here. The manager's disposable record is dropped on replace, so the manager's own reset can't delete the replacement.
- **`ai.lua`:**
  - every `queueLuaCommand`, `spawnNewVehicle` and `delete` goes through `cars.queue`, `cars.spawn(model, opt, "disposable")` and `cars.delete(id)`, in the same order;
  - it reads `arcade.cars` at call time.
- **The explosion:** `onRoundEnd` resolves `caughtCar` before `endRound`, as today. It then calls `arcade.cars.queue(caughtCar, "fire.explodeVehicle()")` at `main:722`.
- **The game:**
  - `nextCarCleanup` leaves the game;
  - `onSetupAI` reads `not cars.cleanupPending()`;
  - spectator entry calls `cars.scheduleCleanup()`;
  - `endRound` calls `cars.cancelCleanup()` at today's point;
  - the placement completion calls `cars.scheduleCleanup()`;
  - its `ai.objects()` argument to `spectate` calls is dropped.
- **Resets:** `leave()` also cancels the timer, as the spec's `spectate` row says. `reset()` has no new timestamps.

- [ ] **Step 1: Write the tests.**
  - **`AI practice cars are deleted by the manager's leave when the game's cleanup throws`,** with the destroyed callback arriving both during `leave` and after it returns. Neither reaches `vehicleDestroyed`.
  - **`a disposable record is dropped when its car is destroyed`:** destroy an AI car externally, spawn a new car that reuses the id, then run `leave()`. The new car isn't deleted.
  - **`a disposable record is dropped when its car is replaced in place`:** `onBeforeVehicleReplaced` with no destroyed callback, as the fixture at `tests/test_client.lua:4509` does, then `leave()`. The replacement isn't deleted.
  - **`a parked or extra car deletion still reaches the game's destroyed hook` (pin).**
  - **`the explosion reaches the runner's car after endRound` (pin).**
  - **`AI setup waits while a cleanup is pending` (pin).**
  - **`extra own cars are removed and AI cars are kept` (pin).**
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pins.
- [ ] **Step 3:** Implement the timer, the cleanup step and the disposable records, and switch `ai.lua`, the explosion and the game's timer uses.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_spectator`, `3b_explosion` and `3b_bystander` byte-identical.
- [ ] **Step 5: Commit** `Client: AI cars, the explosion and car cleanup go through arcade.cars`.

### Task 20: The light bar through `world`

**Files:**
- Modify: `copsAndRobbers.lua:25,683-684,874-885`
- Test: `tests/test_client.lua` (the light-bar signal cases); `tests/test_own_lights.lua` (the signal choice stays the game's)

**Interfaces:**
- **Consumes:** `world.setVehicle`, `clearVehicle`, `undoVehicles` and `forgetVehicles`, and `cars.queue`.
- **Produces:**
  - **In the patch step (when `due`):**
    - a cop's signal goes through `world.setVehicle(own, "lightbar", cmd, "electrics.set_lightbar_signal(0)")`, where `cmd` is `SIREN_ON` or `LIGHTS_ONLY`, as today;
    - the runner's forced off is `cars.queue(own, LIGHTBAR_OFF)`, with no entry.
  - **In `endRound`:**
    - for a cop, or for any active role if Task 3.1 fixed gap 1, `world.clearVehicle(own, "lightbar", "electrics.set_lightbar_signal(0)")` at today's point;
    - then `world.undoVehicles("lightbar")` with `GAP4_CONFIRMED`, otherwise `world.forgetVehicles("lightbar")`;
    - `undoVehicles` sends to cars in ascending id, the order Task 3.4 recorded.

    If Task 3.4 added a separate light-bar switch-off for gap 4, this replaces it.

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
- Modify: `arcade.lua` (the `ui` setting part and `lightningStep`), `copsAndRobbers.lua:81,1088,1178-1180,1315-1321`
- Modify: `probes/playtest/suites/cnr_lib.lua`:
  - the preflight reads `copsAndRobbers.prefs` (`:683`), which the game doesn't export, so it always falls back to the file. It switches to `arcade.prefs.values()`, keeping the file fallback;
  - the reload area requires `copsAndRobbers/playerSettings` (`:909`). It switches to `arcade.prefs` for the file path and the read.

  Their fakes in `tests/playtest_suites_test.lua` follow.
- Test: move `tests/test_player_settings.lua` to `tests/test_prefs.lua`; migrate the `tests/test_client.lua` settings cases
  - the moved cases call `load(decoded)` and `set(prefs, key, value)` today (`tests/test_player_settings.lua:14` on);
  - each becomes a fresh `prefs` instance fed the same decoded table, with `declare` of the game's five keys, then `set(key, value)` and `values()`;
  - every expected value and return stays.

**Interfaces:**
- **Produces, on `arcade.prefs`:**
  - **`declare(keys)`:** `keys` maps each name to `{ default = v }` or `{ default = v, choices = { ... } }`. The game declares `siren`, `beam`, `sound` and `model` (booleans, with defaults false, true, true and true) and `route` (`always`, `sight` or `never`, default `sight`);
  - **`values() -> table`:** the live flat table, the same table on every call. It holds the three global keys from load, and the game's five once declared.
- **Manager-only:** `load()` reads the file at manager load. `set(key, value) -> changed` validates as today and writes the file.
- **Raw values:**
  - keys in the file that aren't global or declared are kept as raw values and written back unchanged;
  - a declared key's raw value is validated at `declare`, falling back to its default as today;
  - the write is today's call, `jsonWriteFile(FILE, table, true)`, where the table holds the eight known keys plus the raw unknown ones. With no unknown keys, the table equals today's, so the engine writer produces today's bytes.
- **`arcade.ui`'s setting part:** when `prefs.set(msg.key, msg.value)` reports a change, the file is written, and `conditions.hideLightning()` is called when `lightning` turned off. Then the game's hook runs with `changed` set to the result.
- **`conditions.lightningStep()`** reads `prefs.values().lightning ~= false`. The game calls it without an argument.
- **The game:**
  - declares its keys at attach, before reading `values()`;
  - its `ui` hook's setting branch runs `hudfeed.settings(prefs)` and the model prepare when `changed`. `hudfeed.pushNow()` follows the branch for every `setting`, changed or not, as today (`main:1336`);
  - `prefs` in the game is `arcade.prefs.values()`.
- **Resets:** none. `prefs` outlives a game unload, and isn't added to `resets`.
- **Names test:** add `settings/cnr_settings.json`.

- [ ] **Step 1: Write the tests in `tests/test_prefs.lua`.**
  - **`a file written by today's code reads back the same values`.**
  - **`a change passes jsonWriteFile today's path, table and pretty flag`:** compare with a fixture of today's `playerSettings.load` result plus the change.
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
- Create: `client/lua/ge/extensions/arcade/lights.lua`, from `copsAndRobbers/ownLights.lua`'s headlight and sync parts. The light-bar constants and `lightbarSignal` stay in the game's `ownLights.lua`.
- Modify: `arcade.lua`, `arcade/cars.lua` (calls `lights.placed()` at first placement and stops returning `placed`), `copsAndRobbers.lua:85-86,341-342,676,887-908,1079-1080`
- Test: split `tests/test_own_lights.lua`; the headlight and sync cases move to `tests/test_lights.lua`

**Interfaces:**
- **Produces, on `arcade.lights`:**
  - **`startRound()`:** `state = new(prefs.values().headlights)` and `placedFlag = false`;
  - **`stop()`:** `state = nil`;
  - **`headlightStep()`:** today's `updateOwnLights`, gated by `active()` and `not cars.pending()`;
  - **`syncStep(extraCars)`:** today's `updateLightSync`, gated by `active()` or `spectating()`. It sends to the seated own car only while `active()`, then to each `extraCars[i].obj` (the game passes `ai.objects()`), then to traffic.
- **Manager-only:** `placed()`. `cars` calls it at first placement, in place of the game's `lightsPlaced = true`. The `placed` event stays in `placementStep()`'s list, so Task 18's test keeps its assertion. The game ignores it from now on, and its `lightsPlaced` goes away.
- **Resets:**
  - `leave()` forgets the state;
  - `reset()` adds `lastLightsCheck = 0`, `lastLightSync = 0` and `lightSyncCount = 0`.
- **Names test:** add `cnrLightSync`.

- [ ] **Step 1: Write the tests.**
  - **`headlights follow the global setting at night` (pin, moved).**
  - **`the light sync order is own car, the passed cars, then traffic` (pin).**
  - **`first placement turns headlights on without waiting a second` (pin).**
  - **`lights reset clears the sync timestamps`.**
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pins.
- [ ] **Step 3:** Create the module and switch the call sites.
- [ ] **Step 4:** Run `make test` and the trace gate. Expect PASS, with `3b_cop_traffic` byte-identical.
- [ ] **Step 5: Commit** `Client: own headlights and the light sync move to arcade.lights`.

### Task 23: `apps`

**Files:**
- Move: `copsAndRobbers/apps.lua` → `client/lua/ge/extensions/arcade/apps.lua`, and `copsAndRobbers/placement.lua` → `client/lua/ge/extensions/arcade/placement.lua`
- Modify:
  - `arcade.lua` (`onGameStateUpdate`, `onWorldReadyState`, the attach start-up, and the `ui` parts for `toggleApp` and `help`);
  - `copsAndRobbers.lua:35,80,303,557-576,605-622,695-696,1160,1181-1182,1322-1332,1377-1382`;
  - `copsAndRobbers/hudfeed.lua` (its `apps` uses);
  - `copsAndRobbers/game.lua:33-35` (`clearRoute` removed).
- Test: move `tests/test_placement.lua`; migrate the `tests/test_client.lua` app cases (including the `env.M.onGameStateUpdate` calls such as at line 550, which become `env.engineHook`); create `tests/test_apps.lua`

**Interfaces:**
- **Produces, on `arcade.apps`:** the functions in the interface summary.
  - **`update()`** reads `clock.now()`.
  - **`close(name, dismissed)`** keeps today's second argument (`hudfeed.lua:199`).
  - **`helpSeen()`** keeps today's behaviour (`main:614-616`): it reads `settings/cnr_help_seen.json` on each call while the flag is false, and caches only a true result.
  - **`setRoute(target)` and `clearRoute()`** wrap `pcall(core_groundMarkers.setPath, target)` and `pcall(core_groundMarkers.setPath, nil)`, guarded by `core_groundMarkers` existing, and record whether a route is drawn.
  - **`leave()`** is published so the game keeps calling it at `main:1160`.
- **Manager-only:** `refreshApps()`, `start()`, `layoutChanged()`, `markHelpSeen()` (writes `{ seen = true }` and caches true) and `pending() -> list`.
- **Start-up:**
  - `game.attach(hooks)` runs the reset, the condition reset and the clock reset, stores the hooks, then calls `apps.refreshApps()` and `apps.start()`, matching today's order at `main:1181-1182`. The game no longer calls them;
  - the engine hooks `onGameStateUpdate` and `onWorldReadyState` (state 2) live in `arcade.lua`, and act only while attached.
- **Pending layout operations:**
  - `placement.leave` returns a list of failed operations, `{ kind = "remove" | "resetCopy" | "removeUserFile", layout, data }`;
  - today's checks decide each one. A throw, or a save that doesn't read back as written, counts as failed;
  - `removeUserFile` reports its result instead of swallowing it;
  - `apps.leave()` keeps that list per layout, and the next `leave()` or `reset()` retries each operation with today's checks;
  - a comparison that fails because the player edited the layout counts as done;
  - at manager unload, after the last reset and before module clearing, each `apps.pending()` entry is logged with the `arcade` tag.
- **`arcade.ui` parts:**
  - `toggleApp`: `apps.toggle(msg.name)`;
  - `help`: `apps.open("howto")` when `msg.open == true`, otherwise `apps.close("howto")` and `apps.markHelpSeen()`.

  Then the game's hook does `hudfeed.help(...)` and `pushNow`.
- **Resets:**
  - `leave()` is today's `apps.leave()`, plus clearing a drawn route. It's idle when not loaded, no route is drawn and nothing is pending. After the game's own call at `main:1160` and its `clearRoute` in `endRound`, it's idle;
  - `reset()` adds `lastPlacementCheck = 0` and `forcedCheckAt = nil`.
- **The game:**
  - its `cnr_mode` handler uses `arcade.apps.helpSeen()` and `open("howto")`;
  - `onLastSeen` and `endRound` use `setRoute` and `clearRoute`;
  - `leaveServer` calls `arcade.apps.leave()` at today's point;
  - the game no longer exports `onGameStateUpdate` or `onWorldReadyState`.
- **Names test:** add the five app ids, their folder names, `cnrAutoPlaced`, `settings/cnr_app_placements.json` and `settings/cnr_help_seen.json`.

- [ ] **Step 1: Write the tests in `tests/test_apps.lua`.**
  - **`a failed layout removal is retried at the next reset`.**
  - **`an edited layout counts as removed`.**
  - **`a failed user-file removal stays pending`.**
  - **`an unresolved layout removal is logged when the manager unloads`,** including a save that silently didn't take.
  - **`apps leave is idle with nothing placed and nothing pending`.**
  - **`attach places the apps after the reset`:** an attach during a session with apps placed takes them out first, then places them once.
  - **`help is read again while not seen` (pin).**
  - **`the route is cleared by apps leave`.**
- [ ] **Step 2:** Run the tests. Expect FAIL, except the pin.
- [ ] **Step 3:** Move the modules, add the pending list, the start-up, the engine hooks and the bridge parts, and switch the call sites.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and the trace gate. Expect PASS, with `3b_apps`, `3b_unload`, `mission_end` and `server_leave` byte-identical.
- [ ] **Step 5: Commit** `Client: app placement, layouts, the help flag and the route move to arcade.apps`.

## Part D: checks, safety net and release

### Task 24: No direct world changes, contract and packaging checks

**Files:**
- Create: `tests/test_no_world_changes.lua`, `tests/package_contents_test.sh`
- Modify: `tests/condition_names_test.sh` (final list), `.github/workflows/ci.yml` (the `package` job runs `bash tests/package_contents_test.sh` after `make package`; the job name is unchanged, so the rulesets don't change)

**Interfaces:**
- **Produces:**
  - **The world-change test** reads every file under `client/lua/ge/extensions/copsAndRobbers/` and `copsAndRobbers.lua`, with comments and strings masked as `condition_names_test.sh` masks them. It fails on each direct call the spec lists under "No direct world changes":
    - `createObject`, `registerObject`, `MissionGroup` and `delete`;
    - `queueLuaCommand` and `queueAllObjectLua`;
    - the spawn, replace, clone and remove functions of `core_vehicles`, `spawn.safeTeleport`, `setClusterPosRelRot` and `be:enterVehicle`;
    - `setFreeCamera` and `setGameCamera`;
    - `core_input_actionFilter`, and writes to `resetGameplay`, `teleportToLastRoad` and `teleportToPoi`. That includes `rawset(_G, "resetGameplay", ...)` and bracket assignments with a literal key, which the checker reads before masking strings. Today's `rawset` form (`inputs.lua:170`) is a rejected self-case;
    - `hideNametag`, `drawOtherVehicles` and `activeVehiclesIterator`;
    - `gameplay_traffic` and `setDynDataFieldbyName`;
    - `ui_appLayouts`, `saveLayout`, `setCurrentLayout`, `resetLayout` and `core_groundMarkers`;
    - `extensions.hook`;
    - `writeFile`, `jsonWriteFile`, `FS:removeFile`, `FS.removeFile` and `directoryCreate`;
    - `require("arcade/`.

    A call reached through a service table (`world.createObject`, `arcade.cars.queue`) passes.
  - **Allowed:**
    - `extensions.load("freeroam_facilities")` and `extensions.load("freeroam_gasStations")`;
    - field writes and method calls on registry objects (`setField`, `setPosition`, `play`, `setVolumePitchCT`, `setScale`);
    - `debugDrawer`, `loadJsonMaterialsFile`, `guihooks.trigger` and `TriggerServerEvent`;
    - the reads listed in the spec.
  - **The transitional-hook check:** the hook table the game attaches has no `vehicleModes`, `vehicleSpawned`, `vehicleReplaced`, `vehicleResetted`, `vehicleCycled`, `scheduleCleanup` or `cancelCleanup`.
  - **`tests/package_contents_test.sh`:** lists `dist/Client/CopsAndRobbers.zip` with `unzip -Z1`, and fails unless:
    - each new `lua/ge/extensions/arcade/` module is present: `world`, `traffic`, `tags`, `locks`, `spectate`, `cars`, `carModes`, `carUtil`, `prefs`, `lights`, `apps`, `placement`, `game`, `clock` and `resets`;
    - none of the moved `copsAndRobbers/` modules remain: `traffic`, `hiding`, `inputs`, `spectator`, `modes`, `playerSettings`, `apps` and `placement`.

- [ ] **Step 1: Write the world-change test's self-cases:**
  - one rejected case per listed call, including the `pcall(FS.removeFile, FS, path)` form (`apps.lua:80`);
  - one accepted `world.createObject` case.

  Then run it over the real files. Expect PASS if Tasks 12 to 23 were complete. Any FAIL names a call to move through its service before this task ends.
- [ ] **Step 2: Contract checks:**
  - no `copsAndRobbers/` file requires `arcade/`, and `arcade/` requires no `copsAndRobbers/` module. Both are in `condition_names_test.sh`. Confirm both directions run over the final file set;
  - the transitional-hook check.
- [ ] **Step 3:** Run `make package && bash tests/package_contents_test.sh`. Expect PASS. Then add the line to the CI `package` job.
- [ ] **Step 4:** Run `make test`. Expect PASS.
- [ ] **Step 5: Commit** `Tests: no direct world changes from game code, contract and package contents`.

### Task 25: Safety-net tests

**Files:**
- Create: `tests/test_safety_net.lua`

**Interfaces:**
- **Consumes:** every service's `leave()` and `reset()`, and the reset points from Task 9.
- **Produces:** the spec's safety-net assertions, observed only through the engine fakes (objects, commands, globals, layouts and triggers), never through service internals.
- **How the failure is injected:**
  - the game's cleanup throws through a real operation after `endRound`'s prelude. The test replaces `require("copsAndRobbers/groundSight").configure` with a function that throws, so the round flags are already clear and every later cleanup step is skipped;
  - **a second form,** for the "hook throws outright" cases, is installed at registration, never by re-attaching (which would run the resets first). On this branch a `beforeLoad` wraps `arcade.game.attach`, so the stored `missionEnd` or `serverLeave` throws before calling anything. On the baseline revision, the same wrapper replaces the game's `onClientEndMission` or `onBeamMPServerLeave` export;
  - each test asserts that the resources it checks afterwards are present immediately before the failing call: objects, traffic, hidden tags, groups, patches, the route, the frozen round car and the light-bar signal.

- [ ] **Step 1: Write the tests.**
  - **`unloading arcade with a throwing game cleanup leaves nothing`:** a cop round with traffic, the helicopter, hidden tags, a drawn route and the cop's light bar. Afterwards:
    - no registry object remains, and the light-bar undo was sent;
    - no traffic remains, no tag is hidden, and the minimap is unwrapped;
    - every action group is released, every replaced global and wrapped function is restored, and each patched car got the unpatch;
    - no route is drawn, and no auto-placed app remains;
    - the round car is unfrozen and still exists;
    - the conditions are reset.
  - **`the same while spectating with a parked car`:** the parked record is dropped, and nothing is restored (#124).
  - **`the same while watching AI practice`:** the AI cars are deleted, and the game's destroyed hook isn't called for them.
  - **`mission end with a throwing cleanup runs leave and the next map stays clean`:** Task 9's next-map test, extended. After 10 s on the next map there is no `hideNametag` write, no traffic call and no minimap wrap.
  - **`server leave with a throwing serverLeave runs leave and the condition reset`.**
  - **`a game that unloads itself with a throwing cleanup runs the reset level`.**
  - **`re-attach after a long session runs every timer at its first eligible time`:**
    - with `arcade` loaded, run 10 000 s of `env.tick`, ending in an active runner round with a hidden cop. Observe a tags tick and a light sync near the end, so both timestamps are advanced on the old clock;
    - unload and load only `copsAndRobbers`, which detaches and re-attaches it while the manager's modules stay loaded;
    - start the same round on the new clock, then expect each first effect at its own eligible time:
      - the app placement check at 3 s (`PLACEMENT_DELAY`);
      - the tags tick within its first second. It's observed by the minimap wrap, a tick-only effect, because setting a target hides a tag on its own;
      - the light sync at 5 s (`SYNC_INTERVAL`).
- [ ] **Step 2: Show that the checks fail on today's code.**
  - Make a throwaway checkout of the commit before Task 7 with `git worktree add` in the scratchpad, copy the test file in, and run it there.
  - The observable assertions run unchanged, because they read only fakes. Record which fail there in the task report, then remove the worktree.
  - On this branch, run `lua tests/run.lua tests/test_safety_net.lua`. Expect PASS. A FAIL here is a bug in the service task that owns it, fixed in that service's module.
- [ ] **Step 3:** Run `make test` and the trace gate. Expect PASS and no diff.
- [ ] **Step 4: Commit** `Tests: the manager's safety net after a failed game cleanup`.

### Task 26: The release checks in the playtest areas, docs and release notes

**Where this differs from the spec:**
- The spec names one release suite, `cnr_110`. After #135 split the playtests into `cnr_lib` areas, the maintainer's direction (2026-11-29) is that #110's release checks go into the matching areas, so `cnr_all` and the area suites run them.
- A new area is added only for a topic no area covers.
- Only checks that need a second client stay standalone. They go into a release phase of `cnr_110_gaps`, which stays out of `cnr_all`, like `cnr_71`.

**Files:**
- Modify: `probes/playtest/suites/cnr_lib.lua` (the areas below, the new areas `traffic`, `locks` and `cars`, and their `when(...)` conditions).
- Create: `probes/playtest/suites/cnr_traffic.lua`, `cnr_locks.lua` and `cnr_cars.lua`, thin wrappers like `cnr_weather.lua`.
- Modify: `probes/playtest/suites/cnr_all.lua`, adding the three new areas before `mapchange`.
- Modify: `probes/playtest/suites/cnr_110_gaps.lua`:
  - its observations read the manager services (`arcade.traffic`, `arcade.spectate`, `arcade.locks`, `arcade.cars`), not the moved `copsAndRobbers/*` modules;
  - it gains a release phase for the two-client checks below.
- Modify:
  - `tests/playtest_suites_test.lua` (the new areas in `areaSuites`, the shape and regression cases below);
  - `probes/playtest/README.md` (table rows for the new area suites, and the release phase of `cnr_110_gaps`);
  - `docs/DEPENDENCIES.md`, where the upstream APIs move to `arcade/` modules (the `isTraffic` note at line 234 points at `arcade/traffic.lua`);
  - `docs/superpowers/specs/2026-11-28-client-split-3b-design.md` ("Behaviour change", with the final gap list from Task 2, and a line under "Where this differs from the authority" for the area split).

**Interfaces:**
- **Consumes:** `cnr_lib`'s building blocks:
  - `group` and `when`. A nested `when` keeps the outer condition;
  - `run`, `wait`, `ask`, `poll`, `awaitIdle` and `settle`, with its "placement did not hold" check;
  - `placeCars` and the fixed West Coast USA `SPOTS`, the one-round-per-placement flow, the sight recording, `freezeAI` and `cleanup`.
- **Produces:** the spec's twelve release checks, placed like this:
  - **existing areas:**
    - check 1 → `weather` (its #73 extension-loading step, with the ownership list Tasks 14 and 17 updated);
    - the parked-rig half of check 3 → `rig`;
    - check 7 → `night`;
    - check 8 → `helicopter`;
    - check 9 → `howtoplay`;
    - checks 10 and 11 → `reload`. A reload of `arcade` reads the settings file fresh, which stands in for a rejoin for check 10;
  - **new areas:** check 2 → `traffic`, check 5 → `locks`, check 6 → `cars`;
  - **the release phase of `cnr_110_gaps`:** the late-joiner half of check 3, check 4, and check 12's re-run of confirmed gaps 2 and 3b;
  - **check 12's solo gaps,** in the area of their topic, only for gaps Task 2 confirmed: gap 1 → `locks`, gap 3a → `traffic`, gap 4 → `locks`.
- **Every check:**
  - follows the shape rules in `tests/playtest_suites_test.lua`: a description on every step, no fixed wait over 5 s, specific descriptions for long steps;
  - uses `ask` only for what needs a human: something to see or hear, or what the second client shows;
  - reaches settings through `arcade.ui`, and uses `require` only for reads;
  - is undone by the library's `cleanup`, which this task extends where a check changes something new (`arcade` unloaded, the help flag file, a setting).

The checks, each with setup and pass condition (unchanged from the spec; the area is given above):

1. **The mod loads.**
   - **Setup:** join as host.
   - **Pass:**
     - `extensions.isExtensionLoaded("arcade")` and `"copsAndRobbers"` are both true;
     - each `cnr_` event has exactly one handler. This is read through BeamMP's handler table, as `cnr_lib`'s `checkHandlers` does;
     - asked: the panel and HUD show.
2. **Traffic.**
   - **Setup:** a practice with traffic 3 at night.
   - **Pass:**
     - traffic cars exist and are frozen before go, and unfrozen after go, read from vehicle Lua;
     - asked: their lights are on;
     - after round end, no traffic remains (`gameplay_traffic.getTrafficData()`).
3. **Spectating.**
   - **Late joiner (two-client route):** asked on the second client: cycling works, and the seat is returned after the round.
   - **Parked rig (first client):**
     - **Setup:** hitch a car and trailer in the lobby, sit out, then start "Watch the AI" practice.
     - **Pass:** after the practice, both cars exist, and they're coupled (`core_vehicles.attachedCouplers`). The seat is returned.
4. **Name tags (two clients).**
   - **As runner:** the cops' `hideNametag` is true. Asked: their minimap marks are hidden.
   - **As cop with the runner hidden:** the same, for the runner.
   - **Pass:** all are cleared at round end.
5. **Locks and resets.**
   - **Pass:**
     - `core_input_actionFilter` groups are on in a round;
     - asked: the reset button resets through the game's rules;
     - the groups are off after round end.
6. **Cars.**
   - **Pass:**
     - the round car is placed and frozen before go;
     - asked: paint changes;
     - an evolving rebuild arrives;
     - vehicle modes are kept across two rounds (file contents);
     - asked: the explosion on catch shows.
7. **Headlights and the light bar.**
   - **Setup:** a night round as cop, in a car with a siren (`v.data.soundscape.siren`), with the siren setting on and sirens allowed.
   - **Pass:**
     - `lights_state` is 1 after placement;
     - the light bar is 1 before release and 2 after it;
     - the light bar is 0 after the round.

     Headlights stay on after the round, as today: `endRound` forgets their state without switching them off, and `tests/test_client.lua:2975` pins that. The spec's "both off" means the lights and the siren.
8. **The helicopter.**
   - **Setup:** a helicopter round.
   - **Pass:**
     - the three named objects exist while it flies;
     - asked: light, sound and model show;
     - none remain after the round.
9. **Apps.**
   - **Setup:**
     - delete `settings/cnr_help_seen.json`, then reload `arcade` with `extensions.unload("arcade")` and `extensions.load("arcade")`, so no cached flag remains;
     - ask the human to rejoin, so `cnr_mode` arrives;
     - restore the file in cleanup.
   - **Pass:**
     - on first load, the apps are in the layout;
     - asked: a moved app keeps its place after a rejoin;
     - How to play opens once;
     - asked: the panel's Close works.
10. **Player settings.**
    - **Setup:** change `route` through `arcade.ui`.
    - **Pass:**
      - after a rejoin, the value persists;
      - the written file, fed to a suite-local copy of 2.18.0's `playerSettings.load` (`copsAndRobbers/playerSettings.lua:9-21` at 2.18.0), gives the same eight values as `arcade.prefs.values()`.
11. **Reloading mid-round.**
    - **Setup:** `extensions.unload("arcade")` during a helicopter round with traffic.
    - **Pass:**
      - nothing from the spec's safety-net list remains, checked through scene objects, traffic, tags, action groups and the minimap;
      - `extensions.load("arcade")` then loads a working game.
12. **The confirmed gaps.** The matching `cnr_110_gaps` observations, re-run for each gap Task 2 confirmed. Each must now pass.

- [ ] **Step 1: Write the test cases** in `tests/playtest_suites_test.lua`:
  - the new area suites pass the shape checks, and `cnr_all` contains every one of their steps;
  - **`reload: check 11 reloads arcade in cleanup when it was unloaded`;**
  - **`howtoplay: settings and the help flag are restored in cleanup`;**
  - **`gaps release phase: check 12 lists only confirmed gaps`;**
  - **`gaps: observations read the manager services`:** with fakes of `arcade.traffic` and `arcade.spectate` and no `copsAndRobbers/traffic` module, the 3b observation still records.
- [ ] **Step 2:** Run `lua tests/playtest_suites_test.lua`. Expect FAIL.
- [ ] **Step 3:** Write the area checks, the three new areas and their suites, the `cnr_110_gaps` release phase, the README rows, the `DEPENDENCIES.md` moves and the final "Behaviour change" lines.
- [ ] **Step 4:** Run `make test`, `make vuecheck` and `make package`. Expect PASS.
- [ ] **Step 5: Commit** `Playtest: step 3b release checks in the playtest areas; docs for the step 3b move`.

After Task 26, the controller follows the repo's flow:
1. the whole-branch review: Codex and Claude in parallel, per the maintainer's standing rule for split steps;
2. `needs-playtest` on PR #121;
3. staging the reviewed head, and the maintainer's run of `cnr_all` plus the release phase of `cnr_110_gaps` on two clients;
4. `board result`;
5. merge on the maintainer's go.

The release notes take the "Behaviour change" lines.

## Progress checklist for #110

The controller copies this list into a `## Progress` section on #110 when the build starts, and ticks each line as its task lands on the branch:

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
- [ ] Task 26: release checks in the playtest areas, docs
