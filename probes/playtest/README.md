# Cops and Robbers playtests

Use an arcade-base checkout containing the shared playtest runner from arcade-base#44. Install the runner, Arcade Playtest app and these suites into the BeamNG user folder with the following command. Replace the bracketed paths with your local directories.

```sh
"<arcade-base>/probes/playtest/install.sh" --suites "<cops-and-robbers>/probes/playtest/suites" "<BeamNG user folder>/current"
```

The local test server must run a build with the `arcade` extension (`feature/client-split` or later). Each suite switches `carMode` from `evolving` to `random` when needed and restores the original setting with the other host settings.

Join the server on West Coast USA as host, stop any running round, and add the Arcade Playtest app to the HUD. Run one of these lines in the GE console.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_step3")
```

`cnr_step3` covers #73's extension loading, rain, weather changes, lightning, prep sky, mid-round reload and mission cleanup. It also covers #12's solo rig, traffic, throttle, helicopter, HUD and sight checks. Follow the app prompts to drive, hitch the spawned truck and trailer, or judge sights and sounds. If the reload check removed your car (known issue #124), the app asks you to spawn any car and get in before the rig checks. The optional `cnrCopSightProbe` adds sight range readings. The last check leaves multiplayer for Gridmap. After rejoining, restore the settings listed in the map-change NOTE. Check and, if needed, restore weather, time of day, `lightningMinSeconds`, `lightningMaxSeconds`, `runnerCountdownSeconds`, `headStartSeconds`, `catchHoldSeconds` and, if the host used evolving cars, `carMode`.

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

`cnr_110_gaps` checks four cleanup gaps on the current code (light bar, seat, `isTraffic` and the recovery patch) and records each check's precondition and observation. An unmet precondition gives a NOTE containing "inconclusive", never a pass. Run the first line on the maintainer's client, the runner, and the second line on a second client, the cop who rejoins as a late joiner. Every step skips itself on the client it isn't for. Start both: the runner's client starts a normal round with its own nickname as runner, so the second client must be a participant. Start the second client's console line before it rejoins as a late joiner: the suite only counts a spectator entry it saw itself, and records the own-car map at that moment from inside the game's `traffic.removeOwn` call. A client that already spectates or sits in another player's car when the suite starts reports check 2 as inconclusive. The second client then cycles to the runner's car. When it watches that car, press New car in the host panel on the runner's client, then press it a second time once the second client has cycled into the new car. Only a completed New car counts (the host panel leaves preparation and returns to it), so ordinary seat changes never advance the suite. The second client's confirmed re-pick is a later `cnr_spectate` in phase prep whose `traffic.removeOwn` call found it seated in the runner's current car, and check 3b counts only the `removeTraffic` calls that call made. The suite then goes through GO, a short hold and the round end, and the second client reports checks 2 and 3b. The runner's client then runs the single-client checks 1, 3a and 4 in practice rounds, asking you to press your light-bar key (only counted after the suite read 0 on the placed car and when the first positive reading arrives within five seconds), to turn on lobby traffic switching in the game settings and switch into a lobby traffic car (check 3a also needs the registered round car to be that car and traffic start and stop seen on this client), and to switch cars (check 4 freezes the seat when `cnr_roundEnd` arrives). A check whose precondition isn't met by those actions ends on its own with a NOTE "inconclusive".

Read PASS, FAIL, SKIP and NOTE lines in `settings/arcade-playtest/<suite>.txt` under the current user folder or look for `arcade-playtest` in `beamng.log`. The runner calls `steps.cleanup(ctx)` once at the end of every run, including an external stop, abort, fatal failure or runner unload. Use `arcadePlaytest.stop()` when the GE console is available. After an interrupted run, check the original settings recorded in the results.

Remove the installed runner, app and suites with the same arcade-base checkout.

```sh
"<arcade-base>/probes/playtest/install.sh" --remove "<BeamNG user folder>/current"
```
