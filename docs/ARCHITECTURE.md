# Architecture

The manager runs the round lifecycle and provides services a game can use. The game defines how a Cops and Robbers chase starts, plays and scores. This repo owns the server manager modules in `arcade/` today. The [seam map](superpowers/plans/2026-11-27-manager-game-split.md#the-seam-binding-for-every-2x-step) describes their transfer to arcade-base at 3.0.0.

Each split step's PR must update this document with only the changes that PR makes true on `develop`.

## Server

Paths are relative to `server/CopsAndRobbers/`. **Since** gives the first split release with the responsibility shown here. Step 1 shipped in 2.16.0, so game modules already in place at that point also read 2.16.0.

| Concern                                                                                          | Side             | Where                                                                                                                   | Since  |
| ------------------------------------------------------------------------------------------------ | ---------------- | ----------------------------------------------------------------------------------------------------------------------- | ------ |
| Schedules the next round and handles automatic-round controls.                                   | manager          | [arcade/autoRounds.lua](../server/CopsAndRobbers/arcade/autoRounds.lua)                                                 | 2.16.0 |
| Tracks each player's round car, placement, replacement and rebuild acknowledgements.             | manager          | [arcade/cars.lua](../server/CopsAndRobbers/arcade/cars.lua)                                                             | 2.17.0 |
| Validates hex colours and looks up colour choices by name.                                       | manager          | [arcade/colors.lua](../server/CopsAndRobbers/arcade/colors.lua)                                                         | 2.16.0 |
| Parses command text into a name and arguments.                                                   | manager          | [arcade/commands.lua](../server/CopsAndRobbers/arcade/commands.lua)                                                     | 2.16.0 |
| Runs the lobby, round and results lifecycle and dispatches events to game hooks.                 | manager          | [arcade/cycle.lua](../server/CopsAndRobbers/arcade/cycle.lua)                                                           | 2.17.0 |
| Sends client events, logs messages and mirrors command replies to the panel.                     | manager          | [arcade/messages.lua](../server/CopsAndRobbers/arcade/messages.lua)                                                     | 2.16.0 |
| Delivers panel and lobby updates and checks commands against the game's allow-list.              | manager          | [arcade/panel.lua](../server/CopsAndRobbers/arcade/panel.lua)                                                           | 2.16.0 |
| Saves and loads players' colour choices.                                                         | manager          | [arcade/playerColors.lua](../server/CopsAndRobbers/arcade/playerColors.lua)                                             | 2.16.0 |
| Lists players, tracks who is sitting out and clears per-player state on disconnect.              | manager          | [arcade/roster.lua](../server/CopsAndRobbers/arcade/roster.lua)                                                         | 2.16.0 |
| Combines manager and game settings, validates changes and snapshots them for a round.            | manager          | [arcade/settings.lua](../server/CopsAndRobbers/arcade/settings.lua)                                                     | 2.16.0 |
| Sends spectator instructions, parks bystanders and releases them after the round.                | manager          | [arcade/spectators.lua](../server/CopsAndRobbers/arcade/spectators.lua)                                                 | 2.17.0 |
| Reads, copies and writes files and handles JSON persistence.                                     | manager          | [arcade/store.lua](../server/CopsAndRobbers/arcade/store.lua)                                                           | 2.16.0 |
| Calculates traffic allowances and tracks reported traffic cars.                                  | manager          | [arcade/traffic.lua](../server/CopsAndRobbers/arcade/traffic.lua)                                                       | 2.16.0 |
| Reads vectors and calculates distance and speed.                                                 | manager          | [arcade/vec.lua](../server/CopsAndRobbers/arcade/vec.lua)                                                               | 2.17.0 |
| Tracks the evolving car's setup, build steps and change history.                                 | game             | [cnr/build.lua](../server/CopsAndRobbers/cnr/build.lua)                                                                 | 2.16.0 |
| Tracks how long cops hold the runner and decides when the runner is caught.                      | game             | [cnr/catch.lua](../server/CopsAndRobbers/cnr/catch.lua)                                                                 | 2.16.0 |
| Calculates temperature ranges from the month and weather.                                        | game             | [cnr/climate.lua](../server/CopsAndRobbers/cnr/climate.lua)                                                             | 2.16.0 |
| Matches runner selections and finds eligible players for the next run.                           | game             | [cnr/commands.lua](../server/CopsAndRobbers/cnr/commands.lua)                                                           | 2.16.0 |
| Declares chase settings, defaults and validation limits.                                         | game             | [cnr/config.lua](../server/CopsAndRobbers/cnr/config.lua)                                                               | 2.16.0 |
| Detects sudden speed loss and assesses fault using nearby cars.                                  | game             | [cnr/crash.lua](../server/CopsAndRobbers/cnr/crash.lua)                                                                 | 2.16.0 |
| Implements the game hooks and applies chase effects through the manager's services.              | game             | [cnr/game.lua](../server/CopsAndRobbers/cnr/game.lua)                                                                   | 2.17.0 |
| Lists the weather conditions that ground the helicopter.                                         | game             | [cnr/groundingWeather.lua](../server/CopsAndRobbers/cnr/groundingWeather.lua)                                           | 2.16.0 |
| Tracks the helicopter's availability and whether it can follow the runner.                       | game             | [cnr/helicopter.lua](../server/CopsAndRobbers/cnr/helicopter.lua)                                                       | 2.16.0 |
| Records runs and ranks runners and cops by map.                                                  | game             | [cnr/leaderboard.lua](../server/CopsAndRobbers/cnr/leaderboard.lua)                                                     | 2.16.0 |
| Builds the chase panel's player rows, available actions and state.                               | game             | [cnr/panel.lua](../server/CopsAndRobbers/cnr/panel.lua)                                                                 | 2.16.0 |
| Checks reset eligibility, including station proximity and waiting time.                          | game             | [cnr/resets.lua](../server/CopsAndRobbers/cnr/resets.lua)                                                               | 2.16.0 |
| Runs chase preparation, the start, pursuit and finish, and produces the resulting effects.       | game             | [cnr/round.lua](../server/CopsAndRobbers/cnr/round.lua)                                                                 | 2.16.0 |
| Builds the rules payload sent to players.                                                        | game             | [cnr/rules.lua](../server/CopsAndRobbers/cnr/rules.lua)                                                                 | 2.16.0 |
| Tracks cops' reports of seeing the runner and expires stale sightings.                           | game             | [cnr/sight.lua](../server/CopsAndRobbers/cnr/sight.lua)                                                                 | 2.16.0 |
| Chooses the round's sky settings and prepares them for clients and run records.                  | game             | [cnr/sky.lua](../server/CopsAndRobbers/cnr/sky.lua)                                                                     | 2.16.0 |
| Generates repeatable lightning strike times from a seed and the weather.                         | game             | [cnr/strikeSchedule.lua](../server/CopsAndRobbers/cnr/strikeSchedule.lua)                                               | 2.16.0 |
| Compares nested tables and reports differing keys.                                               | game             | [cnr/tables.lua](../server/CopsAndRobbers/cnr/tables.lua)                                                               | 2.16.0 |
| Formats the traffic allowance for the panel, including runner-only traffic.                      | game             | [cnr/traffic.lua](../server/CopsAndRobbers/cnr/traffic.lua)                                                             | 2.16.0 |
| Exposes the manager's vector helpers to game modules under their existing name.                  | game             | [cnr/vec.lua](../server/CopsAndRobbers/cnr/vec.lua)                                                                     | 2.17.0 |
| Builds the round's weather timeline and samples weather, temperature and grounding conditions.   | game             | [cnr/weather.lua](../server/CopsAndRobbers/cnr/weather.lua)                                                             | 2.16.0 |
| Calls the game's hooks and supplies its services through `ctx`.                                  | manager and game | [arcade/cycle.lua](../server/CopsAndRobbers/arcade/cycle.lua) and [cnr/game.lua](../server/CopsAndRobbers/cnr/game.lua) | 2.17.0 |
| Wires the services to the game, loads saved data and registers BeamMP events and the tick timer. | manager and game | [main.lua](../server/CopsAndRobbers/main.lua)                                                                           | 2.17.0 |

### The contract in brief

- Game module entry points — `manifest`, `settingsDeclaration`, `new`.
- Game hooks called by the manager — `canStart`, `beforeStart` (optional), `start`, `tick`, `roundFinished`, `join`, `leave`, `checkVehicle`, `onVehicle`, `panelState`, `lobbyFields`, `panelAction`, `clientEvent`, `settingsChanged`, `rulesChanged`.
- Manager services on `ctx` — `round`, `panel`, `messages`, `roster`, `settings`, `clock`, `store`, `playerColors`, `traffic`, `cars`, `spectators`, `autoRounds`.
- Values on `ctx` — `map`, `dataDir`, `version`.

## Client

The client is still a single game extension, [copsAndRobbers](../client/lua/ge/extensions/copsAndRobbers.lua), with its [supporting modules](../client/lua/ge/extensions/copsAndRobbers/).

## Shared files

Two client symlinks share the server's Lua source.

- [strikeSchedule.lua](../client/lua/ge/extensions/copsAndRobbers/strikeSchedule.lua) points to [server/CopsAndRobbers/cnr/strikeSchedule.lua](../server/CopsAndRobbers/cnr/strikeSchedule.lua).
- [groundingWeather.lua](../client/lua/ge/extensions/copsAndRobbers/groundingWeather.lua) points to [server/CopsAndRobbers/cnr/groundingWeather.lua](../server/CopsAndRobbers/cnr/groundingWeather.lua).

## References

- [Arcade manager design (arcade-base), the authority for the split](https://github.com/softbody-arcade/arcade-base/blob/7a4edbf52faf86ca2517615d37e67a4afe5e7301/docs/superpowers/specs/2026-11-27-arcade-manager-design.md)
- [Step 2 design — the server contract](superpowers/specs/2026-11-28-server-contract-design.md#the-contract)
- [Arcade-base manager issue (arcade-base#1)](https://github.com/softbody-arcade/arcade-base/issues/1)
- [Cops and Robbers split issue (#69)](https://github.com/softbody-arcade/cops-and-robbers/issues/69)
