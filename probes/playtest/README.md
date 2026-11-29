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

Read PASS, FAIL, SKIP and NOTE lines in `settings/arcade-playtest/<suite>.txt` under the current user folder or look for `arcade-playtest` in `beamng.log`. The runner calls `steps.cleanup(ctx)` once at the end of every run, including an external stop, abort, fatal failure or runner unload. Use `arcadePlaytest.stop()` when the GE console is available. After an interrupted run, check the original settings recorded in the results.

Remove the installed runner, app and suites with the same arcade-base checkout.

```sh
"<arcade-base>/probes/playtest/install.sh" --remove "<BeamNG user folder>/current"
```
