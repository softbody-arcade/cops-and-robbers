# Split step 3b: the rest of the client moves to the manager

Ticket: [#110](https://github.com/softbody-arcade/cops-and-robbers/issues/110), under [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69) and arcade-base#1.

- **The authority** is the arcade manager spec, arcade-base `docs/superpowers/specs/2026-11-27-arcade-manager-design.md` ("the base spec"): the "Who owns what" table, "Failure and cleanup" and "Loading: Client".
- **The roadmap and seam map** are in [the step 1 plan](../plans/2026-11-27-manager-game-split.md) ("The seam", "The 2.x steps"). Its client table is this step's scope.
- **Step 3, part 1** is [the round-conditions spec](2026-11-28-client-split-round-conditions-design.md) (#73, 2.18.0). It built the client manager extension `arcade`, its condition services, handler ownership and the client traces. This step starts from that code. The link resolves once #73 is merged and this branch is rebased onto develop.
- **The maintainer's decisions** for this step are on #110 (2026-11-28). The step 3 decisions on #73 still apply.

## Why

After #73, the manager extension owns only the round conditions. Every other piece of client plumbing a second game would need is still inside `copsAndRobbers`: traffic, spectating, input and spawn locks, name tags, app placement, round cars, headlights and the player settings file. The helicopter's scene objects and the light bars are created and removed by game code alone, so nothing undoes them if the game's cleanup doesn't run.

This step moves the rest of the seam map's client table to the manager. The manager half is then complete before 3.0.0 moves it into arcade-base. At 3.0.0 a second game reuses the manager's services as they are, and writes only its rules and content.

## Goals

- **Every row of the seam map's client table** is owned by the side it names. The table, with where each row lands, is under "Ownership after this step".
- **New manager services**, next to `arcade.conditions`: `world` (the world-change registry), `traffic`, `spectate`, `locks`, `tags`, `apps`, `cars`, `lights` and `prefs`.
- **The game reaches the manager only through the service tables** that `arcade.lua` publishes (decision 5).
- **The game changes the world only through the manager.** No `copsAndRobbers/` file makes a world-changing engine call (see "No direct world changes").
- **The manager's cleanup doesn't depend on the game.** Every new service has a reset that undoes what it holds, and the registry removes whatever is still listed. The manager runs these resets at the safety-net points #73 set up (see "Cleanup").
- **The four cleanup gaps** are checked in game first, then fixed or filed.
- **Client traces:** this step adds its own scenarios and recorded effects before anything moves. They stay byte-identical through the step. The eight trace files #73 recorded stay byte-identical too, and so do the server golden traces.
- **Players see, hear and feel nothing different,** apart from the confirmed cleanup gaps this step fixes.

## Non-goals

- **The content of the apps.** What the HUD, panel, leaderboard and How to play show, built by `hud.lua`, `hudfeed.lua` and the `CnR*` payloads, stays the game's until step 4 (#74) turns it into data (decision 2).
- **A manager frame of its own.** As in #73, the game calls the manager's steps at today's points in its frame (see "The frame").
- **Splitting the mod into two ZIPs.** That happens at 3.0.0 (decision 4 on #73).
- **Loading a game by a server-given name, or switching games.**
- **Session and sequence numbers, `pcall` around game calls, and client errors as lost participants.** Those are step 5's (#75).
- **The HUD after a mid-session reload (#117) and the throwing sky drop (#118).** Both stay filed. #117 needs a server-side join payload, and #118 is in the condition code #73 moved.
- **New settings, new behaviour, or renaming events, scene objects, files or app ids.** Those get the manager's names at 3.0.0.

## Anti-goals

- **The manager learns Cops and Robbers concepts:** the runner, cops, the helicopter, head start, catching, evolving builds, or any `cnr_` payload other than its own events. At 3.0.0 the manager moves to arcade-base without edits for any game.
  - Event, scene-object, file, app-id, action-group and log-tag names keep their `cnr_` or Cops and Robbers form through 2.x. They are listed under "Automated acceptance".
  - Internal names that carry game words are renamed. For example, `runnerOut` becomes "traffic held".
- **Something survives cleanup:** a helicopter object, a light-bar signal, a recovery patch, a hidden name tag, an action lock, a wrapped engine function, traffic or a parked-car record left behind after the round ends, the player leaves or changes map, or an extension unloads.
- **A different frame or message order.** The traces catch it.
- **Cleanup that calls game code.** The manager's resets run only manager code and registry data.

## Decisions

The maintainer's, on #110 (2026-11-28):

1. **The world-change registry: the manager creates.**
   - The game decides what exists, where it is, how it looks and when it goes away. The manager makes the engine calls that create and remove scene objects, and keeps the list.
   - Vehicle changes, such as a car's light-bar signal, and temporary files are registered as data: an undo command per car and key, or a folder and file pattern.
   - Cleanup removes whatever is still listed and runs only that data. The game keeps its handles and moves its objects every frame.
2. **Apps: placement only.** This step moves app placement and layouts, saved placements, opening and closing, the "How to play seen" flag and the "hide HUD" preference. The route marker stays the game's, drawn through a manager call.
3. **The manager handles its own server messages:** `cnr_trafficStart`, `cnr_roundCars` and `cnr_parkBystanderCars`, as it handles `cnr_sky`. The game supplies its part through hooks.
4. **The manager owns `settings/cnr_settings.json`.**
   - It owns the global player settings: auto headlights, hiding the HUD and lightning flashes.
   - It stores the game's keys for the game: siren, searchlight beam, helicopter sound and model, and route. The game declares those keys.
   - The path and format stay the same. The file splits into sections at 3.0.0.
5. **The game reaches the manager only through its services.**
   - No `copsAndRobbers/` file requires an `arcade/` module, and a test enforces this.
   - The conditions service's `forecast` and `WEATHER` get their callers.

The step 3 decisions on #73 that this step builds on:
- **The game calls the manager.**
- **The manager loads the game.**
- **One ZIP until 3.0.0.**
- **The world-change registry belongs in this step,** built together with its first real users.

## How it works

### The contract: services and hooks

**Services.** `arcade.lua` publishes one table per service, as it publishes `arcade.conditions` today. A service function is the only way game code reaches the manager.
- **Game code that needs a service** gets it from the extension. Either `copsAndRobbers.lua` passes the service into a module when the game loads, or the module reads `arcade.<service>` when it's called. Which one is the builder's choice.
- **No `require("arcade/...")` in any `copsAndRobbers/` file** (decision 5). That changes seven sites on `feature/client-split`:
  - `sightConditions`, `traffic` and `hudfeed` require `arcade/sky`;
  - `hud` and `hudfeed` require `arcade/units`;
  - `groundSight` requires `arcade/streetLights`;
  - `shelter` requires `arcade/roof`.

  `traffic` itself moves to the manager.
- **Read functions the game needs** are published on the matching service, such as `units` and `streetLights` lookups. The conditions service's `forecast` and `WEATHER` are already published and now get callers: the HUD's forecast line and `sightConditions`.

**Hooks.** The game attaches one table of hooks when it loads, as it attaches `{ gate, onSky }` through `conditions.setGameHooks` today. The manager drops them when it unloads the game, and when the game's own unload detaches them. Every hook is called under `pcall`. If a hook throws, the manager logs it with the `arcade` tag and falls back to the safe answer listed below.

| Hook | What the game answers | Used by | Safe answer when missing or throwing |
|---|---|---|---|
| `gate()` | Whether this player is in a round or watching one (today's `active or spectating`) | `cnr_sky`, bystander parking, the light-sync and patch steps | `false` |
| `onSky(payload)` | Updates the HUD's sky line and "New sky" notice | `cnr_sky` | nothing |
| `trafficHeld()` | Whether newly started traffic waits until release (today's `not runnerOut`) | `cnr_trafficStart` | `false` |
| `onRoundCars(previous)` | Redoes sight and hiding after the round-car list changes (today's `groundSight.replaced`, `retiredCar`, `hidingBuiltAt`) | `cnr_roundCars` | nothing |
| `requestReset(kind)` | Applies the game's reset rules (`"place"` or `"road"`) | the reset hooks and the recovery patch | nothing (the reset is refused) |
| `ui(msg)` | Handles the game's UI actions (`apply`, `color`, `sitOut`, `hello`, and game-only settings side effects) | `arcade.ui` | nothing |
| `watchable()` | The car ids a spectator may cycle through (today's round cars plus AI cars) | camera cycling | an empty list |
| `carName(id)` | A display name for a local car the game spawned, such as an AI driver | the spectating name | `nil` |
| `vehicleDestroyed(id)`, and the other engine vehicle callbacks the game needs | The game's part of an engine callback | engine vehicle callbacks (see "Engine callbacks") | nothing |

The hook names are the builder's. The list above is what the hooks have to cover.

**The UI bridge.** The apps call `copsAndRobbers.ui(...)` through one helper, `client/ui/modules/copsAndRobbers/hud.js`. That helper calls `arcade.ui(...)` instead.
- **The manager handles:** `setting` for global keys, `toggleApp` and `help`.
- **Game-key settings:** the manager stores them and then passes them to the game's `ui` hook, which handles side effects such as preparing the helicopter model.
- **Everything else** goes to the game's `ui` hook unchanged.

The panel's and board's calls (`copsAndRobbers.panel`, `board`, `configs`, `newBuild`) stay the game's until step 4.

**Calls back from vehicle Lua.**
- The recovery patch and the vehicle-mode capture run inside each car and call back into the game engine by extension name: `copsAndRobbers.requestReset` and `copsAndRobbers.vehicleModes`. They call `arcade.requestReset` and `arcade.vehicleModes` instead.
- `arcade.requestReset` passes the call to the game's `requestReset` hook.
- The vehicle-mode capture is a car-tools concern and stays inside the manager.

### The world-change registry, `arcade.world`

The registry holds three kinds of entry, each undone by data alone.

**Scene objects.** The game asks the manager to create them, and to remove them:
- `world.createObject(class, name, setup)`:
  - creates the object with `createObject(class)`;
  - calls the game's `setup(obj)` under `pcall` to set fields before registration;
  - registers it under `name`, adds it to `MissionGroup`, records it, and returns the handle.

  The checks the helicopter modules make today stay the same: a failing setup deletes the object, and an object that didn't register is deleted. The function returns `nil` and the error, so the game logs it with its own tag, as today.
- `world.removeObject(handleOrName)` deletes the object and drops its entry. It's safe to call when the object is already gone.
- **Users:**
  - the searchlight (`SpotLight`, `heli.lua`);
  - the rotor sound (`SFXEmitter`, `heliSound.lua`);
  - the van model and its warm-up copy (`TSStatic`, `heliVan.lua`).

  Each module calls the registry where it calls `createObject` and `delete` today, in the same order. Its leftover sweeps by name (`scenetree.findObject(NAME)`) stay as they are, for parity.

**Vehicle changes.** `world.setVehicle(carId, key, command, undo)`:
- sends `command` to the car, and records `undo` for that car and key, replacing any earlier entry for the same pair;
- `world.clearVehicle(carId, key)` sends the recorded `undo` and drops the entry;
- **The user is the light-bar signal.** The game decides the signal from its rules (`ownLights.lightbarSignal`: off for the runner, lights or siren for a cop) and sets it with key `lightbar`, command `set_lightbar_signal(n)` and undo `set_lightbar_signal(0)`. The cop's switch-off at round end becomes `world.clearVehicle(own, "lightbar")`, at the same point in `endRound`, with today's command.

**Temporary files.** `world.writeFile(path, text)` and `world.sweepFiles(dir, pattern, keep)`:
- the helicopter's model copy goes to `/temp/cnr`, with its sweep of stale variants in `/temp/cnr` and `/temp/temp/cnr`;
- the manager writes and sweeps, and records the folder and pattern;
- **the current copy isn't deleted at cleanup.** It's a cache that survives sessions today, and deleting it would rewrite the model on every join. The registry's record makes sure only the manager writes there, and lets 3.0.0 decide the lifetime.

**Cleanup of the registry**, `world.reset()`:
- deletes every recorded scene object that still exists, inside `pcall`;
- sends every recorded vehicle undo to cars that still exist;
- empties the lists. It makes no engine call when the lists are empty.
- **At mission end** the scene objects go with the mission, as #73 found for lightning (`MissionGroup:deleteAllObjects()` runs after the hooks). The registry drops handles to objects that no longer exist, found by object id, the same way the lightning service does. A lookup that throws counts as alive.

### The services

Each service is a module under `client/lua/ge/extensions/arcade/`, required by `arcade.lua` only. The modules move from `copsAndRobbers/` with their tests. Below, "today" means `feature/client-split`.

**`traffic`** (from `traffic.lua`): civilian traffic, freezing it while held, its headlights, the spawn check, the reported cars, the late cleanup and hiding traffic name tags.
- **The manager handles `cnr_trafficStart`** and asks the `trafficHeld` hook. It sends `cnr_trafficCars` itself, with today's payload.
- **The game calls** `traffic.release()` at the runner's go, and `traffic.stop()` in `endRound`, at today's points.
- **The weather it reads** comes from the conditions service, set at today's point in the frame.
- **`traffic.label`,** the board's "Traffic: N per player" or "for the runner" text, is game wording and moves into the game's board code.

**Round cars** (`roundCar`, `roundCarOwners`, `isTraffic`, from `traffic.lua`):
- the manager keeps the round-car list from `cnr_roundCars`;
- after a change, it calls the `onRoundCars` hook with the previous own and watched keys, so the game can redo sight and hiding as today.

The service that holds the list is the builder's choice.

**`spectate`** (from `spectator.lua`): parking own cars and their trailer hitches, putting them back, camera cycling, the watched name, and leaving a watched car for the free camera.
- **The manager handles `cnr_parkBystanderCars`,** with today's checks: nothing happens while the `gate` hook says the player is in a round or watching one.
- **The repeated parking** (`updateCarCleanup`'s spectating and bystander branch) is a manager step. The game calls it at today's point. Cars the game spawned through `cars` are excluded, as AI cars are today.
- **The game calls** `spectate.park()` and `spectate.restore()` from `cnr_spectate` and `endRound`, as today. Unloading mid-round still drops the parked-car record instead of restoring it, as `endRound(true)` does today (see "Behaviour change").
- **Camera cycling:** the manager registers `onVehicleCycleSwitchPerformedByUser` and cycles through the `watchable` hook's ids. The seat is the manager's from then on (see the cleanup gaps).

**`locks`** (from `inputs.lua`): the action-filter groups `cnr_locked`, `cnr_resetKey`, `cnr_parts` and `cnr_lightbar`, the reset hooks (`resetGameplay`, `spawn.teleportToLastRoad`), the big-map teleport guard, the recovery patch, the edit locks and the spawn locks.
- **The game says what to lock and when,** as today: in a round, watching, watching AI, the parts menu during evolving prep, and the light-bar keys for the runner.
- **The reset hooks** call the game's `requestReset` hook.
- **The recovery patch** is sent at today's interval, from the step the game calls. The manager records every car it patched, so it can remove the patch from each one (gap 4).
- **`resetIsBound`** (the binding warning) is published on `locks`.

**`tags`** (from `hiding.lua`): hiding name tags and the minimap wrapper.
- The game decides whom to hide (`copHidingSets`, the runner-shown rule) and passes the target, `{ keys, vids }`.
- The manager writes `hideNametag`, re-asserts it each tick, wraps and unwraps the minimap draw, and clears everything on reset.

**`apps`** (from `apps.lua` and `placement.lua`, decision 2): placing apps in the current layout, saved placements (`settings/cnr_app_placements.json`), opening, closing and toggling, layout changes, leaving, and the "How to play seen" flag (`settings/cnr_help_seen.json`).
- The app set and its ids (`copsAndRobbersHud`, `copsAndRobbersAnnouncements`, `copsAndRobbersHowToPlay`, `copsAndRobbersPanel`, `copsAndRobbersLeaderboard`) move with it as manager data, under their current names until 3.0.0.
- The manager registers `onGameStateUpdate` and `onWorldReadyState` for placement.
- `hudfeed` calls the manager's `apps.update` where it calls `apps.update` today.
- **The route marker:** `apps.setRoute(target)` and `apps.clearRoute()` wrap `core_groundMarkers.setPath`. The game decides when to draw it, as today.

**`cars`** (from `copsAndRobbers.lua` and `modes.lua`): the tools a game uses for round cars.
- **What the tools do:**
  - spawn or replace a car with options (model, config, colour, pose);
  - wait for the car to be placed, then teleport it, restore its vehicle modes, and report its server id;
  - freeze and unfreeze it, re-asserting the freeze;
  - teleport it, with the two-second reset suppression;
  - put a reset car back at its last pose (`onVehicleResetted`);
  - track the last pose, with today's jump check;
  - capture and restore vehicle modes (`settings/cnr_vehicle_modes.json`);
  - remove extra own cars;
  - look for a replacement round car;
  - enter a car (`be:enterVehicle`);
  - queue a vehicle Lua command (`cars.queue(car, cmd)`) on a car the manager knows: own cars, cars spawned through the tools, round cars and traffic.
- **The game decides:** model, config (the cop light-bar plan in `vehicles.copConfig` and `lightbar.lua` stays the game's), colour, start pose, when to spawn or rebuild, what to do when placement finishes (`cnr_myVehicle` with its rebuild id, the pending AI setup), and what a failed spawn means (its HUD text).
- **AI practice cars** stay the game's (`ai.lua`), but are spawned, commanded and deleted through `cars`. The manager knows them, so its cleanup removes any that are left. The AI's driving commands, holds and lights go through `cars.queue`.
- **The explosion on catch** is `cars.queue(car, "fire.explodeVehicle()")`.
- **Placement:** `placeVehicle`, `pendingPlacement`, `updatePendingPlacement`, `updateOwnCar`, `retireRoundCar`, `replacementRoundId` and `teleport` are split along this line. The game keeps the state that's about its round, such as `rebuildId`, `role` and `drivingPractice`.

**`lights`** (from `ownLights.lua` and the frame steps):
- own headlights at night or in bad weather, following the global `headlights` setting;
- the periodic light-state sync to the own car, the cars the game passes (its AI cars) and traffic, in today's order: own, then the game's cars, then traffic.

The game still decides the light-bar signal, through `world`. AI headlights and the AI cop light bar stay in `ai.lightsOn`, through `cars.queue`.

**`prefs`** (from `playerSettings.lua`, decision 4): reads and writes `settings/cnr_settings.json`.
- **Global keys:** `headlights`, `hudHidden` and `lightning`.
- **The game declares its keys** when it attaches, with default and choices: `siren`, `beam`, `sound` and `model` (booleans) and `route` (`always`, `sight` or `never`).
- **The file keeps today's path, format, defaults and validation.**
- **The lightning-flashes setting** now belongs to the manager, as the base spec lists it. Turning it off hides the lightning visuals at once, as today. The game no longer passes the flag into the lightning step.

### Ownership after this step

| Seam map row | After this step |
|---|---|
| Round conditions | Manager (#73), unchanged |
| Civilian traffic, its name tags, lights and freeze | Manager `traffic` |
| Parked own cars and hitches while spectating, camera cycling and the seat | Manager `spectate` |
| Action-filter groups, reset hooks, big-map guard, recovery patch, spawn and edit locks | Manager `locks` |
| Name-tag hiding and the minimap wrapper | Manager `tags`; the game says whom to hide |
| App placement and layouts, the HUD apps, the route marker | Manager `apps` for placement; the content stays the game's until step 4; the route is drawn through `apps` |
| Round car spawn, replace, placement, freeze, paint, vehicle modes | Manager `cars`; the game decides what and when |
| Own headlights at night and the light-state sync | Manager `lights` |
| AI practice cars and the light sync to them | Game, through `cars`; the game's cars are passed to the light sync |
| Helicopter light, van model, its `/temp/cnr` copies, rotor sound | Game objects through `world` |
| Light bar and siren signal, explosion on catch | Game, through `world` and `cars.queue` |
| Gas-station lookup | Game (it loads the facilities extensions to read them; see "No direct world changes") |
| How to play seen flag | Manager `apps`, per game (one game in 2.x) |
| Event handlers and module cleanup on unload | Each extension its own; the manager's state (preferences, help seen, app placements, vehicle modes) outlives a game unload |
| Sight, ground sight, shelter, tunnels, visibility | Game; it reads conditions through the service |

### Events

The manager registers these with source `arcade`, and removes them on its unload as #73 does:

| Event | Today | After |
|---|---|---|
| `cnr_trafficStart` `{ count }` | game → `traffic.start(count, not runnerOut)` | manager `traffic`, asking `trafficHeld` |
| `cnr_roundCars` `{ keys }` | game → `traffic.setRoundCars`, then its own updates | manager round cars, then the `onRoundCars` hook |
| `cnr_parkBystanderCars` `{ on }` | game, after its `active or spectating` check | manager `spectate`, after the `gate` hook |
| `cnr_trafficCars` (sent) | game sends what `traffic.tick` returns | manager `traffic` sends it at the same point in the frame |

The game keeps every other handler. Payloads and names are unchanged.

### The frame

The game keeps its `onUpdate`, and calls each manager step at today's point, in today's order (`copsAndRobbers.lua` `onUpdate`). Concretely:
- the hitch step first;
- conditions and the traffic weather;
- placement, car cleanup and the own-car step;
- the AI tick (game);
- the traffic tick;
- the patch and light-bar step;
- headlights, then the light sync;
- the watched car;
- lightning;
- ground sight (game);
- hiding, with the target from the game and the effects from `tags`;
- the helicopter (game, objects through `world`);
- the build and vehicle-mode capture;
- the edit-lock enforcement;
- the HUD, whose `hudfeed` calls `apps.update`.

The plan lists the exact split of each step.

- **No manager `onUpdate` in 2.x,** as decided in #73. When no game is loaded, nothing needs a frame, because the manager's resets act at once.
- **Accepted gap:** traffic cars that finish spawning after a developer unloads the game aren't removed until the next traffic start. Today's 15-second late cleanup runs only from the traffic tick. Unloading the game is a developer action.

### Engine callbacks

The manager registers the engine vehicle callbacks: `onVehicleSpawned`, `onBeforeVehicleReplaced`, `onVehicleDestroyed`, `onVehicleResetted` and `onVehicleCycleSwitchPerformedByUser`.
- It runs its own part, then calls the game's hook, in the order today's single handler uses.
  - **Example:** `onVehicleDestroyed` today runs `spectator.forgetVehicle`, then `ai.destroyed`, then the round-car retire. Afterwards the manager runs the spectate and car-tools parts, and calls the game's `vehicleDestroyed` hook at the point that keeps today's effect order.
- The game stops registering these engine hooks itself. The order then doesn't depend on the order in which BeamNG calls two extensions (engine assumption 2 on #73).
- Tests pin the order of each callback.

### No direct world changes

A test reads every file under `client/lua/ge/extensions/copsAndRobbers/` and `copsAndRobbers.lua`, and fails on any of these:
- `createObject`, `registerObject`, `MissionGroup`, `:delete()`;
- `queueLuaCommand`, `queueAllObjectLua`;
- `core_vehicles.` calls that spawn, replace, clone or remove, and `spawn.safeTeleport`;
- `be:enterVehicle`, `setFreeCamera`, `setGameCamera`;
- `core_input_actionFilter`, `resetGameplay`, `teleportToLastRoad`, `teleportToPoi`;
- `hideNametag`, `drawOtherVehicles`;
- `gameplay_traffic`, `setDynDataFieldbyName`;
- `core_groundMarkers`;
- `writeFile`, `jsonWriteFile`, `FS:removeFile`, `directoryCreate`;
- `require("arcade/`.

**Allowed:**
- `extensions.load("freeroam_facilities")` and `extensions.load("freeroam_gasStations")`. The gas-station lookup loads them to read map content, and changes nothing a player sees.
- Field writes on handles the game got from `world.createObject`. The helicopter moves its own objects.
- `debugDrawer` calls, which draw for one frame only.
- `loadJsonMaterialsFile`, which loads the helicopter's material definitions and doesn't change the scene.

Reads stay allowed: `getObjectByID`, `getPlayerVehicle`, `MPVehicleGE`, `castRayStatic`, `map`, `core_camera`, `core_vehicles.getModel` and `getConfigList`, and `scenetree.findObject`. The exact patterns are the builder's, but the test must catch each listed call.

### Cleanup

Every new service has `reset()`.
- **It undoes what the service holds:**
  - `traffic` deletes its traffic and clears its tags;
  - `spectate` drops the parked-car record and the hitch restore;
  - `locks` releases every group and restores every wrapped function. It removes the recovery patch from each car it patched;
  - `tags` clears the tags and unwraps the minimap;
  - `cars` unfreezes the round car and deletes the cars it spawned for the game;
  - `lights` forgets its state;
  - `world` runs its cleanup.
- **It does nothing when the service is idle.** So after the game's own cleanup, it makes no engine call.
- **Order:** the order of the resets follows the game's unload today: `hiding.unload` first, then `endRound(true)`.

The manager runs the resets at #73's safety-net points:
- **when it unloads the game** (before its condition reset, after `pcall(extensions.unload, ...)`);
- **when it unloads itself;**
- **when a game attaches its hooks,** so a new instance never inherits a previous one's round;
- **at mission end:** the parked-car record is dropped, the registry drops handles to removed objects, and `tags` and `locks` are released. The game's own mission-end cleanup still runs first or second, either way. Each reset is idempotent, so both hook orders give the same effects. A test checks this, as #73's test does for the sky.

`prefs`, `apps` placements, the help flag and vehicle modes outlive a game unload. They are the manager's state.

**The stale game on reload** (a deferred item on PR #111): when `arcade` loads and finds the game extension still registered, it unloads the game first, with the same steps as its own unload, then loads it fresh. A test covers the case: the engine leaves the game loaded, and `arcade` is loaded again.

### The cleanup gaps

From a read-only inventory, not yet confirmed in game:

| Gap | What the code does today |
|---|---|
| 1. A runner's light-bar signal isn't cleared at round end | `endRound` sends `set_lightbar_signal(0)` only when the player was a cop |
| 2. The seat isn't returned after camera cycling | Cycling enters other cars with `be:enterVehicle`; at round end the player is put back only through the first restored parked car |
| 3. `isTraffic` is written on the own car | `deleteTraffic` calls `setDynDataFieldbyName(own, "isTraffic", 0, "")` on the seated car |
| 4. The recovery patch isn't removed from other cars | The unpatch goes only to `getPlayerVehicle(0)` when the locks are released |

- **Checked in game first,** by the playtest suite `cnr_110_gaps` (see "In-game checks"). It runs on develop after #73 merges, before any code moves.
- **A confirmed gap** whose fix is in code this step moves is fixed in this step, on today's code, before its traces are recorded. It gets a test, a line under "Behaviour change" and a line in the release notes. Fixing first keeps the rule that traces are never re-recorded. #73's trace files record none of these effects, so they don't change.
- **A gap that isn't confirmed** is recorded on #110 with the suite's result.
- **A gap whose fix needs a decision** is filed as its own issue.

### Client traces

#73's recorder, harness and eight scenario files stay as they are. This step's first build task, before any move, adds:

- **New recorded effects,** in today's format, one line per call:
  - `veh:queueLuaCommand`, with a stable label for the car;
  - `core_vehicles.spawnNewVehicle` and `replaceVehicle`, and `spawn.safeTeleport`;
  - `be:enterVehicle`, and `commands.setFreeCamera` and `setGameCamera`;
  - `core_input_actionFilter.setGroup` and `addAction`;
  - replacing and restoring `resetGameplay`, `spawn.teleportToLastRoad`, `freeroam_bigMapMode.teleportToPoi`, the minimap's `drawOtherVehicles` and the wrapped `core_vehicle_partmgmt`, `core_vehicle_colors` and `core_vehicles` functions;
  - `hideNametag` writes;
  - `gameplay_traffic` calls and `setDynDataFieldbyName`;
  - vehicle `delete`;
  - the `ui_appLayouts` calls;
  - `jsonWriteFile` and the file calls;
  - `core_groundMarkers.setPath`.
- **One effect set per scenario file.** #73's eight files are checked with #73's effect set, so they stay byte-identical. This step's files use the extended set.
- **New scenarios:**
  1. A cop round with traffic: setup, the round car replaced and placed, the freeze, vehicle modes restored, traffic held then released, headlights at night, the light sync, round end.
  2. A runner round with evolving prep: the parts menu, paint, a rebuild, the light-bar keys, a reset that's allowed, one that's refused, and a native reset put back at the last pose.
  3. A spectator: own car and trailer parked, camera cycling, watching AI practice, round end with the car and hitch restored.
  4. Bystander parking on, then off.
  5. Name tags: a runner hiding cops, and a cop with the runner hidden, with the minimap wrapper.
  6. A helicopter round: the light, sound and van objects created and removed, and the model copy.
  7. App placement: first load, a layout change, How to play opened and closed, the help flag, leaving.
  8. Player settings: headlights, lightning flashes and route changed, and the file written.
  9. Unloading the manager mid-round, with all of the above live and the game's cleanup body throwing; then mission end.
- **The stubs** grow fakes for what the new effects need: action filter, traffic, layouts, camera commands, the vehicle manager and MP vehicle tables. The scenarios run in several processes first, to find order that varies between runs. Any such order is made deterministic before recording, as #73 did for ground models.
- **Recorded before any move,** never re-recorded afterwards. A mismatch later is a bug in the task.

### Tests: one module name, two sides

The server already has `arcade.traffic`, and the client's traffic module becomes `arcade/traffic`. #73's searcher resolves slash names to the client folder and dot names to the server folder. `test_traffic.lua`, which has server and client cases, proves it still works with both loaded.

## Engine assumptions

No new engine path is needed. The assumptions this step relies on are confirmed by its in-game checks:
1. **Vehicle Lua can call `arcade.*`** by extension name, as it calls `copsAndRobbers.*` today (the recovery patch and the mode capture).
2. **The engine vehicle callbacks reach the `arcade` extension** as they reach `copsAndRobbers` today.
3. **The light-bar undo works on a car whose signal the game set,** and isn't overridden by the car's own controller after a round.
4. **`world.createObject` gives the same objects as today,** with fields set before registration. The traces check the calls. The helicopter checks in game confirm the result.

## Behaviour change

- **The confirmed cleanup gaps,** fixed as described above. Which ones depends on the in-game results.
- **The manager's safety net now also covers** traffic, parked cars, locks, tags, round cars, AI cars, headlights and the registry. Players see nothing unless the game's own cleanup fails.
- **A stale game left loaded** is unloaded before a fresh load.
- **Unloading mid-round still drops parked cars instead of restoring them,** as today. The base spec says the manager puts spectators' parked cars back. Changing that is a separate behaviour change, filed as an issue rather than made here.

There is no other player-facing change.

## Automated acceptance

- **Traces:** #73's eight client trace files, this step's new files and the server golden traces are byte-identical.
- **Contract:**
  - no `copsAndRobbers/` file requires an `arcade/` module;
  - `arcade/` requires no `copsAndRobbers/` module;
  - the "No direct world changes" test passes.
- **Names in the moved modules** (`arcade/traffic`, `spectate`, `locks`, `tags`, `apps`, `placement`, `cars`, `lights`, `prefs`, `world` and `arcade.lua`). The only `cnr_` or Cops and Robbers names allowed are #73's list plus:
  - the events `cnr_trafficStart`, `cnr_roundCars`, `cnr_parkBystanderCars` and `cnr_trafficCars`;
  - the action-filter groups `cnr_locked`, `cnr_resetKey`, `cnr_parts` and `cnr_lightbar`, and the recovery patch's vehicle global `cnrOrig`;
  - the files `settings/cnr_settings.json`, `settings/cnr_app_placements.json`, `settings/cnr_help_seen.json` and `settings/cnr_vehicle_modes.json`;
  - the app ids and folders listed under `apps`, the layout marker `cnrAutoPlaced` and the light-sync key `cnrLightSync`;
  - the log tags `cnr_spectate` and `cnr_hiding`;
  - the player texts that name the game or the AI ("Teleporting is disabled during a Cops and Robbers round", "You can't spawn a car while watching the AI", "You can't remove a car while watching the AI").

  These are renamed at 3.0.0.
- **The safety net:** a test loads `arcade` and runs a cop round with traffic, the helicopter, hidden tags and a light bar. Then it unloads `arcade` while the game's cleanup body throws. Afterwards:
  - no registry object remains, and the light-bar undo was sent;
  - no traffic remains, and no tag is hidden;
  - every action group is released, every wrapped function is restored, and the recovery patch is removed from each patched car;
  - the parked-car record is empty;
  - the conditions are reset, as in #73.

  A second test does the same while spectating with a parked car.
- **Hooks:** a missing or throwing hook gives the safe answer in the hooks table and logs the error. Each one is tested.
- **Events:** after a game unload, `cnr_trafficStart`, `cnr_roundCars` and `cnr_parkBystanderCars` still reach the manager. `trafficHeld` and `gate` then give their safe answers.
- **Engine callbacks:** each callback's order of effects matches today's.
- **Mission end:** both hook orders give the same effects.
- **Settings file:**
  - reading a file written by today's code gives the same values;
  - a change writes the same file today's code writes;
  - an unknown key is dropped, and a bad value falls back to its default, as today.
- **PR #111's deferred tests:**
  - where `setGameHooks` runs its reset;
  - that the manager's mission-end hook leaves lightning alone;
  - the stale-game reload described under "Cleanup".
- **`make test`, `make vuecheck` and `make package` pass.** The ZIP contains the new `arcade/` modules, and no moved `copsAndRobbers/` module.

## In-game checks

Two playtest suites for the shared runner (arcade-base#44's contract, as #120's suites do), in `probes/playtest/suites/`. Each check gives a PASS, FAIL, SKIP or NOTE line. `ask` is used only for what needs a human: something to see or hear, or what the second client shows.

**`cnr_110_gaps`:** one client, on develop after #73 merges, before the build moves anything. One check per gap:
1. A practice round as runner in a car with a light bar, then its end. Read the car's light-bar signal after the round.
2. A watch-only AI practice, cycling to an AI car, then the round's end. Is the player back in their own car?
3. A practice with traffic, then its end. Read the own car's `isTraffic` field before and after, and check whether `gameplay_traffic` lists the own car.
4. A round in which the own car has the recovery patch, then a change of seat (a replaced round car, or a second own car where the spawn rules allow it), then the round's end. Read `cnrOrig` on every own car.

The exact setups are the plan's. The results go on #110.

**`cnr_110`:** the release playtest, two clients, on the reviewed head. The suite runs on the maintainer's client, and asks the human what the second client shows:
1. **The mod loads:** `arcade` has loaded the game, every event reaches one handler, and the panel and HUD work.
2. **Traffic:** it spawns held, is released at go, has its lights on at night, and is gone at round end.
3. **Spectating:** the second client spectates. Its own car and trailer are parked and put back with the hitch, cycling works, and the seat is back after the round.
4. **Name tags:** as runner, the cops' tags and minimap marks are hidden. As cop with the runner hidden, the runner's are hidden. All return at round end.
5. **Locks and resets:** blocked actions stay blocked, the reset button resets through the game's rules, and everything is released at round end.
6. **Cars:** placement, freeze, paint, a rebuild, and vehicle modes kept across rounds.
7. **Headlights and the light bar:** auto headlights at night, a cop's lights and siren, and both off after the round.
8. **The helicopter:** light, sound and model show in a helicopter round, and nothing is left at its end.
9. **Apps:** placed on first load, a moved app keeps its place, and How to play opens once.
10. **Player settings:** a change persists across a rejoin, and the file still reads in the old version.
11. **Reloading mid-round:** unload `arcade` during a helicopter round with traffic. Nothing from the list under "The safety net" remains, and the reload works.
12. **The confirmed gaps** stay fixed.

Two clients are needed for checks 3 and 4. A two-client runner is arcade-base#43's. Until it exists, the suite asks the human at the second client.

## Where this differs from the authority

- **Who drives the services in a round:** the base spec has the manager set things up for a round and undo them after. In 2.x the game drives them through the services (#73's decision 2), and the manager's resets are a safety net at its own points.
- **Round end isn't a manager reset point** in 2.x, as in #73. Round end stays in the game's `endRound`.
- **The apps' content** stays the game's until step 4.
- **Parked cars on a failure** are dropped, not put back, as today (see "Behaviour change").

## Choices left to the builder

- **Names:** the service functions, the hook names, the module that holds the round-car list, and how game modules get their services.
- **Splitting the frame steps** and the placement code between game and manager, within the rules above.
- **The trace labels** for cars and functions, within #73's format rules.
- **The patterns** in the "No direct world changes" test.

## Approaches

- **The registry:**
  - **The manager creates (chosen):** the game decides, and the manager makes the engine calls and keeps the list.
  - **The game creates and registers handles:** less change, but a forgotten registration leaks.
  - **Undo functions:** cleanup would run game code.
- **The apps line:**
  - **Placement only (chosen).**
  - **Also the HUD plumbing:** starts step 4 early.
- **The manager's server messages:**
  - **The manager handles them (chosen),** with hooks.
  - **The game forwards them:** every game copies the handlers.
- **Player settings:**
  - **The manager owns the file (chosen).**
  - **Two writers:** risks lost changes.
  - **Split files now:** resets players' settings.
- **The contract:**
  - **Only through services (chosen).**
  - **Requires allowed:** the contract becomes whatever the game requires.

## Calls made for the maintainer to check

- **No manager frame,** with the accepted late-traffic gap after a developer unload.
- **No direct world changes,** enforced by a test, with the four exceptions listed.
- **The UI bridge and vehicle Lua call `arcade.*`.**
- **The engine vehicle callbacks move to the manager,** which calls the game's hooks.
- **The helicopter's model copy isn't deleted at cleanup,** because it's a cache. The registry records it.
- **Parked cars are still dropped on unload.**
- **Gap fixes land before the traces are recorded.**
- **PR #111's deferred items are done here.**
