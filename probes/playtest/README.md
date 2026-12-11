# Cops and Robbers playtests

## First playtest

On native Linux, install BeamNG.drive, BeamMP Launcher, and the [development prerequisites](../../docs/DEVELOPMENT.md). From a trusted checkout of `develop`, initialize the submodule and run the guest smoke suite.

```sh
git submodule update --init -- base
make playtest SUITE=cnr_playtest_smoke
```

The command uses the clean Arcade Base release pinned to the checkout. During integration before the runner is released and pinned, set `ARCADE_BASE` to an explicit trusted Arcade Base checkout containing the runner and provisioner. The suite stages `origin/develop` by default. Use `SHA=<reviewed full commit ID>` to stage another reviewed maintainer commit containing the suite.

On first use the runner can download the verified Linux BeamMP server. It starts a private loopback server and a guest client with a separate playtest profile. If `.testserver/` already contains a complete loopback fixture, the run uses its settings and existing server lifecycle. The run reports a partial fixture so you can finish its setup. See the [test server requirements](../../docs/DEVELOPMENT.md#development).

The smoke suite checks the synced local BeamMP session and the Cops and Robbers lobby HUD. Find the results and staged commit under `.playtest/`. The managed game and server close when the run finishes or is cancelled. Respond in the playtest window if BeamNG asks you to complete its initial setup.

Some suites use a persistent BeamMP account. Run `make playtest-sign-in`, sign in to BeamMP in that window, and close it once sign-in is ready. This opens the managed profile without staging or joining a server.

## Manual suites

Use a trusted Arcade Base checkout containing the shared playtest kit. Install the runner, Arcade Playtest app and these suites into the BeamNG user folder with the following command. Replace the bracketed paths with your local directories.

```sh
"<arcade-base>/probes/playtest/install.sh" --suites "<cops-and-robbers>/probes/playtest/suites" "<BeamNG user folder>/current"
```

The local test server must run a build with the `arcade` extension (`feature/client-split` or later). The area suites switch `carMode` from `evolving` to `random` when needed and restore the original setting with the other host settings.

Join the server on West Coast USA as host, stop any running round, and add the Arcade Playtest app to the HUD. Run one of these lines in the GE console.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_all")
```

`cnr_all` is the full pass. The same checks are also split into suites by area, so one area can be tested again without a full pass. Each area suite starts with the preflight (panel connected, server idle, initial host settings) and ends by restoring the host settings, and every area runs on its own.

| Suite | Covers |
|---|---|
| `cnr_all` | Every area below, in this order, with the map change last |
| `cnr_weather` | #73 extension loading, rain under a roof, rain, weather changes, rain cleanup, thunderstorm and lightning, prep sky |
| `cnr_reload` | #73 storm unload, #110 preference compatibility and unload during a helicopter round with traffic |
| `cnr_rig` | #12 spectating and driving with a truck and trailer rig, plus #110 return of both cars, the hitch and the seat |
| `cnr_throttle` | #12 throttle hold until the cops are released |
| `cnr_helicopter` | #12 helicopter at dusk, plus #110 model, light and sound cleanup |
| `cnr_howtoplay` | #12 How to play layout, plus #110 first-join help, Close and placement across a rejoin |
| `cnr_sight` | #12 daylight and night sight, each check in its own short round |
| `cnr_night` | #12 dark and lit sight spots, plus #110 automatic headlights and the cop light bar |
| `cnr_traffic` | #110 freeze before GO, release, headlights at night and cleanup for three traffic cars |
| `cnr_locks` | #110 action filters, the bound Reset button and unlock after the round |
| `cnr_cars` | #110 placement, freeze, paint, evolving rebuild, saved modes across two practices and explosion on catch |
| `cnr_mapchange` | #73 mission cleanup after leaving for Gridmap; runs after the restore |
| `cnr_vehicle_modes` | #110 saved vehicle modes across two runner practices, unattended; not part of `cnr_all`, whose cars area runs the same steps |

`cnr_lib` is the shared code the suites above load; it is not a suite and refuses to run on its own. On West Coast USA the suites place your car (and the AI cars they need) at fixed spots, wait until everything stands still, and check what they can themselves, so you only look and listen: the daylight sight checks (look back at the runner, turn to the side, look at the runner behind an embankment; the suite reads the sight lines, and checks that the frozen AI stays put), rain under a garage roof and in the open (you answer whether the rain is quiet, then whether it comes back), and the helicopter at dusk (you start downtown next to the tallest tower with the AI runner 80 m ahead). Night sight asks nothing: the suite places a frozen AI cop at a distance where only lit or lamp-on sight can reach, toggles your headlights, and checks the cop's sight lines; under the street lamp the cop starts facing away and is then turned toward you. It records a SKIP when the computed ranges leave no such distance, when the line of sight is blocked, or when a check cannot start from out of sight. On West Coast USA the rig area first moves you into the right-hand lane of the drag strip and spawns the truck 25 m ahead of you; it then tries to couple the spawned trailer to the truck itself and gets you into the truck, then asks you to drive a little so the rig stands at an angle; only if the coupling does not happen within ten seconds does it ask you to hitch by hand. Either way the suite checks that truck and trailer stand at least 10 degrees apart before the round. On any other level the suites keep the old prompts and ask you to drive to a suitable spot.

Follow the app prompts to drive, hitch the spawned truck and trailer, or judge sights and sounds. If the reload check removed your car (known issue #124), the app asks you to spawn any car and get in before the rig checks; the rig area asks it first, and passes by itself when a car is present. For optional sight range readings, copy [cnrCopSightProbe.lua](optional/cnrCopSightProbe.lua) into the BeamNG user folder at `current/lua/ge/extensions/cnrCopSightProbe.lua` before running the suite. This version supplies the readings shown in the fallback prompt. The map-change check leaves multiplayer for Gridmap. After rejoining, restore the settings listed in the map-change NOTE. Check and, if needed, restore weather, time of day, `lightningMinSeconds`, `lightningMaxSeconds`, `runnerCountdownSeconds`, `headStartSeconds`, `catchHoldSeconds` and, if the host used evolving cars, `carMode`.

For the #110 checks, leave room for three traffic cars in BeamNG's vehicle limit. Have an evolving build available before running the cars area. The night area needs a cop car with a siren for the two light-bar states. In the How to play area, rejoin from the multiplayer menu without closing BeamNG so the suite can continue. Use a disposable layout or return the moved leaderboard to its previous position after the check.

To run one area, use its suite name:

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_rig")
```

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_71")
```

`cnr_71` checks the host panel and setting save, leaderboard updates, a named runner's round, automatic scheduling and an AI practice catch. Stay still during the catch check.

`cnr_110_gaps` is a two-client suite. It runs through the multi-client playtest tooling from arcade-base (guide: `docs/multi-client-playtests.md` in the arcade-base checkout), not from the GE console. From the maintainer's checkout of `develop`, with `ARCADE_BASE` pointing at a trusted arcade-base checkout:

```sh
make playtest SUITE=cnr_110_gaps SHA=<reviewed 40-character commit>
```

On builds with the step 3b manager services, the suite runs the release phase. First, both clients participate in a normal round to check the opposing name tags, inspect the minimap and check that the tags return. The second round follows the same rejoin and New car route as the baseline. The guest confirms cycling and return of the seat or free camera. Release check 12 repeats only gaps 2 and 3b. A completed re-pick with a recorded cleanup call and zero removal targets can pass 3b on the release build.

On older builds, the suite runs the baseline checks below. Gaps 2 and 3b were confirmed. Gaps 1, 3a and 4 are tracked in #144, #145 and #146. [Baseline verdicts and decisions](https://github.com/softbody-arcade/cops-and-robbers/issues/110)

`cnr_110_gaps.clients.json` declares two roles: `first` is the maintainer's game, the runner; `second` is an extra guest client on the same machine, the cop who rejoins as a late joiner. On rejoin, its part resumes as soon as the `copsAndRobbers` extension loads, so it sees its own spectator entry. Every client runs the whole suite with its own `ctx.role`, and every step skips itself on the client it isn't for. The baseline run requires a PASS or FAIL for checks 1, 2, 3a, 3b and both lines of check 4. The release run requires a verdict for each role's tag and minimap checks, the spectator prompt and both gap rechecks.

`cnr_110_gaps` checks four cleanup gaps on the current code (light bar, seat, `isTraffic` and the recovery patch). Each check keeps one evidence record of its precondition and its observation. A PASS or a FAIL needs every item of that record as a value the suite really read: a reply from the same car, a count from `getOwnMap()`, a call that ran, an event received in a known order. Anything else (a missing API, a nil reading, an empty list, an unknown order, a call that returned early) gives a NOTE containing "inconclusive" with the reason, never a pass.

1. The second client signals readiness after BeamNG has reported the world ready for three seconds and the Cops and Robbers panel state has arrived. Without a seated car, it also waits three seconds after the panel reply. The first client waits for that signal before starting the normal round with its own nickname as runner.
2. In preparation, the first client asks the conductor to rejoin the second client. The conductor restarts its launcher and game (the BeamMP launcher keeps its proxy port after leaving, so a game can't rejoin against the same launcher), and the second client's part resumes at `check 2 / install the watch`. That step records the own-car map from inside the game's `traffic.removeOwn` call and listens to the round's events before the spectator entry arrives.
3. The second client cycles to the runner's car with the game's vehicle switch input (`switch_next_vehicle`) and signals `seated-runner-car`. The first client then presses New car itself and waits for its round setup. The new car may replace the old one in place, under the same vehicle key. After the new spectator entry, the second client waits two seconds, cycles into the runner's current car again if it isn't seated there, and signals `seated-new-car`. Until the round ends it keeps following the runner's current car, so a replacement that arrives late is still followed. Only then does the first client send GO. A signal that doesn't arrive within five minutes, or a rejoin the conductor reports as failed, stops the round without GO; check 2 then stays inconclusive.
4. The suite holds the round for a few seconds and ends it. The second client then reports checks 2 and 3b:
   - **Check 2** compares the last seat sample from before the round-end event with the first one after it. A free camera or an own seat passes, a seat in another player's car fails, anything else is inconclusive.
   - **Check 3b** evaluates every confirmed re-pick: a later `cnr_spectate` in phase prep whose `traffic.removeOwn` call found the client seated in the runner's current car. It counts only the `removeTraffic` calls made inside those `removeOwn` calls. A target known to be another player's car fails, a non-empty list of own cars passes, and no call at all is inconclusive.

The first client then runs the single-client checks in practice rounds. Inputs go through the game's own dispatch, so an input the round locks stays locked, as it would for a player:

- **Check 1** presses the light-bar key (`toggle_lightbar_signal`) once. The press counts only after the suite read 0 on the placed car registered for that player, and when the first positive reading arrives within five seconds; a blocked input is an unmet precondition. The suite reads the signal on that car when `cnr_roundEnd` arrives and two seconds later. Still on later fails, on at the event and off later passes, and already off at the event is inconclusive.
- **Check 3a** asks you to turn on lobby traffic switching in the game settings (the playtest only reads your game folder, so it never changes that setting, and a NOTE at the end reminds you to turn it back off). Once switching is on, the suite spawns three lobby traffic cars and uses the vehicle switch input to enter a car listed as AI. Cleanup removes the suite's remaining traffic cars and leaves the seated car in place. The result follows the registered round car and reports whether it reused the lobby traffic car. The suite must observe `deleteVehicles` and `spawnTraffic` inside `traffic.start` while you sit in the round car, and `deleteVehicles` inside `traffic.stop`. The round car must exist when traffic stops and two seconds later.
- **Check 4** presses the vehicle switch input every two seconds until the seat changes. It needs `cnr_roundEnd` received while the round was running, with your seat at that event in another car. The recovery-patch line reads `cnrOrig` on the first car after the round. The light-bar line passes only when the first car's signal was on at that event and off after it.

A check whose precondition isn't met by those actions ends on its own with a NOTE "inconclusive".

Read PASS, FAIL, SKIP and NOTE lines in `settings/arcade-playtest/<suite>.txt` under the current user folder or look for `arcade-playtest` in `beamng.log`. The runner calls `steps.cleanup(ctx)` once at the end of every run, including an external stop, abort, fatal failure or runner unload. Use `arcadePlaytest.stop()` when the GE console is available. After an interrupted run, check the original settings recorded in the results.

`cnr_147_takeover` runs only check 3a of `cnr_110_gaps`, the lobby traffic takeover, with the same two clients. Run `make playtest SUITE=cnr_147_takeover SHA=<reviewed 40-character commit>` from the same checkout. The maintainer turns on traffic switching in their own game settings. The suite reads those settings and leaves them as the maintainer set them. It requires the first client to report a PASS or FAIL for check 3a, `check 3a round car survives traffic`. An inconclusive observation fails the run.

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

## Settings, preferences and round results (#74)

Run `cnr_74_settings` from the maintainer's checkout of `develop` on an idle test server as host. Use the reviewed commit that contains the suite and a trusted arcade-base checkout.

```sh
ARCADE_BASE=<arcade-base checkout> make playtest SUITE=cnr_74_settings SHA=<sha>
```

The conductor adds one guest. Both clients need the Cops and Robbers HUD and Announcements apps. The host can watch during the settings checks and joins the guest as a cop for the short round. The result check needs three ranked runners on this map after that round. Seed two distinct previous runners other than the guest if the board is fresh. The scored playtest round stays on the staging leaderboard.

The suite checks the compact and expanded Settings order, conditional weather, helicopter and traffic rows, saved values after reopening, both reset controls, the Your settings rows, the host-disabled siren and preference toggles. The report under `.playtest/` includes the first DOM observation and the time until rows were present. Capture screenshots separately when comparing the appearance with the previous version. The round checks the result on both clients and verifies that the guest's open leaderboard receives the new run and responds to a filter change.

For the same checks plus rendered pagination, seed at least 31 rounds on the current map and run `make playtest SUITE=cnr_74_settings_paging SHA=<sha>`. The guest verifies the first page, clicks **Show more**, and checks that more rows render while the first page stays in order. The suite restores the original board filters and page size after the check.

## Practice crash on the expiry tick (#178)

Run `cnr_178_practice_crash` with the multi-client conductor on an idle test server with room for a runner and two AI cars. The extra client must be participating in the lobby to run Practice as the runner. Your client is the bystander and may sit out. The suite uses your existing personal car or spawns a temporary Covet and waits for BeamMP to register it. Cleanup removes the marked fixture, including its restored copy. Both clients must show the Cops and Robbers HUD and Announcements apps. The suite expands a collapsed HUD and restores that preference afterward. From the maintainer’s checkout of `develop`, use the reviewed ticket SHA and the shared runner checkout.

```sh
make playtest SUITE=cnr_178_practice_crash SHA="$SHA" ARCADE_BASE="$ARCADE_BASE"
```

The issuer sets the chase limit below one server tick and gives AI cop 1 upward velocity. GO waits for half a second of moving BeamMP packets from that car. On release the issuer stops the car’s physics cluster and asks BeamMP’s vehicle-Lua position sender for a fresh measurement. It repeats the request while the published speed settles. The next server sample must produce the ten-second freeze, crash notice and escaped result. The suite reads the rendered notice and result.

The extra issuer normally runs at 20 fps in the background. During the drive the suite raises an active background cap below 60 fps to 60 and turns off the issuer’s optional helicopter model to keep its synchronous mesh preparation outside the 250 ms sampling window. Cleanup restores both settings. The issuer reports the lowest speed sent before it received the result, the time to the first packet at or below 2 m/s, and the time to the result, both measured from local release receipt. For the actual speeds used by the detector, read the server’s release and first post-release sample lines. A physics or client frame stall can delay a genuine stop packet past the server’s deadline.

The bystander records its original car’s model, parts, tuning and paint, observes it disappear, then checks the restored car and rendered lobby at least five seconds after unpark. Any Practice freeze, result or crash notice delivered to the bystander fails the check. The server applies the fixture settings to this Practice round’s in-memory snapshot. Later rounds use the host configuration.

## Vehicle modes across two practices (#110)

Run `cnr_vehicle_modes` as the host on an idle test server. It asks nothing and never presses GO: it starts two runner practices, stops each during preparation, and restores the host settings it changed.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_vehicle_modes")
```

The suite keeps its vehicle modes in `settings/cnr_vehicle_modes.playtest.json` and never writes `settings/cnr_vehicle_modes.json`. On the first practice car it reads the gearbox behaviour from a mode capture, switches it to the other one and waits for that value in a capture and in the saved entry. Before the second practice it puts the cars it switched back and reads them back. From the moment the second car is registered it reads that car's own gearbox behaviour and model on every frame until the manager stops placing it, which is when the saved modes are put back. Only the last reading queued before that counts. A capture from the same car and placement must then show the switched behaviour.

The last check, `vehicle mode restore observed`, fails unless this run itself observed all four: the switch, the save, the second car's own behaviour before the restore, and the restored behaviour after it. A second car that already reports the switched behaviour before the restore is recorded as a SKIP on the restore check and fails this last one, because the restore cannot be told from the car's own behaviour. Run it again; with a random car the second practice usually starts from the game's default.

Cleanup addresses the cars the suite switched by their original vehicle object and placement, and leaves any other car you sit in alone. To run the offline checks, run `lua tests/playtest_suites_test.lua`. They include a manager that never restores, a second car of another model that starts at the switched behaviour, a reading answered by another vehicle, and a car replaced under the same ID.

## Engine handle identity (#110)

Run `cnr_110_identity` on the build under review with the level loaded, the round idle and room for one extra Covet. Start the single-client suite from the GE console.

```lua
extensions.load("arcadePlaytest"); arcadePlaytest.run("cnr_110_identity")
```

The report has ten checks. For each of a SpotLight and an upcast SFXEmitter, the suite compares the creation handle with scene lookups by ID and by name using Lua `==`. Both fixtures live in a fresh instance of the production `arcade/world.lua` module. In the same callback, the suite resets that registry and immediately checks that both names and both IDs are absent. A reset check needs matching handles from both lookups before reset. The runner also cleans up fixtures when setup fails or the suite stops.

The vehicle check spawns a named Covet with automatic entry disabled. It compares the spawn return with `getObjectByID` (used by `arcade/cars.lua`), `be:getObjectByID`, and the two scene lookups. The cleanup callback verifies the run-specific ownership marker before deleting a remaining fixture. An occupied fixture name stops setup. The report is in `settings/arcade-playtest/cnr_110_identity.txt` under the BeamNG user folder. Record the build and all ten results when using it as live evidence.

These observations cover the lifetime of the three fixtures. The engine controls ID allocation. Comparing a stale handle with a replacement would require separately observing the engine reuse the same numeric ID.
