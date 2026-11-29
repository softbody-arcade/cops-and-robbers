# Cops and Robbers playtests

Use an arcade-base checkout containing the shared playtest runner from arcade-base#44. Install the runner, Arcade Playtest app and these suites into the BeamNG user folder with the following command. Replace the bracketed paths with your local directories.

```sh
"<arcade-base>/probes/playtest/install.sh" --suites "<cops-and-robbers>/probes/playtest/suites" "<BeamNG user folder>/current"
```

The local test server must run a build with the `arcade` extension (`feature/client-split` or later). Each suite switches `carMode` from `evolving` to `random` when needed and restores the original setting with the other host settings.

Join the server on West Coast USA as host, stop any running round, and add the Arcade Playtest app to the HUD. Run one of these lines in the GE console.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_all")
```

`cnr_all` is the full pass. The same checks are also split into suites by area, so one area can be tested again without a full pass. Each area suite starts with the preflight (panel connected, server idle, initial host settings) and ends by restoring the host settings, and every area runs on its own.

| Suite | Covers |
|---|---|
| `cnr_all` | Every area below, in this order, with the map change last |
| `cnr_weather` | #73 extension loading, rain under a roof, rain, weather changes, rain cleanup, thunderstorm and lightning, prep sky |
| `cnr_reload` | #73 mid-round reload of the extensions |
| `cnr_rig` | #12 spectating and driving with a truck and trailer rig, with traffic |
| `cnr_throttle` | #12 throttle hold until the cops are released |
| `cnr_helicopter` | #12 helicopter at dusk |
| `cnr_howtoplay` | #12 How to play layout |
| `cnr_sight` | #12 daylight and night sight, each check in its own short round |
| `cnr_night` | #12 night sight only: the dark spot (lamps off, then on) and the lit spot |
| `cnr_mapchange` | #73 mission cleanup after leaving for Gridmap; runs after the restore |

`cnr_lib` is the shared code the suites above load; it is not a suite and refuses to run on its own. On West Coast USA the suites place your car (and the AI cars they need) at fixed spots, wait until everything stands still, and check what they can themselves, so you only look and listen: the daylight sight checks (look back at the runner, turn to the side, look at the runner behind an embankment; the suite reads the sight lines, and checks that the frozen AI stays put), rain under a garage roof and in the open (you answer whether the rain is quiet, then whether it comes back), and the helicopter at dusk (you start downtown next to the tallest tower with the AI runner 80 m ahead). Night sight asks nothing: the suite places a frozen AI cop at a distance where only lit or lamp-on sight can reach, toggles your headlights, and checks the cop's sight lines; under the street lamp the cop starts facing away and is then turned toward you. It records a SKIP when the computed ranges leave no such distance, when the line of sight is blocked, or when a check cannot start from out of sight. On West Coast USA the rig area first moves you into the right-hand lane of the drag strip and spawns the truck 25 m ahead of you; it then tries to couple the spawned trailer to the truck itself and gets you into the truck, then asks you to drive a little so the rig stands at an angle; only if the coupling does not happen within ten seconds does it ask you to hitch by hand. Either way the suite checks that truck and trailer stand at least 10 degrees apart before the round. On any other level the suites keep the old prompts and ask you to drive to a suitable spot.

Follow the app prompts to drive, hitch the spawned truck and trailer, or judge sights and sounds. If the reload check removed your car (known issue #124), the app asks you to spawn any car and get in before the rig checks; the rig area asks it first, and passes by itself when a car is present. The optional `cnrCopSightProbe` adds sight range readings. The map-change check leaves multiplayer for Gridmap. After rejoining, restore the settings listed in the map-change NOTE. Check and, if needed, restore weather, time of day, `lightningMinSeconds`, `lightningMaxSeconds`, `runnerCountdownSeconds`, `headStartSeconds`, `catchHoldSeconds` and, if the host used evolving cars, `carMode`.

To run one area, use its suite name:

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_rig")
```

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_71")
```

`cnr_71` checks the host panel and setting save, leaderboard updates, a named runner's round, automatic scheduling and an AI practice catch. Stay still during the catch check.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_110_gaps")
```

```lua
CNR_110_CLIENT = "second"; extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_110_gaps")
```

`cnr_110_gaps` checks four cleanup gaps on the current code (light bar, seat, `isTraffic` and the recovery patch). Each check keeps one evidence record of its precondition and its observation. A PASS or a FAIL needs every item of that record as a value the suite really read: a reply from the same car, a count from `getOwnMap()`, a call that ran, an event received in a known order. Anything else (a missing API, a nil reading, an empty list, an unknown order, a call that returned early) gives a NOTE containing "inconclusive" with the reason, never a pass.

Run the first line on the maintainer's client, the runner, and the second line on a second client, the cop who rejoins as a late joiner. Every step skips itself on the client it isn't for.

1. Start the first line. The runner's client starts a normal round with its own nickname as runner, so the second client must be a participant.
2. After leaving the server, quit and restart the second client's game because the BeamMP launcher keeps its proxy port open (arcade-base#43). You can use a second game instance on the same machine.
   Start the second client's console line in the restarted game before it rejoins. The suite only counts a spectator entry it saw itself, and records the own-car map at that moment from inside the game's `traffic.removeOwn` call. A client that already spectates or sits in another player's car when the suite starts reports check 2 as inconclusive.
3. The second client rejoins as a late joiner and cycles to the runner's car. While it watches that car, press New car in the host panel on the runner's client. The second client then cycles into the new car.
4. The runner's client asks you to confirm this in the step `round / confirm the re-pick on the second client`. Pass sends GO. Fail, Skip or no answer within ten minutes stops the round. Check 2 stays inconclusive. Check 3b can still fail if it recorded a foreign removal target. The suite never sends GO by itself. The line this step prints is your answer, not a check result.
5. The suite holds the round for a few seconds and ends it. The second client then reports checks 2 and 3b:
   - **Check 2** compares the last seat sample from before the round-end event with the first one after it. A free camera or an own seat passes, a seat in another player's car fails, anything else is inconclusive.
   - **Check 3b** evaluates every confirmed re-pick: a later `cnr_spectate` in phase prep whose `traffic.removeOwn` call found the client seated in the runner's current car. It counts only the `removeTraffic` calls made inside those `removeOwn` calls. A target known to be another player's car fails, a non-empty list of own cars passes, and no call at all is inconclusive.

The runner's client then runs the single-client checks in practice rounds:

- **Check 1** asks you to press your light-bar key. The press counts only after the suite read 0 on the placed car registered for that player, and when the first positive reading arrives within five seconds. The suite reads the signal on that car when `cnr_roundEnd` arrives and two seconds later. Still on later fails, on at the event and off later passes, and already off at the event is inconclusive.
- **Check 3a** asks you to turn on lobby traffic switching in the game settings and to switch into a lobby traffic car. It needs that car read as your registered round car during the round and never another one, `deleteVehicles` and `spawnTraffic` seen running inside `traffic.start` while you sit in it, and `deleteVehicles` seen running inside `traffic.stop`. The car must exist when traffic stops and two seconds later.
- **Check 4** asks you to switch cars. It needs `cnr_roundEnd` received while the round was running, with your seat at that event in another car. The recovery-patch line reads `cnrOrig` on the first car after the round. The light-bar line passes only when the first car's signal was on at that event and off after it.

A check whose precondition isn't met by those actions ends on its own with a NOTE "inconclusive".

Read PASS, FAIL, SKIP and NOTE lines in `settings/arcade-playtest/<suite>.txt` under the current user folder or look for `arcade-playtest` in `beamng.log`. The runner calls `steps.cleanup(ctx)` once at the end of every run, including an external stop, abort, fatal failure or runner unload. Use `arcadePlaytest.stop()` when the GE console is available. After an interrupted run, check the original settings recorded in the results.

Remove the installed runner, app and suites with the same arcade-base checkout.

```sh
"<arcade-base>/probes/playtest/install.sh" --remove "<BeamNG user folder>/current"
```
