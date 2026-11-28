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

- **A client manager extension, `arcade`.** The mod script registers it for loading, and it loads `copsAndRobbers`. In 2.x there is one game, so the name is fixed.
- **Round conditions are manager services on both sides.**
  - **Server:** `arcade.sky`, `arcade.weather`, `arcade.climate` and `arcade.strikeSchedule`, plus a conditions service on `ctx`.
  - **Client:** the sky, weather changes, rain, ground grip, wind, the strike clock, lightning, street lights, temperature units and the roof check, all under `arcade/`.
- **The manager's cleanup doesn't depend on the game.** The condition services are reset, even if the game's cleanup never ran or threw, at four points:
  - when the manager unloads the game;
  - when the manager itself unloads;
  - at mission end, for the sky. Lightning objects go with the mission, and the service drops its handles to them (see "Mission end");
  - when a game attaches its hooks (`setGameHooks`), so a newly loaded game never inherits a previous instance's round. At a normal load the conditions are idle and this does nothing.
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
   - Only the manager's mod script registers an extension for loading at start-up.
   - A game extension never loads itself, so a game's ZIP can sit next to other games' ZIPs.
5. **One ZIP until 3.0.0.** `CopsAndRobbers.zip` carries both extensions. At 3.0.0, arcade-base builds `Arcade.zip`.
6. **The world-change registry moves to #110.**
7. **The manager answers the server's lightning-clock request.**
   - The manager registers and handles `cnr_lightningClock` itself, like `cnr_panel`.
   - It keeps today's checks, using its own round state, the roster, and the audience the game passes when it announces strikes.
   - The game no longer declares the event.

Engine facts from the base's engine probes (arcade-base#32, results on arcade-base#1):
- **Probe 3, main path:** an extension can load and unload another at runtime. The game's hooks answer once while it's loaded, never after it's unloaded, and once again after it's reloaded.
- **Unloading discards the game's state.** Anything that must outlast a game reload belongs to the manager.

## How it works

### Server

**Moved modules.** `cnr/sky.lua`, `cnr/weather.lua`, `cnr/climate.lua` and `cnr/strikeSchedule.lua` move to `arcade/` with four cuts:

1. **The round's timeline becomes an input.** Today `weather.releaseAt(cfg)` and `weather.endAt(cfg)` read the game's `runnerCountdownSeconds`, `headStartSeconds` and `roundTimeLimitSeconds`. `weather.build` uses them for the change schedule, and `weather.climate` uses `endAt` to size the temperature curve even when weather changes are off.
   - **The window:** the manager takes `window = { releaseAt = seconds, limit = seconds or nil }` from the game. The round clock's zero is the start of the countdown, as today. `releaseAt` is the offset from there to the cops' release, where the time limit begins. `limit` is the round's time limit after release.
   - **The cap stays in the manager, with today's check:** `endAt` is `releaseAt + min((limit and limit > 0) and limit or HORIZON_SECONDS, HORIZON_SECONDS)`. `nil`, `0` and negative limits all mean no limit, as in `weather.endAt` today (`tests/test_weather.lua:23` covers zero).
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
| The `countdown` effect: if `sky.hasThunderstorm`, start the lightning timer and strike cursor, then `announceLightning`, all before `cnr_countdown` is sent | `ctx.conditions:startLightning(current.sky, audience)`, then `ctx.conditions:tickLightning(current.sky, focusPos, startPos, audience)`, at the same point |
| `game:announceLightning(positions[current.runnerId])` in `game:tick` | `ctx.conditions:tickLightning(current.sky, focusPos, startPos, audience)` at the same point |
| `gameCommands.sky` (New sky): phase check, reroll, `current.sky = picked`, send `cnr_sky` | The game keeps the command, its phase check and its refusal texts. `ctx.conditions:reroll(current.sky, cfg, window)` returns the new sky: one draw plus up to ten retries for a different time or weather, as today. The game stores it as `current.sky`, then sends `cnr_sky` with `ctx.conditions:payload(...)` to its targets |
| `clientEvents.cnr_lightningClock`: authorizes the request, then replies `{ seed, id, elapsed }` | The manager handles it (decision 7). `main.lua` registers it as a manager event, as it does `cnr_panel`, and the game's manifest drops it. The same checks, in the same order: a running timer on the current round's sky, the cycle in its round state, the sender in the roster, the sender equal to the audience when the audience is one player (practice), a matching seed and a finite id. The reply is `{ seed, id, elapsed }`, as today. The service holds the current round's sky and audience from `startLightning`, and drops them when the round finishes, through `ctx.round:finish` |
| `sky.record(...)` in `round.lua`, and `sky.hasRandom(cfg)` in the panel | The same functions, from `arcade.sky` |

- **The strike origin, in today's order:**
  1. `focusPos`: the position strikes centre on this tick, or `nil`. Cops and Robbers passes its runner's reported position.
  2. The last `focusPos` the service saw (today's `lastRunnerPos`, renamed `lastOrigin`). Only a non-nil `focusPos` updates it.
  3. `startPos`: Cops and Robbers passes its first start-grid position.
  4. The world origin.

  The game supplies `focusPos` and `startPos`, and the service applies the order. So a runner car that goes missing keeps strikes at its last position, as today (`game.lua:247`, `:256`).
- **`audience`** is the issuer in practice, otherwise everyone (`-1`), as today.
- **The lightning fields** stay on the sky state: `lightningTimer`, `strikeCursor`, `lightningHorizon`, `lightningPositions` and `lastOrigin`.
- **Method names** are the builder's.

**Settings.** The condition keys are already global, and nothing changes in `config.json`.

### Client

**Loading and unloading.** The plan's first task is an engine probe that confirms this design in the real engine (engine assumption 1). Reviewers already checked it against BeamNG's installed `extensions.lua`, `main.lua` and `modmanager.lua`.
- **Start-up:**
  - In `client/scripts/arcade/modScript.lua`, the bare `load("arcade")` calls Lua's built-in `load`, which only attempts to compile the string. `setExtensionUnloadMode("arcade", "manual")` adds the manager to BeamNG's manual extension list, as the old mod script did for the game. `client/scripts/copsAndRobbers/modScript.lua` is removed.
  - After running the mod scripts, BeamNG's mod manager calls `loadManualUnloadExtensions()` to load the extensions on that list (`lua/ge/extensions/core/modmanager.lua:762`).
- **Loading the game:**
  - In its `onExtensionLoaded`, `arcade` loads `copsAndRobbers`, then sets the game's unload mode to manual. A level change doesn't unload either extension, which is today's behaviour.
  - A load from inside `onExtensionLoaded` is handled by the engine's loader (`extensions.lua:594-646`).
- **BeamMP event handlers have owners.**
  - Each extension registers its BeamMP handlers with its own name as the source: `AddEventHandler(event, fn, "arcade")` or `"copsAndRobbers"`. BeamMP's `MPGameNetwork.lua` takes the source as its third argument (`:305`), and `RemoveEventHandler(event, source)` removes that entry (`:356-383`).
  - Today the game registers 41 handlers without a source and never removes them (`copsAndRobbers.lua:1193-1277`). BeamMP keeps the old handler of an event that has only one when it is registered again (`MPGameNetwork.lua:333`), so after a reload one server event would reach both the old and the new game. Removing them on unload is the step's one bug fix (see "Behaviour change").
- **The game's lifecycle hooks never throw.** BeamNG calls `onExtensionUnloaded` and `onClientEndMission` unprotected.
  - **Unload:** a throw in `onExtensionUnloaded` abandons the unload, and the extension stays registered (`extensions.lua:237-276`). A later `extensions.load` then returns the old instance without running `onExtensionLoaded` (`:511-515`).
  - **Mission end:** a throw in `onClientEndMission` can stop the other extensions' hooks and the engine's `MissionGroup:deleteAllObjects()` that follows (`ge/server/server.lua:18`).
  - **So the game's three hooks are protected:** `onExtensionUnloaded`, `onClientEndMission` and `onBeamMPServerLeave` run today's cleanup steps, each step under its own `pcall`, in today's order, and log any error with the `cnr` tag. A failing step doesn't skip the steps after it.
  - **The game's unload runs once per load.** On BeamNG's batch unload the game's hook can be reached twice: once from the engine, and once through the manager's nested unload. A guard, reset when the game loads, makes the second call do nothing.
  - **Only `onExtensionUnloaded` detaches the game's callbacks,** and it does so first: its BeamMP handlers, and its `cnr_sky` gate and listener on the manager. After a mission end or a server leave the game stays loaded and keeps listening, as today; existing tests fire events on the same client after both. (In game, BeamMP also reloads Lua on every server leave.)
  - **Protecting the manager against other games' hooks** is step 5's (#75), which adds `pcall` around game calls.
- **The manager unloads the game** in its own `onExtensionUnloaded`:
  1. sets the game's unload mode back to `auto`, which takes it off the engine's manual list (`main.lua:425-446`), so the engine won't load it again behind the manager's back on the next mod activation;
  2. calls `pcall(extensions.unload, "copsAndRobbers")`. The game's hook runs as described above. Its `leaveServer()` ends a running round and restores the conditions through the manager's services;
  3. if `extensions.isExtensionLoaded("copsAndRobbers")` is still true, logs it;
  4. clears `copsAndRobbers/` modules from `package.loaded`, in case the game's own clearing didn't run;
  5. resets its condition services, which does nothing if the game's cleanup already restored them;
  6. drops any remaining `cnr_sky` gate and listener;
  7. removes its own handlers;
  8. clears its `arcade/` modules.

  Loading the game again afterwards gives a fresh instance with fresh module state and exactly one handler per event.
- **An outside unload of the game** (from the console, for example) runs the game's hook the same way, which detaches its callbacks and ends the round. Whether the manager is also told is engine assumption 3. Either way, the gate is gone, so `cnr_sky` isn't applied. The next game to attach, the next round's apply or the manager's own unload resets anything left.
- **Reset without the game:** each condition service has `reset()`.
  - In today's `endRound(true)` order, it clears lightning first, then does the immediate sky restore (`sky.restore(true)`).
  - It finishes a restore blend still in progress, and makes no engine call when nothing is applied.
  - A test unloads the manager while the game's cleanup body throws, and checks that the hook returned, the game is gone and the conditions are reset.

**Mission end.** Today one hook runs `sky.drop()` and then `leaveServer()`. The drop forgets the old map's saved state and ground models without writing them back, except in one case: during a restore blend when the original sky was locked, it writes the saved environment back (`tests/test_sky_client.lua:656`). The order matters, and a test checks it (`tests/test_client.lua:2117`).
- **The game:** its `onClientEndMission` keeps calling the manager's sky drop, then `leaveServer()`, in that order, inside the protected body described above. Its `endRound` clears lightning as today.
- **The manager:** its own `onClientEndMission` calls the sky drop too. A second drop writes nothing; it only repeats two scene lookups. So the sky effects are the same whichever hook runs first.
- **Lightning:** the manager's hook doesn't clear it, which keeps today's effect order. The lightning objects sit in the mission's `MissionGroup`, which the engine deletes after the hooks have run (engine assumption 5).
  - **Stale handles:** when the manager's sky is applied for a new round, the lightning service drops each handle whose object no longer exists, found by object id. Bolt segments don't keep their names, so the id is the reliable key.
  - **A lookup that fails counts as alive.** If finding an object by id throws instead of returning nil, the service keeps the handle, and its protected delete runs. The other choice would leave a live object behind that blocks its name for the next storm. The cost: after a mission teardown, a throwing lookup would make the service call `delete` on an object the engine already removed, inside `pcall`. The engine's lookup returns nil today and doesn't throw, so neither case happens now.
  - **Only on a new round:** New sky is allowed only before GO, and lightning starts at the countdown, so no strike is in flight when the sky is re-applied mid-round. A re-apply doesn't drop handles.
- **Tests:**
  - **Both hook orders,** with rain applied, during a restore blend, and during a blend of a locked sky; each order gives the same engine effects.
  - **A game whose mission-end cleanup body throws while lightning is live.** The hook returns, the fake scene deletes `MissionGroup` as the engine does, and the next map's first round starts with no stale lightning.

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
  - The manager's forecast keeps today's shape and selection rules: one `{ text, from, to }` for the next visible change, or `nil`. It drops `heli`.
  - The game's `hudfeed` adds the helicopter text from `from` and `to`, with the same result in the HUD.
  - The tests move with it. The text and `nil` cases stay with the manager's forecast, with `from` and `to` added. The grounded, returning and helicopter-off cases in `tests/test_sky_changes.lua` and `tests/test_sky_client.lua` move to the game's HUD tests.
  - `M.GROUNDED` leaves `skyChanges`.
- **`skyChanges.prepForecast`** shows the player text "after release". It moves unchanged, as player text that stays the same through 2.x, and the game supplies its wording at 3.0.0.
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
  - **No gate, or a failing one:** with no gate registered, the manager doesn't apply the sky. The gate is called under `pcall`, and if it throws, the sky isn't applied and the manager logs the error.
  - **After applying:** the manager calls the game's listener under `pcall`, passing the decoded payload. The listener updates traffic weather, the prep sky line and the "New sky" HUD line, as `onSky` does today.
  - **On game unload:** both the gate and the listener are dropped.
- **`cnr_lightningPositions` and `cnr_lightningClock`:** the manager handles both, as `copsAndRobbers.lua` does today.

### Client traces

Recorded first, before any code moves, and never re-recorded afterwards. A mismatch later is a bug in the task, never a reason to re-record.

**Deterministic first.** Today, `surfaces.restore` writes the ground models in `pairs()` order, which differs between Lua runs. A reviewer reproduced four orders in four processes.
- **The fix:** before recording, `surfaces.restore` writes the parent models in sorted name order, and `pushModels` writes each parent's aliases in sorted order. `blend` already sorts parent names. `drop` stays discard-only and writes nothing, which matters on a map change.
- **Players notice nothing,** since the order of independent ground-model writes doesn't matter in game.
- **The same applies anywhere else** a scenario shows order varying between runs. Task 1 runs each scenario in several processes to find them.

**What's recorded.** Each effect the client produces through the engine stubs, at the moment it happens and in order:
- `core_environment` setters and `enableChanges`;
- `be:setGroundModel`, `be:setGroundWind` and `be:queueAllObjectLua`;
- `createObject`, `MissionGroup:addObject`, `registerObject`, and object deletes;
- method calls and field writes on the objects the condition modules create. These include rain's drop count, volume and pitch, and the flash's brightness and visibility. The emitters' configuration and `play`, and the debug-draw glow, are recorded too;
- `TriggerServerEvent`, `guihooks.trigger` and `ui_message`.

Each call is one line: the call name and its arguments, numbers rounded to a fixed precision.
- **The stubs:** the recorder wraps the stubs in `tests/env_stubs.lua` and `tests/client_stubs.lua`. It first moves the thunder fixture's material, draw and runtime fakes out of `tests/test_client.lua` into the stubs. `Engine.Platform.getRuntime` becomes a deterministic stub.
- **Field writes:** fake scene objects are proxies that keep their fields in separate storage, so every write is seen, including repeated writes to the same field such as rain's `numDrops`. A recorder test checks two distinct `numDrops` writes to one object.

**The harness:**
- loads `arcade`, which loads `copsAndRobbers`, and ticks every loaded extension's `onUpdate` in a fixed order;
- clears both `arcade/` and `copsAndRobbers/` modules between scenarios, so module state such as `strikeClock`'s serial starts fresh;
- emulates BeamMP's handler list as installed (`MPGameNetwork.lua:305-383`). That replaces today's stub, which keeps one handler per event:
  - `AddEventHandler(event, fn, source)` replaces a matching source's entry, except for an event with only one entry, where it appends;
  - `RemoveEventHandler(event, source)` removes the first match;
  - one dispatch calls every registered handler;
- has a handler test with an unrelated source on the same event, which survives the removal;
- reports an event that reaches more than one handler;
- emulates BeamNG's `extensions` for these hooks:
  - `load` returns nothing, as the public engine function does, and does nothing for an extension that is already registered: its `onExtensionLoaded` doesn't run again. Tests check identity through `_G[name]`;
  - `unload` calls `onExtensionUnloaded` unprotected and removes the extension only after it returns;
  - `isExtensionLoaded` and `setExtensionUnloadMode` keep the manual list;
- emulates mission teardown: the hooks run, then the fake scene deletes the `MissionGroup` objects.

**Scenarios.** Each is a scripted sequence of server events fired into the loaded extensions, with time advanced through `onUpdate`. Each is recorded today, by loading `copsAndRobbers` directly, today's entry point. Once `arcade` exists, the harness loads it instead, and the files stay unchanged.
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

`tests/run.lua` puts the server folder on `package.path` before the client folder. After the move, `require("arcade/sky")` and `require("arcade.sky")` both look for `arcade/sky.lua`, so a client test would load the server's module. Three test files run both sides in one Lua state: `test_main.lua`'s integration test boots a server and several clients and passes their messages back and forth, `test_traffic.lua` has server and client cases, and `test_client.lua` requires `cnr.strikeSchedule`. #110 hits the same problem with `traffic`. In game there is no collision, since the two sides are separate Lua states.
- **The fix: resolve by the form of the name.** Every project client require uses a slash (`arcade/sky`), and every project server require uses a dot (`arcade.sky`); the reviewers found no exception.
  - **The searcher:** the test runner installs one that owns only the project's prefixes, `arcade`, `cnr` and `copsAndRobbers`. It looks up slash names only in the client folder and dot names only in the server folder. Every other name, such as the test fixture `tests.fake_game`, falls through to the stock search.
  - **It runs first,** before the stock path searcher. `tests/test_nearby.lua` and `tests/test_roads.lua` change `package.path` mid-run, and `server/CopsAndRobbers/main.lua` re-adds the server folder to it. `tests/test_reload.lua` asserts that path stays unchanged, which a searcher doesn't affect.
  - **Caches:** the `package.loaded` keys already differ, so they don't collide.
- **Tests prove it:**
  - `require("arcade/sky")` returns the client module, with `apply` and `restore`.
  - `require("arcade.sky")` returns the server module, with `pick` and `payload`.
  - Both are required in one test that runs both sides.
  - The West Coast integration test in `test_main.lua` keeps passing.
- **How the runner installs the searcher** is the builder's.

The test files that require a moved module, 18 today, switch their requires to the new names. That includes `test_shelter.lua`, `test_sight_conditions.lua` and `test_heli_client.lua`. Two of them are `test_rain` and `test_lightning`.

## Engine assumptions

1. **Nested load and unload, settled before any code.** The plan's first task is an engine probe on the local test server. Following the authority, each assumption is probed before the code depends on it. The probe checks:
   - that `extensions.load` of a second extension works from inside the first one's `onExtensionLoaded`, followed by `setExtensionUnloadMode`. Reviewers found that BeamNG's loader already handles a load from `onExtensionLoaded`;
   - that `extensions.unload` of the second works from inside the first one's `onExtensionUnloaded`;
   - that a second extension whose `onExtensionUnloaded` throws inside `pcall(extensions.unload, ...)` is still unloaded and can be loaded again;
   - that BeamMP's `RemoveEventHandler(event, source)` removes the handlers registered under that source.

   The probe also records:
   - that a game reloaded after an unload is a fresh instance, with fresh module state and exactly one working handler per event;
   - that setting the game's mode back to `auto` stops the engine reloading it on the next mod activation.

   The mod script isn't probed. It copies today's proven two-line pattern (`load(...)` and `setExtensionUnloadMode(..., "manual")`), and in-game check 5 confirms that `arcade` and the game stay loaded across a map change.

   **Fallback, from the authority's probe 3:** if a nested unload fails in the real engine, the game extension stays loaded but dormant. It does nothing until the manager activates it, and it reaches the world only through the manager's services. The plan adapts its unload tasks to that.
2. **Hook order across extensions.** The order in which BeamNG calls `onClientEndMission` on two loaded extensions. The design doesn't depend on it: the sky drop is idempotent, and the manager has no `onUpdate` in 2.x. In-game check 5 confirms it.
3. **An outside unload of the game.** Whether the manager can learn that the game was unloaded from outside, for example by checking `extensions.isExtensionLoaded`. If it can't, the conditions stay until the next round's apply or the manager's own unload, which reset them. Unloading the game from the console is a developer action.
4. **Handlers after a reload.** BeamMP keeps an old handler next to a new one under the same event. A reviewer confirmed this in BeamMP's installed `MPGameNetwork.lua`. Handlers with owners, removed on unload, cover it. The probe and in-game check 6 confirm it.
5. **Scene objects in `MissionGroup` go with the mission** on a map change. BeamNG calls `clientEndMission` before `MissionGroup:deleteAllObjects()` (`ge/server/server.lua:18`). Object handles that no longer exist are detected by object id. In-game check 5 confirms both.

## Behaviour change

- **The game's BeamMP handlers are removed when it unloads.** Before, they stayed registered, so reloading the client mod mid-session made each server event reach the old and the new handlers. This goes in the release notes, as a fix that matters only when the mod is reloaded.
- **The game's unload, mission-end and server-leave hooks catch and log their own errors.** Before, an error there left the mod half unloaded, or could stop the engine's mission teardown. Players see nothing unless that error happens.
- **The order of ground-model writes becomes sorted.** Players don't notice it; it makes the traces deterministic.
- **Any obvious bug this step touches** is fixed, tested, and listed here and in the release notes, as the maintainer allows.

There is no other player-facing change.

## Automated acceptance

- **Server:**
  - the golden traces are byte-identical;
  - `test_sky`, `test_weather` and `test_climate` pass against the moved modules, with the window as an input;
  - the grounding tests pass against the game's function;
  - the lightning-clock tests in `test_main.lua` pass unchanged, now answered by the manager: practice, a rejoin under a new id, and the old id rejected;
  - a time limit of `0`, `nil`, a positive limit and one above the horizon give today's `endAt`;
  - `arcade/` requires no `cnr` module.
- **Client:**
  - the client traces are byte-identical, run as described above;
  - every client test passes with requires updated to `arcade/`;
  - `arcade/` requires no `copsAndRobbers/` module.
- **Names in the moved condition modules** (server `arcade/sky`, `weather`, `climate`, `strikeSchedule`, the conditions service, and the client's condition modules under `arcade/`). The only `cnr_` names allowed are:
  - the events `cnr_sky`, `cnr_lightningPositions` and `cnr_lightningClock`;
  - the scene objects `cnr_precipitation`, `cnr_rain_sound`, `cnr_lightning_flash`, `cnr_lightning_bolt_*` and `cnr_thunder_*`;
  - the material `cnrLightningBoltRod`, the art paths under `/art/shapes/cnrLightning/`, and the thunder clips under `/art/sound/cnr/`;
  - the log tags `cnr_sky` and `cnr_lightning`;
  - the player text "after release" in the prep forecast.

  These are renamed at 3.0.0. Other `arcade/` modules from earlier steps, such as `arcade/cars.lua` with `cnr_roundSetup`, aren't part of this check.
- **The safety net:**
  - a test unloads the manager, through its real `onExtensionUnloaded` and the fake `extensions` described above, while a thunderstorm round runs and the game's cleanup body throws.
  - Afterwards:
    - the game is no longer registered;
    - the environment matches the saved state;
    - grip is dry;
    - none of the condition objects listed above remains. The helicopter's objects aren't in scope; they are #110's.
  - Loading the manager again gives a fresh game instance with one handler per event.
- **Handlers:** after the game unloads, a server event reaches no game handler, and a `cnr_sky` sent before the reload isn't applied. After a reload each event reaches exactly one, using the harness's BeamMP handler list.
- **Mission end:** both hook orders give the same engine effects. A game that throws at mission end with live lightning leaves no lightning on the next map's first round.
- **The `cnr_sky` gate:** a sky with no gate registered isn't applied, and neither is one whose gate throws.
- **Two-sided module names:** the tests under "Tests: one module name, two sides" pass.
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
5. **A map change during a thunderstorm round:** leave the round and load another map. The new map's sky and grip are its own, no lightning object remains, and `arcade` and `copsAndRobbers` are both still loaded.
6. **Reloading mid-round:** unload `arcade` mid-round. No rain, lightning or wet grip remains. Loading it again works, and each server event reaches one handler.

They guard parity in the real engine, and confirm engine assumptions 2, 4 and 5. Assumption 1 is settled earlier, by the probe.

## Calls made after the review

The spec reviews (Codex and Claude, 2026-11-28) raised these points, and the builder doesn't need to ask about them:
- **No manager `onUpdate` in 2.x.** The game calls the manager's update at today's points, which keeps the frame order. Nothing needs a frame while no game is loaded, because unloading resets the conditions at once.
- **The game supplies the runner and grid positions and the audience,** and the service applies today's fallback order. So the service doesn't learn about runners or practice.
- **Each extension owns and removes its BeamMP handlers,** which fixes old handlers firing after a reload.
- **Nested load and unload are probed first.** Reviewers checked the engine code, and the authority's dormant-game fallback applies if the real engine disagrees.
- **The game's own lifecycle hooks catch their errors,** so BeamNG always finishes unloading and tearing down the mission. Only the unload hook detaches the game's callbacks, first. Protecting the manager against other games is #75's.
- **The manager sets the game's unload mode back to `auto` before unloading it,** so the engine doesn't reload it on its own.
- **`units` moves to the manager.** It is a display preference with no game rule in it, and `sky` needs it.
- **The `cnr_sky` gate stays the game's,** registered with its listener, for exact parity.
- **Ground-model writes are sorted** to make the traces deterministic.
- **The traces record effects at call time,** including object fields and method calls. #110 adds its own scenarios rather than re-recording these.

## Where this differs from the authority

- **Who drives the conditions in a round:** the spec has the manager set the conditions for a round and restore them after. In 2.x the game drives pick, apply and restore through the manager's services (decision 2). The manager takes them over when the round cycle moves fully into the base.
- **When the manager resets without the game:** the spec has the manager reset the services when a round ends or the game fails. Here the manager resets on its own unload, when it unloads the game, at mission end, and when a game attaches. Round end stays in the game's `endRound`. A failing game in mid-round is step 5's (#75), which adds the `pcall` around game calls and the cleanup without the game. In 2.x the game protects its own lifecycle hooks instead.
- **The world-change registry** comes in #110 (decision 6).
- **The lightning flashes setting** stays a game player setting until #110.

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
- **The server's lightning-clock reply:**
  - **The manager answers (chosen):** with today's checks, using its round state, the roster and the strike audience. Any game gets lightning.
  - **The game answers until 3.0.0:** less change now, but every new game would have to copy the handler.
