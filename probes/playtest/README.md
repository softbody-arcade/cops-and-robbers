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

## Repaint and rebuild (#28)

Before staging `cnr_28`, reserve a dedicated test server and one BeamNG client for the whole run, including cleanup. The probe uses host commands that act on the current round, so this reservation must exclude every other source of round commands.

1. Set `MaxPlayers = 1` on the dedicated test server and restrict the BeamMP port to loopback ingress for TCP and UDP. Stage the reviewed SHA with `make start-test SHA="$SHA"` from the maintainer's trusted checkout of `develop`. Use `ss -ltnup` to match both listeners to the test server process. If either is bound beyond loopback, verify an ingress rule covering both protocols and address families, or use an isolated namespace with no other peers. A private server listing alone does not restrict direct connections.
2. Connect only the reserved host client to `127.0.0.1` on the confirmed test port. Check that the host panel lists only this host and is idle, with Automatic next round off and no pending countdown. Stop other automation and leave the panel, console and server controls alone for the duration. The rebuild needs an existing evolving build.
3. Install the trusted runner and reviewed suites as described above. After verifying the staging conditions, replace `TEST_PORT` with the numeric port and run this one GE console line.

```lua
extensions.load("arcadePlaytest"); cnr28ExclusivePort = TEST_PORT; arcadePlaytest.run("cnr_28")
```

The port confirmation is consumed once. The suite checks the loopback session, host-only roster and automatic-round state before making changes and rechecks them during the run. The ordinary `make playtest SUITE=cnr_28` entry supplies no staging confirmation. Keep the suite offline if exclusive control cannot be established.

Both cases start separate Practice runner rounds. Each waits for the server to publish the seated car's registration during prep. The suite then saves a different nonempty colour or applies the existing build. It never presses GO. Normal completion restores the original colour, car mode and sit-out status after checking that the host is idle. After an interruption or loss of exclusive control, use the recovery notes in the suite report. Check which round is active before cancelling anything and restore the recorded values only while idle.

For each case, match the host name and the BeamMP `vid` in the client report to `<host> placed the round car (vid <vid>)` in the captured server log. Use the UTC action and send times and the order of the log lines. The initial server registration belongs before the action. Look for a fresh server line after the action even if the vehicle kept the same ID. Record the initial and final game IDs, the destruction callbacks for the initial ID during the observation window, and the fresh server line or its absence separately for repaint and rebuild. The client records a matching placement send attempt and the seat state separately. The server log determines whether the packet was acknowledged. A skipped case has no live verdict.
