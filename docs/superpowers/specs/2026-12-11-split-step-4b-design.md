# Cops and Robbers split step 4b: app presentation

## Why

[Cops and Robbers #204](https://github.com/softbody-arcade/cops-and-robbers/issues/204) completes the four remaining screens named when step 4 was split. The [manager design](https://github.com/softbody-arcade/arcade-base/blob/309d7ac1de0b4de078c68390378d684b8d35cad3/docs/superpowers/specs/2026-11-27-arcade-manager-design.md#apps) assigns the apps to the manager and gives a game control over their content through data. [Step 4a](2026-12-03-split-step-4a-design.md), shipped in 2.20.0, established the split for settings and the leaderboard store. This step applies the same ownership to the displays.

## Goals

- Draw the HUD, announcements, How to play and leaderboard through four manager-owned Vue renderers. They accept typed game presentation data. Game rules, wording and rankings live in the Cops and Robbers code.
- Preserve the screens and their behavior against 2.20.0, including saved positions, manual and automatic opening, typography, units, timing, controls and permissions.
- Preserve the server and client event traces byte for byte. Verify the four converted apps in BeamNG with a screen-by-screen playtest before shipping this split step in a 2.x release.

## Non-goals

- The panel's Round, Car and Map tabs, including the Car tab's own mode control and `MODE_ITEM`. Step 4a identified that control as open work when deferring it to 4b. This design follows the four-app scope listed on #204. Common display values used by the four apps may be shared on the game side.
- Changes to catch rules, rankings, scoring or identity. [#179](https://github.com/softbody-arcade/cops-and-robbers/issues/179) tracks ranking and detail correctness separately.
- Changes to persistence, record schemas, app IDs, game switching, session numbering or the move of the manager code to Arcade Base. [#69](https://github.com/softbody-arcade/cops-and-robbers/issues/69) and [#56](https://github.com/softbody-arcade/cops-and-robbers/issues/56) track the later split work.

## Anti-goals

- **An extraction in name only.** A generic app that branches on Cops and Robbers roles, phases, filter names or settings still embeds the game. A game provider that supplies its own Vue components, markup, CSS or rendering callbacks would recreate game-owned apps.
- **Stale information.** A timer, warning, help section or leaderboard detail must disappear when the next valid update drops it. Closing, disconnecting, reloading or losing the selected detail must leave the app in its current clean state.
- **A new route around a restriction.** Rendering an action from data gives it the same eligibility, transport and server validation as the existing button. Hidden, disabled or obsolete controls must have the same behavior they have today.

## Approaches

1. **Project presentation data in Vue, after the current data arrives.** Keep the manager's existing app lifecycle, the 4a data and preference paths, and the raw Lua payloads. A Cops and Robbers presenter supplies structured data to reusable app renderers. This preserves current event timing and gives the renderer a small contract that a second game can fill. It is the proposed approach.
2. **Publish presentation data in new Lua events or extend the payloads.** This would make it easier for every client consumer to see the same rendering primitives. The client trace includes `guihooks.trigger` with its arguments, so a new hook or changed payload would require migrating the trace contract. Keep that transport work for later split steps.
3. **Describe screens with a general layout language.** A full widget grammar offers more layout freedom. It would also transfer placement, styles and interaction rules to the data, increasing the number of cases each game and the app have to support. The current screens fit a limited set of shared structures.

## The boundary in this step

The four current engine app entries keep their IDs, registrations and saved layouts. An entry pairs the appropriate manager renderer with a game provider at the composition boundary. The manager renderers and general-purpose formatters live under the client UI manager namespace. They have no dependency on the Cops and Robbers UI namespace. The compatibility wiring can still name the old app IDs, Lua bridges, CSS hooks and GUI events where the engine or existing probes use them. The renderer owns the CSS that implements the layout and fixed visual variants. Shared dependencies such as the card, fit behavior and palette follow that same boundary. The 4a settings card can remain a sibling at composition, or move with its shared dependencies if the builder can keep its behavior intact.

The game providers translate `CnRHud` and `CnRBoard` into plain snapshots, after the current data arrives. This extends 4a's pattern of game-supplied data and manager-owned rendering. Each 4a data path keeps its own contract: the settings declaration and `ArcadeSettingsList` still serve the panel, and `ArcadePrefsList` rows still go directly to the player settings card. The game provider supplies no replacement for those rows. A snapshot holds current parts, order, values, emphasis and available actions. A missing optional field removes its display, a missing list is empty, and a disconnected or hidden screen follows the app's current empty or hidden state. Derive each view from the whole current snapshot. Keep local interaction state where it belongs, such as a selected tab or detail, and revalidate it against incoming data. A stable ID identifies a tab or detail independently of its display label. Preserve direct inputs such as units, platform map localization, the current help marker and compatibility with the engine's object form for empty Lua arrays.

The manager interprets a finite set of text spans, numeric formats, layouts, icons, tones and action intents. Text values, including player names, are escaped as text. Shared numeric presentation covers the existing clock, duration, distance and speed forms, including the current rounding and unit choice. Game providers decide what a value means, which parts are present and where game wording goes. The component emits an intent and its value, such as a selected filter option. Wiring maps that intent to the existing invocation through `arcade.ui` or the current board bridge. The existing Lua paths keep enforcing action permissions.

The existing manager owns opening, closing, placement and app synchronization. Subscriptions, readiness requests, events, preference updates and retries follow the paths currently used by `hud.js`, `arcade/apps.lua` and the leaderboard entry. Neither the configuration payload nor the server store needs a new format for the view models.

## The four apps

| App | Manager renderer | Cops and Robbers provider |
| --- | --- | --- |
| HUD | Existing layout slots for status and actions, preparation, timed and measured readouts, apply-change detail, spectating, notices and warnings. Shared parts include attributed text, chips, clocks, distances, bars and buttons. Keep the player settings card supplied by 4a. | Project lobby and ready information, role and next-runner labels, release and chase clocks, runner sight and helicopter or reset information, the queued build, notices and warnings. Supply current labels, visibility, cap and accent for each game part. Route sit out, apply and other current intents through the established handlers. |
| Announcements | Center display with an optional label, value, title and subtitle; fixed countdown, accent, plain and working variants; results with summary, ordered rows and next-round countdown. Keep fit, result priority and animation timing. | Supply countdown, role briefing, flash and applying text, and result title, summary, ranks and emphasis. Supply the existing distinction for a named player and an AI runner, and the current behavior when no result rows or next round are present. |
| How to play | Ordered tabs of headings, paragraphs, lists and the current callout forms. Substitute typed value placeholders from the supplied data using shared formatting. Own tab behavior, close control and text styling. | Supply the Basics, Runner, Cop, Resets and Rules copy, tokens and visible sections. Feed the effective settings in the lobby and the same round or viewer-specific practice rules carried today during a round. A setting that turns off sight, a time limit, traffic or the helicopter keeps its present effect on the relevant copy. |
| Leaderboard | Tabs, declared controls, rows and columns, empty cases, row emphasis, expand/collapse, detail sections and timeline, and a paging control. Keep the same filters visible for the same views, including hiding them in selected player and round details. | Provide Runners, Cops, Players and Rounds, both details and the existing view titles, labels and content. Derive rows and detail summaries from the current per-viewer `cnr_boardState`. Keep rank computation server-side. Declare map, car mode and traffic options, current selections and whether another page exists. Translate intents into the current `open`, `filter`, `more` and `close` messages. |

When the HUD shows a queued evolving change, the player should see today's parts and Apply action. Once the queue clears, the card and action disappear together. A cop's role briefing retains its current accent and runner subtitle. A viewer who changes units on the help screen sees the same distances and speed rules in the chosen units. On the board, expanding a round reveals the current summary and ordered timeline, hiding the filters until the detail closes. A filter response that removes the selected round also clears its detail. A later update without a runner subtitle, old rule block or detail row must remove the corresponding DOM.

The board service already controls opening, per-viewer filtering and page size. Preserve the client mount retry and unmount cleanup, view-order and paging semantics, the server's 30-round page increment and cap, and the current derivation of player details from available rows. Preserve the link between the existing map lookup and the engine's translated display names. Game-only content such as catch gaps, runner names and round events belongs in the provider.

## Decisions and builder choices

- **Already decided.** The manager owns the apps, #74 precedes #204, and 2.x retains app IDs and event names. The split preserves screens and gameplay.
- **Proposed in this design.** Use a Vue presentation boundary so the current settings and event paths keep their contract. Read #204's four-app list as the implementation scope. Defer the Car mode control with the rest of the panel work.
- **Left to the builder.** Final field names, component boundaries and the smallest complete mapping of parts, tones, icons and timings. Keep style values from the current app. Use a small fixture for a different game's content to check the contract without shipping another game. The eventual release number is a separate release decision.

## Verification

### Automated acceptance

- Run `make test` with both trace suites unchanged. Compare the recorded server events and client side effects, including GUI event payloads, to the 2.20.0 baseline. Run `make vuecheck`, the affected app tests and all required CI checks.
- Exercise the boundary with Cops and Robbers and a small unrelated fixture in the same renderers. Assert text and row order, through removal of an optional field, empty list, hide and reopen, invalidated detail selection and escaped player text. Check that classes or variants can render the current scale and emphasis without inspecting game roles or phase names. Check that renderers import no Cops and Robbers modules.
- Verify controls through the normal entry paths. Check the existing actions and arguments, current enablement, preference/panel routing, the existing settings-open grace window covered by `hud-settings.test.mjs`, board open retry and close cleanup, and a filter/page sequence on persisted records. Where possible, assert the rendered DOM or the emitted intent and payload. The Lua traces prove transport compatibility and do not exercise Vue rendering.

### BeamNG playtest

Compare the staged, reviewed commit with v2.20.0 in the isolated playtest profiles. Reuse the relevant checks in `cnr_74_settings`, `cnr_74_settings_paging`, `cnr_howtoplay`, `cnr_177_displays` and other existing suites. Add assertions for each changed screen where the probe can observe it. Use a history fixture with more than 30 rounds. Record one player-visible pass per screen.

| Screen | In-game checks |
| --- | --- |
| HUD | Lobby buttons and settings, preparation, both chase roles, an evolving change being offered and cleared, spectating, and a notice/warning disappearing on schedule. Compare placement, contrast, fitting and legibility. |
| Announcements | Countdown, both role briefings, short flash/applying states, a result with ranking and a next-round countdown that disappears when the existing cancellation or transition path clears it. Check fit with long names, animation and which display wins during transitions. |
| How to play | All tabs and app open/close, live lobby values, the intended active-round or practice rules, both unit systems, and conditional rule sections. Compare wrapping and whether numbers and emphasis are easy to scan. |
| Leaderboard | Four list views plus player and round details, map/mode/traffic filters, page increment and end, filter invalidation, empty state, hide while driving, reopen and disconnect. Compare emphasis and column and detail layout. |

Use the same saved layout profile for before/after comparison. Also verify initial placement, UI reload and disconnect/rejoin to exercise BeamNG's real mount/unmount and the missing-key update observed in Arcade Base's engine probe. Verify runner and cop simultaneously with two clients, then verify the observer screen in a separate phase. Record gameplay checks and the visual differences, if any, on the staged SHA.
