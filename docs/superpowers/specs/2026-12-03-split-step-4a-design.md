# Split step 4a: the leaderboard store and settings as game data

Ticket: [#74](https://github.com/softbody-arcade/cops-and-robbers/issues/74). Parent: [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69), the 2.x split of [arcade-base#1](https://github.com/softbody-arcade/arcade-base/issues/1). Next: [#204](https://github.com/softbody-arcade/cops-and-robbers/issues/204) (step 4b).

Authority: the arcade manager spec (`docs/superpowers/specs/2026-11-27-arcade-manager-design.md` on arcade-base's `develop`), sections "Apps" and "Leaderboard", and the seam table in [the step 1 plan](../plans/2026-11-27-manager-game-split.md#the-seam-binding-for-every-2x-step). Current state: [docs/ARCHITECTURE.md](../../ARCHITECTURE.md).

## Why

At 3.0.0 the manager half moves to arcade-base mostly as files. The apps decision on arcade-base#1 says a game can't ship its own apps: the manager owns a fixed set, and a game supplies content for them as data. Today two pieces still sit on the wrong side of that line:

- **Settings display.** A server setting is split in two. `server/CopsAndRobbers/cnr/config.lua` and `arcade/settings.lua` hold its key, default, choices and validation. The panel's `client/ui/modules/apps/CopsAndRobbersPanel/settings.js` holds everything a player sees: label, help line, unit, step, minimum and maximum, group, the compact ("common") flag, and small JavaScript rules for when a setting shows (`when`) or changes its wording (`vary`). The player settings card (`CopsAndRobbersHud/HudSettings.vue`) writes every option out by hand, although 3b made the options themselves declared data (`arcade.prefs.declare`).
- **The leaderboard store.** Loading `leaderboard.json` with its shape check, moving a broken file aside, the save lock, saving after a run and the per-viewer board subscriptions live in `cnr/game.lua` (about 120 lines) and `cnr/leaderboard.lua` (`load`, `add`, `validShape`), while the seam table puts them in the manager.

Step 4 was split in two (decision on #74, 2026-12-03): 4a settles how game data reaches the apps, on the two smallest screens that need it, and moves the store; 4b (#204) reuses the same path for the HUD, announcements, How to play and the leaderboard views.

## Goals

- Every server setting is described in one place: its declaration carries both its rules and how it is shown. The panel's Settings tab draws only what the declarations say.
- The player settings card draws its options from the preference declarations, each marked as the manager's or the game's, and looks exactly as it does today.
- The leaderboard store is a manager service that owns the file, its document envelope and the subscriptions. The game supplies only its subscription rules and the per-viewer view; it never touches the file.
- Golden server traces and client traces match without re-recording.

## Non-goals

- The HUD, announcements, How to play and the leaderboard's tables (4b, #204).
- The panel's Round, Car and Map tabs. The car mode keeps its own control and `MODE_ITEM` label on the Car tab; it gets no display entry in 4a.
- Settings storage outside the install folders, one file per game, and the game switcher (3.0.0, #56).
- The round-record format the spec describes for the leaderboard (one record per round with a schema version). 2.x keeps `leaderboard.json` as it is; 3.0.0 starts fresh (decision on arcade-base#1).
- Changing any setting's default, range or validation.

## Anti-goals

- **A screen that looks different.** The player settings card keeps its rows, order and look; its split into a global and a per-game section is the redesign the manager spec schedules after the move to arcade-base.
- **A setting that looks different.** Same labels, help lines, units, steps, groups, order, compact/more split, "off" and "at release" texts, and the same settings shown or hidden for the same values. A player comparing 2.19.0 and 4a side by side sees no difference in the Settings tab.
- **Two lists that can disagree.** If the display data lived in a second file next to the declaration, the panel could again offer a value the server rejects. One file per side of the declaration, read by both server and client.
- **A changed event.** `cnr_panelState`, `cnr_board`, `cnr_boardState` and the `CnRPanel`, `CnRHud`, `CnRBoard` UI events keep their payloads, so the golden traces stay byte-identical.
- **A lost leaderboard.** Every path of today's load (missing file, unreadable file, corrupt file moved aside with its backup kept, a move that fails and locks saving) behaves and logs exactly as before.

## Decisions

- **Split into 4a and 4b** (maintainer, 2026-12-03, on #74).
- **The display data lives in the declarations, read on both sides** (maintainer, 2026-12-03: "if 1 is the cleanest do that"). The options are under Approaches.
- **The player settings card is part of 4a** (proposed in the conversation, not objected to). Only its data source changes in 4a (see the card section).

## How it works

### One declaration per side, shared by server and client

The data that describes settings moves into two pure-data Lua files with no `require`, so the client can read the same file through a symlink, as it already does for `arcade/strikeSchedule.lua` and `cnr/groundingWeather.lua`:

| File (server)                                     | Client symlink                                             | Holds                                                                                                                                                                  |
| ------------------------------------------------- | ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `server/CopsAndRobbers/arcade/settingsGlobal.lua` | `client/lua/ge/extensions/arcade/settingsGlobal.lua`       | Today's `arcade.settings.GLOBAL` (defaults, choices, ranges, maxima, whole, retired keys and values) plus `SHOW` (display data for global settings) and `OWN_CONTROLS` |
| `server/CopsAndRobbers/cnr/settingsGame.lua`      | `client/lua/ge/extensions/copsAndRobbers/settingsGame.lua` | Today's `GAME` table from `cnr/config.lua` plus its `SHOW`, `SHOW_EXTRA`, `OWN_CONTROLS` and `LAYOUT` (below)                                                          |

`arcade/settings.lua` and `cnr/config.lua` require these files and otherwise keep their behaviour. `settings.combine` ignores the display tables for validation and asserts that every key they name is a declared setting.

The global file holds only generic wording: no game words (the client manager check in `tests/condition_names_test.sh` rejects them, string literals included, in every client `arcade/*.lua`, and the symlink puts this file there). Wording that only makes sense for one game lives in the game's file, through `SHOW_EXTRA`.

### What a setting's display entry says

Each entry in `SHOW` maps a key to the fields `settings.js` has today, as data:

- `label`, `help`, `unit`, `step`, `min`, `max`, `common`, `offAtZero`, `duration`, `zeroText`.
- `kind`: `"bool"`, `"choice"`, `"list"` or a number (the default). For a choice, `options` is an ordered list of `{ value, label }` pairs; the server's `CHOICES` must hold exactly those values (asserted).
- `when`: a condition (below). Missing means always shown.
- `vary`: `{ when = <condition>, unit = ..., help = ... }`, the wording used while the condition holds.
- `note`: the name of a panel-state field whose text is shown under the help line when present.

A game adds to a global setting's entry through `SHOW_EXTRA` (only `help`, `vary` and `note`; asserted). Cops and Robbers uses it for:

- `trafficPerPlayer`: the "for the runner" `vary` (while `trafficRunnerOnly` is on) and `note = "trafficNote"`, today's hard-coded line in `PanelSettings.vue`.
- `help` for the four global settings whose current help line mentions the chase or cops: `weatherChangeMinMinutes` ("…after cop release…"), `timeOfDay`, `dayLength` and `weatherChanges` ("the chase"). Their global entries get neutral wording ("round" instead of "chase", no cop release); the game's `help` restores today's exact text, so the panel shows what it shows now.

A **condition** is one of:

- `{ key = "helicopter", is = true }` — the setting's current value equals `is`.
- `{ key = "weather", oneOf = { "thunderstorm", "random" } }`.
- `{ key = "trafficPerPlayer", above = 0 }` — numeric value greater than `above`.
- `{ any = { <condition>, ... } }` — at least one holds.

Every `when` and `vary` in today's `settings.js` fits this set: `canThunder` becomes `{ any = { { key = "weather", oneOf = { "thunderstorm", "random" } }, { key = "weatherChanges", is = true } } }`. Conditions read the panel's current values, including unsaved edits, as `valueOf` does today.

Display `min`, `max` and `step` stay exactly what the panel shows today, including `copSpawnMaxMeters`' display `min` of 0, which the server already refuses while the minimum distance is above it (today's behaviour, kept; see Automated acceptance).

### Settings with their own control

`OWN_CONTROLS` names settings that have a control outside the Settings tab: the manager's `autoNextRound` (Round tab switch) and the game's `carMode` (Car tab). They never appear in the Settings tab (not in a group, not in the trailing group, not in "Other") and "Reset to default" never resets them, replacing the two hard-coded exceptions in `settings.js` (`KNOWN` and `resetAll`). `carMode` gets no display entry in 4a; `MODE_ITEM` and the Car tab stay as they are until 4b.

### Layout: the game places the groups

Today's groups mix global and game settings (Round holds three game settings and the global `autoNextDelaySeconds`; Traffic holds the global `trafficPerPlayer` and the game's `trafficRunnerOnly`). To keep the tab identical, the game declares the layout: `LAYOUT` is an ordered list of `{ title = "Round", keys = { "headStartSeconds", ... } }` that may name global keys. The list the panel draws is:

1. The game's groups, in order, each with its keys in order and the display entry from whichever declaration owns the key, with the game's `SHOW_EXTRA` applied.
2. A trailing group with any global setting that has a display entry, isn't in the layout and isn't an own control (none today; it keeps a future global setting visible without a game change).
3. "Other": built in the panel, as today, from the keys of each live `state.settings` snapshot that are neither in the list nor own controls. The panel learns the own controls from the list answer (below), so it builds "Other" and offers "Reset to default" only once that answer has arrived.

### How the panel gets the list

The server's events don't change, and the manager never sends a list on its own:

- The manager extension (`arcade.lua`) holds the global declaration; the game hands its own display tables to the manager when it attaches, the same moment it calls `arcade.prefs.declare` today.
- The panel asks for the list with `arcade.ui({ action = "settingsList" })`, through the bridge call it already uses for `toggleApp`. The manager answers only that request, with a new UI event `ArcadeSettingsList` carrying the built groups and the combined own-control keys (manager's and game's). While no game is attached, `arcade.ui` drops the request as it drops others today.
- The panel asks again whenever it connects: on the first non-empty `CnRPanel` after mounting or after an empty one (the same moment its existing `open` retry succeeds). An empty `CnRPanel` (game unloaded) clears its list. This covers a panel mounted before the game attaches and a game that is reloaded.
- `settings.js` keeps its behaviour (drafts, saving, stepping, `shown`, "Back to …", "Other") and loses `GROUPS`, `KNOWN` and the hand-written rules; it evaluates the data conditions instead.

No existing trace scenario sends the request, so `tests/traces` and `tests/client_traces` stay byte-identical. New behaviour is tested with `clientTraceRun` assertions (or new recorded files under a new `4a_` prefix the recorder is extended to accept); existing files are never re-recorded.

### The player settings card

The card looks exactly as it does today: colour first, then headlights, searchlight beam, helicopter sound, helicopter model, lightning flashes, siren and route, in that order, with today's names and descriptions.

What changes is where the rows come from:

- `arcade.prefs` declarations gain display data: `label`, `desc`, `kind` (`"bool"` or `"choice"` with ordered `options`), an `order` number, and an optional `disabled = { when = <condition>, desc = "Turned off by the host" }` read against the HUD's settings.
- The manager declares its global preferences (`headlights`, `lightning`; `hudHidden` stays off the card as today) and the game declares its own (`beam`, `sound`, `model`, `siren`, `route`). `order` interleaves them into today's sequence.
- The card asks for its rows when it opens (`arcade.ui({ action = "prefsList" })`, answered only on request by `ArcadePrefsList`) and draws them in `order`.
- The siren row keeps today's behaviour: while the host has sirens off it is disabled, shown off and described "Turned off by the host", while the saved choice is kept; when the host allows sirens again the switch shows the saved choice without writing a preference.

Splitting the card into a global section and a per-game section is the later redesign (manager spec), not 4a.

### The leaderboard store

A new manager module, `server/CopsAndRobbers/arcade/leaderboard.lua`, owns everything that touches the file and the document envelope:

- **The document**: today's `cnr.leaderboard` `FORMAT`, `load`, `add` and `validShape` move here unchanged (they handle only the `{ format = 2, runs = {...} }` envelope). Ranking and views stay in `cnr/leaderboard.lua`.
- **Loading**, with every branch and log line of today's `game:loadLeaderboard` (read error locks; corrupt, empty or wrong-shape files are moved aside to `leaderboard.json.corrupt-<time>[-n]` with the saving backup archived; a failed move locks).
- **Adding a run**: the run is appended to the document first, so results and open boards see it, and only then is the lock checked: written to disk, or the "leaderboard not saved: …" log while locked (today's order, pinned by `tests/test_main.lua`).
- **Subscriptions**: per player through `roster:perPlayer("boardSubs", "early")`, cleared on leave as today. The manager handles `cnr_board` itself (the event moves from the game's `manifest.clientEvents` to the manager; its name and payload stay): `close` drops the subscription; `open` and `filter` ask the game for the new subscription; `more` does the same only for a viewer who already has one, and is silently ignored otherwise, as today; then `cnr_boardState` goes to that viewer.
- **Pushes**: `push()` sends a fresh board to every subscriber, with today's `pcall` and "board update failed" log per viewer. It runs after a run is added and where the game pushes boards today after a settings save (after the rules and panel pushes, `cnr/game.lua:222`, pinned by `tests/test_main.lua`).

The game supplies two optional hooks on its instance, called by the manager:

- `boardSubscription(sub, msg)` — returns the new subscription for `open`, `filter` and `more`, exactly as `game:updateBoard` builds it today: a fresh subscription starts as `{ map = <current map> }` for both a first `open` and a first `filter`, `filter` replaces map, mode and traffic and keeps the rounds count, `more` grows the rounds count up to the maximum.
- `boardView(sub, viewerKey, document)` — today's `boardState`, unchanged.

A game without these hooks has no board: `cnr_board` is ignored and nothing is sent (the test-only fake game stays valid). The service is created by the manager in `main.lua` before the game, as `ctx.leaderboard` with `add(run)`, `push()` and `document()`; the game uses `add` at the end of a run and `document()` for the top-three results line. An `arcade.*` module still never requires a `cnr.*` one.

### Order of work

1. Leaderboard store (server only; server traces and existing leaderboard tests guard it).
2. The two declaration files and their symlinks, with `SHOW`, `SHOW_EXTRA`, `OWN_CONTROLS` and `LAYOUT` built from today's `settings.js`; `combine`'s new asserts.
3. The client list builder and `ArcadeSettingsList`; the panel draws from it.
4. Preference display data, `ArcadePrefsList` and the card.
5. `docs/ARCHITECTURE.md` updated for what this step makes true.

## Automated acceptance

- `make test`: server golden traces (`tests/traces/`) and client traces (`tests/client_traces/`) unchanged.
- **Same panel.** A test builds the settings list from the declarations and compares it with a fixture captured from today's `settings.js` `GROUPS` (labels, help, units, steps, ranges, flags, order). For each `when` and `vary`, a table of values checks the data condition gives the same answer as today's function.
- **Own controls and "Other".** `autoNextRound` and `carMode` appear in no group, in no "Other" and in no reset; an unknown key in the live settings appears in "Other".
- **Ranges.** For each numeric setting with a declared display endpoint, saving that endpoint is not rejected by the server, with the other end of a min/max pair at a value that allows it (the stored value may be raised by today's clamp, as for `lightningMaxSeconds = 1` and `weatherChangeMaxMinutes = 1`). Parity cases: `copSpawnMaxMeters = 0` is rejected while `copSpawnMinMeters` is 50, and accepted when it is 0.
- **Declaration checks.** `combine` fails on a display key that isn't declared, a choice whose `options` differ from `CHOICES`, a layout key that isn't declared, and a `SHOW_EXTRA` field other than `help`, `vary` and `note`. The global file passes the manager name check.
- **Panel connection.** The list request before the game attaches gets no answer and the panel asks again on connect; a game reload clears and refills the list; nothing is sent unasked.
- **Leaderboard store.** Each load branch (missing, read error, empty, corrupt, wrong shape, move fails) gives today's log lines and lock state; a run added while locked is visible on the board and in the results but not written; first `open` and a first `{ action = "filter" }` without a map, with runs from two maps, show only the current map, while a fresh viewer's first filter with `map = "all"` shows both; a settings save pushes fresh boards; `more` from a viewer without a subscription sends nothing and that viewer gets no push after the next run; `more` stops at the maximum; a subscriber who leaves is dropped; a throwing view logs "board update failed" and others still get theirs; a game without board hooks ignores `cnr_board`.
- **Card.** The prefs list holds today's labels, descriptions and order; the siren row with a saved `siren = true` and sirens disallowed is disabled and off, and allowing sirens shows it on without a save.
- `make vuecheck` passes; `luajit -bl` on each changed client Lua file.

## In-game checks

On the local test server after the build. The playtest tooling drives what it can; the maintainer looks at the screens.

1. **Settings tab looks the same** (one client). Open the panel's Settings tab; compare compact and "More" against 2.19.0 screenshots. Change weather to Random and Thunderstorm, toggle the helicopter and set traffic above zero: the same rows appear and disappear, the traffic row reads "for the runner" with runner-only on and shows the traffic note.
2. **Edits still save** (one client). Change three settings, wait for the save, reopen the panel: values kept; "Back to …" restores a default; "Reset to default" leaves automatic rounds and the car mode alone.
3. **Card** (one client). Open Your settings: same rows in the same order; toggling beam, helicopter sound and route still takes effect. With sirens turned off by the host, the siren row is disabled with "Turned off by the host".
4. **Leaderboard after a round** (two clients, because a normal round needs two players). Finish one round: the result line shows the top three; the leaderboard app, open on the second client, updates; filters work.
5. **Paging** (seeded board with at least 31 runs on the current map, staged before the start): "More rounds" appears and loads more.
6. **Broken file** (separate start, after check 5 so it doesn't destroy the seeded board): with a hand-corrupted `leaderboard.json`, the server log shows it moved aside and a fresh board starts.

## Engine assumptions

- The panel's bridge call `arcade.ui(...)` reaches the client manager while the panel is mounted (it does today for `toggleApp`).
- A UI event the app subscribes to before asking is delivered after the request (same pattern as `CnRStations`).

## Approaches

| How the settings' display data reaches the panel | Picked | Why not |
|---|---|---|
| **In the declarations, read by server and client through shared files** | Yes | — One place per setting, so display and validation can't drift; where a game's declaration naturally lives at 3.0.0; server events unchanged. |
| In the server declaration, sent in `cnr_panelState` | No | Same single source, but it changes `cnr_panelState`'s payload, so every golden trace with a panel push would change, which the split's rules forbid. |
| In the client game extension (like `prefs.declare`) | No | Splits each setting across a server file and a client file that can disagree. |
| A JavaScript data file per game, imported by the panel | No | Smallest change now, but at 3.0.0 a game can't ship code into the manager's apps. |

| Leaderboard | Picked | Why not |
|---|---|---|
| **Manager owns the file, the envelope and subscriptions; the game supplies subscription rules and views** | Yes | — Matches the seam table (shape and legacy checks, add and subscriptions are the manager's); the file format stays. |
| Move to round records now | No | Needs a migration that 3.0.0's fresh start makes unnecessary. |

## Choices left to the builder

- Module and function names (`settingsGlobal`, `settingsGame`, `ctx.leaderboard`, the hook and UI event names), as long as `arcade.*` never requires `cnr.*`.
- How the fixture of today's `GROUPS` is captured (a one-time export committed as test data is fine).
- Whether new client trace coverage uses `clientTraceRun` assertions or a `4a_` recorded file.

## Calls made after the review

- The player settings card keeps today's order and look; the section split waits for the redesign the manager spec schedules (reviewers: a visible change breaks the 2.x parity rule).
- `load`, `add` and `validShape` move to the manager with the store (seam table); only subscription rules and views stay the game's.
- The manager handles `cnr_board` itself and asks the game for subscriptions; a game without board hooks has no board.
- No 2.20.0 leaderboard issue is folded into 4a (#179 is about ranking, which stays the game's and is 4b's area).
- Lists are sent only on request; the panel and card ask again when they connect.
- Round 2: global entries are worded neutrally and the game restores today's four help lines through `SHOW_EXTRA.help`; the list answer carries the own-control keys; `push()` stays on the service for the settings-save refresh; `more` without a subscription stays ignored.
