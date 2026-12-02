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

Follow the app prompts to drive, hitch the spawned truck and trailer, or judge sights and sounds. If the reload check removed your car (known issue #124), the app asks you to spawn any car and get in before the rig checks; the rig area asks it first, and passes by itself when a car is present. For optional sight range readings, copy [cnrCopSightProbe.lua](optional/cnrCopSightProbe.lua) into the BeamNG user folder at `current/lua/ge/extensions/cnrCopSightProbe.lua` before running the suite. This version supplies the readings shown in the fallback prompt. The map-change check leaves multiplayer for Gridmap. After rejoining, restore the settings listed in the map-change NOTE. Check and, if needed, restore weather, time of day, `lightningMinSeconds`, `lightningMaxSeconds`, `runnerCountdownSeconds`, `headStartSeconds`, `catchHoldSeconds` and, if the host used evolving cars, `carMode`.

To run one area, use its suite name:

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_rig")
```

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_71")
```

`cnr_71` checks the host panel and setting save, leaderboard updates, a named runner's round, automatic scheduling and an AI practice catch. Stay still during the catch check.

Read PASS, FAIL, SKIP and NOTE lines in `settings/arcade-playtest/<suite>.txt` under the current user folder or look for `arcade-playtest` in `beamng.log`. The runner calls `steps.cleanup(ctx)` once at the end of every run, including an external stop, abort, fatal failure or runner unload. Use `arcadePlaytest.stop()` when the GE console is available. After an interrupted run, check the original settings recorded in the results.

## Automated night-sight regressions (#139 / #162)

Run `cnr_night_regression` on an idle test server as host, with the **Arcade Playtest** and **Messages** apps on the active HUD. Install this build's optional sight probe as described above. The suite checks the server’s lobby state without opening or closing the host panel. It uses the seated vehicle, or spawns a temporary Covet if the player is on foot. On completion or interruption it returns the player to the saved walking position and heading before removing the Covet. It reads the original lamps, sets high beams as the baseline, and answers the sampling and comparison prompts automatically.

From the maintainer's checkout of `develop`, with `ARCADE_BASE` set to the trusted runner checkout and `SHA` set to the full reviewed commit containing the suite, run the following command.

```sh
make playtest SUITE=cnr_night_regression SHA="$SHA" ARCADE_BASE="$ARCADE_BASE"
```

With those suites already installed and the host connected, use this GE console line.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_night_regression")
```

The fixture selects the manual steps with an empty map-spot table, so it also runs on West Coast USA. During sampling it reads the vehicle's actual lamp state and feeds controlled night, streetlight, and weather inputs through the game's sight and visibility functions. The optional probe observes those calls through its normal subscription. The expected prompt and toast report **160–200 m** under the streetlight, **120 m** in darkness with lamps off, and **220 m** with low beams. A second run of the same calculations resolves an intentionally absent probe extension and must show all three readings as unavailable with the Skip instruction. Both verdicts require matching text in the rendered Arcade Playtest question and Messages HUD row. A GE event or log line alone cannot pass them. The existing `cnr_night` suite covers lighting and AI sight on the physical map.

High-beam readback must arrive from the same vehicle after the normal end-of-round cleanup, after an actual shared runner stop during sampling, and immediately after the unanswered sampling step times out, before another cleanup can restore the lamps. The live timeout case shortens the wait after confirming low beams and deliberately records a sampling skip. The outer suite's named readback and HUD checks must all pass in the conductor report under `.playtest/`. The final check restores the pre-test lamp setting and reads it back. An interrupted suite also requests restoration during cleanup.

To run the offline sensitivity checks with Lua, Node and the shared runner installed, run `ARCADE_BASE="$ARCADE_BASE" lua tests/playtest_suites_test.lua`. These checks discard each of the three restoration writes in turn, swap lighting ranges, and hide a HUD message after its toast was sent. A separate shared-runner replay advances the original sampling step to just before 300 seconds, then to the deadline. The lamps must stay on low beams until the runner records the unanswered skip and restores high beams. Removing the deadline must fail that replay. The cleanup tests also check that a mounted panel receives the next server update and that the walking pose survives deletion of the original walker.

Remove the installed runner, app and suites with the same arcade-base checkout.

```sh
"<arcade-base>/probes/playtest/install.sh" --remove "<BeamNG user folder>/current"
```

## Practice crash on the expiry tick (#178)

Run `cnr_178_practice_crash` with the multi-client conductor on an idle test server with room for a runner and two AI cars. The extra client must be participating in the lobby to run Practice as the runner. Your client is the bystander and may sit out. The suite uses your existing personal car or spawns a temporary Covet and waits for BeamMP to register it. Cleanup removes the marked fixture, including its restored copy. Both clients must show the Cops and Robbers HUD and Announcements apps. The suite expands a collapsed HUD and restores that preference afterward. From the maintainer’s checkout of `develop`, use the reviewed ticket SHA and the shared runner checkout.

```sh
make playtest SUITE=cnr_178_practice_crash SHA="$SHA" ARCADE_BASE="$ARCADE_BASE"
```

The issuer sets the chase limit below one server tick and gives AI cop 1 upward velocity. GO waits for half a second of moving BeamMP packets from that car. On release the issuer stops the car’s physics cluster and asks BeamMP’s vehicle-Lua position sender for a fresh measurement. It repeats the request while the published speed settles. The next server sample must produce the ten-second freeze, crash notice and escaped result. The suite reads the rendered notice and result.

The extra issuer normally runs at 20 fps in the background. During the drive the suite raises an active background cap below 60 fps to 60 and turns off the issuer’s optional helicopter model to keep its synchronous mesh preparation outside the 250 ms sampling window. Cleanup restores both settings. The issuer reports the lowest speed sent before it received the result, the time to the first packet at or below 2 m/s, and the time to the result, both measured from local release receipt. For the actual speeds used by the detector, read the server’s release and first post-release sample lines. A physics or client frame stall can delay a genuine stop packet past the server’s deadline.

The bystander records its original car’s model, parts, tuning and paint, observes it disappear, then checks the restored car and rendered lobby at least five seconds after unpark. Any Practice freeze, result or crash notice delivered to the bystander fails the check. The server applies the fixture settings to this Practice round’s in-memory snapshot. Later rounds use the host configuration.
