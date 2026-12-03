# Architecture

The manager runs the round lifecycle and provides services a game can use. The game defines how a Cops and Robbers chase starts, plays and scores. This repo owns the server manager modules in `arcade/` today. The [seam map](superpowers/plans/2026-11-27-manager-game-split.md#the-seam-binding-for-every-2x-step) describes their transfer to arcade-base at 3.0.0.

Each split step's PR must update this document with only the changes that PR makes true on `develop`.

## Server

Paths are relative to `server/CopsAndRobbers/`. **Since** gives the first split release with the responsibility shown here; a row whose parts arrived in different releases dates each part in its text. Step 1 shipped in 2.16.0, so game modules already in place at that point also read 2.16.0.

| Concern                                                                                                                 | Side             | Where                                                                                                                   | Since  |
| ----------------------------------------------------------------------------------------------------------------------- | ---------------- | ----------------------------------------------------------------------------------------------------------------------- | ------ |
| Schedules the next round and handles automatic-round controls.                                                          | manager          | [arcade/autoRounds.lua](../server/CopsAndRobbers/arcade/autoRounds.lua)                                                 | 2.16.0 |
| Tracks each player's round car, placement, replacement and rebuild acknowledgements.                                    | manager          | [arcade/cars.lua](../server/CopsAndRobbers/arcade/cars.lua)                                                             | 2.17.0 |
| Calculates temperature ranges from the month and weather.                                                               | manager          | [arcade/climate.lua](../server/CopsAndRobbers/arcade/climate.lua)                                                       | 2.18.0 |
| Validates hex colours and looks up colour choices by name.                                                              | manager          | [arcade/colors.lua](../server/CopsAndRobbers/arcade/colors.lua)                                                         | 2.16.0 |
| Parses command text into a name and arguments.                                                                          | manager          | [arcade/commands.lua](../server/CopsAndRobbers/arcade/commands.lua)                                                     | 2.16.0 |
| Picks and re-rolls the round's sky, runs the round's lightning and answers clients' lightning clock requests.           | manager          | [arcade/conditions.lua](../server/CopsAndRobbers/arcade/conditions.lua)                                                 | 2.18.0 |
| Runs the lobby, round and results lifecycle and dispatches events to game hooks.                                        | manager          | [arcade/cycle.lua](../server/CopsAndRobbers/arcade/cycle.lua)                                                           | 2.17.0 |
| Loads and saves the run document. Handles `cnr_board` subscriptions and sends `cnr_boardState` updates. | manager | [arcade/leaderboard.lua](../server/CopsAndRobbers/arcade/leaderboard.lua) | next |
| Sends client events, logs messages and mirrors command replies to the panel.                                            | manager          | [arcade/messages.lua](../server/CopsAndRobbers/arcade/messages.lua)                                                     | 2.16.0 |
| Delivers panel and lobby updates (2.16.0) and checks commands against the game's allow-list (2.17.0).                   | manager          | [arcade/panel.lua](../server/CopsAndRobbers/arcade/panel.lua)                                                           | 2.16.0 |
| Saves and loads players' colour choices.                                                                                | manager          | [arcade/playerColors.lua](../server/CopsAndRobbers/arcade/playerColors.lua)                                             | 2.16.0 |
| Tracks who is sitting out and clears per-player state on disconnect (2.16.0), and lists the connected players (2.17.0). | manager          | [arcade/roster.lua](../server/CopsAndRobbers/arcade/roster.lua)                                                         | 2.16.0 |
| Combines manager and game settings and validates changes (2.16.0), and snapshots them at round start (2.17.0).          | manager          | [arcade/settings.lua](../server/CopsAndRobbers/arcade/settings.lua)                                                     | 2.16.0 |
| Validates settings display declarations when combining global and game settings. | manager | [arcade/settings.lua](../server/CopsAndRobbers/arcade/settings.lua) | next |
| Declares global defaults, validation limits and display data. | manager | [arcade/settingsGlobal.lua](../server/CopsAndRobbers/arcade/settingsGlobal.lua) | next |
| Builds the settings groups and the set of keys with their own controls from the shared declarations. | manager | [arcade/settingsList.lua](../server/CopsAndRobbers/arcade/settingsList.lua) | next |
| Chooses the round's sky settings and prepares them for clients and run records.                                         | manager          | [arcade/sky.lua](../server/CopsAndRobbers/arcade/sky.lua)                                                               | 2.18.0 |
| Sends spectator instructions, parks bystanders and releases them after the round.                                       | manager          | [arcade/spectators.lua](../server/CopsAndRobbers/arcade/spectators.lua)                                                 | 2.17.0 |
| Reads, copies and writes files and handles JSON persistence.                                                            | manager          | [arcade/store.lua](../server/CopsAndRobbers/arcade/store.lua)                                                           | 2.16.0 |
| Generates repeatable lightning strike times from a seed and the weather.                                                | manager          | [arcade/strikeSchedule.lua](../server/CopsAndRobbers/arcade/strikeSchedule.lua)                                         | 2.18.0 |
| Calculates traffic allowances and tracks reported traffic cars.                                                         | manager          | [arcade/traffic.lua](../server/CopsAndRobbers/arcade/traffic.lua)                                                       | 2.16.0 |
| Reads vectors and calculates distance and speed.                                                                        | manager          | [arcade/vec.lua](../server/CopsAndRobbers/arcade/vec.lua)                                                               | 2.17.0 |
| Builds the round's weather timeline and samples weather and temperature.                                                | manager          | [arcade/weather.lua](../server/CopsAndRobbers/arcade/weather.lua)                                                       | 2.18.0 |
| Tracks the evolving car's setup, build steps and change history.                                                        | game             | [cnr/build.lua](../server/CopsAndRobbers/cnr/build.lua)                                                                 | 2.16.0 |
| Tracks how long cops hold the runner and decides when the runner is caught.                                             | game             | [cnr/catch.lua](../server/CopsAndRobbers/cnr/catch.lua)                                                                 | 2.16.0 |
| Matches runner selections and finds eligible players for the next run.                                                  | game             | [cnr/commands.lua](../server/CopsAndRobbers/cnr/commands.lua)                                                           | 2.16.0 |
| Combines the global and chase declarations and delegates settings validation to the manager. | game | [cnr/config.lua](../server/CopsAndRobbers/cnr/config.lua) | 2.16.0 |
| Detects sudden speed loss and assesses fault using nearby cars.                                                         | game             | [cnr/crash.lua](../server/CopsAndRobbers/cnr/crash.lua)                                                                 | 2.16.0 |
| Implements the game hooks and applies chase effects through the manager's services.                                     | game             | [cnr/game.lua](../server/CopsAndRobbers/cnr/game.lua)                                                                   | 2.17.0 |
| Decides whether the weather grounds the helicopter, including just after a weather change.                              | game             | [cnr/grounding.lua](../server/CopsAndRobbers/cnr/grounding.lua)                                                         | 2.18.0 |
| Lists the weather conditions that ground the helicopter.                                                                | game             | [cnr/groundingWeather.lua](../server/CopsAndRobbers/cnr/groundingWeather.lua)                                           | 2.16.0 |
| Tracks the helicopter's availability and whether it can follow the runner.                                              | game             | [cnr/helicopter.lua](../server/CopsAndRobbers/cnr/helicopter.lua)                                                       | 2.16.0 |
| Ranks runs and builds runner, cop and player standings. | game | [cnr/leaderboard.lua](../server/CopsAndRobbers/cnr/leaderboard.lua) | 2.16.0 |
| Builds the chase panel's player rows, available actions and state.                                                      | game             | [cnr/panel.lua](../server/CopsAndRobbers/cnr/panel.lua)                                                                 | 2.16.0 |
| Checks reset eligibility, including station proximity and waiting time.                                                 | game             | [cnr/resets.lua](../server/CopsAndRobbers/cnr/resets.lua)                                                               | 2.16.0 |
| Runs chase preparation, the start, pursuit and finish, and produces the resulting effects.                              | game             | [cnr/round.lua](../server/CopsAndRobbers/cnr/round.lua)                                                                 | 2.16.0 |
| Builds the rules payload sent to players.                                                                               | game             | [cnr/rules.lua](../server/CopsAndRobbers/cnr/rules.lua)                                                                 | 2.16.0 |
| Declares chase defaults and validation limits. Defines the Settings tab layout and display data. | game | [cnr/settingsGame.lua](../server/CopsAndRobbers/cnr/settingsGame.lua) | next |
| Tracks cops' reports of seeing the runner and expires stale sightings.                                                  | game             | [cnr/sight.lua](../server/CopsAndRobbers/cnr/sight.lua)                                                                 | 2.16.0 |
| Compares nested tables and reports differing keys.                                                                      | game             | [cnr/tables.lua](../server/CopsAndRobbers/cnr/tables.lua)                                                               | 2.16.0 |
| Formats the traffic allowance for the panel, including runner-only traffic.                                             | game             | [cnr/traffic.lua](../server/CopsAndRobbers/cnr/traffic.lua)                                                             | 2.16.0 |
| Exposes the manager's vector helpers to game modules under their existing name.                                         | game             | [cnr/vec.lua](../server/CopsAndRobbers/cnr/vec.lua)                                                                     | 2.17.0 |
| Calls the game's hooks and supplies its services through `ctx`.                                                         | manager and game | [arcade/cycle.lua](../server/CopsAndRobbers/arcade/cycle.lua) and [cnr/game.lua](../server/CopsAndRobbers/cnr/game.lua) | 2.17.0 |
| Wires the services to the game, loads saved data and registers BeamMP events and the tick timer.                        | manager and game | [main.lua](../server/CopsAndRobbers/main.lua)                                                                           | 2.17.0 |

### The contract in brief

- Game module entry points — `manifest`, `settingsDeclaration`, `new`.
- Game hooks called by the manager — `canStart`, `beforeStart` (optional), `start`, `tick`, `roundFinished`, `join`, `leave`, `checkVehicle`, `onVehicle`, `panelState`, `lobbyFields`, `panelAction`, `clientEvent`, `settingsChanged`, `rulesChanged`.
- Optional leaderboard hooks — `boardSubscription` handles subscription rules and `boardView` builds the view for a subscriber.
- Manager services on `ctx` — `round`, `panel`, `messages`, `roster`, `settings`, `clock`, `store`, `playerColors`, `traffic`, `cars`, `spectators`, `autoRounds`, `conditions`, `leaderboard`.
- Values on `ctx` — `map`, `dataDir`, `version`.

## Client

Lua paths are relative to `client/lua/ge/extensions/`. The `arcade` extension loads the game and provides client services. The game has its own [supporting modules](../client/lua/ge/extensions/copsAndRobbers/).

| Concern                                                                                                                                                                                                                | Side    | Where                                                                              | Since  |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | ---------------------------------------------------------------------------------- | ------ |
| Is loaded by the [mod script](../client/scripts/arcade/modScript.lua), loads the game extension by name, routes `cnr_sky` and the lightning events, and unloads the game and its own modules cleanly.                  | manager | [arcade.lua](../client/lua/ge/extensions/arcade.lua)                               | 2.18.0 |
| Offers round conditions to the game as `arcade.conditions`: apply, update and reset the sky, lightning steps, forecasts and labels, and the roof check.                                                                | manager | [arcade.lua](../client/lua/ge/extensions/arcade.lua)                               | 2.18.0 |
| Applies the round's time of day and weather, runs its clock and builds sky labels and the lightning frame.                                                                                                             | manager | [arcade/sky.lua](../client/lua/ge/extensions/arcade/sky.lua)                       | 2.18.0 |
| Forecasts upcoming weather changes, their notices and the grip they bring.                                                                                                                                             | manager | [arcade/skyChanges.lua](../client/lua/ge/extensions/arcade/skyChanges.lua)         | 2.18.0 |
| Draws rain and works out whether the camera is under cover.                                                                                                                                                            | manager | [arcade/rain.lua](../client/lua/ge/extensions/arcade/rain.lua)                     | 2.18.0 |
| Changes road and terrain friction to match the weather, and restores it.                                                                                                                                               | manager | [arcade/surfaces.lua](../client/lua/ge/extensions/arcade/surfaces.lua)             | 2.18.0 |
| Calculates repeatable wind for the weather.                                                                                                                                                                            | manager | [arcade/wind.lua](../client/lua/ge/extensions/arcade/wind.lua)                     | 2.18.0 |
| Checks whether a position is under a roof.                                                                                                                                                                             | manager | [arcade/roof.lua](../client/lua/ge/extensions/arcade/roof.lua)                     | 2.18.0 |
| Runs lightning strikes: flashes, bolts and thunder.                                                                                                                                                                    | manager | [arcade/lightning.lua](../client/lua/ge/extensions/arcade/lightning.lua)           | 2.18.0 |
| Builds and draws the lightning bolt and rod scene.                                                                                                                                                                     | manager | [arcade/lightningScene.lua](../client/lua/ge/extensions/arcade/lightningScene.lua) | 2.18.0 |
| Shapes each bolt and picks its thunder sound and strength by distance.                                                                                                                                                 | manager | [arcade/strikes.lua](../client/lua/ge/extensions/arcade/strikes.lua)               | 2.18.0 |
| Generates repeatable lightning strike times from a seed and the weather, shared with the server through a symlink.                                                                                                     | manager | [arcade/strikeSchedule.lua](../client/lua/ge/extensions/arcade/strikeSchedule.lua) | 2.18.0 |
| Lists the thunder sound files and their lengths.                                                                                                                                                                       | manager | [arcade/thunderClips.lua](../client/lua/ge/extensions/arcade/thunderClips.lua)     | 2.18.0 |
| Keeps the lightning clock in step with the server's.                                                                                                                                                                   | manager | [arcade/strikeClock.lua](../client/lua/ge/extensions/arcade/strikeClock.lua)       | 2.18.0 |
| Indexes the map's street lights and estimates how much light reaches a position.                                                                                                                                       | manager | [arcade/streetLights.lua](../client/lua/ge/extensions/arcade/streetLights.lua)     | 2.18.0 |
| Reads the player's unit choice and formats temperatures and distances.                                                                                                                                                 | manager | [arcade/units.lua](../client/lua/ge/extensions/arcade/units.lua)                   | 2.18.0 |
| Routes traffic starts, round car snapshots and bystander parking. Dispatches vehicle and UI callbacks to services and game hooks. | manager | [arcade.lua](../client/lua/ge/extensions/arcade.lua) | 2.19.0 |
| Manages app layouts, open and close actions, Help state and navigation routes. | manager | [arcade/apps.lua](../client/lua/ge/extensions/arcade/apps.lua) | 2.19.0 |
| Captures vehicle mode settings, tracks them by model and builds restore commands. | manager | [arcade/carModes.lua](../client/lua/ge/extensions/arcade/carModes.lua) | 2.19.0 |
| Finds the local vehicle and its server vehicle ID and calculates an upright rotation. | manager | [arcade/carUtil.lua](../client/lua/ge/extensions/arcade/carUtil.lua) | 2.19.0 |
| Places, tracks and replaces round cars. Handles resets, freezing and disposable vehicles. | manager | [arcade/cars.lua](../client/lua/ge/extensions/arcade/cars.lua) | 2.19.0 |
| Keeps the client time supplied by the game for manager services. | manager | [arcade/clock.lua](../client/lua/ge/extensions/arcade/clock.lua) | 2.19.0 |
| Attaches and detaches the game hooks and calls them with error handling. | manager | [arcade/game.lua](../client/lua/ge/extensions/arcade/game.lua) | 2.19.0 |
| Applies headlight preferences and synchronises lights across round cars. | manager | [arcade/lights.lua](../client/lua/ge/extensions/arcade/lights.lua) | 2.19.0 |
| Applies and removes input, spawn and editing restrictions. | manager | [arcade/locks.lua](../client/lua/ge/extensions/arcade/locks.lua) | 2.19.0 |
| Places apps in layouts and tracks changes to restore on cleanup. | manager | [arcade/placement.lua](../client/lua/ge/extensions/arcade/placement.lua) | 2.19.0 |
| Loads, validates and saves player preferences. Accepts game preference declarations. | manager | [arcade/prefs.lua](../client/lua/ge/extensions/arcade/prefs.lua) | 2.19.0 |
| Runs manager service cleanup in order on leave and reset. | manager | [arcade/resets.lua](../client/lua/ge/extensions/arcade/resets.lua) | 2.19.0 |
| Parks and restores cars, handles hitches and switches spectator targets. | manager | [arcade/spectate.lua](../client/lua/ge/extensions/arcade/spectate.lua) | 2.19.0 |
| Hides and restores vehicle name tags. | manager | [arcade/tags.lua](../client/lua/ge/extensions/arcade/tags.lua) | 2.19.0 |
| Starts, releases and stops local traffic. Tracks round car owners and instances. | manager | [arcade/traffic.lua](../client/lua/ge/extensions/arcade/traffic.lua) | 2.19.0 |
| Tracks scene objects, reversible vehicle effects and temporary files. | manager | [arcade/world.lua](../client/lua/ge/extensions/arcade/world.lua) | 2.19.0 |
| Answers `arcade.ui({action="settingsList"})` with `ArcadeSettingsList`. Builds the list from the global and game declarations. | manager | [arcade.lua](../client/lua/ge/extensions/arcade.lua) | next |
| Answers `arcade.ui({action="prefsList"})` with `ArcadePrefsList`. | manager | [arcade.lua](../client/lua/ge/extensions/arcade.lua) | next |
| Builds ordered preference rows from the global and game preference declarations. | manager | [arcade/prefs.lua](../client/lua/ge/extensions/arcade/prefs.lua) | next |
| Runs the client chase logic for roles, HUD, sight and the helicopter. Uses manager services for round conditions, placement, traffic and player preferences. | game | [copsAndRobbers.lua](../client/lua/ge/extensions/copsAndRobbers.lua) | 2.19.0 |

### Client game hooks

- The game attaches through `arcade.game.attach`. The manager calls `active`, `spectating`, `trafficHeld`, `watchable` and `carName` for chase state. It calls `onSky`, `onRoundCars` and `vehicleDestroyed` when conditions or vehicles change.
- The manager calls `notify`, `requestReset` and `ui` for game feedback and actions. It calls `missionEnd`, `serverLeave` and `leaveAfterFailure` for cleanup.
- The `settingsDisplay` hook supplies the game's settings declaration when the panel asks for the list. Both list events are sent only on request.

### Client UI

Paths are relative to `client/ui/modules/`.

| Concern | Side | Where | Since |
| --- | --- | --- | --- |
| Draws the Settings tab from the requested settings list. | game | [apps/CopsAndRobbersPanel/PanelSettings.vue](../client/ui/modules/apps/CopsAndRobbersPanel/PanelSettings.vue) | next |
| Draws the player settings card from the requested preference rows and includes the colour control. | game | [apps/CopsAndRobbersHud/HudSettings.vue](../client/ui/modules/apps/CopsAndRobbersHud/HudSettings.vue) | next |
| Evaluates display conditions with `holds` for the panel and the HUD. | game | [copsAndRobbers/conditions.js](../client/ui/modules/copsAndRobbers/conditions.js), used by [settings.js](../client/ui/modules/apps/CopsAndRobbersPanel/settings.js) and [HudSettings.vue](../client/ui/modules/apps/CopsAndRobbersHud/HudSettings.vue) | next |

## Shared Lua files

Client symlinks share these Lua files with the server.

- [arcade/strikeSchedule.lua](../client/lua/ge/extensions/arcade/strikeSchedule.lua) points to [server/CopsAndRobbers/arcade/strikeSchedule.lua](../server/CopsAndRobbers/arcade/strikeSchedule.lua).
- [copsAndRobbers/groundingWeather.lua](../client/lua/ge/extensions/copsAndRobbers/groundingWeather.lua) points to [server/CopsAndRobbers/cnr/groundingWeather.lua](../server/CopsAndRobbers/cnr/groundingWeather.lua).
- [arcade/settingsGlobal.lua](../client/lua/ge/extensions/arcade/settingsGlobal.lua) points to [server/CopsAndRobbers/arcade/settingsGlobal.lua](../server/CopsAndRobbers/arcade/settingsGlobal.lua).
- [arcade/settingsList.lua](../client/lua/ge/extensions/arcade/settingsList.lua) points to [server/CopsAndRobbers/arcade/settingsList.lua](../server/CopsAndRobbers/arcade/settingsList.lua).
- [copsAndRobbers/settingsGame.lua](../client/lua/ge/extensions/copsAndRobbers/settingsGame.lua) points to [server/CopsAndRobbers/cnr/settingsGame.lua](../server/CopsAndRobbers/cnr/settingsGame.lua).

## References

- Arcade manager design, the authority for the split: `docs/superpowers/specs/2026-11-27-arcade-manager-design.md` on arcade-base's `develop`, not yet in a base release
- [Step 2 design — the server contract](superpowers/specs/2026-11-28-server-contract-design.md#the-contract)
- [Step 3 design — the client manager and round conditions](superpowers/specs/2026-11-28-client-split-round-conditions-design.md)
- [Arcade-base manager issue (arcade-base#1)](https://github.com/softbody-arcade/arcade-base/issues/1)
- [Cops and Robbers split issue (#69)](https://github.com/softbody-arcade/cops-and-robbers/issues/69)
