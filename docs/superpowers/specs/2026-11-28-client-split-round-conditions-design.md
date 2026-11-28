# Split step 3: the client manager and round conditions

Ticket: [#73](https://github.com/softbody-arcade/cops-and-robbers/issues/73), under [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69) and arcade-base#1.

- **The authority** is the arcade manager spec, arcade-base `docs/superpowers/specs/2026-11-27-arcade-manager-design.md` ("the spec"): decision 12 (round conditions), the "Who owns what" table, "Cleanup" and "Client".
- **The roadmap and seam map** are in [the step 1 plan](../plans/2026-11-27-manager-game-split.md) ("The seam", "The 2.x steps").
- **The maintainer's decisions** for this step are on #73 (2026-11-28).
- **The rest of the client side-effect table,** including the world-change registry, is step 3b, [#110](https://github.com/softbody-arcade/cops-and-robbers/issues/110).

## Why

Steps 1 and 2 split the server. The client is still one extension, `copsAndRobbers`: about 9,800 lines that run the round, the HUD and every change it makes to the world. The spec puts the world on the manager's side. A game reads the round conditions and asks the manager for changes, and the manager resets them on cleanup, whatever the game did.

Round conditions are the first feature that spans both sides.
- **The server picks the round's sky:** time, date, weather and its changes, wind and the lightning seed.
- **Each client renders it:** environment state, ground grip, rain and its sound, wind, the strike clock and lightning.

Moving them gives the client a manager extension with real services in it. #110 repeats the pattern for traffic, spectating, locks, name tags, car tools and apps.

## Goals

- **A client manager extension, `arcade`.** It is the only extension a mod script loads, and it loads `copsAndRobbers`. In 2.x there is one game, so the name is fixed.
- **Round conditions are manager services on both sides.**
  - **Server:** `arcade.sky`, `arcade.weather`, `arcade.climate` and `arcade.strikeSchedule`, plus a conditions service on `ctx`.
  - **Client:** the sky, weather changes, rain, ground grip, wind, the strike clock, lightning, street lights, temperature units and the roof check, all under `arcade/`.
- **The manager's cleanup doesn't depend on the game.** The manager's own unload and mission end reset the condition services, even if the game's cleanup never ran.
- **Client traces:** golden files of the engine effects the client produces for fixed event sequences. They are recorded before any move and stay byte-identical through this step.
- **Players see, hear and feel nothing different.**

## Non-goals

- **The rest of the client side-effect table,** which is #110: traffic, spectating, input and spawn locks, name tags, car tools, apps and HUD placement, headlights, and the helicopter's objects. Those modules may call the new condition services, as they call `sky` today.
- **The world-change registry.** It moves to #110, where its first real users are (decision on #73). The condition services reset themselves.
- **Splitting the mod into two ZIPs.** That happens at 3.0.0 (decision 4 on #73).
- **Loading a game by a server-given name, or switching games.** In 2.x the manager always loads `copsAndRobbers`.
- **A manager frame of its own.** In 2.x the game calls the manager's update at today's points in its frame (see "Calls made after the review").
- **Moving the lightning flashes setting.** The setting stays in the game's player settings until #110, although the spec lists it as a global player setting.
- **New settings, or any new behaviour of the sky, weather or lightning.**

## Anti-goals

- **The manager learns Cops and Robbers concepts:** the runner, cops, the helicopter, head start, the countdown, the round time limit, or any `cnr_` payload other than its own condition events. At 3.0.0 the manager moves to arcade-base without edits for any game.
  - Event and wire names keep their `cnr_` prefix through 2.x, as do scene-object names and log tags (listed under "Automated acceptance").
  - Internal field names that carry game words, such as `lastRunnerPos`, are renamed.
- **A condition survives cleanup:** rain or a lightning object still in the scene, ground grip still wet, or the environment still locked after a round ends, the player leaves or changes map, or an extension unloads.
- **A different frame or message order.** The client traces and the server golden traces catch it.

## Decisions

The maintainer's, on #73 (2026-11-28):

1. **Two releases.** This is 2.18.0: client traces, the manager extension, and round conditions on both sides. 2.19.0 (#110) does the rest of the table and the world-change registry.
2. **The game calls the manager.**
   - The client manager extension exposes services, and the game calls them from its own round events.
   - On the client, the manager handles only its own events: `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock`.
   - The manager never reads a Cops and Robbers payload.
   - This mirrors the server's `ctx`.
3. **The roof check moves to the manager.** Rain needs it. The game's sight reach (`shelter.inSight`) stays with the game. This refines the seam map, which listed shelter as game.
4. **The manager loads the game, never the other way round.**
   - Only the manager's mod script loads an extension at start-up.
   - A game extension never loads itself, so a game's ZIP can sit next to other games' ZIPs.
5. **One ZIP until 3.0.0.** `CopsAndRobbers.zip` carries both extensions. At 3.0.0, arcade-base builds `Arcade.zip`.
6. **The world-change registry moves to #110.**

Engine facts from the base's engine probes (arcade-base#32, results on arcade-base#1):
- **Probe 3, main path:** an extension can load and unload another at runtime. The game's hooks answer once while it's loaded, never after it's unloaded, and once again after it's reloaded.
- **Unloading discards the game's state.** Anything that must outlast a game reload belongs to the manager.

## How it works

### Server

**Moved modules.** `cnr/sky.lua`, `cnr/weather.lua`, `cnr/climate.lua` and `cnr/strikeSchedule.lua` move to `arcade/` with four cuts:

1. **The round's timeline becomes an input.** Today `weather.releaseAt(cfg)` and `weather.endAt(cfg)` read the game's `runnerCountdownSeconds`, `headStartSeconds` and `roundTimeLimitSeconds`. `weather.build` uses them for the change schedule, and `weather.climate` uses `endAt` to size the temperature curve even when weather changes are off.
   - **The window:** the manager takes `window = { releaseAt = seconds, limit = seconds or nil }` from the game. `releaseAt` is the time from the start of the countdown to the cops' release, which is where the clock starts today. `limit` is the round's time limit after release; `nil` or `0` means none.
   - **The cap stays in the manager:** `endAt` is `releaseAt + min(limit or HORIZON_SECONDS, HORIZON_SECONDS)`, as today.
   - **New signatures:** `sky.pick(cfg, random, window, year)` keeps its injected `year`. `weather.build(s, cfg, random, window)` and `weather.climate(s, cfg, random, window)` keep their injected random source.
   - **Cops and Robbers** builds its window from its own keys.
2. **Helicopter grounding moves to the game unchanged.** `weather.groundedAt` and its `require("cnr.groundingWeather")` (`weather.lua:2`) move into `cnr/`, into a module of the builder's choice. `round.lua` calls the game's function where it calls `weather.groundedAt` today. The game's copy uses `arcade.weather.at` and `CHANGE_SECONDS`. The grounding cases in `tests/test_weather.lua` move with it: fog to snow takes effect at once, and storm to rain keeps the storm for its 60-second change.
3. **`sky.lua`'s game defaults come from the manager.** `sky.lua` requires `cnr.config` for the lightning interval defaults (`sky.lua:1`, `:94-95`). It takes them from `arcade.settings.GLOBAL.DEFAULTS` instead; the values are the same.
4. **`arcade/` requires no `cnr` module.**

**The conditions service, `ctx.conditions`.** The game calls it at the points where it uses `sky` and `strikeSchedule` today, so message order stays the same. The sky state table stays on the round as `current.sky`, where `round.lua` reads it for the result record and for grounding. The service functions take it as an argument.

| Today (`cnr/game.lua`, `cnr/round.lua`) | After |
|---|---|
| `sky.pick(snapshot, math.random)` in `game:start` | `ctx.conditions:pick(snapshot, window)`. It returns the sky state, which the game stores as `current.sky` |
| `sky.payload(current.sky, cfg, clock)` in the setup and spectate effects | `ctx.conditions:payload(current.sky, cfg, clock)` |
| The `countdown` effect: if `sky.hasThunderstorm`, start the lightning timer and strike cursor, then `announceLightning`, all before `cnr_countdown` is sent | `ctx.conditions:startLightning(current.sky)`, then `ctx.conditions:tickLightning(current.sky, origin, audience)`, at the same point |
| `game:announceLightning(positions[current.runnerId])` in `game:tick` | `ctx.conditions:tickLightning(current.sky, origin, audience)` at the same point |
| `gameCommands.sky` (New sky): phase check, reroll, `current.sky = picked`, send `cnr_sky` | The game keeps the command, its phase check and its refusal texts. `ctx.conditions:reroll(current.sky, cfg, window)` returns the new sky: one draw plus up to ten retries for a different time or weather, as today. The game stores it as `current.sky`, then sends `cnr_sky` with `ctx.conditions:payload(...)` to its targets |
| `clientEvents.cnr_lightningClock`: authorizes the request, then replies `{ seed, id, elapsed }` | The game keeps the client event and its authorization: a running timer, an active round, current roster membership, the practice issuer for a private round, a matching seed and a finite id. `ctx.conditions:clockReply(current.sky, request)` builds the reply |
| `sky.record(...)` in `round.lua`, and `sky.hasRandom(cfg)` in the panel | The same functions, from `arcade.sky` |

- **`origin`** is today's strike origin, chosen by the game in today's order: the runner's reported position, then the last position the service saw, then the first start-grid position, then the world origin. The service keeps the last position it saw (today's `lastRunnerPos`, renamed `lastOrigin`).
- **`audience`** is the issuer in practice, otherwise everyone (`-1`), as today.
- **The lightning fields** stay on the sky state: `lightningTimer`, `strikeCursor`, `lightningHorizon`, `lightningPositions` and `lastOrigin`.
- **Method names** are the builder's.

**Settings.** The condition keys are already global, and nothing changes in `config.json`.

### Client

**Loading and unloading.**
- **Start-up:** `client/scripts/arcade/modScript.lua` loads `arcade` and sets its unload mode to manual. `client/scripts/copsAndRobbers/modScript.lua` is removed.
- **Loading the game:** in its `onExtensionLoaded`, `arcade` sets the unload mode of `copsAndRobbers` to manual, then loads it. A level change doesn't unload either extension, which is today's behaviour.
- **Unloading:** in its `onExtensionUnloaded`, `arcade` first unloads `copsAndRobbers`. The game's `onExtensionUnloaded` runs as today, including `leaveServer()`, which ends a running round and restores the conditions through the manager's services. The manager then resets its condition services (below), drops the game's listener, and clears its own `arcade/` modules from `package.loaded`.
- **An outside unload of the game** (from the console, for example) runs the game's cleanup the same way, which ends the round and restores the conditions. Whether the manager is also told is engine assumption 3; if it isn't, the next round's apply or the manager's own unload resets anything left.
- **Reset without the game:** each condition service has `reset()`. It is the immediate restore that today's `endRound(true)` does (`sky.restore(true)`, `lightning.clear`). It also finishes a restore blend still in progress, and does nothing when nothing is applied. The manager calls it on its own unload, so the conditions are reset even if the game's cleanup failed. A test unloads with a broken game cleanup.

**Mission end.** Today one hook runs `sky.drop()` and then `leaveServer()`. The drop forgets the old map's saved state and ground models; the order matters, and a test checks it (`tests/test_client.lua:2117`).
- **The game:** its `onClientEndMission` keeps calling the manager's drop, then `leaveServer()`, in that order.
- **The manager:** its own `onClientEndMission` also calls drop, which does nothing when nothing is held. So the result is the same whichever extension's hook runs first.
- **A test runs both orders** and checks the same engine effects for each.

**Modules.** These move from `copsAndRobbers/` to `arcade/`, required as `arcade/<name>`:
- the sky: `sky`, `skyChanges`, `rain`, `surfaces`, `wind`;
- lightning: `lightning`, `lightningScene`, `strikes`, `strikeClock`, `strikeSchedule`, `thunderClips`;
- `streetLights`;
- `units`, the temperature unit, which `hud` and `hudfeed` now require from `arcade/`;
- the roof check: `roofed`, `new`, `step`, `RANGE`, `SPREAD` and `CHECKS_TO_SWITCH` from `shelter.lua`.

`strikeSchedule` stays a symlink, now to `server/CopsAndRobbers/arcade/strikeSchedule.lua`.

These stay with the game:
- `groundingWeather`, a symlink to the game's server copy, unchanged;
- the sight modules: `sightConditions`, `groundSight`, `visibility`, `tunnels`;
- the helicopter;
- `shelter.inSight`. The game's `shelter.lua` may require the manager's roof module for `new` and `step`.

**Game coupling to cut.**
- **`strikeClock`** sends `cnr_lightningClock` through the game's `game.sendServer`. It uses the manager's own sender (`TriggerServerEvent`).
- **`skyChanges`** keeps `M.GROUNDED` from the game's `groundingWeather`, and `forecast(p, t, heliOn)` adds "(helicopter grounded)" or "(helicopter returns)".
  - The manager's forecast returns each upcoming change with its `from` and `to` weather.
  - The game's `hudfeed` adds the helicopter text, with the same result in the HUD.
  - `M.GROUNDED` leaves `skyChanges`.
- **The lightning state** (`lightning.new()`, held by the game today) moves into the manager, so it outlasts a game unload and the manager's `reset` can clear it.
- **The street-light index** is cleared today through the game's `groundSight.leaveMission`. The manager also clears it on its own mission end and unload.

**The game calls the manager** where it calls `sky`, `lightning` and the roof check today, in the same order, with the same gates. The shape of the client services (`arcade.conditions` or similar) is the builder's.

| Today (`copsAndRobbers.lua`) | After |
|---|---|
| `applySetupSky`: `sky.apply(p, prep)`, then `sky.startClock(...)` for the countdown, head start and running phases. Called from `cnr_roundSetup` and `cnr_spectate`, after `active` or `spectating` is set | The same calls on the manager's service |
| `onCountdown`: `sky.startClock(0)` | The same |
| `onUpdate`, in order: `spectator.updateHitches`, `clock` advances, `sky.update(dt, lightning.hasVisualTail(...))`; when `active or spectating`, `traffic.setWeather(sky.weather())`; the change notice; placement, AI, traffic and lights; then, only when `active or spectating`, `lightningFrame` and `lightning.tick(..., prefs.lightning ~= false, ...)` | The game calls the manager's update and lightning step at the same two points, with the same gates. The manager's update returns the change notice and reports the visual tail itself |
| The settings action `lightning` turned off: `lightning.hide(...)` at once, in the UI handler. Visuals stop; audible thunder continues | The game calls the manager's `hide` at the same point |
| `endRound`, in order: `heli.clear`, `heliSound.clear`, `lightning.clear`, `heliVan.clear`, `sky.restore(leaving)` | The same order: `heli.clear`, `heliSound.clear`, the manager's lightning clear, `heliVan.clear`, the manager's restore |
| `onClientEndMission`: `sky.drop()`, then `leaveServer()` | Described under "Mission end" |
| `onBeamMPServerLeave`: `leaveServer()` | Unchanged; it reaches the conditions through `endRound` |
| Readers of the sky: `label`, `prepLabel`, `weather`, `weatherBlend`, `isNight`, `isBadWeather`, `forecast` and `WEATHER`, in `hudfeed`, `traffic`, `sightConditions`, the AI lights and the helicopter options. Also `roofedAt` for the helicopter beam | The same functions on the manager's modules |

**The manager's own events.**
- **`cnr_sky`:** the manager handles it.
  - **The gate:** it applies the sky only when the game's gate passes. The game registers that gate, today's `active or spectating`, together with its listener. That is exact parity, including a round whose setup carried no sky.
  - **After applying:** the manager calls the game's listener under `pcall`. The listener updates traffic weather, the prep sky line and the "New sky" HUD line, as `onSky` does today.
  - **On game unload:** both the gate and the listener are dropped.
- **`cnr_lightningPositions` and `cnr_lightningClock`:** the manager handles both, as `copsAndRobbers.lua` does today.

### Client traces

Recorded first, before any code moves, and never re-recorded afterwards. A mismatch later is a bug in the task, never a reason to re-record.

**Deterministic first.** Today, `surfaces.restore` writes the ground models in `pairs()` order, which differs between Lua runs. A reviewer reproduced four orders in four processes.
- **The fix:** before recording, `surfaces` writes its saved models in sorted name order, in `restore`, `drop` and `blend`.
- **Players notice nothing,** since the order of independent ground-model writes doesn't matter in game.
- **The same applies anywhere else** a scenario shows order varying between runs. Task 1 runs each scenario in several processes to find them.

**What's recorded.** Each effect the client produces through the engine stubs, at the moment it happens and in order:
- `core_environment` setters and `enableChanges`;
- `be:setGroundModel`, `be:setGroundWind` and `be:queueAllObjectLua`;
- `createObject`, `MissionGroup:addObject`, `registerObject`, and object deletes;
- method calls and field writes on the objects the condition modules create. These include rain's drop count, volume and pitch, and the flash's brightness and visibility. The emitters' configuration and `play`, and the debug-draw glow, are recorded too;
- `TriggerServerEvent`, `guihooks.trigger` and `ui_message`.

Each call is one line: the call name and its arguments, numbers rounded to a fixed precision. The recorder wraps the stubs in `tests/env_stubs.lua` and `tests/client_stubs.lua`, including the existing thunder fixture's material, draw and runtime fakes. `Engine.Platform.getRuntime` becomes a deterministic stub.

**The harness:**
- loads `arcade`, which loads `copsAndRobbers`, and ticks every loaded extension's `onUpdate` in a fixed order;
- clears both `arcade/` and `copsAndRobbers/` modules between scenarios, so module state such as `strikeClock`'s serial starts fresh;
- detects a second handler registered for the same event.

**Scenarios.** Each is a scripted sequence of server events fired into the loaded extensions, with time advanced through `onUpdate`. Each is recorded today, through the single extension:
1. A clear day round, from setup to its end.
2. A night round with rain, under a roof and in the open, and a change from rain to clear.
3. A thunderstorm with lightning positions, the clock sync round trip, and strikes, with the flashes setting on and off.
4. New sky in prep, including a round whose setup carried no sky.
5. A spectator joining mid-round, then the round ending.
6. Leaving the mission mid-round.
7. Leaving the BeamMP server mid-round (`onBeamMPServerLeave`).
8. Unloading the extension mid-round, and during the round-end restore blend.

**Files:** `tests/client_traces/*.txt`, checked by `tests/test_client_traces.lua`, which `make test` runs. In #110, its own first task adds scenarios and effects for what it moves, recorded before its moves. The files recorded here stay identical through #110.

### Tests: one module name, two sides

`tests/run.lua` puts the server folder on `package.path` before the client folder. After the move, `require("arcade/sky")` and `require("arcade.sky")` both look for `arcade/sky.lua`, so a client test would load the server's module. `tests/test_nearby.lua` and `tests/test_roads.lua` already prepend the client path partway through a run. #110 hits the same problem with `traffic`.
- **The fix:** each test file resolves only its own side's modules. Client test files run with the client path only, and server test files with the server path only.
- **A test proves it:** `require("arcade/sky")` in a client test returns the module with `apply` and `restore`, and `require("arcade.sky")` in a server test returns the one with `pick` and `payload`. The two checks run in one `make test`.
- **How the runner does this** is the builder's.

The test files that require a moved module, 17 today, switch their requires to the new names. Two of them are `test_rain` and `test_lightning`.

## Engine assumptions to check in game

1. **Hook order across extensions.** The order in which BeamNG calls `onClientEndMission` and `onUpdate` on two loaded extensions. The design doesn't depend on it: drop is idempotent, and the manager has no `onUpdate` in 2.x. The in-game checks confirm that the result is the same.
2. **Nested load and unload.** Whether `extensions.load` and `extensions.unload` of the game work when called from inside the manager's own `onExtensionLoaded` and `onExtensionUnloaded`. Probe 3 covered runtime calls, not these hooks. **Fallback:** the manager loads the game on its first `onUpdate` or `onClientPostStartMission`, and unloads it through an explicit `unloadGame()` called before its own unload.
3. **An outside unload of the game.** Whether the manager can learn that the game was unloaded from outside, for example through `onExtensionUnloaded` for another module, or by checking `extensions.isExtensionLoaded`. If it can't, the conditions stay until the next round's apply or the manager's own unload, which reset them. Unloading the game from the console is a developer action.
4. **Handlers after a reload.** Whether BeamMP handlers that the old instance registered with `AddEventHandler` still fire after the game is unloaded and loaded again. This is already a watched behaviour in `docs/DEPENDENCIES.md`. In-game check 6 covers it.

## Behaviour change

- **The order of ground-model writes becomes sorted.** Players don't notice it; it makes the traces deterministic.
- **Any obvious bug this step touches** is fixed, tested, and listed here and in the release notes, as the maintainer allows.

There is no other player-facing change.

## Automated acceptance

- **Server:**
  - the golden traces are byte-identical;
  - `test_sky`, `test_weather` and `test_climate` pass against the moved modules, with the window as an input;
  - the grounding tests pass against the game's function;
  - the lightning-clock authorization tests in `test_main.lua` (practice, rejoin under a new id, the old id rejected) pass unchanged;
  - `arcade/` requires no `cnr` module.
- **Client:**
  - the client traces are byte-identical, run as described above;
  - every client test passes with requires updated to `arcade/`;
  - `arcade/` requires no `copsAndRobbers/` module.
- **Names in `arcade/`:** the only `cnr_` names allowed are:
  - the events `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock`;
  - the scene objects `cnr_precipitation`, `cnr_rain_sound`, `cnr_lightning_flash`, `cnr_lightning_bolt_*` and `cnr_thunder_*`;
  - the material `cnrLightningBoltRod`, and the art paths under `/art/shapes/cnrLightning/`;
  - the log tags `cnr_sky` and `cnr_lightning`.

  These are renamed at 3.0.0.
- **The safety net.** A test unloads the manager while a thunderstorm round runs and the game's cleanup is made to fail. Afterwards the environment matches the saved state, grip is dry, and no `cnr_*` scene object remains.
- **Two-sided module names.** A test confirms each side gets its own module.
- **`make package`:**
  - the ZIP has `scripts/arcade/modScript.lua` and no `scripts/copsAndRobbers/modScript.lua`;
  - it has both extensions;
  - `arcade/strikeSchedule.lua` and `copsAndRobbers/groundingWeather.lua` are real files.

  `tests/release_test.sh` checks the two symlinked files as two separate source and destination pairs.
- **`make test`, `make vuecheck` and `make package` pass.**

## In-game checks

Driven by an extension through MCP, with one client:
1. **The mod loads:** `arcade` is loaded and has loaded `copsAndRobbers`. The panel and HUD work.
2. **Rain and a weather change:** a practice round with rain and a weather change. Rain falls and sounds, and goes quiet under a roof. Grip changes, the change notice appears, and everything is restored at round end.
3. **A thunderstorm practice:** strikes show and sound. With the flashes setting off, the visuals stop and the thunder continues.
4. **New sky in prep** changes the sky and the HUD line.
5. **A map change mid-round:** leave the round and load another map. The new map's sky and grip are its own.
6. **Reloading mid-round:** unload `arcade` mid-round. No rain, lightning or wet grip remains. Loading it again works, and each server event reaches one handler.

They guard parity in the real engine, and settle engine assumptions 1, 2 and 4.

## Calls made after the review

The spec reviews (Codex and Claude, 2026-11-28) raised these points, and the builder doesn't need to ask about them:
- **No manager `onUpdate` in 2.x.** The game calls the manager's update at today's points, which keeps the frame order. Nothing needs a frame while no game is loaded, because unloading resets the conditions at once.
- **The game keeps the server's `cnr_lightningClock` handler and its authorization.** Who may ask is a game rule (practice issuer, roster). The service builds the reply.
- **The game supplies the strike origin and the audience,** so the service doesn't learn about runners or practice.
- **`units` moves to the manager.** It is a display preference with no game rule in it, and `sky` needs it.
- **The `cnr_sky` gate stays the game's,** registered with its listener, for exact parity.
- **Ground-model writes are sorted** to make the traces deterministic.
- **The traces record effects at call time,** including object fields and method calls. #110 adds its own scenarios rather than re-recording these.

## Choices left to the builder

- **Names:** the method names of `ctx.conditions` and of the client services, and the module that holds the roof check.
- **Grounding:** where the game's grounding function lives.
- **The test runner:** how it gives each side its own module path.
- **The trace format,** within the rules above.

## Approaches

- **How the client game and manager talk:**
  - **The game calls the manager (chosen):** services, as on the server's `ctx`. The manager handles only its own events.
  - **The manager listens to the game's round events:** less code now, but the manager would learn Cops and Robbers payloads.
  - **New shared round events:** clean for 3.0.0, but breaks the 2.x rule that events and payloads don't change.
- **Packaging:**
  - **One ZIP until 3.0.0 (chosen):** the code boundary is the same either way.
  - **Two ZIPs now:** proves the layout early, but changes packaging and release scripts that arcade-base replaces.
- **Releases:**
  - **Two releases (chosen):** round conditions can be playtested with one client, while #110 needs two anyway.
  - **One release:** everything lands together, but nothing ships until it all does.
- **The world-change registry:**
  - **Move it to #110 (chosen):** it gets built with its first real users there.
  - **Build it now for the services:** this goes against the spec's split, where services reset themselves.
  - **Build it now with the helicopter:** a real outside user, but 2.18.0 grows.
