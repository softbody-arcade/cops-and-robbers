# Split step 3: the client manager and round conditions

Ticket: [#73](https://github.com/softbody-arcade/cops-and-robbers/issues/73), under [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69) and arcade-base#1. The authority is the arcade manager spec, arcade-base `docs/superpowers/specs/2026-11-27-arcade-manager-design.md` ("the spec"): decision 12 (round conditions), the "Who owns what" table, "Cleanup" and "Client". The roadmap and seam map are in [the step 1 plan](../plans/2026-11-27-manager-game-split.md) ("The seam", "The 2.x steps"). The maintainer's decisions for this step are on #73 (2026-11-28). The rest of the client side-effect table is step 3b, [#110](https://github.com/softbody-arcade/cops-and-robbers/issues/110).

## Why

Steps 1 and 2 split the server. The client is still one extension, `copsAndRobbers`: about 9,800 lines that run the round, the HUD and every change it makes to the world. The spec puts the world on the manager's side: a game reads the round conditions and asks the manager for changes, and the manager undoes all of them on cleanup, whatever the game did.

Round conditions are the first feature that spans both sides. The server picks the round's sky (time, date, weather and its changes, wind, lightning seed). Each client renders it: environment state, ground grip, rain and its sound, wind, the strike clock and lightning. Moving them gives the client a manager extension with real services in it, a pattern #110 repeats for traffic, spectating, locks, name tags, car tools and apps.

## Goals

- **A client manager extension, `arcade`,** is the only extension that starts on load, and it loads `copsAndRobbers`. In 2.x there is one game, so the name is fixed.
- **Round conditions are manager services on both sides.**
  - Server: `arcade.sky`, `arcade.weather`, `arcade.climate` and `arcade.strikeSchedule`, plus a conditions service on `ctx`.
  - Client: the sky, weather changes, rain, ground grip, wind, the strike clock, lightning, street lights and the roof check under `arcade/`.
- **Every world change the round conditions make goes through a world-change registry** that undoes it on cleanup, including when the game extension unloads.
- **Client traces:** golden files of every engine call the client makes for fixed event sequences, recorded before any move. They stay byte-identical through this step and #110, as the server's do.
- **Players see, hear and feel nothing different,** apart from the listed fixes.

## Non-goals

- **The rest of the client side-effect table:** traffic, spectating, input and spawn locks, name tags, car tools, apps and HUD placement, headlights, and the helicopter's objects. That's #110. They may call the new condition services, as today's modules call `sky`.
- **Splitting the mod into two ZIPs.** That happens at 3.0.0 (decision 4 on #73).
- **Loading a game by a server-given name, or switching games.** In 2.x the manager always loads `copsAndRobbers`.
- **New settings, or new behaviour of the sky, weather or lightning.**

## Anti-goals

- **The manager learns Cops and Robbers concepts.** That includes the runner, cops, the helicopter, head start, the countdown, the round time limit, and any `cnr_` payload other than its own condition events. At 3.0.0 the manager moves to arcade-base without edits for any game.
- **A world change survives cleanup.** For example, rain or a lightning object is still in the scene, ground grip still wet, or the environment still locked after a round ends, the player leaves, or the game extension unloads.
- **A different frame or message order.** The client traces and the server golden traces catch it.

## Decisions

These are the maintainer's, on #73 (2026-11-28):

1. **Two releases.** This is 2.18.0: client traces, the manager extension, the world-change registry, and round conditions on both sides. 2.19.0 (#110) does the rest of the table.
2. **The game calls the manager.**
   - The client manager extension exposes services, and the game calls them from its own round events.
   - The manager handles only its own events: `cnr_sky` and the two lightning events.
   - The manager never reads a Cops and Robbers payload.
   - This mirrors the server's `ctx`.
3. **The roof check moves to the manager.** Rain needs it. The game's sight reach stays with the game. This refines the seam map, which listed shelter as game.
4. **The manager loads the game, never the other way round.**
   - Only the manager's mod script loads an extension at start-up.
   - A game extension never loads itself, so a game's ZIP can sit next to other games' ZIPs.
5. **One ZIP until 3.0.0.** `CopsAndRobbers.zip` carries both extensions. At 3.0.0, arcade-base builds `Arcade.zip`.

Engine facts this design relies on, from the base's engine probes (arcade-base#32, results on arcade-base#1):
- **Probe 3, main path:** one extension can load and unload another at runtime. Hooks answer once while loaded, never after unloading, and once again after reloading.
- **Unloading discards the game's state,** so anything that must last across a game reload belongs to the manager.

## How it works

### Server

**Moved modules.** `cnr/sky.lua`, `cnr/weather.lua`, `cnr/climate.lua` and `cnr/strikeSchedule.lua` move to `arcade/` unchanged, apart from two cuts:

1. **The round's timeline becomes an input.** `weather.releaseAt(cfg)` and `weather.endAt(cfg)` read the game's `runnerCountdownSeconds`, `headStartSeconds` and `roundTimeLimitSeconds`. The manager instead takes a window from the game: `{ releaseAt = seconds after the round's start, endAt = seconds after its start }`, with the same values and the same `HORIZON_SECONDS` cap as today. `sky.pick(cfg, random, window)` passes the window to `weather.build`, which uses it where it used `releaseAt` and `endAt`. Cops and Robbers computes its window from its own keys.
2. **Helicopter grounding moves to the game unchanged.** `weather.groundedAt` and its use of `cnr.groundingWeather` move into `cnr/` (for example into `cnr/helicopter.lua`). `round.lua` calls the game's function where it calls `weather.groundedAt` today. The game's copy may use `arcade.weather.at` and `CHANGE_SECONDS`. `tests/test_weather.lua` keeps its grounding cases (fog to snow takes effect at once; storm to rain keeps the storm for its 60-second change), pointed at the game's function.

`sky.lua`'s unused `require("cnr.groundingWeather")` goes. `arcade/` requires no `cnr` module.

**The conditions service, `ctx.conditions`,** owns the round's sky and the lightning clock. The game calls it at the points where it uses `sky` and `strikeSchedule` today, so message order stays the same:

| Today (`cnr/game.lua`, `cnr/round.lua`) | After |
|---|---|
| `sky.pick(snapshot, math.random)` in `game:start` | `ctx.conditions:pick(snapshot, window)` returns the round's sky state. The game keeps it on the round as `current.sky`, where `round.lua` reads it for the result record and grounding |
| `sky.payload(current.sky, cfg, clock)` in the setup and spectate effects | `ctx.conditions:payload(current.sky, cfg, clock)` |
| On the `countdown` effect: start the lightning timer and strike cursor when `sky.hasThunderstorm`, then `announceLightning` | `ctx.conditions:startLightning(current.sky)`, then `ctx.conditions:tickLightning(current.sky, runnerPos, audience)` |
| `game:announceLightning` in `game:tick` | `ctx.conditions:tickLightning(current.sky, runnerPos, audience)` at the same point; `audience` is the issuer in practice, otherwise everyone (`-1`) |
| `gameCommands.sky` (New sky): the phase check, the reroll and the send of `cnr_sky` | The game keeps the command, its phase check and its refusal texts. `ctx.conditions:reroll(current.sky, cfg, targets)` does the reroll (up to 10 tries for a different time or weather) and sends `cnr_sky` to `targets` |
| `clientEvents.cnr_lightningClock` | Handled by the manager: the cycle registers `cnr_lightningClock` as a manager event, not in the game's manifest, and answers from the current round's sky. The game declares it no longer |
| `sky.record(...)` (`round.lua`, result) and `sky.hasRandom(cfg)` (panel) | The same functions, from `arcade.sky` |

The service keeps the lightning fields on the sky state table, as today: `lightningTimer`, `strikeCursor`, `lightningHorizon`, `lightningPositions`, `lastRunnerPos`. The exact method names are left to the builder.

**Settings.** The condition keys are already global (`timeOfDay`, `nightChancePercent`, `dayLength`, `weather`, `badWeatherChancePercent`, `weatherDriving`, `weatherChanges`, `weatherChangeMinMinutes`, `weatherChangeMaxMinutes`, `lightningMinSeconds`, `lightningMaxSeconds`). Nothing changes in `config.json`.

### Client

**Loading.**
- `client/scripts/arcade/modScript.lua` loads `arcade` and sets its unload mode to manual.
- `client/scripts/copsAndRobbers/modScript.lua` is removed.
- `arcade` loads `copsAndRobbers` when it loads, and unloads it when it unloads.
- The game's `onExtensionUnloaded` keeps its own cleanup. The manager's runs after the game's, as described under the registry below.

**Modules.** These move from `copsAndRobbers/` to `arcade/` (required as `arcade/<name>`):
- `sky`, `skyChanges`, `rain`, `surfaces`, `wind`;
- `lightning`, `lightningScene`, `strikes`, `strikeClock`, `strikeSchedule`, `thunderClips`;
- `streetLights`;
- the roof check.

`strikeSchedule` stays a symlink, now to `server/CopsAndRobbers/arcade/strikeSchedule.lua`. These stay with the game:
- `groundingWeather` (symlink to the game's server copy, unchanged);
- the sight modules (`sightConditions`, `groundSight`, `visibility`, `tunnels`);
- the helicopter;
- `shelter.inSight`.

**Game coupling to cut.**
- **`strikeClock`** sends `cnr_lightningClock` through the game's `game.sendServer`. It uses the manager's own sender (`TriggerServerEvent`) instead.
- **`skyChanges.forecast(p, t, heliOn)`** adds "(helicopter grounded)" and "(helicopter returns)". The manager's forecast returns the changes; the game adds the helicopter text, with the same result in the HUD.
- **`shelter`**: the roof check (`roofed`, `new`, `step`, `RANGE`, `SPREAD`, `CHECKS_TO_SWITCH`) moves to the manager. `inSight` stays in the game's `shelter.lua`, which may require the manager's module for `new` and `step`.

**The game calls the manager** (`arcade.conditions` or similar; the shape is left to the builder) where it calls `sky` and `lightning` today, in the same order:

| Today (`copsAndRobbers.lua`) | After |
|---|---|
| `applySetupSky`: `sky.apply(p, prep)` then `sky.startClock(...)`, from `cnr_roundSetup` and `cnr_spectate` | The same calls on the manager's service |
| `onCountdown`: `sky.startClock(0)` | The same |
| `onUpdate`: `sky.update(dt, lightning.hasVisualTail(state))` first, then `lightningFrame` and `lightning.tick(state, ..., prefs.lightning ~= false, ...)` later in the frame | The game calls the manager's update and lightning step at the same two points. The flashes setting is still read from the game's player settings; moving it is #110's |
| `endRound`: `lightning.clear` then `sky.restore(leaving)` | The same calls, the same order |
| `onClientEndMission`: `sky.drop()` | The manager's own `onClientEndMission` does it. Running from the manager also covers a mission end with no game loaded |
| Readers of the sky: `sky.label`, `prepLabel`, `weather`, `weatherBlend`, `isNight`, `isBadWeather`, `forecast`, `WEATHER` in `hudfeed`, `traffic`, `sightConditions`, the AI lights and the helicopter options | The same functions on the manager's module |

**The manager's own events.**
- **`cnr_sky`:** the manager applies it only while a round's conditions are applied, between an `apply` and a `restore`. The game's handler applies it today only while the player is in the round or spectating, and the two should match. Task 1's traces check this; if they don't match, the game passes its gate in. The manager then tells the game through a listener the game registers, which updates traffic weather, the prep sky line and the "New sky" HUD line, as `onSky` does today.
- **`cnr_lightningPositions` and `cnr_lightningClock`:** the manager handles both, as `copsAndRobbers.lua` does today.

**The world-change registry** (`arcade/world`, or another name the builder picks).
- **What it records:** each change the manager makes to the world, with the owner that made it and how to undo it.
- **Changes in this step:**
  - the saved environment state and its lock;
  - the ground models changed for grip;
  - the ground wind;
  - the named scene objects (`cnr_precipitation`, `cnr_rain_sound`, `cnr_lightning_flash`, `cnr_lightning_bolt_*`).
- **The ordinary paths keep their exact calls,** so the traces don't move: `sky.restore` at round end and `sky.drop` at mission end.
- **Unload is new.** On the manager's unload, and after the game extension unloads, the registry undoes whatever the condition services still hold. Today `onExtensionUnloaded` only clears `package.loaded`, which leaves rain, wet grip, a locked sky or a lightning object behind when the extension is unloaded mid-round. Undoing them is the step's one bug fix on the client (see "Behaviour change").
- **In #110:** the registry's interface is what the helicopter's objects, light bars and parked cars will use. This step builds it with only the round conditions as users.

**Unloading.** The manager clears `arcade/` modules from `package.loaded` on its own unload. The game clears `copsAndRobbers/` modules on its unload, as today.

### Client traces

Recorded first, before any code moves, and never re-recorded afterwards. A mismatch later is a bug in the task, never a reason to re-record.

- **What's recorded:** each call the client makes into the engine through the test stubs, in order:
  - `core_environment` setters and `enableChanges`;
  - `be:setGroundModel`, `be:setGroundWind` and `be:queueAllObjectLua`;
  - `createObject`, `MissionGroup:addObject`, `registerObject` and object deletes;
  - `TriggerServerEvent`, `guihooks.trigger` and `ui_message`.

  Each call is one line: the call name and its arguments, with numbers rounded to a fixed precision. The recorder lives in the stubs (`tests/env_stubs.lua`, `tests/client_stubs.lua`), which already capture most of these calls.
- **Scenarios,** each a scripted sequence of server events fired into the loaded extension, with time advanced through `onUpdate`:
  1. A clear day round from setup to its end.
  2. A night round with rain under a roof and in the open, and a change from rain to clear.
  3. A thunderstorm with lightning positions, the clock sync round trip and strikes with the flashes setting on and off.
  4. New sky in prep.
  5. A spectator joining mid-round, then the round ending.
  6. Leaving the mission mid-round.
  7. Unloading the extension mid-round. This scenario's golden records today's behaviour, which leaves the world changed. The unload fix is the only allowed change to any trace, and it changes only this scenario's tail.
- **Files:** `tests/client_traces/*.txt`, checked by a `tests/test_client_traces.lua` that `make test` runs.

## Behaviour change

- **Unloading the client extension mid-round now restores the world.** It puts back the environment, grip and wind, and removes rain and lightning objects. Before, they stayed until the mission ended. Players see this only if the mod is unloaded during a round, for example by a developer. It goes in the release notes.
- Any other obvious bug this step touches is fixed, tested and listed here and in the release notes, as the maintainer allows.

## Automated acceptance

- **Server:**
  - the golden traces are byte-identical;
  - `tests/test_sky.lua`, `test_weather.lua` and `test_climate.lua` pass against the moved modules, with the window as an input;
  - the grounding tests pass against the game's function;
  - `arcade/` requires no `cnr` module.
- **Client:**
  - the client traces are byte-identical, except for the unload scenario's recorded fix;
  - `tests/test_client.lua` and `tests/test_sky_client.lua` pass, with requires updated to `arcade/`;
  - `arcade/` requires no `copsAndRobbers/` module;
  - nothing under `arcade/` names `cnr_` except `cnr_sky`, `cnr_lightningPositions`, `cnr_lightningClock` and the scene-object names listed above.
- **A test unloads the game while a thunderstorm round runs.** Afterwards the registry is empty, the environment matches the saved state, and no `cnr_*` scene object remains.
- **`make package`:** the ZIP has `scripts/arcade/modScript.lua` and no `scripts/copsAndRobbers/modScript.lua`. It has both extensions, and `arcade/strikeSchedule.lua` as a real file. `tests/release_test.sh` checks the symlinked files at their new paths.
- **`make test`, `make vuecheck` and `make package` pass.**

## In-game checks

Driven by an extension through MCP, with one client:
1. **The mod loads:** `arcade` is loaded, it has loaded `copsAndRobbers`, and the panel and HUD work.
2. **A practice round with rain and a weather change:** rain falls and sounds, it goes quiet under a roof, grip changes, the change notice appears, and everything is restored at round end.
3. **A thunderstorm practice:** strikes show and sound, and stop with the flashes setting off.
4. **New sky in prep** changes the sky and the HUD line.
5. **Unloading `arcade` mid-round** leaves no rain, lightning or wet grip, and loading it again works.

Only check 5 is new behaviour; the rest guard parity in the real engine.

## Choices left to the builder

- **Names:** the method names of `ctx.conditions` and of the client services. Also the name and file of the registry and of the roof check module.
- **Grounding:** where the game's grounding function lives.
- **Trace format:** within the rules above.
- **The registry's internal data structure.**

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
