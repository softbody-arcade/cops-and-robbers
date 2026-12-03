# Split step 3b: the rest of the client moves to the manager

Ticket: [#110](https://github.com/softbody-arcade/cops-and-robbers/issues/110), under [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69) and arcade-base#1.

- **The authority** is the arcade manager spec, arcade-base `docs/superpowers/specs/2026-11-27-arcade-manager-design.md` ("the base spec"): the "Who owns what" table, "Failure and cleanup" and "Loading: Client".
- **The roadmap and seam map** are in [the step 1 plan](../plans/2026-11-27-manager-game-split.md) ("The seam", "The 2.x steps"). Its client table is this step's scope.
- **Step 3, part 1** is [the round-conditions spec](2026-11-28-client-split-round-conditions-design.md) (#73, 2.18.0). It built the client manager extension `arcade`, its condition services, handler ownership and the client traces. This step starts from that code, released in 2.18.0.
- **The maintainer's decisions** for this step are on #110 (2026-11-28). The step 3 decisions on #73 still apply.
- **Code references** are to develop at 2.18.0, which is the code `feature/client-split` built. `main` means `client/lua/ge/extensions/copsAndRobbers.lua`, and bare module names are under `copsAndRobbers/`.

## Why

After #73, the manager extension owns only the round conditions. Every other piece of client plumbing a second game would need is still inside `copsAndRobbers`: traffic, spectating, input and spawn locks, name tags, app placement, round cars, headlights and the player settings file. The helicopter's scene objects and the light bars are created and removed by game code alone, so nothing undoes them if the game's cleanup doesn't run.

This step moves the rest of the seam map's client table to the manager. The manager half is then complete before 3.0.0 moves it into arcade-base. At 3.0.0 a second game reuses the manager's services as they are, and writes only its rules and content.

## Goals

- **Every row of the seam map's client table** is owned by the side it names. Where each row lands is under "Ownership after this step".
- **New manager services**, next to `arcade.conditions`: `world` (the world-change registry), `traffic`, `spectate`, `locks`, `tags`, `apps`, `cars`, `lights` and `prefs`.
- **The game reaches the manager only through the service tables** that `arcade.lua` publishes (decision 5).
- **The game changes the world only through the manager.** No `copsAndRobbers/` file makes a world-changing engine call (see "No direct world changes").
- **The manager's cleanup doesn't depend on the game.** Every new service has a reset that undoes what it holds, and the registry removes whatever is still listed. The manager runs these resets at its safety-net points (see "Cleanup").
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
- **Restricting which cars a game may command.** Games are trusted code in the same Lua state. The car tools are the point where 3.0.0 can add a policy.

## Anti-goals

- **The manager learns Cops and Robbers concepts:** the runner, cops, the helicopter, head start, catching, evolving builds, or any `cnr_` payload other than its own events. At 3.0.0 the manager moves to arcade-base without edits for any game.
  - Event, scene-object, file, app-id, action-group and log-tag names keep their `cnr_` or Cops and Robbers form through 2.x. They are listed under "Automated acceptance".
  - Internal names that carry game words are renamed. For example, `runnerOut` becomes "traffic held".
- **Something survives cleanup:** a helicopter object, a light-bar signal, a recovery patch, a hidden name tag, an action lock, a wrapped engine function, a drawn route, an auto-placed app, traffic, AI cars or a parked-car record left behind after the round ends, the player leaves or changes map, or an extension unloads.
- **A manager event changes the world while no game is attached.**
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
- **No `require("arcade/...")` in any `copsAndRobbers/` file** (decision 5). That changes seven sites:
  - `sightConditions`, `traffic` and `hudfeed` require `arcade/sky`;
  - `hud` and `hudfeed` require `arcade/units`;
  - `groundSight` requires `arcade/streetLights`;
  - `shelter` requires `arcade/roof`.

  `traffic` itself moves to the manager.
- **Read functions the game needs** are published on the matching service, such as `units` and the street-light lookups. The conditions service's `forecast` and `WEATHER` are already published and now get callers: the HUD's forecast line and `sightConditions`.
- **Generic helpers moving modules need,** such as `serverVid`, `ownVehicle` and `uprightRotation` from `copsAndRobbers/game.lua`, which `traffic.lua:1` and `spectator.lua:1` require, get their own copy under `arcade/`. The game keeps its copy, or reads the manager's through a service. The builder chooses.

**The clock.** The manager has no frame. At the top of its `onUpdate`, the game passes its clock to the manager, and every manager step and manager-owned event handler uses that value. Today the game's clock advances only in `onUpdate`, so event handlers see the same value they see today, for example `traffic.start(..., clock)` from `cnr_trafficStart` (`main:1203`) and bystander parking (`main:412`).
- **A fresh game's clock starts at zero.** So when a game attaches, the manager resets every timestamp it keeps relative to that clock. Today the game's module cleanup resets them together with the clock. They include:
  - the app placement checks (`apps.lua:36`);
  - the traffic timers (`traffic.lua:22-24`);
  - the patch interval (`inputs.lua:122`);
  - the reset suppression (`main:61`);
  - the mode-capture and light timers (`main:77`, `main:85-86`).
- **What survives is placement state, not deadlines:** saved geometry, saved modes and preferences.

**Hooks.** The game attaches one table of hooks when it loads, as it attaches `{ gate, onSky }` through `conditions.setGameHooks` today. Attaching and detaching move to a lifecycle service, `arcade.game` (`attach(hooks)`, `detach()`, `unloaded()`), so the game reaches them through a published service table like everything else (decision 5). The manager drops them when it unloads the game, and when the game's own unload detaches them.
- **Every hook is called under `pcall`.** If one throws, the manager logs it with the `arcade` tag and uses the fallback listed below.
- **With no hooks attached,** a manager event that would change the world is ignored, as `cnr_sky` is today (`arcade.lua:70-78`).

| Hook | What the game answers or does | Used by | Missing or throwing |
|---|---|---|---|
| `active()` | Whether this player is in a round (today's `active`) | `cnr_sky`, bystander parking, the patch and own-car steps, the vehicle-mode capture and its callback (`main:868`, `main:1274`), the native-reset restore | the event or step does nothing |
| `spectating()` | Whether this player is watching a round (today's `spectating`) | `cnr_sky`, bystander parking, camera cycling, the watched car, the patch step's due check and the light sync (`main:875`, `main:900`) | the event or step does nothing |
| `onSky(payload)` | Updates the HUD's sky line and "New sky" notice. The traffic weather, which today's `onSky` also sets first (`main:420`), is set by the manager after applying the sky and before calling the hook | `cnr_sky` | nothing |
| `trafficHeld()` | Whether newly started traffic waits until release (today's `not runnerOut`) | `cnr_trafficStart` | the event is ignored; no traffic spawns |
| `onRoundCars(previousOwners)` | Gets the previous owner-to-car map, compares the runner's and its own entries with its `runnerId` and role, in today's runner-first order, then redoes sight and hiding (`main:1205-1217`) | `cnr_roundCars` | nothing (the list is still updated) |
| `requestReset(kind)` | Applies the game's reset rules (`"place"` or `"road"`) | the reset hooks and the recovery patch | the reset is refused |
| `ui(msg, changed)` | The game's part of every UI action (see "The UI bridge") | `arcade.ui` | nothing |
| `notify(text, tone)` | Shows a player notice in the HUD (today's `setNotify` and `hudfeed.event` calls) | traffic spawn failures, blocked edits and spawns, the big-map guard, a car that couldn't be put back | the notice is dropped and logged |
| `watchable()` | The car ids a spectator may cycle through (today's round cars plus AI cars) | camera cycling | an empty list |
| `carName(id)` | A display name for a local car the game spawned, such as an AI driver | the spectating name | `nil` |
| `missionEnd()` | The game's mission-end cleanup (today's `onClientEndMission` body) | the manager's `onClientEndMission` | the manager's resets still run |
| `serverLeave()` | The game's server-leave cleanup (today's `onBeamMPServerLeave` body, `leaveServer()`) | the manager's `onBeamMPServerLeave` | the manager's resets still run |
| `vehicleDestroyed(id)`, and the game's part of the other engine vehicle callbacks | The game's part of an engine callback | engine vehicle callbacks (see "Engine callbacks") | the manager's part still runs |

- The hook names are the builder's. The list above is what the hooks have to cover.
- `cnr_sky`'s gate becomes `active() or spectating()`, with today's behaviour.

**The UI bridge.**
- **The calls:** the apps call `copsAndRobbers.ui(...)` in two places, the helper `client/ui/modules/copsAndRobbers/hud.js` and the panel's Close button (`client/ui/modules/apps/CopsAndRobbersPanel/app.vue:161`). Both call `arcade.ui(...)` instead.
- **With no game attached, `arcade.ui` does nothing.** Today the calls are guarded with `if copsAndRobbers then`, so a manually placed panel left after a game unload can't change a layout or the help flag.
- **The manager does its part first:**
  - for `setting`: store the key if it's valid and changed, write the file, and for `lightning` turned off, hide the lightning visuals;
  - for `toggleApp`: toggle the app;
  - for `help`: open or close How to play, and when it's closed, set the seen flag and write its file.
- **Then the manager always calls the game's `ui` hook** with the message and whether a setting changed. The game does what it does today, in today's order and with today's dispatch (`main:1306-1337`):
  - for a changed setting: `hudfeed.settings` with the flat preference table, then preparing the helicopter model when `model` is turned on;
  - for `help`: `hudfeed.help`;
  - `apply`, `color` and `sitOut` run their handlers and return without a HUD push, as an unknown action does;
  - every `setting` (changed or not), `toggleApp`, `help` and `hello` ends with `hudfeed.pushNow()`.

  The engine effects come out in today's order: file writes and app or lightning calls, then the HUD push. #73's `thunderstorm.txt`, which records the immediate push after the lightning setting, stays byte-identical. Its scenario driver calls `arcade.ui` instead of the game's `ui`.
- **The panel's and board's other calls** (`copsAndRobbers.panel`, `board`, `configs`, `newBuild`) stay the game's until step 4.

**Calls back from vehicle Lua.**
- The recovery patch and the vehicle-mode capture run inside each car and call back into the game engine by extension name: `copsAndRobbers.requestReset` (`inputs.lua:41,43`) and `copsAndRobbers.vehicleModes` (`modes.lua:8`). They call `arcade.requestReset` and `arcade.vehicleModes` instead.
- `arcade.requestReset` passes the call to the game's `requestReset` hook. The vehicle-mode capture is a car-tools concern and stays inside the manager.
- **Timing:** these command strings are recorded in the new traces. So the forwarders and the new strings are added on today's code, before the new traces are recorded (see "Order of work").

### The world-change registry, `arcade.world`

The registry holds three kinds of entry, each undone by data alone. Every object it creates is either recorded or deleted, never both missed.

**Scene objects.**
- `world.createObject(class, name, setup)`:
  - creates the object with `createObject(class)`;
  - calls the game's `setup(obj)` under `pcall` to set fields before registration;
  - registers it under `name`, checks the registration, adds it to `MissionGroup`, records it, and returns the handle.

  If any step throws or the registration check fails, the registry deletes the object under `pcall` and returns `nil` and the error. The game logs it with its own tag, as today.
- **Each module's exact call sequence is kept, so the traces don't change.** That includes the emitter's `Sim.upcast` straight after creation (`heliSound.lua:65`), and the order of field writes, `canSave`, registration, the registration check and `addObject`. `create` takes options for the parts that differ between modules. The builder chooses how.
- `world.warmObject(class, name, setup)` is the transient variant the van's warm-up copy uses (`heliVan.lua:92-103`): create, set up, register, delete, all under `pcall`, with no `MissionGroup` add and no registration check, exactly as today.
- `world.removeObject(handleOrName)` deletes the object, and returns whether it's gone. Given a name, it also deletes an unlisted object of that name, for the modules' leftover sweeps (`heli.lua:102-103`, `heliSound.lua:43-44,162`, `heliVan.lua:123-124`). It's safe when the object is already gone.
- **An entry is dropped only once its object is gone.**
  - A delete that throws, or an object still found afterwards, keeps the entry as a pending removal. That covers a failed create and a failed warm-up too.
  - The next `removeObject` or reset retries it.
  - The game sees the result and keeps its own retry, as the rotor sound does today with an emitter that survives several deletes (`heliSound.lua:47-55`, `tests/test_heli_sound.lua:469`).
- **Users:** the searchlight (`SpotLight`, `heli.lua`), the rotor sound (`SFXEmitter`, `heliSound.lua`), and the van model and its warm-up copy (`TSStatic`, `heliVan.lua`). Each module calls the registry where it calls `createObject` and `delete` today, in the same order.
- **What the game still does to its objects:** field writes and method calls on objects it created through the registry, including ones it finds again by their registered name. Examples: positions, the light's brightness, and the emitter's `play` and `setVolumePitchCT` (`heliSound.lua:144-146`, `heliVan.lua:243-249`).

**Vehicle changes.**
- `world.setVehicle(car, key, command, undo)` sends `command` to the car. It records `undo` for that car and key, replacing any earlier entry for the same pair.
- `world.clearVehicle(car, key, final)` sends `final` to the car whether or not an entry exists, then drops any entry for that car and key.
- `world.undoVehicles(key)` sends the recorded undo to every remaining car with an entry under `key` that still exists, then drops those entries. With no entries, it makes no engine call.
- `world.forgetVehicles(key)` drops those entries without sending anything.
- **Entries are dropped** when their car is destroyed or replaced, through the engine callbacks. An undo never reaches a different car that reuses an id.
- **The light-bar signal is the user.**
  - The game decides the signal from its rules (`ownLights.lightbarSignal`).
  - The cop's lights or siren go through `setVehicle` with key `lightbar`, today's commands (the siren command keeps its vehicle-side capability check) and undo `set_lightbar_signal(0)`.
  - The runner's forced "off", sent every patch tick today (`main:879-880`), goes through `cars.queue` with no entry. Off needs no undo.
  - At round end the game calls `world.clearVehicle(own, "lightbar", set_lightbar_signal(0))` for a cop, at today's point (`main:684`), so the command is sent unconditionally as today.
  - **Other cars with an entry,** which exist only if a cop's patched car survived a seat change (gap 4's condition), depend on gap 4's in-game result (see "The cleanup gaps"):
    - **if gap 4 is confirmed,** round end calls `world.undoVehicles("lightbar")`, and those cars are switched off;
    - **otherwise,** round end drops those entries without sending anything (`world.forgetVehicles("lightbar")`), as today.

**Temporary files.**
- `world.writeFile(path, text, opts)` and `world.sweepFiles(dir, pattern, keep)` replace the helicopter's direct file calls (`heliVan.lua:40-50`, `:82-86`), with today's folder and name checks.
- The registry records each folder and pattern, and which files are marked `keep`.
- **The keep mark:** the current model copy in `/temp/cnr` (with its cache twin in `/temp/temp/cnr`) is marked `keep`. It's a cache that survives sessions today, and removing it would rewrite the model on every join.
- **At cleanup,** the registry sweeps each recorded pattern and removes every matching file not marked `keep`. Today's own sweep already leaves only the kept copy, so in practice the cleanup removes nothing new. It guarantees that a stray variant written through the registry doesn't outlive cleanup.
- **File entries survive a reset.** The game registers the model copy once per load, because `heliVan.prepare` returns early once it has a file (`heliVan.lua:106`). Listing the files is a read, so it doesn't count against "no engine call when idle". Only removals and writes are effects, and only those are recorded in the traces.

**Cleanup of the registry**, `world.reset()`:
- deletes every recorded scene object that still exists, found by object id, inside `pcall`. A lookup that throws counts as alive, as in #73's lightning service;
- sends every recorded vehicle undo to cars that still exist;
- sweeps the recorded file patterns;
- drops the vehicle entries, and drops each object entry whose object is confirmed gone. An object that survived its delete stays pending for the next reset;
- keeps the file entries.

It makes no call that changes anything when the lists are empty and no stray file exists.

At mission end the reset runs inside the mission-end hook, before the engine deletes `MissionGroup` (see "Cleanup"). So the registry never holds handles to objects the mission removed.

### The services

Each service is a module under `client/lua/ge/extensions/arcade/`, required by `arcade.lua` only. The modules move from `copsAndRobbers/` with their tests.

**`traffic`** (from `traffic.lua`): civilian traffic, freezing it while held, its headlights, the spawn check, the reported cars, the late cleanup and hiding traffic name tags.
- **The manager handles `cnr_trafficStart`** and asks the `trafficHeld` hook. It sends `cnr_trafficCars` itself, with today's payload.
- **The game calls** `traffic.release()` at the runner's go, `traffic.removeOwn()` on spectator entry (`main:382`) and `traffic.stop()` in `endRound`, at today's points. It reads `traffic.weather()` for the AI lights (`main:883`).
- **The weather it reads** comes from the conditions service, set at today's point in the frame.
- **`traffic.label`,** the board's "Traffic: N per player" or "for the runner" text, is game wording and moves into the game's board code.

**Round cars** (`roundCar`, `roundCarOwners`, `isTraffic` and `setRoundCars`, from `traffic.lua`):
- the manager keeps the round-car list from `cnr_roundCars`;
- after a change, it calls `onRoundCars` with the previous owner-to-car map;
- **without hooks, `cnr_roundCars` is ignored.** An empty list clears traffic name tags (`traffic.lua:113`, `:144`), so it's a world change too.

The service that holds the list is the builder's choice.

**`spectate`** (from `spectator.lua`): parking own cars and their trailer hitches, putting them back, camera cycling, the watched name, and leaving a watched car for the free camera.
- **The manager handles `cnr_parkBystanderCars`,** with today's checks and order (`main:406-417`). Nothing happens while `active()` or `spectating()` is true, or while either hook is missing or throws.
- **A car that can't be put back:** the warning goes through `notify`, as today.
- **The repeated parking** (`updateCarCleanup`'s spectating and bystander branch) is a manager step. The game calls it at today's point. Cars the game spawned through `cars` are excluded, as AI cars are today.
- **One timer, three users today.** `nextCarCleanup` drives the parking branch and the extra-car removal (`main:1045-1059`). The game also reads it to defer its AI setup (`main:194`), and round setup clears it through `placeVehicle` (`main:151`). The manager owns the timer. `cars` publishes whether a cleanup is pending, for the game's AI-setup check, and placing a round car clears it, as today.
- **The game calls** `spectate.park()` and `spectate.restore()` from `cnr_spectate` and `endRound`, as today. Unloading mid-round still drops the parked-car record instead of restoring it, as `endRound(true)` does today (see "Behaviour change").
- **Camera cycling:**
  - the manager registers `onVehicleCycleSwitchPerformedByUser`;
  - it acts only for local player 0 while `spectating()` is true;
  - it cycles through `watchable()`, and leaves the free camera even when that list is empty, as today (`main:1113-1120`).

**`locks`** (from `inputs.lua`): the action-filter groups `cnr_locked`, `cnr_resetKey`, `cnr_parts` and `cnr_lightbar`, the reset hooks (`resetGameplay`, `spawn.teleportToLastRoad`), the big-map teleport guard, the recovery patch, the edit locks and the spawn locks.
- **The game says what to lock and when,** as today: in a round, watching, watching AI, the parts menu during evolving prep, and the light-bar keys for the runner.
- **The reset hooks** call the game's `requestReset` hook. Blocked edits, blocked spawns and the big-map guard warn through `notify`.
- **The recovery patch** is sent at today's interval, to the seated own car while `active()`, from the step the game calls. The manager records every car it patched.
- **The two-second gate:** the patch step returns whether it was due (today's `inputs.patchDue`). The game uses that to gate its light-bar signal and its AI lights and holds, also while spectating, as today (`main:874-885`).
- **`resetIsBound`** (the binding warning) is published on `locks`.
- **The service tracks whether anything is held:** a group locked, a function wrapped, or a car patched. Its reset uses that, so it makes no engine call when nothing is held.

**`tags`** (from `hiding.lua`): hiding name tags and the minimap wrapper.
- The game decides whom to hide (`copHidingSets`, the runner-shown rule) and passes the target, `{ keys, vids }`.
- The manager writes `hideNametag`, re-asserts it each tick, wraps and unwraps the minimap's `drawOtherVehicles` (including the temporary `activeVehiclesIterator` swap), and clears everything on reset.

**`apps`** (from `apps.lua` and `placement.lua`, decision 2): placing apps in the current layout, saved placements (`settings/cnr_app_placements.json`), opening, closing and toggling, layout changes, leaving, refreshing the app files (`extensions.hook("onFilesChanged", ...)`), and the "How to play seen" flag (`settings/cnr_help_seen.json`).
- **The app set:** the ids `copsAndRobbersHud`, `copsAndRobbersAnnouncements`, `copsAndRobbersHowToPlay`, `copsAndRobbersPanel` and `copsAndRobbersLeaderboard` move with the service as manager data, under their current names until 3.0.0.
- **Engine hooks:** the manager registers `onGameStateUpdate` and `onWorldReadyState` for placement.
- **Start-up:**
  - when a game attaches, the manager runs its attach reset first;
  - then it refreshes the app files and starts placement, which the game does today just before attaching (`main:1181-1182`).

  At a normal load the attach reset is idle, so the effects come out in today's order. A reload can't take the just-placed apps out again.
- **Failed layout operations stay pending.**
  - **Today,** `apps.leave()` clears its bookkeeping even when a step fails (`apps.lua:165-176`, `placement.lua:72-118`), and the user-file removal swallows its error (`apps.lua:79-81`).
  - **What's tracked:** each leaving step is one operation per layout: removing an auto-placed app, resetting a stock layout the manager copied, and removing the user copy that hid a mod layout. Each reports whether it succeeded.
  - **On failure,** the operation stays on a pending list. The next reset retries it with today's checks, including the comparison against the original layout, so a player's later edits to that layout are kept.
  - **What counts as failure:** only a throw, or a write that didn't take. A comparison that fails because the player edited the layout counts as done, as today (`placement.lua:102-113`).
  - **Idle:** `apps` counts as idle only when the list is empty.
- **The frame:** `hudfeed` calls `apps.update` where it calls it today.
- **The help flag:** the game's `cnr_mode` handler asks `apps` whether How to play was seen, where it reads the file today (`main:614-620`).
- **The route marker:** `apps.setRoute(target)` and `apps.clearRoute()` wrap `core_groundMarkers.setPath`, and record whether a route is drawn. The game decides when to draw it, as today.
- **Reset:**
  - takes the auto-placed apps out of the layouts, as today's `apps.leave()` does, keeping saved placements;
  - clears a drawn route.

**`cars`** (from `main` and `modes.lua`): the tools a game uses for round cars.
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
  - queue a vehicle Lua command on a car the game names (`cars.queue(car, cmd)`).
- **Each spawned car has a lifetime,** set when it's spawned:
  - **A round car stays with the player.** That includes one spawned with `spawnNewVehicle` for a player who had no car (`main:144`). At round end, and on reset, it's unfrozen and forgotten, as `endRound` does today (`main:700-702`). It's never deleted.
  - **A disposable car** (AI practice) is deleted on reset. `ai.remove` deletes it normally, through the tools.
- **The game decides:**
  - model, config (the cop light-bar plan in `vehicles.copConfig` and `lightbar.lua` stays the game's), colour, start pose, and when to spawn or rebuild;
  - what happens when placement finishes: `cnr_myVehicle` with its rebuild id, and the pending AI setup;
  - what a failed spawn means, including its HUD text.
- **AI practice cars** stay the game's (`ai.lua`), but are spawned, commanded and deleted through `cars`. The AI's driving commands, holds and lights go through `cars.queue`.
- **The explosion on catch:**
  - the game resolves the target before `endRound`, as today, including the runner's active-car fallback (`main:910-928`);
  - it calls `cars.queue(target, "fire.explodeVehicle()")` after the result, at today's point (`main:722`).

  `cars.queue` doesn't check the target against the round-car list, which `endRound` has emptied by then.
- **Placement:** `placeVehicle`, `pendingPlacement`, `updatePendingPlacement`, `updateOwnCar`, `retireRoundCar`, `replacementRoundId` and `teleport` are split along this line. The game keeps the state that's about its round, such as `rebuildId`, `role` and `drivingPractice`.

**`lights`** (from `ownLights.lua` and the frame steps):
- own headlights at night or in bad weather, following the global `headlights` setting, while `active()`;
- the periodic light-state sync, while `active()` or `spectating()`, in today's order (`main:899-908`): the seated own car only while `active()`, then the cars the game passes (its AI cars), then traffic.

The game still decides the light-bar signal, through `world`. AI headlights and the AI cop light bar stay in `ai.lightsOn`, through `cars.queue`.

**`prefs`** (from `playerSettings.lua`, decision 4): reads and writes `settings/cnr_settings.json`.
- **Global keys:** `headlights`, `hudHidden` and `lightning`.
- **The game declares its keys** when it attaches, with default and choices: `siren`, `beam`, `sound` and `model` (booleans), and `route` (`always`, `sight` or `never`).
- **Keys nobody has declared yet:** the manager keeps their raw values from the file and writes them back unchanged. A write made before the game declares its keys, or while no game is attached, can't erase the game's settings.
- **The game reads** a flat table with today's eight keys, so the HUD payload (`hudfeed.lua:219`) is unchanged.
- **The file keeps** today's path, format, defaults and validation for declared keys.
- **The lightning-flashes setting** now belongs to the manager, as the base spec lists it. The manager reads it in the lightning step, and the game no longer passes the flag in.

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

The manager registers these with source `arcade`, and removes them on its unload, as #73 does:

| Event | Today | After |
|---|---|---|
| `cnr_trafficStart` `{ count }` | game → `traffic.start(count, not runnerOut, clock)` | manager `traffic`, asking `trafficHeld`; ignored without hooks |
| `cnr_roundCars` `{ keys }` | game → `traffic.setRoundCars`, then its own updates | manager round cars, then `onRoundCars`; ignored without hooks |
| `cnr_parkBystanderCars` `{ on }` | game, after its `active or spectating` check | manager `spectate`, after `active()` and `spectating()`; ignored without hooks |
| `cnr_trafficCars` (sent) | game sends what `traffic.tick` returns | manager `traffic` sends it at the same point in the frame |

The game keeps every other handler. Payloads and names are unchanged.

### The frame

The game keeps its `onUpdate`, and calls each manager step at today's point, in today's order (`main:1062-1103`):
1. the hitch step (`spectate`), with `dtSim`;
2. the clock, then conditions and the traffic weather;
3. placement (`cars`, then the game's completion), then car cleanup (the `spectate` parking branch, and the `cars` extra-car removal for an active round);
4. the reset lock (game, `updateResetLock`);
5. the own-car step (`cars`);
6. the AI tick (game);
7. the traffic tick (`traffic`);
8. the patch and light-bar step (`locks` patch, then the game's light-bar signal, then the game's AI lights and holds);
9. headlights, then the light sync (`lights`);
10. the watched car (`spectate`);
11. lightning;
12. ground sight (game);
13. hiding, with the target from the game and the effects from `tags`;
14. the helicopter (game, objects through `world`);
15. the build (game), then the vehicle-mode capture (`cars`);
16. the edit-lock enforcement (`locks`);
17. the HUD, whose `hudfeed` calls `apps.update`.

The plan lists the exact split of each step.

- **No manager `onUpdate` in 2.x,** as decided in #73. When no game is loaded, nothing needs a frame. The manager's resets act at once, and its world-changing events are ignored.
- **Accepted gap:** traffic cars that finish spawning after a developer unloads the game aren't removed until the next traffic start. Today's 15-second late cleanup runs only from the traffic tick. Unloading the game is a developer action.

### Engine callbacks

The manager registers the engine vehicle callbacks: `onVehicleSpawned`, `onBeforeVehicleReplaced`, `onVehicleDestroyed`, `onVehicleResetted` and `onVehicleCycleSwitchPerformedByUser`.
- It reproduces today's single handler's sequence, calling the game's hook at the point the game's part runs today.
  - **`onVehicleDestroyed`** (`main:1386-1390`): `spectate` forgets the car, then the game's `vehicleDestroyed` hook (`ai.destroyed`), then `cars` retires the round car if it was the destroyed one. The registry drops the car's vehicle entries at the end.
  - **Deletions the manager makes itself,** such as disposable cars removed by a reset, never reach the game's hook. The manager records the id when it deletes the car. When the engine's `onVehicleDestroyed` arrives for that id, now or after the reset returns, it retires its own records and skips the game. A deletion the game asked for, such as `ai.remove` through `cars`, reaches the game's hook as today.
  - **`onBeforeVehicleReplaced`:** `spectate` forgets the car, `cars.vehicleReplaced` drops disposable AI car ownership and marks the round car as being replaced, so mode replies requested before the replacement no longer count, then the registry drops the car's entries.
  - **`onVehicleSpawned`** calls `cars.vehicleSpawned` to check disposable AI car ownership and track round-car replacements, then calls `spectate.vehicleSpawned`.
  - **`onVehicleResetted`:** `cars`, with the game's `active()` check.
- The game stops registering these engine hooks itself. The order then doesn't depend on the order in which BeamNG calls two extensions (engine assumption 2 on #73).
- Tests pin each sequence.

### No direct world changes

A test reads every file under `client/lua/ge/extensions/copsAndRobbers/` and `copsAndRobbers.lua`, and fails on any direct call of these. A call through a manager service, such as `world.createObject`, is allowed.
- **Scene objects:** `createObject`, `registerObject`, `MissionGroup`, `delete`.
- **Vehicle commands:** `queueLuaCommand`, `queueAllObjectLua`.
- **Vehicles:**
  - `core_vehicles` functions that spawn, replace, clone or remove a car;
  - `spawn.safeTeleport`, `setClusterPosRelRot`;
  - `be:enterVehicle`.
- **Camera:** `setFreeCamera`, `setGameCamera`.
- **Input:** `core_input_actionFilter`, and replacing `resetGameplay`, `teleportToLastRoad` or `teleportToPoi`.
- **Name tags and minimap:** `hideNametag`, `drawOtherVehicles`, `activeVehiclesIterator`.
- **Traffic:** `gameplay_traffic`, `setDynDataFieldbyName`.
- **Layouts and the route:** `ui_appLayouts`, `saveLayout`, `setCurrentLayout`, `resetLayout`, `core_groundMarkers`.
- **Engine hooks:** `extensions.hook`.
- **Files:** `writeFile`, `jsonWriteFile`, `FS:removeFile`, `FS.removeFile`, `directoryCreate`.
- **Manager modules:** `require("arcade/`.

**Allowed:**
- `extensions.load("freeroam_facilities")` and `extensions.load("freeroam_gasStations")`. The gas-station lookup loads them to read map content, and changes nothing a player sees.
- Field writes and method calls on objects the game created through `world`, including ones it finds by their registered name. That covers the emitter's `play` and `setVolumePitchCT`.
- `debugDrawer` calls, which draw for one frame only.
- `loadJsonMaterialsFile`, which loads the helicopter's material definitions and doesn't change the scene.
- `guihooks.trigger` for the game's own app content, and `TriggerServerEvent` for its own messages.

Reads stay allowed: `getObjectByID`, `getPlayerVehicle`, `MPVehicleGE`, `castRayStatic`, `map`, `core_camera`, `core_vehicles.getModel` and `getConfigList`, `scenetree.findObject`, and `jsonReadFile`. The exact patterns are the builder's, but the test has a case for each listed call, including the `pcall(FS.removeFile, FS, ...)` form (`apps.lua:80`), and a case showing that the `world.` form passes.

### Cleanup

**Two levels of reset.** Every new service has two:
- `leave()` undoes what today's `leaveServer()` undoes, which the game runs at mission end and server leave;
- `reset()` also undoes what only an unload undoes today.

| Service | `leave()` (mission end, server leave) | `reset()` adds (unloads, game attach) |
|---|---|---|
| `traffic` | deletes its traffic, clears its tags and round state, as `traffic.stop` does | clears its timestamps |
| `spectate` | drops the parked-car record and the hitch restore, and clears the bystander-parking flag and the car-cleanup timer, as `endRound(true)` does on its first line (`main:661`) | clears its timestamps |
| `locks` | releases every group, restores every wrapped function, and removes the recovery patch from the cars still recorded (see gap 4 for which cars stay recorded after a normal round) | clears the patch interval |
| `tags` | clears hidden tags, as `hiding.clear` does. The pass-through minimap wrapper stays installed, as today | unwraps the minimap, as `hiding.unload` does, and clears its tick timestamp |
| `apps` | takes out the auto-placed apps, as `apps.leave` does, and clears a drawn route. Saved placements stay | resets placement deadlines (see "The clock") |
| `cars` | unfreezes and forgets the round car, and deletes disposable cars | resets its timers |
| `lights` | forgets its state | clears the light and sync timestamps |
| round cars | empties the list | nothing more |
| `world` | runs its cleanup | nothing more |

- **The manager's stored clock** is reset at attach too, before apps start. A test re-attaches a game after a long session and checks that placement, the tags tick and the light sync all run on the first frames.
- **A normal round end** is the game's `endRound`. As today, it doesn't take apps out or unwrap the minimap: the lobby and results still use the apps.
- **Idle means no engine call.** Each level does nothing when its service holds nothing at that level. So after the game's own cleanup it adds no effects. `apps` counts as idle only when no failed removal is pending.
- **The order** follows the game's cleanup today: `hiding.unload` (at unload only), then `endRound(true)`'s order, then `apps.leave`.

**Where the resets run.** Each point runs the manager's steps at that point, then its #73 condition steps:

| Point | Owner and order | Level |
|---|---|---|
| Mission end | The manager's `onClientEndMission`: the game's `missionEnd` hook (the sky drop, then `leaveServer()`), then the #73 steps (the sky drop, which writes nothing a second time, and the street-light clear), then `leave()` | `leave()` |
| Server leave | The manager's `onBeamMPServerLeave`: the game's `serverLeave` hook (`leaveServer()`), then `leave()`, then #73's condition reset, which is idle after a normal leave | `leave()` |
| The manager unloads the game | After `pcall(extensions.unload, ...)`; then the condition reset | `reset()` |
| The game unloads by itself (from the console, for example) | The game's unload ends with a protected call to `arcade.game.unloaded()` on the lifecycle service, after its own cleanup attempt. The manager runs its resets and drops the hooks. No game code runs in them | `reset()` |
| The manager unloads itself | As #73, with the new resets before the condition reset | `reset()` |
| A game attaches | Before apps start (see `apps`) | `reset()` |

- **The game stops registering `onClientEndMission` and `onBeamMPServerLeave` itself,** as it stops registering the vehicle callbacks. The effect order is then fixed, whichever extension BeamNG calls first.
  - After a normal game cleanup, the manager's steps are idle and add no effects.
  - After a game cleanup that threw, they undo what's left, before the engine deletes `MissionGroup`.
- **The condition reset isn't run at mission end.** #73's manager leaves lightning to the mission teardown there, and a test pins that (a deferred item on PR #111).
- **At server leave the map stays,** so the manager runs its idle-aware condition reset after `leave()`. A leave hook that threw before `endRound` cleared the lightning and restored the sky can't leave rain, wet grip or the sky lock behind. After a normal leave the reset is idle, so #73's `server_leave.txt` stays byte-identical.

**A round can't come back after a failed cleanup.** The game stays loaded across maps. If its `endRound` throws before it clears its round state, its next `onUpdate` would bring the round back after the manager's reset (`main:660-706`, `main:1085-1092`). For example, it could:
- wrap the minimap again;
- run the helicopter;
- send `cnr_change` for an evolving build (`main:487-504`);
- keep the HUD publishing the old round.

The fix:
- **`endRound` first captures the Lua values it needs,** with no call that could throw: whether the player was active, and their role.
- **It also detaches the game's AI records** (`ai.lua`'s car list) in a plain assignment. The normal cleanup deletes the cars from the detached list. If a later step throws, the game holds no AI ids, so neither `ai.tick` nor a later `ai.remove` can reach a car that reused one of those ids (`main:1074`, `ai.lua:83-93`, `ai.lua:190`). The manager finishes any deletions left from its own records.
- **Then it clears every round flag and every piece of pending work it resets today,** with plain assignments only. That includes `active`, `spectating`, `role`, `runnerOut` and `statusActive`, `pendingAISetup`, the build tracking, the reset lock and the pending placement.
- **The later steps use the captured values.** The own car is looked up under protection at today's light-bar point (`main:683`), not at the start. That changes the state order inside `endRound`, but no engine effect.
- **No hook can throw before the flags are clear.** The game's mission-end and server-leave hooks run each step under its own `pcall` (#73), and `leaveServer()` starts with `endRound`, whose first statements are those assignments.
- **`leaveServer()` runs each of its steps under its own `pcall`,** in today's order, as #73 did for the game's hooks. So `hudfeed.connect(false)` and the HUD's leave always run, even when `endRound` throws.
- **A test** makes a mission-end cleanup throw midway, then runs the first frames on the next map, and checks that no effect follows and the HUD isn't published.

**Pending work when the manager itself unloads.** Unloading the manager clears its modules, so its pending lists end there. The manager logs each unresolved entry. What's left can still be found:
- scene objects are in `MissionGroup`, so they go with the mission, and they carry their registered names, which a fresh manager's leftover sweeps remove. The van's warm-up copy, `cnr_heli_van_warm`, isn't in `MissionGroup`, so the fresh load's sweep looks up its name too (today's sweep looks up only `cnr_heli_van`, `heliVan.lua:122-125`);
- **an object whose create failed before it was registered** has no name to find. It's logged, and it stays until the engine tears down the mission or the game restarts. This is an accepted limitation of a developer path;
- auto-placed apps carry the `cnrAutoPlaced` marker in the layout files, which any later `apps.leave` removes.

The bookkeeping for a stock-layout reset or a hidden mod layout is lost, as it is on a reload today. Unloading the manager with a removal still failing is a developer path, and nothing more is kept across it.

**What outlives a game unload:** `prefs`, the app placements, the help flag and vehicle modes. They are the manager's state.

**The stale game on reload** (a deferred item on PR #111): when `arcade` loads and finds the game extension still registered, it unloads the game first, with the same steps as its own unload, then loads it fresh. A test covers the case where the engine leaves the game loaded and `arcade` is loaded again.

### The cleanup gaps

From a read-only inventory, not yet confirmed in game:

| Gap | What the code does today | Note from the spec review |
|---|---|---|
| 1. A runner's light-bar signal isn't cleared at round end | `endRound` sends `set_lightbar_signal(0)` only for a cop (`main:684`) | The runner's signal is forced to 0 every patch tick (`main:879-880`) and its keys are locked, so this may not happen |
| 2. The seat isn't returned after camera cycling | Cycling enters other cars (`main:1117`); at round end the player is re-seated only by the first restored parked car (`spectator.lua:145`) | Happens only for a spectator with no own car to put back |
| 3. `isTraffic` is written on the own car | `deleteTraffic` calls `setDynDataFieldbyName(..., "isTraffic", 0, "")` on the seated car from `getPlayerVehicle(0)`, whether it's the player's own or not (`traffic.lua:101-104`). It runs at traffic start and at stop | The baseline tested the earlier assumption that an own lobby traffic car could be reused in a round. The picker excludes AI traffic, registered parked cars, and vehicles in the `autoTraffic` or `autoParking` groups. A locally owned pickup can qualify after takeover if those markers are gone. The baseline confirmed that cleanup reached a spectator's foreign seat |
| 4. The recovery patch isn't removed from other cars | The unpatch goes only to the seated car when the locks are released (`inputs.lua:186`) | Happens only if a patched own car survives a seat change |

- **Checked in game first,** by the playtest suite `cnr_110_gaps` (see "In-game checks"). It runs on develop after #73 merges, before any code moves.
- **Preconditions:** each check records the condition that makes the gap possible, and the observation itself. If the condition can't be produced, the result is inconclusive and recorded with the code reading, not counted as a pass.
- **A confirmed gap** whose fix is in code this step moves is fixed on today's code, before the new traces are recorded. It gets a test, a line under "Behaviour change" and a line in the release notes. #73's trace files record none of these effects, so they don't change.
- **A gap that isn't confirmed** is recorded on #110 with the suite's result and the observation that rules it out.
- **A gap that's inconclusive** is filed as its own issue, with the precondition that couldn't be produced and the code reading, and linked from #110.
- **A gap whose fix needs a decision** is filed as its own issue too.

#110's "fixed or filed" holds for all four either way.

**Gap 4 decides how a normal round treats earlier cars:**
- **If it's confirmed,** round end removes the recovery patch from every car `locks` recorded, and switches off the light bar on every car `world` recorded.
- **If it's not confirmed, or inconclusive,** round end keeps today's behaviour: the unpatch and the light-bar switch-off go only to the seated car, and the records for other cars are dropped without sending anything.

The manager's failure path, a reset after a game cleanup that threw, undoes every car still recorded in both cases. That path has no equivalent today.

### Order of work

1. **The gap suite** runs on develop after #73 merges.
2. **On today's code:**
   - the confirmed gap fixes;
   - the vehicle-Lua callback forwarders, `arcade.requestReset` and `arcade.vehicleModes`, with the command strings switched to them.

   #73's traces stay byte-identical, since they don't record vehicle commands.
3. **The new traces** are recorded.
4. **The moves follow,** with every trace file byte-identical after each task.

### Client traces

#73's recorder and harness stay. They gain one option, the effect set a scenario file is checked with. #73's eight files use #73's set, so they stay byte-identical. This step adds:

- **New recorded effects,** in today's format, one line per call:
  - `veh:queueLuaCommand`, with a stable label for the car;
  - `core_vehicles.spawnNewVehicle` and `replaceVehicle`, `spawn.safeTeleport` and `setClusterPosRelRot`;
  - `be:enterVehicle`, and `commands.setFreeCamera` and `setGameCamera`;
  - `core_input_actionFilter.setGroup` and `addAction`;
  - replacing and restoring `resetGameplay`, `spawn.teleportToLastRoad`, `freeroam_bigMapMode.teleportToPoi`, the minimap's `drawOtherVehicles` and `activeVehiclesIterator`, and the wrapped `core_vehicle_partmgmt`, `core_vehicle_colors` and `core_vehicles` functions;
  - `hideNametag` writes;
  - `gameplay_traffic` calls and `setDynDataFieldbyName`;
  - vehicle `delete`;
  - the `ui_appLayouts` calls and `extensions.hook`;
  - `jsonWriteFile` and the file calls;
  - `core_groundMarkers.setPath`.
- **New scenarios:**
  1. A cop round with traffic: setup, the round car replaced and placed, the freeze, vehicle modes restored, traffic held then released, headlights at night, the light sync, round end.
  2. A runner round with evolving prep: the parts menu, paint, a rebuild, the light-bar keys, a reset that's allowed, one that's refused, and a native reset put back at the last pose.
  3. A spectator: own car and trailer parked, camera cycling, watching AI practice, round end with the car and hitch restored.
  4. Bystander parking on, then off.
  5. Name tags: a runner hiding cops, and a cop with the runner hidden, with the minimap wrapper.
  6. A helicopter round: the light, sound and van objects created and removed, the warm-up copy, and the model copy.
  7. App placement: first load, a layout change, How to play opened and closed, the help flag, leaving.
  8. Player settings: headlights, lightning flashes and route changed, an unchanged setting, and the file written.
  9. Unloading the manager mid-round with all of the above live, the game's cleanup succeeding; then mission end.
  10. A player with no car: a round car spawned for them, kept after the round.
  11. The explosion on catch, seen by a cop and by a spectator.
- **The throwing-cleanup case isn't a trace.** Today a throwing game cleanup leaves traffic, locks and tags in place, and the new safety net removes them by design. So that case is an assertion test (see "The safety net"), and its checks fail on today's code.
- **The stubs** grow fakes for what the new effects need: action filter, traffic, layouts, camera commands, the vehicle manager and MP vehicle tables.
- **Order that varies between runs:** the scenarios run in several processes first. Any order that varies is made deterministic before recording, as #73 did for ground models.
- **Recorded once, before any move** (step 3 of "Order of work"), and never re-recorded. A mismatch later is a bug in the task.

### Tests: one module name, two sides

The server already has `arcade.traffic` and `arcade.cars`. The client's modules become `arcade/traffic` and `arcade/cars`. #73's searcher resolves slash names to the client folder and dot names to the server folder.
- **Existing tests already hold both sides in one process:** `tests/test_traffic.lua` boots a client with `bootClient()`, and `tests/test_main.lua` boots both sides.
- **A new test** requires `arcade.traffic` and `arcade/traffic`, then `arcade.cars` and `arcade/cars`, in one process, and checks that each returns its own side's module.

## Engine assumptions

No new engine path is needed. The in-game checks confirm the assumptions this step relies on:
1. **Vehicle Lua can call `arcade.*`** by extension name, as it calls `copsAndRobbers.*` today (the recovery patch and the mode capture).
2. **The engine vehicle callbacks, `onClientEndMission` and `onBeamMPServerLeave` reach the `arcade` extension** as they reach `copsAndRobbers` today.
3. **The light-bar switch-off works** as today when it's sent through the registry.
4. **The registry gives the same objects as today.** The traces check the calls, and the helicopter checks in game confirm the result.

## Behaviour change

- **HUD layout on leave.** If the player moves, resizes or reorders an auto-placed HUD app, leaving keeps the user layout file. Previously, leaving removed that file when the remaining apps matched the layout from before placement.
- **Gap 2.** At round end, a spectator with no parked car who is seated in another player's car switches to the free camera.
- **Gap 3b.** Traffic cleanup calls `removeTraffic` and clears `isTraffic` on the seated car only when the local player owns it.
- **The manager's safety net now also covers** traffic, parked cars, locks, tags, apps and the route, round cars, AI cars, headlights and the registry. Players see nothing unless the game's own cleanup fails.
- **The manager ignores traffic, round-car and parking messages while no game is attached.** Today they reach no handler then either, since the game handles them.
- **Gap 1** was inconclusive in the baseline playtest. The runner's light-bar input was blocked. [#144](https://github.com/softbody-arcade/cops-and-robbers/issues/144)
- **Gap 3a** was inconclusive in the baseline playtest. The suite did not recognise the lobby traffic car. The picker excludes AI traffic, registered parked cars, and vehicles in the `autoTraffic` or `autoParking` groups. A locally owned pickup can qualify after takeover if those markers are gone. [#145](https://github.com/softbody-arcade/cops-and-robbers/issues/145)
- **Gap 4** was inconclusive in the baseline playtest. The cop's switch input was blocked, so the recovery patch could only be observed on the seated car. Normal round end keeps the seated-car cleanup. [#146](https://github.com/softbody-arcade/cops-and-robbers/issues/146)
- **A failed game cleanup** now always ends in the manager's resets, including at server leave and when the game is unloaded by itself.
- **A stale game left loaded** is unloaded before a fresh load.
- **Unknown keys in `cnr_settings.json`** are kept instead of dropped. Only a hand-edited file notices this.
- **Unloading mid-round still drops parked cars instead of restoring them,** as today. The base spec says the manager puts spectators' parked cars back. That change is filed as #124 rather than made here. #124 doesn't block this step's release, and its milestone moves off 2.19.0.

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
  - the player texts that name the game or the AI: "Teleporting is disabled during a Cops and Robbers round", "You can't spawn a car while watching the AI" and "You can't remove a car while watching the AI".

  These are renamed at 3.0.0.
- **The safety net.** A test loads `arcade` and runs a cop round with traffic, the helicopter, hidden tags, a drawn route and the cop's light bar. Then it unloads `arcade` while the game's cleanup body throws. Afterwards:
  - no registry object remains, and the light-bar undo was sent;
  - no traffic remains, no tag is hidden, and the minimap is unwrapped;
  - every action group is released, every wrapped function is restored, and the recovery patch is removed from each patched car;
  - no route is drawn, and no auto-placed app remains;
  - the round car is unfrozen and kept;
  - the conditions are reset, as in #73.

  The same checks fail on today's code. More tests run the same way:
  - while spectating with a parked car;
  - while watching AI practice, with its AI cars deleted;
  - at mission end, with the game's `missionEnd` throwing, at the `leave()` level, followed by the first frame on the next map;
  - at server leave, with the game's `serverLeave` throwing;
  - when the game unloads by itself, with its cleanup body throwing.
- **Hooks:** a missing or throwing hook gives the fallback in the hooks table and logs the error. Each one is tested. Without hooks, `cnr_trafficStart`, `cnr_roundCars`, `cnr_parkBystanderCars`, `arcade.ui`, `arcade.requestReset` and `arcade.vehicleModes` change nothing.
- **Engine callbacks:** each callback's sequence matches today's.
- **The UI bridge:** each action gives today's effects in today's order, including the push after an unchanged setting and the panel's Close.
- **The registry:**
  - a create that fails at each step leaves no object;
  - the warm-up copy keeps today's sequence;
  - a vehicle undo never reaches a replacement car;
  - a kept cache file survives the reset, and a stray variant doesn't.
- **The settings file:**
  - a file written by today's code reads back the same values;
  - a change writes the same bytes today's code writes;
  - a global-only write before the game declares its keys keeps the game's values;
  - a bad value falls back to its default, as today.
- **PR #111's deferred tests:**
  - where `setGameHooks` runs its reset;
  - that the manager's mission-end hook leaves lightning alone;
  - the stale-game reload described under "Cleanup".
- **`make test`, `make vuecheck` and `make package` pass.** The ZIP contains the new `arcade/` modules, and no moved `copsAndRobbers/` module.

## In-game checks

Two playtest suites for the shared runner (arcade-base#44's contract, as #120's suites do), in `probes/playtest/suites/`.
- Each check gives a PASS, FAIL, SKIP or NOTE line. `ask` is used only for what needs a human: something to see or hear, or what the second client shows.
- Each suite sets `steps.cleanup`, so it undoes its own changes however the run ends.

**`cnr_110_gaps`:** on develop (2.18.0), before any code moves. One client, except checks 2 and 3b, which need the second.
- Each check records its precondition and its observation. An unmet precondition gives NOTE "inconclusive" with the reason.
- A precondition must come from what a player can do in game. A state the suite forces by command doesn't count, because it could confirm a gap players can't reach.

**Two clients take part through one route,** because a normal round needs two participants (`server/CopsAndRobbers/cnr/game.lua:20`, `arcade/cycle.lua:155`), and private practice gives the other client bystander parking, not spectating:
1. both clients join and start a normal round as participants, with the maintainer's client as the runner and the second client as the cop. A runner's disconnect would end the round (`cnr/round.lua:702-705`);
2. after vehicle selection, the cop disconnects and rejoins;
3. as a late joiner, the cop watches the round as a spectator (`cnr/round.lua:556`), while the runner's round car survives the round's end.

The checks:
1. **Light bar:**
   - **Setup:** a practice round as runner, whose placed round car has a light bar. Round setup replaces the car you start in (`main:140`), so the check reads the placed car.
   - **Precondition:** the player turns the light bar on with their own input. The light-bar keys are locked for the runner (`main:325`) and the signal is forced off every two seconds (`main:879-880`), so this precondition is expected to fail. The check is then inconclusive, and the code reading says the gap can't happen.
   - **Observation:** the signal on that same car, at round end and two seconds later.
2. **Seat (two clients):**
   - **Setup:** the late joiner from the route above, with no own car to park, cycles to the runner's round car.
   - **Observation:** at the round's end, which car the late joiner sits in, or whether the free camera is on.
3. **`isTraffic`.** The baseline investigated whether the own-car protection applied to a reused lobby traffic car and whether the write reached someone else's car. The picker checks the vehicle’s current traffic and parking markers. The baseline did not establish which markers survived takeover.
   - **3a, the protection:**
     - **Setup:** a practice with traffic, in a lobby traffic car the player switched into. Lobby switching is off by default (`trafficEnableSwitching`), and the suite asks the human to turn it on.
     - **Observation:** the round car survives traffic start and stop.
   - **3b, another player's car (two clients):**
     - **Setup:** the route above, in a non-evolving round. During prep the late joiner cycles into the runner's car, then the runner presses New car. The re-pick sends `cnr_spectate` to the late joiner again (`Round:reroll`, `cnr/round.lua:359-360`), and its spectator entry runs `traffic.removeOwn()` on the car it's seated in (`main:382`). A next round wouldn't work, because the late joiner would be a participant in it.
     - **How it's observed:** on the late joiner's client, where the cleanup runs, the suite wraps `gameplay_traffic.removeTraffic` and records each target id, and whether that car is the player's own.
     - **Observation:** whether the write targets the other player's car, and whether that car is affected.
4. **Recovery patch:**
   - **Precondition:** an own car is patched in a round, and then survives a seat change made with the player's own input.
   - **Observation:** `cnrOrig` and the light-bar signal on that car after the round, since this result also decides how a normal round treats earlier cars.

   If the game's locks make the seat change impossible, the result is inconclusive.

Whenever a check can't confirm that it's reading the same car, or the state it set, the result is inconclusive.

The plan gives the exact setups. The results go on #110.

**Release playtest.** run `cnr_all` and the release phase of `cnr_110_gaps` on the reviewed head. The release phase uses two clients and repeats baseline gaps 2 and 3b.
1. **The mod loads:** `arcade` has loaded the game, every event reaches one handler, and the panel and HUD work.
2. **Traffic:** it spawns held, is released at go, has its lights on at night, and is gone at round end.
3. **Spectating,** in two parts:
   - **The late joiner** from the route above: cycling works, and the seat is returned after the round. A late spectator can't spawn cars in a normal round (`cnr/game.lua:521`), so this part doesn't check parking.
   - **The parked rig,** on the maintainer's client alone. It hitches a car and trailer in the lobby, sits out, and starts "Watch the AI" practice (`cnr/round.lua:343`), so it spectates with the rig parked. After the practice the car, the trailer and the hitch are put back, and the seat is returned. Parking waits until BeamMP has registered both ends of the rig (`spectator.lua:103`), which a rig built in the lobby satisfies.
4. **Name tags:** as runner, the cops' tags and minimap marks are hidden. As cop with the runner hidden, the runner's are hidden. All return at round end.
5. **Locks and resets:** blocked actions stay blocked, the reset button resets through the game's rules, and everything is released at round end.
6. **Cars:** placement, freeze, paint, a rebuild, vehicle modes kept across rounds, and the explosion on catch.
7. **Headlights and the light bar:** automatic low beam after placement at night, a cop's light bar during preparation, lights and siren after release, and the light bar off after the round.
8. **The helicopter:** light, sound and model show in a helicopter round, and nothing is left at its end.
9. **Apps:** placed on first load, a moved app keeps its place, How to play opens once, and the Host Panel's Close works.
10. **Player settings:** a change persists across a rejoin, and the file still reads in the old version.
11. **Reloading mid-round:** unload `arcade` during a helicopter round with traffic. Nothing from the list under "The safety net" remains, and the reload works.
12. **The confirmed gaps** stay fixed.

The two-client release phase first runs a normal round for check 4, then starts a fresh round for the late joiner in check 3 and the two confirmed gaps. Use the arcade-base multi-client runner.

## Where this differs from the authority

- **Who drives the services in a round:** the base spec has the manager set things up for a round and undo them after. In 2.x the game drives them through the services (#73's decision 2), and the manager's resets are a safety net at its own points.
- **Round end isn't a manager reset point** in 2.x, as in #73. Round end stays in the game's `endRound`.
- **The apps' content** stays the game's until step 4.
- **Release checks** follow the area split approved on #110. `cnr_all` includes the checks in the weather, traffic, rig, locks, cars, night, helicopter, How to play and reload areas. Name tags, late-joiner spectating and the confirmed gap rechecks run in the two-client release phase of `cnr_110_gaps`.
- **Parked cars on a failure** are dropped, not put back, as today (#124).

## Choices left to the builder

- **Names:** the service functions, the hook names, the module that holds the round-car list, and how game modules get their services.
- **Splitting the frame steps** and the placement code between game and manager, within the rules above.
- **How `world.createObject` takes the per-module differences** in its call sequence.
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

## Calls made after the review

The spec reviews (Codex and Claude, 2026-11-28) led to these. The builder doesn't need to ask about them.
- **The game's state reaches the manager as two hooks, `active()` and `spectating()`,** not one combined gate. Cycling, the patch and the own-car light sync each need only one of them.
- **Without hooks, the manager ignores world-changing events.**
- **The manager owns `onClientEndMission`,** as it owns the vehicle callbacks, and calls the game's hook first.
- **The UI bridge always ends in the game's `ui` hook,** so the HUD push and its order stay the same.
- **The vehicle-Lua forwarders land before the traces are recorded,** like the gap fixes.
- **The throwing-cleanup case is an assertion test,** not a trace.
- **Cars have a lifetime:** a round car stays with the player, and a disposable car is deleted.
- **`cars.queue` doesn't restrict targets,** so the explosion keeps reaching the runner's car after `endRound`.
- **The manager keeps settings keys nobody has declared,** so no write can erase the game's settings.

Round 2 (Codex and Claude, 2026-11-28) led to these:
- **Two reset levels:**
  - `leave()` matches today's `leaveServer()`: apps out, tags cleared, the minimap wrapper kept;
  - `reset()` also unwraps the minimap and resets deadlines.
- **The manager owns server leave as well as mission end,** and the game's own unload ends with a call to the manager's reset entry.
- **`endRound` clears its round flags first,** so a failed cleanup can't bring the round back on the next frame.
- **The attach reset runs before apps start,** and clears every clock-relative timer.
- **Failed layout removals stay pending** until a reset succeeds.
- **`world.undoVehicles` switches off surviving earlier cars** at round end.
- **`cnr_roundCars` is ignored without hooks.**
- **Inconclusive gaps are filed as issues.**

Round 3 (Codex, 2026-11-28) led to these:
- **`endRound` also clears its build tracking, reset lock and pending placement first,** and `leaveServer()` protects each step, so the HUD always disconnects.
- **Server leave also runs the idle-aware condition reset.**
- **Registry entries stay until their object is confirmed gone.**
- **`arcade.ui` does nothing with no game attached.**
- **Pending layout operations are tracked per layout,** with today's checks.
- **Gap 4's result decides whether a normal round undoes earlier cars.**
- **Gap check 2 needs the second client,** and the `isTraffic` check is split into a participant check and a spectator-entry check.

Round 4 (Codex and Claude, 2026-11-28) led to these:
- **Gap 3's write is deliberate for the own car.** The check tests the protection, and whether the write reaches another player's car.
- **Two clients take part through one route:** a normal round, then a late rejoin.
- **Gap preconditions must come from player input.**
- **`endRound` clears its flags with plain assignments first,** and looks the car up later.
- **Attach, detach and the game's own unload go through the lifecycle service `arcade.game`.**
- **Deletions the manager makes itself never reach the game's hooks.**
- **Pending work is logged when the manager itself unloads.** What's left is found again by name or marker.
- **Every reset row clears its timestamps,** and the manager's clock resets at attach.
- **A layout the player edited counts as done.**

Round 5 (Codex and Claude, 2026-11-28) led to these:
- **`endRound` detaches the game's AI records first.**
- **The two-client route names the roles:** the maintainer's client is the runner, and the second client is the cop who rejoins.
- **Gap 3b uses the same-round New car re-pick.**
- **The parked-rig check runs on one client** through "Watch the AI" practice.
- **The warm-up object's name joins the fresh-load sweep,** and an unregistered failed create is an accepted limitation.

## Calls made for the maintainer to check

- **No manager frame,** with the accepted late-traffic gap after a developer unload.
- **No direct world changes,** enforced by a test, with the listed exceptions.
- **The UI bridge and vehicle Lua call `arcade.*`.**
- **The engine vehicle callbacks and mission end are dispatched by the manager,** which calls the game's hooks.
- **The helicopter's current model copy is marked as a kept cache.** The registry sweeps only stray variants.
- **Parked cars are still dropped on unload.**
- **Gap fixes and the forwarders land before the traces are recorded.**
- **PR #111's deferred items are done here.**
