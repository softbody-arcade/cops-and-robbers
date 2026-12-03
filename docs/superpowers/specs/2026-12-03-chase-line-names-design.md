# Chase line: the runner's name and named places

Tickets: [#150](https://github.com/softbody-arcade/cops-and-robbers/issues/150) (the runner's name in the HUD) and [#134](https://github.com/softbody-arcade/cops-and-robbers/issues/134) (the runner's position by place name). Both change the same chase line, so this spec covers both.

- **The maintainer's decisions** are recorded as comments on both tickets. The latest are dated 2026-12-03. They are restated under "Decisions".
- **Code references** are to `main` at 2.19.0 (`745cffa9`). `main.lua` means `client/lua/ge/extensions/copsAndRobbers.lua`, and bare module names are under `client/lua/ge/extensions/copsAndRobbers/`.
- **Release:** both tickets ship together as 2.19.1, by the hotfix route from `main`, and 2.19.1 then goes to the live server.

## Why

A cop in a chase knows the runner only as "Runner". With several players taking turns, the cop has to remember who drew the role this round. Spectators can see whose car they are watching, but not who the runner is. Showing the name makes the chase personal, and it's free information: the round setup already announces it.

When the runner is out of sight, a cop reads "Runner seen 340 m NE · 3 s ago". The distance and compass direction come from the cop's own position, so they change as the cop drives, and the cop has to work out where that point is on the map. Players who know the map think in places: "he was at the Apex Fuel in East Belasco". The maps already name their neighbourhoods, landmarks and roads as zones. Using those names turns the sighting into something the whole team can say aloud and recognise.

## Goals

- **The runner's name** stays on the HUD for the whole chase, for cops and spectators, as "Runner: Bob".
- **A cop reads a last sighting as a place,** for example "Runner seen near Apex Fuel, East Belasco · 3 s ago", on every map that has named zones.
- **LIVE reports use the same naming:** "LIVE · Runner near Chinatown, North Belasco".
- **Each player chooses** between place names (the default) and distance and direction, in the HUD settings.
- **Nothing gets worse where no name applies.** Outside every zone, on a map without zones, or when the lookup fails, the line reads exactly as it does today.

## Non-goals

- **Custom landmarks** such as a specific ramp or tunnel entrance, with direction and approach matching. Those belong to the helicopter voice work ([spec](2026-11-20-helicopter-voice-design.md), #24) and were deferred on #134.
- **Spoken or radio callouts.** This is HUD text only.
- **Names on the runner's own HUD.** The runner's line ("Nearest cop 120 m", SPOTTED/HIDDEN) is unchanged.
- **Server changes.** The server already sends everything needed (see "What exists today").
- **Map markers or minimap labels** for the sighting.
- **New zone data.** We use only what each map ships.

## Anti-goals

- **A wrong or misleading place.** Showing a zone the runner isn't in is worse than showing a distance. If the lookup is unsure (no zone, an error), the HUD falls back to distance.
- **A watched car mistaken for the runner.** On a spectator's HUD, the runner's name must never be confused with the label of the car being watched.
- **A line that overflows the HUD.** The runner's name and a place name together must not push the chase line into a wrap that hides the timer or tag.
- **A stale name from the previous round.** The runner label must never show last round's runner.
- **A slower frame.** Zone lookups run once per sighting message, never every frame.

## Decisions

These come from the maintainer, recorded on the tickets.

1. **Who sees the runner's name:** cops and spectators, throughout the chase. Cops see "Runner: Bob" next to the chase timer. Spectators see it as a separate label from "SPECTATING · Alice", so switching cameras keeps the runner's identity clear (#150, earlier decision).
2. **Places come from the map's own zones**, on every map that ships named zones, not only West Coast USA (#134, 2026-12-03).
3. **Nested zones show both names:** the specific place and its district, for example "near Apex Fuel, East Belasco" (#134, 2026-12-03). The spec ranks the zones by the map's own zone priority, not by size, so overlapping districts and crossing roads don't produce false pairs (see "Naming a place").
4. **A personal setting** chooses between place names (default) and distance and direction (#134, 2026-12-03).
5. **LIVE reports follow the same setting.** IN SIGHT is unchanged (#134, 2026-12-03).
6. **The lookup uses the game's own zone module** (`gameplay_city`), not our own file reader and not the server (chosen 2026-12-03, see "Approaches").
7. **Release 2.19.1 by the hotfix route, then to the live server** (#150, 2026-12-03).

## What exists today

### The chase line

`HudChase.vue` renders one line for cops and runners: role chip, timer (`status.time` / `status.limit`), tag (`status.tag`), helicopter item, and the info item (`status.info` with `before`, `dist`, `after`, `age`).

For cops, `main.lua` `onLastSeen` handles the server's `cnr_lastSeen` message:

| Server message | Meaning | Today's HUD |
|---|---|---|
| `{ pos, live = true, route = true }` | A cop or the helicopter sees the runner, sent every `sightLiveIntervalSeconds`. A nearby cop also gets this when it isn't itself one of the observers. | Tag "LIVE". Info "Runner 1.2 km NE" from `game.directionTo(target, "Runner")`, computed once when the message arrives and kept in `infoParts` until the next one. Route drawn unless the route setting is "Never" |
| `{ pos, live = true, route = false }` | This cop is one of the observers, has velocity data and is within `max(50 m, 5 s × speed)` (`round.lua:664`) | Tag "IN SIGHT", no info, route cleared. With the route setting "Always": tag "IN SIGHT" plus info and route |
| `{ pos }` | Nobody sees the runner any more | No tag. `lastSighting = { pos, at = clock }`. Each HUD push (normally every 0.1 s, `hudfeed.lua:237`) recomputes `game.directionTo(sighting.pos, "Runner seen")`, giving "Runner seen 340 m NE · 3 s ago" |

`game.directionTo` returns `nil` when the cop has no vehicle position, which leaves the info item empty.

### The runner's identity

- `cnr_roundSetup` (players in the round) and `cnr_spectate` (spectators) both carry `runnerId` and `runnerName` (`server/CopsAndRobbers/cnr/game.lua:302`, `:333`). `Round:runnerName()` falls back to `tostring(runnerId)` when the player list has no name.
- `main.lua` keeps `runnerId` and clears it in `endRound`. It doesn't keep the name. `playerName(id)` (`main.lua:243`) resolves a player id to a name. The prep screen already uses `d.runnerName or playerName(d.runnerId)`.
- In Practice the server names the AI runner "AI runner" (`round.lua:239`, `:245`), so `runnerName` is that string.

### Spectators

`HudSpectate.vue` shows "SPECTATING · <watched name>", the timer, the helicopter and the forecast. Its payload is `hud.lua` `spectateBlock`, fed by `spectate = { name = spectate.watchedName() }` from `main.lua`'s frame.

### Settings

Player settings are declared in `main.lua` `onExtensionLoaded` through `arcade.prefs.declare`. The route setting is `route = { default = "sight", choices = { always = true, sight = true, never = true } }`. `HudSettings.vue` shows it as a row of three buttons that emit `setting`, `route`, `<value>`. The current values reach `main.lua` as `prefs` and the HUD as `settings`.

### Map zones in the game

- Every level's `city.sites.json` holds its named zones. Installed counts: West Coast USA 135 polygons and 81 names, Italy 19, East Coast USA 5, Utah 3, Johnson Valley 1. Industrial, Jungle Rock Island and the small test levels have none. Other site files hold only drift-spot bounds and delivery areas, which are not place names.
- Zone names in the stock maps are translation keys such as `levels.west_coast_usa.zones.apex_fuel`. The game's `locales/translations/<lang>/main.translation.json` gives the display text ("Apex Fuel"). The engine also accepts a literal name, so a custom map may use plain text such as "Old Mill".
- The game translates with `_tr` (set up in `core/locales.lua:351`). `translateLanguage` still works but is marked deprecated (`lua/ge/main.lua:1065`).
- `gameplay_city` is one of the extensions the game loads at startup (`lua/ge/main.lua:373`). On `onClientStartMission` it loads the current level's `city.sites.json` into module state. `gameplay_city.getSites()` returns that object. `gameplay_city.loadSites()` returns nothing, so a caller reads `getSites()` again afterwards. `sites:getZonesForPosition(pos)` returns every zone containing the point. Each zone has `name`, `vertices` (a list of `{ pos = vec3, ... }`) and `customFields`.
- **The lookup is height-aware.** `zone:containsPoint2D` checks the zone's bounding box and its active top and bottom planes before the outline (`gameplay/sites/zone.lua:252`). West Coast uses those planes, so the same x and y at a different height can give a different answer, for example on an overpass.
- **Each zone has a priority** (`customFields` value `priority`, missing means 0). The game's own location label picks the highest-priority zone at a point (`gameplay_city.getHighestPrioZone`, used by the minimap in `ui/apps/minimap/additionalInfo.lua:51`). On West Coast USA, districts are negative: East Spearleaf Island -201, Downtown, North and West Belasco and Belasco Motorsports Park -200, East Belasco -199, South Belasco -198, Oceancrest -180, Mount Wallis -100, Sunray Logistics Park -95, Ursa Grande -80, Sunset Beach -70, Belasco Boulevard -50. Most landmarks, businesses and roads are 0 or above, though Belasco Boulevard (-50) shows the sign is the map author's choice, not a strict category. Italy has a zone named "Italy" covering the map (-100), plus Island Center (-10) and Somewhere Near Castelletto (-99). The other maps' zones are all 0.
- **Zones overlap, and don't always nest.** One Apex Fuel polygon lies inside Oceancrest and East Belasco, the other inside Sunray Logistics Park. Chinatown lies inside North Belasco. Pit Lane lies inside the BMRA Paddock and Belasco Motorsports Park. But neighbouring districts overlap at their borders (North and East Belasco, South and West Belasco, Downtown and East Belasco). Roads cross: at (930.1, 880.3, 127.0) a point lies in both US Route 110 North and Mojave Road. US Route 110 North and South are each split into 16 strips, and Apex Fuel is two separate polygons.

## Approaches

| Approach | Gains | Costs |
|---|---|---|
| **1. The game's own zone lookup (chosen).** Each cop's client asks `gameplay_city` which zones contain the sighting, translates the names, and a small pure helper picks the place and its district by the map's own zone priorities. | Little code. Same data and translations the game uses, so names follow the player's game language. | Depends on `gameplay_city` and `sites:getZonesForPosition`, which BeamNG could change. The lookup itself is stubbed in tests; the naming helper is tested with recorded zones. |
| 2. Read `city.sites.json` ourselves and test containment in our own code. | No dependency on the module. Fully testable offline. | Duplicates what the game does. Breaks just the same if the file format changes, but then we fix it, not BeamNG. |
| 3. Name places on the server. | One answer for everyone. | The server can't read map files: it would need a shipped copy of every map's zones, and every player would read English. Ruled out. |

## Design

### What the player sees

**A cop's chase line, with place names on (the default):**

| Situation | Chase line |
|---|---|
| Chase started, no report yet | `[COP] 01:12 · Runner: Bob` |
| LIVE, runner inside a nested zone | `[COP] 01:12 · Runner: Bob · LIVE · Runner near Chinatown, North Belasco` |
| LIVE, runner inside one zone only | `[COP] 01:12 · Runner: Bob · LIVE · Runner near Sunset Beach` |
| LIVE, runner in no zone | `[COP] 01:12 · Runner: Bob · LIVE · Runner 1.2 km NE` (as today) |
| IN SIGHT | `[COP] 01:12 · Runner: Bob · IN SIGHT` (as today) |
| IN SIGHT, route setting "Always" | `[COP] 01:12 · Runner: Bob · IN SIGHT · Runner 120 m NE` (as today; IN SIGHT keeps distance) |
| Last seen, nested zone | `[COP] 01:12 · Runner: Bob · Runner seen near Apex Fuel, East Belasco · 3 s ago` |
| Last seen, no zone | `[COP] 01:12 · Runner: Bob · Runner seen 340 m NE · 3 s ago` (as today) |
| Runner's name unknown | No "Runner: …" item; everything else as above |

**With the setting on "Distance",** every row reads exactly as today, apart from the "Runner: Bob" item.

**Long place names:** both names are always sent to the HUD. The info item has a maximum width and ends in an ellipsis when it would overflow ("Runner seen near Pit Lane, Belasco Motorspo… · 3 s ago"). The age stays visible, outside the truncated part. When the row is full (a time limit, the runner's name and the helicopter item together), the info item moves to its own row under the timer and tags, as in 2.19.0, and shortens only when it is longer than a whole row. The timer and tags never move off the first row. The playtest suite checks the visible share of the place at normal width and in a narrowed HUD. (Changed after the final review, 2026-12-03: a one-row line left no room for the info.)

**A spectator's HUD:**

```
SPECTATING · Alice   Runner: Bob   01:12 / 10:00   (helicopter)   (forecast)
```

When the watched car is the runner's, it reads `SPECTATING · Bob   Runner: Bob`. That repetition is intended: it tells the spectator they are watching the runner.

**The runner's HUD** is unchanged.

### The runner's name

- **Source:** `d.runnerName` from `cnr_roundSetup` and `cnr_spectate`, falling back to `playerName(d.runnerId)`. If neither gives a real name, the item is hidden. A name equal to `tostring(runnerId)` (the server's own fallback) counts as unknown.
- **Lifetime:** set when the round setup or spectate message arrives. Cleared in `endRound` and at the start of each new round setup, next to `runnerId`. So a new round never shows the previous runner.
- **Placement:** a separate item on the chase line, after the timer and before the tag, with a person icon. On the spectator HUD, a separate item after "SPECTATING · …".
- **Rendering:** normal Vue text interpolation, so player names can't inject markup.
- **Long names:** the item truncates with an ellipsis after 20 characters. The HUD can't be hovered (`pointer-events: none`), so there is no tooltip.
- **Practice:** the AI runner reads "Runner: AI runner", the server's own name for it.
- **Who:** cops and spectators. Not the runner.

### Naming a place

A new pure module, `places.lua`, with two layers:

- **`places.pick(zones, levelId)`** takes a list of `{ key = <raw zone name>, name = <display text>, priority = <number>, area = <m²> }`, one entry per zone polygon containing the point, and the current level id (`"italy"`), and returns `{ place = <text>, district = <text or nil> }`, or `nil`:
  - No usable zones: `nil`.
  - **The place** is the zone with the highest priority, the same rule as the game's minimap label. A tie goes to the smaller area, and a further tie to the name in alphabetical order, so the answer is deterministic. Mojave Road and the US Route 110 North strip both have priority 0, so the crossing at (930.1, 880.3, 127.0) shows the smaller of the two.
  - **The district** is added only when the place's priority is 0 or more, which marks a landmark, business or road rather than an area. It is the zone with the lowest priority among those below 0, with ties going to the larger area. A map-wide zone is never a district: one whose raw key is `levels.<levelId>.zones.<levelId>`, compared without case (Italy's `levels.italy.zones.italy`). It is matched on the raw key, not the translated name, because translated map titles and zone names differ (in Simplified Chinese the map is 模拟意大利 and the zone 意大利). A district with the same name as the place is dropped.
  - Examples: Apex Fuel → place "Apex Fuel", district "East Belasco" (lower than Oceancrest). Oceancrest alone → place "Oceancrest", no district, because Oceancrest is itself an area. The North and East Belasco border → place "East Belasco" (-199 beats -200), no district. Mojave Road crossing US Route 110 North → one road name, no district unless a negative zone also contains the point.
  - The ranking uses the actual polygons. Duplicate names (the US Route 110 strips, the two Apex Fuel polygons) only matter at display time.
  - There is no character limit in Lua. The HUD truncates (see "What the player sees").
- **`places.at(pos)`** is the engine adapter.
  - **Sites:** reads `gameplay_city.getSites()`. If that is `nil`, it calls `gameplay_city.loadSites()` at most once per level, then `getSites()` again.
  - **Zones:** calls `sites:getZonesForPosition(pos)` with the full x, y, z position, so heights count.
  - **Names:** for each zone, translates `zone.name` with `_tr` (or `translateLanguage` if `_tr` is missing). If the raw name looks like a translation key (starts with `levels.` and contains `.zones.`) and the translation returns the key unchanged, the zone has no display name and is skipped. A literal name, such as a custom map's "Old Mill", is used as it is.
  - **Priority:** `zone.customFields:get("priority")`, or 0.
  - **Area:** the 2D shoelace area of `zone.vertices`, cached per zone object for the current sites object.
  - **Level id:** `getCurrentLevelIdentifier()`, passed to `pick` with each zone's raw `key`.
  - **Errors:** every engine call is guarded with `pcall`. Any failure, or a missing module or function, returns `nil`, which means "use distance".

### When the lookup runs

- **Once per message, never per frame.** `onLastSeen` calls `places.at(target)` for LIVE and last-seen messages, and stores the result:
  - for a last sighting, in `lastSighting.place`. The position is fixed, so the place never changes.
  - for LIVE, in a new `livePlace`, next to the `infoParts` that `onLastSeen` already computes from the message. Both are replaced together by the next message.
  - for IN SIGHT, the lookup doesn't run, and `livePlace` is cleared.
- **Choosing what to show happens at each HUD push,** so changing the setting applies at once, even before the next report.
  - LIVE (tag "LIVE"): if the setting is "Place name" and `livePlace` is set, the info is `{ before = "Runner", place = livePlace }` with no distance. Otherwise the stored `infoParts`, exactly as today. Nothing is recomputed between reports.
  - Last seen: if the setting is "Place name" and `lastSighting.place` is set, the info is `{ before = "Runner seen", place = lastSighting.place }`, with the age kept. Otherwise today's per-push distance and direction.
  - The HUD renders `place` as "near <place>" or "near <place>, <district>".
  - A place name doesn't depend on the cop's vehicle position. So "Runner seen near Chinatown" still shows when the cop has no vehicle, where today the item disappears. That is a small improvement, not a goal.
- **IN SIGHT** is unchanged in every setting.
- **Cleanup:** `livePlace` and `lastSighting` are cleared wherever `lastSighting` is cleared today: `endRound`, round setup and the reset at `main.lua:133`.

### The setting

- Declared next to `route`: `sighting = { default = "place", choices = { place = true, distance = true } }`.
- `HudSettings.vue` adds a row under "Route to the runner": the name "Runner's position", the description "As a cop", and two buttons, "Place name" and "Distance", built like the route row.
- Stored with the other player settings, so it persists across sessions. Older settings files without the key get the default.
- `hud.lua` copies it into the HUD payload's `settings` as `sighting`, next to `route` (`hud.lua:273`), so the selected button stays lit after reopening Settings. This adds a field to every recorded HUD payload that carries `settings` (not result payloads, which have none) and to every preference write in the client traces.

## Testing

### Automated (`make test`, `make vuecheck`)

- **`places.pick`** with a fixture recorded from the installed West Coast USA `city.sites.json` and Italy's. It records, for each test point (full x, y, z), the zones `getZonesForPosition` returns: name, priority and area. Cases:
  - Apex Fuel point → place "Apex Fuel", district "East Belasco".
  - Chinatown point → "Chinatown", "North Belasco".
  - Pit Lane where it overlaps the BMRA Paddock, at (596, -208, 146) → place "Pit Lane" (smaller at equal priority), district "Belasco Motorsports Park".
  - Oceancrest point outside Apex Fuel → "Oceancrest", no district.
  - North/East Belasco border point → "East Belasco", no district.
  - The crossing at (930.1, 880.3, 127.0) → one road name, no road as a district.
  - A US Route 110 strip inside a district → the road once, plus the district.
  - An Italy point → its town, never the map-wide Italy zone as the district, also when the zone names are in another language.
  - Empty list → `nil`.
- **`places.at`** with a stubbed `gameplay_city`:
  - sites missing, then loaded by `loadSites` (the stub returns nothing from `loadSites`, like the engine);
  - sites missing and not loadable;
  - `getZonesForPosition` throwing;
  - `_tr` missing with `translateLanguage` present, and both missing;
  - an unresolved `levels.….zones.…` key is skipped, while a literal name is kept;
  - the same x and y at two heights gives each height's own zones (the stub honours z);
  - two polygons with the same name and different areas, looked up in either order, give the same result.
  Each failure returns `nil` and doesn't raise.
- **Chase-line payload** (`test_hud.lua` and the client tests): every row of the cop table above, in both settings, under every route setting; direct sight under every route setting; no vehicle position; missing runner name; a runner name equal to the id; two consecutive rounds with different runners; a spectator joining mid-chase; the setting switched between two LIVE reports (the line changes at once, and the distance shown is the stored one); a LIVE report followed by IN SIGHT (the place disappears).
- **Runner and spectator HUDs:** the runner's line is unchanged. The spectator payload carries both the watched name and the runner name.
- **Settings:** the new key is declared with its default, and an old settings file loads with the default.
- **Client traces:** recorded client traces change only where the new items and the new `sighting` setting appear, including every HUD payload's `settings` and the preference-write traces. The plan names each trace update.
- **`make vuecheck`** for the HUD changes. `luajit -bl` for every changed Lua file.

### Engine assumptions and in-game checks: the `cnr_chase_names` playtest suite

The repo's launcher-driven playtest tooling (`make playtest SUITE=cnr_chase_names SHA=<head>`) runs every in-game check with no one playing. It stages the test server, starts the maintainer's game and two guest clients, runs the suite, and writes a report with screenshots. The suite reads the rendered HUD, as `cnr_177_displays` does. It checks:

1. **The zone module:** in a BeamMP session on West Coast USA, `gameplay_city.getSites()` has the level's sites. If it doesn't, `places.at` loads them itself.
2. **The zones:** at the fixture's points, the lookup returns the zones and English names the tests expect, and a lookup costs under a millisecond.
3. **A cop's chase line:** the cop sees `Runner: <name>`, a LIVE place, and a last-seen place with its age. Switching to Distance changes the line at once.
4. **Width:** at normal width, with a time limit, at least 80% of the place name shows. In a narrowed HUD, the timer stays on the first row, the info takes its own row and ends in an ellipsis, part of the place still shows, and the age stays visible. The share is measured on the place name itself, not on "Runner seen near".
5. **Spectating:** the runner label stays put while the spectator cycles cameras.
6. **Other maps:** on Italy a town is named. On Industrial lookups return nothing without errors.

The maintainer only hears about a check the suite can't settle.

## Constraints and known facts

- **Release overlap:** [PR #206](https://github.com/softbody-arcade/cops-and-robbers/pull/206) (#74, split step 4a) changes the HUD settings and `hud.js`, and adds a `settingsDisplay` hook in `attachGame`. 2.19.1 is built on `main` without it. When **Sync main into develop** runs, the new setting and the HUD changes need a merge with #206's settings work. That merge is part of the sync PR, not this one.
- **BeamNG upgrades:** `docs/DEPENDENCIES.md` gets the zone API (`gameplay_city.getSites`, `loadSites`, `sites:getZonesForPosition`, `zone.name`, `zone.vertices`, `zone.customFields` priority, `_tr`) and a check to run after an update.
- **Privacy:** no server details. Player names appear only at runtime.

## Left to the builder

- Icon choices for the runner item (from the existing icon set, checked by `make vuecheck`).
- Exact CSS for the truncation and the item spacing.
- The fixture format, as long as it records the source file and the BeamNG version.
