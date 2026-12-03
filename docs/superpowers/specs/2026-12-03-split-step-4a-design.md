# Split step 4a: the leaderboard store and settings as game data

Ticket: [#74](https://github.com/softbody-arcade/cops-and-robbers/issues/74). Parent: [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69), the 2.x split of [arcade-base#1](https://github.com/softbody-arcade/arcade-base/issues/1). Next: [#204](https://github.com/softbody-arcade/cops-and-robbers/issues/204) (step 4b).

Authority: the arcade manager spec (`docs/superpowers/specs/2026-11-27-arcade-manager-design.md` on arcade-base's `develop`), sections "Apps" and "Leaderboard", and the seam table in [the step 1 plan](../plans/2026-11-27-manager-game-split.md#the-seam-binding-for-every-2x-step). Current state: [docs/ARCHITECTURE.md](../../ARCHITECTURE.md).

## Why

At 3.0.0 the manager half moves to arcade-base mostly as files. The apps decision on arcade-base#1 says a game can't ship its own apps: the manager owns a fixed set, and a game supplies content for them as data. Today two pieces still sit on the wrong side of that line:

- **Settings display.** A server setting is split in two. `server/CopsAndRobbers/cnr/config.lua` and `arcade/settings.lua` hold its key, default, choices and validation. The panel's `client/ui/modules/apps/CopsAndRobbersPanel/settings.js` holds everything a player sees: label, help line, unit, step, minimum and maximum, group, the compact ("common") flag, and small JavaScript rules for when a setting shows (`when`) or changes its wording (`vary`). The player settings card (`CopsAndRobbersHud/HudSettings.vue`) writes every option out by hand, although 3b made the options themselves declared data (`arcade.prefs.declare`).
- **The leaderboard store.** Loading `leaderboard.json` with its shape check, moving a broken file aside, the save lock, saving after a run and the per-viewer board subscriptions live in `cnr/game.lua` (about 120 lines), while the seam table puts them in the manager.

Step 4 was split in two (decision on #74, 2026-12-03): 4a settles how game data reaches the apps, on the two smallest screens that need it, and moves the store; 4b (#204) reuses the same path for the HUD, announcements, How to play and the leaderboard views.

## Goals

- Every server setting is described in one place: its declaration carries both its rules and how it is shown. The panel's Settings tab draws only what the declarations say.
- The player settings card draws its options from the preference declarations, in a global section and a Cops and Robbers section.
- The leaderboard store is a manager service. The game supplies the shape check, how a run is added, and the per-viewer view; it never touches the file.
- Golden server traces and client traces match without re-recording.

## Non-goals

- The HUD, announcements, How to play and the leaderboard's tables (4b, #204).
- The panel's Round, Car and Map tabs. The car mode keeps its own control on the Car tab (it is declared with labels here, but the Car tab's drawing is 4b's).
- Settings storage outside the install folders, one file per game, and the game switcher (3.0.0, #56).
- The round-record format the spec describes for the leaderboard (one record per round with a schema version). 2.x keeps `leaderboard.json` as it is; 3.0.0 starts fresh (decision on arcade-base#1).
- Changing any setting's default, range or validation.

## Anti-goals

- **A setting that looks different.** Same labels, help lines, units, steps, groups, order, compact/more split, "off" and "at release" texts, and the same settings shown or hidden for the same values. A player comparing 2.19.0 and 4a side by side sees no difference in the Settings tab.
- **Two lists that can disagree.** If the display data lived in a second file next to the declaration, the panel could again offer a value the server rejects. One file per side of the declaration, read by both server and client.
- **A changed event.** `cnr_panelState`, `cnr_board`, `cnr_boardState` and the `CnRPanel`, `CnRHud`, `CnRBoard` UI events keep their payloads, so the golden traces stay byte-identical.
- **A lost leaderboard.** Every path of today's load (missing file, unreadable file, corrupt file moved aside with its backup kept, a move that fails and locks saving) behaves and logs exactly as before.

## Decisions

- **Split into 4a and 4b** (maintainer, 2026-12-03, on #74).
- **The display data lives in the declarations, read on both sides** (maintainer, 2026-12-03: "if 1 is the cleanest do that"). The options are under Approaches.
- **The player settings card is part of 4a** (proposed in the conversation, not objected to).

## How it works

### One declaration per side, shared by server and client

The data that describes settings moves into two pure-data Lua files with no `require`, so the client can read the same file through a symlink, as it already does for `arcade/strikeSchedule.lua` and `cnr/groundingWeather.lua`:

| File (server) | Client symlink | Holds |
|---|---|---|
| `server/CopsAndRobbers/arcade/settingsGlobal.lua` | `client/lua/ge/extensions/arcade/settingsGlobal.lua` | Today's `arcade.settings.GLOBAL` (defaults, choices, ranges, maxima, whole, retired keys and values) plus a `SHOW` table with each global setting's display data |
| `server/CopsAndRobbers/cnr/settingsGame.lua` | `client/lua/ge/extensions/copsAndRobbers/settingsGame.lua` | Today's `GAME` table from `cnr/config.lua` plus its `SHOW` table and `LAYOUT` (below) |

`arcade/settings.lua` and `cnr/config.lua` require these files and otherwise keep their behaviour. `settings.combine` ignores `SHOW` and `LAYOUT` for validation, and asserts that every `SHOW` key is a declared setting, so display data can't name a setting that doesn't exist.

### What a setting's display entry says

Each entry in `SHOW` maps a key to the fields `settings.js` has today, as data:

- `label`, `help`, `unit`, `step`, `min`, `max`, `common`, `offAtZero`, `duration`, `zeroText`.
- `kind`: `"bool"`, `"choice"`, `"list"` or a number (the default). For a choice, `options` is an ordered list of `{ value, label }` pairs; the server's `CHOICES` must hold exactly those values (asserted).
- `when`: a condition (below). Missing means always shown.
- `vary`: `{ when = <condition>, unit = ..., help = ... }`, the wording used while the condition holds.

A **condition** is one of:

- `{ key = "helicopter", is = true }` — the setting's current value equals `is`.
- `{ key = "weather", oneOf = { "thunderstorm", "random" } }`.
- `{ key = "trafficPerPlayer", above = 0 }` — numeric value greater than `above`.
- `{ any = { <condition>, ... } }` — at least one holds.

Every `when` and `vary` in today's `settings.js` fits this set: `canThunder` becomes `{ any = { { key = "weather", oneOf = { "thunderstorm", "random" } }, { key = "weatherChanges", is = true } } }`. Conditions read the panel's current values, including unsaved edits, as `valueOf` does today.

Display `min` and `max` stay what the panel shows today. A test checks that the panel's range never lets through a value the server's validation rejects (a lower display `min` than the server's `POSITIVE` rule is allowed only where today's panel already does it).

### Layout: the game places the groups

Today's groups mix global and game settings (Round holds three game settings and the global `autoNextDelaySeconds`; Traffic holds the global `trafficPerPlayer` and the game's `trafficRunnerOnly`). To keep the tab identical, the game declares the layout: `LAYOUT` is an ordered list of `{ title = "Round", keys = { "headStartSeconds", ... } }` that may name global keys. The manager builds the list the panel draws:

1. The game's groups, in order, each with its keys in order and the display entry from whichever declaration owns the key.
2. A trailing group with any global setting that has a display entry but isn't in the layout (none today; it keeps a future global setting visible without a game change).
3. Today's "Other" group for keys with no display entry at all, as `settingGroups` does now.

`autoNextRound` keeps its own switch on the Round tab, and `carMode` keeps its Car tab control; neither is in the layout, as today.

### How the panel gets the list

The server's events don't change. The client builds the list from the two symlinked files:

- The manager extension (`arcade.lua`) holds the global declaration; the game hands its own (`SHOW` and `LAYOUT`) to the manager when it attaches, the same moment it calls `arcade.prefs.declare` today.
- The panel asks for the list when it mounts: `arcade.ui({ action = "settingsList" })`, through the bridge call the panel already uses for `toggleApp`. The manager answers with a new UI event, `ArcadeSettingsList`, carrying the built groups. A game detach clears it, and a re-attach sends it again to a mounted panel.
- `settings.js` keeps its behaviour (drafts, saving, stepping, `shown`, "Back to …") and loses `GROUPS`, `KNOWN` and the hand-written rules; it evaluates the data conditions instead. `MODE_ITEM` stays in `settings.js` for the Car tab until 4b.

Because the list is requested by the app, no existing trace scenario sends it, so the client traces stay byte-identical. New client trace scenarios record the request and its answer.

### The player settings card

`arcade.prefs` declarations gain display data the same way: `label`, `desc`, `kind` (`"bool"` or `"choice"` with ordered `options`), and an optional `disabled = { when = <condition>, desc = "Turned off by the host" }` read against the HUD's settings (today's siren row). The manager's global preferences (`headlights`, `lightning`; `hudHidden` stays off the card as today) are declared by the manager, the game's (`siren`, `beam`, `sound`, `model`, `route`) by the game, with today's labels and descriptions.

The card asks for its rows when it opens (`arcade.ui({ action = "prefsList" })`, answered by `ArcadePrefsList`) and draws:

- **Car colour** first, unchanged (the colour picker stays the manager's own control).
- The global options, then a **Cops and Robbers** section heading with the game's options.

This is the one visible change in 4a: today the rows are in one list in a fixed order (headlights, beam, sound, model, lightning, siren, route), and the card gains a section heading with lightning moving above the helicopter rows. It is the per-game section the player settings decision on arcade-base#1 asks for.

### The leaderboard store

A new manager module, `server/CopsAndRobbers/arcade/leaderboard.lua`, made with `new{ path, store, clock, log, roster, send, rules }`, where `rules` is what the game supplies:

- `validShape(decoded)`, `load(decoded)` and `add(document, run)` — today's `cnr.leaderboard` functions, unchanged.
- `view(sub, viewerKey, document)` — today's `boardState`, unchanged, as a game hook.
- `filter(sub, msg)` and `more(sub)` — today's filter and paging rules from `game:updateBoard`, moved into game functions with the same results.

The manager owns:

- **Loading**, with every branch and log line of today's `game:loadLeaderboard` (read error locks; corrupt, empty or wrong-shape files are moved aside to `leaderboard.json.corrupt-<time>[-n]` with the saving backup archived; a failed move locks).
- **Saving**: `add` then write, or the "not saved" log while locked.
- **Subscriptions**: per player through `roster:perPlayer("boardSubs", "early")`, cleared on leave as today; `open`, `filter`, `more` and `close` from `cnr_board`; `cnr_boardState` sent to one viewer or pushed to all, with today's `pcall` and "board update failed" log.
- A read accessor for the document, which the game uses for the top-three results line after a run.

The game reaches it through a new `ctx.leaderboard` service (`add(run)`, `push()`, `document()`). `main.lua` loads it at start-up where it now calls `game:loadLeaderboard()`. An `arcade.*` module still never requires a `cnr.*` one: the game passes its rules in when the manager creates the service.

### Order of work

1. Leaderboard store (server only; server traces and existing leaderboard tests guard it).
2. The two declaration files and their symlinks, with `SHOW` and `LAYOUT` built from today's `settings.js`; `combine`'s new asserts.
3. The client list builder and `ArcadeSettingsList`; the panel draws from it.
4. Preference display data, `ArcadePrefsList` and the card.
5. `docs/ARCHITECTURE.md` updated for what this step makes true.

## Automated acceptance

- `make test`: server golden traces (`tests/traces/`) and client traces (`tests/client_traces/`) unchanged.
- **Same panel.** A test builds the settings list from the declarations and compares it with a fixture captured from today's `settings.js` `GROUPS` (labels, help, units, steps, ranges, flags, order). For each `when` and `vary`, a table of values checks the data condition gives the same answer as today's function.
- **Ranges agree.** For each numeric setting, stepping to the display `min` and `max` gives a value the server's validation accepts.
- **Declaration checks.** `combine` fails on a `SHOW` key that isn't declared, a choice whose `options` differ from `CHOICES`, and a layout key that isn't declared.
- **Leaderboard store.** Each load branch (missing, read error, empty, corrupt, wrong shape, move fails) gives today's log lines and lock state; save while locked logs and doesn't write; a subscriber who leaves is dropped; a throwing view logs "board update failed" and others still get theirs.
- **Card.** The prefs list holds today's labels and descriptions, the siren row's disabled rule, and the two sections.
- `make vuecheck` passes; `luajit -bl` on each changed client Lua file.

## In-game checks

Played on the local test server after the build, one client:

1. **Settings tab looks the same.** Open the panel's Settings tab; compare compact and "More" against 2.19.0 screenshots. Change weather to Random and Thunderstorm, toggle the helicopter and set traffic above zero: the same rows appear and disappear, the traffic row reads "for the runner" with runner-only on.
2. **Edits still save.** Change three settings, wait for the save, reopen the panel: values kept; "Back to …" restores the default.
3. **Card.** Open Your settings: colour, global options, then the Cops and Robbers section; toggling each option still takes effect (beam, helicopter sound, route). With sirens turned off by the host, the siren row is disabled with "Turned off by the host".
4. **Leaderboard.** Finish one round: the result line shows the top three, the leaderboard app updates while open, filters and "more rounds" work. With a hand-corrupted `leaderboard.json`, the server log shows it moved aside and a fresh board starts.

## Engine assumptions

- The panel's bridge call `arcade.ui(...)` reaches the client manager while the panel is mounted (it does today for `toggleApp`).
- A guihook event the app subscribes to before asking is delivered after the request (same pattern as `CnRStations`).

## Approaches

| How the settings' display data reaches the panel | Picked | Why not |
|---|---|---|
| **In the declarations, read by server and client through shared files** | Yes | — One place per setting, so display and validation can't drift; where a game's declaration naturally lives at 3.0.0; server events unchanged. |
| In the server declaration, sent in `cnr_panelState` | No | Same single source, but it changes `cnr_panelState`'s payload, so every golden trace with a panel push would change, which the split's rules forbid. |
| In the client game extension (like `prefs.declare`) | No | Splits each setting across a server file and a client file that can disagree. |
| A JavaScript data file per game, imported by the panel | No | Smallest change now, but at 3.0.0 a game can't ship code into the manager's apps. |

| Leaderboard | Picked | Why not |
|---|---|---|
| **Manager owns the file and subscriptions; the game passes in its shape, add and view rules** | Yes | — Matches the seam table; the file format stays. |
| Move to round records now | No | Needs a migration that 3.0.0's fresh start makes unnecessary. |

## Choices left to the builder

- Module and function names (`settingsGlobal`, `settingsGame`, `ctx.leaderboard`, the UI event names), as long as `arcade.*` never requires `cnr.*`.
- Whether `filter` and `more` are two game functions or one.
- How the fixture of today's `GROUPS` is captured (a one-time export committed as test data is fine).
