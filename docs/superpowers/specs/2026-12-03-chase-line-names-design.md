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
3. **Nested zones show both names:** the smallest zone and its district, for example "near Apex Fuel, East Belasco" (#134, 2026-12-03).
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
| `{ pos, live = true, route = true }` | A cop or the helicopter sees the runner, and this cop is not close. Sent every `sightLiveIntervalSeconds`. | Tag "LIVE", info "Runner 1.2 km NE" (`game.directionTo(target, "Runner")`), route drawn |
| `{ pos, live = true, route = false }` | This cop sees the runner within `max(50 m, 5 s × speed)` | Tag "IN SIGHT", no info, route cleared. With the route setting "Always": tag "IN SIGHT" plus info and route |
| `{ pos }` | Nobody sees the runner any more | No tag. `lastSighting = { pos, at = clock }`. Each frame `hudfeed.update` recomputes `game.directionTo(sighting.pos, "Runner seen")`, giving "Runner seen 340 m NE · 3 s ago" |

`game.directionTo` returns `nil` when the cop has no vehicle position, which leaves the info item empty.

### The runner's identity

- `cnr_roundSetup` (players in the round) and `cnr_spectate` (spectators) both carry `runnerId` and `runnerName` (`server/CopsAndRobbers/cnr/game.lua:302`, `:333`). `Round:runnerName()` falls back to `tostring(runnerId)` when the player list has no name.
- `main.lua` keeps `runnerId` and clears it in `endRound`. It doesn't keep the name. `playerName(id)` (`main.lua:243`) resolves a player id to a name. The prep screen already uses `d.runnerName or playerName(d.runnerId)`.
- AI runners in Practice have names through `ai.nameOf`.

### Spectators

`HudSpectate.vue` shows "SPECTATING · <watched name>", the timer, the helicopter and the forecast. Its payload is `hud.lua` `spectateBlock`, fed by `spectate = { name = spectate.watchedName() }` from `main.lua`'s frame.

### Settings

Player settings are declared in `main.lua` `onExtensionLoaded` through `arcade.prefs.declare`. The route setting is `route = { default = "sight", choices = { always = true, sight = true, never = true } }`. `HudSettings.vue` shows it as a row of three buttons that emit `setting`, `route`, `<value>`. The current values reach `main.lua` as `prefs` and the HUD as `settings`.

### Map zones in the game

- Every level's `city.sites.json` holds its named zones. Installed counts: West Coast USA 135 polygons and 81 names, Italy 19, East Coast USA 5, Utah 3, Johnson Valley 1. Industrial, Jungle Rock Island and the small test levels have none. Other site files hold only drift-spot bounds and delivery areas, which are not place names.
- Zone names are translation keys such as `levels.west_coast_usa.zones.apex_fuel`. The game's `locales/translations/<lang>/main.translation.json` gives the display text ("Apex Fuel").
- `gameplay_city` is one of the extensions the game loads at startup (`lua/ge/main.lua:373`). It loads the current level's `city.sites.json` on `onClientStartMission` and exposes `gameplay_city.getSites()`. `sites:getZonesForPosition(pos)` returns every zone whose 2D outline contains the point. Each zone has `name` and `vertices`, a list of `{ pos = vec3, ... }`. `freeroam/specialTriggers.lua` uses the same data.
- Zones nest. Apex Fuel lies inside Oceancrest, which lies inside East Belasco. Chinatown lies inside North Belasco. Pit Lane lies inside the BMRA Paddock, which lies inside Belasco Motorsports Park. US Route 110 North and South are each split into 16 strips across the map.

## Approaches

| Approach | Gains | Costs |
|---|---|---|
| **1. The game's own zone lookup (chosen).** Each cop's client asks `gameplay_city` which zones contain the sighting, translates the names, and a small pure helper picks the smallest zone and the largest one around it. | Little code. Same data and translations the game uses, so names follow the player's game language. | Depends on `gameplay_city` and `sites:getZonesForPosition`, which BeamNG could change. The lookup itself is stubbed in tests; the naming helper is tested with recorded zones. |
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

**A spectator's HUD:**

```
SPECTATING · Alice   Runner: Bob   01:12 / 10:00   (helicopter)   (forecast)
```

When the watched car is the runner's, it reads `SPECTATING · Bob   Runner: Bob`. That repetition is intended: it tells the spectator they are watching the runner.

**The runner's HUD** is unchanged.

### The runner's name

- **Source:** `d.runnerName` from `cnr_roundSetup` and `cnr_spectate`, falling back to `playerName(d.runnerId)`. For an AI runner, the AI name. If none of these gives a real name, the item is hidden. A name equal to `tostring(runnerId)` (the server's own fallback) counts as unknown.
- **Lifetime:** set when the round setup or spectate message arrives. Cleared in `endRound` and at the start of each new round setup, next to `runnerId`. So a new round never shows the previous runner.
- **Placement:** a separate item on the chase line, after the timer and before the tag, with a person icon. On the spectator HUD, a separate item after "SPECTATING · …".
- **Rendering:** normal Vue text interpolation, so player names can't inject markup.
- **Long names:** the item truncates with an ellipsis after 20 characters. The full name stays in a `title` attribute.
- **Who:** cops and spectators. Not the runner.

### Naming a place

A new pure module, `places.lua`, with two layers:

- **`places.pick(zones)`** takes a list of `{ name = <display text>, area = <m²> }` and returns the place text, or `nil`:
  - No zones: `nil`.
  - Drop zones with an empty name or a name equal to its untranslated key.
  - Several zones share a name, as with the US Route 110 strips: keep one of them.
  - One distinct name: that name ("Sunset Beach").
  - Two or more: the smallest by area, then the largest, joined by `", "` ("Apex Fuel, East Belasco"). Middle zones (Oceancrest) are left out.
  - If the joined text is longer than 32 characters, return the larger zone's name alone.
- **`places.at(pos)`** is the engine adapter. It reads `gameplay_city.getSites()`. If that is `nil`, it calls `gameplay_city.loadSites()` once per level. It calls `sites:getZonesForPosition(pos)`, translates each `zone.name` with `translateLanguage(name, name, true)`, computes each zone's 2D area from `zone.vertices` (shoelace formula), and returns `places.pick(...)`. Every engine call is guarded with `pcall`. Any failure, a missing module or a missing function returns `nil`, which means "use distance". The area of a zone is cached by zone name for the level.

### When the lookup runs

- **Once per message, never per frame.** `onLastSeen` calls `places.at(target)` for LIVE and last-seen messages, and stores the result: in `lastSighting.place` for a last sighting, and in a new `livePlace` for LIVE. A last sighting's position is fixed, so its place never changes. A LIVE place updates with each LIVE message.
- **Choosing what to show happens when the line is built,** so changing the setting applies at once, mid-chase.
  - LIVE: if the setting is "Place name" and `livePlace` is set, the info is `{ before = "Runner", after = "near " .. livePlace }` with no distance. Otherwise today's `game.directionTo(target, "Runner")`.
  - Last seen: if the setting is "Place name" and `lastSighting.place` is set, the info is `{ before = "Runner seen", after = "near " .. place }`, with the age kept. Otherwise today's per-frame distance and direction.
  - A place name doesn't depend on the cop's vehicle position. So "Runner seen near Chinatown" still shows when the cop has no vehicle, where today the item disappears. That is a small improvement, not a goal.
- **IN SIGHT** is unchanged in every setting.
- **Cleanup:** `livePlace` and `lastSighting` are cleared wherever `lastSighting` is cleared today: `endRound`, round setup and the reset at `main.lua:133`.

### The setting

- Declared next to `route`: `sighting = { default = "place", choices = { place = true, distance = true } }`.
- `HudSettings.vue` adds a row under "Route to the runner": the name "Runner's position", the description "As a cop", and two buttons, "Place name" and "Distance", built like the route row.
- Stored with the other player settings, so it persists across sessions. Older settings files without the key get the default.

## Testing

### Automated (`make test`, `make vuecheck`)

- **`places.pick`** with a fixture recorded from the installed West Coast USA `city.sites.json`: names and areas for the zones around a handful of points. Cases:
  - Apex Fuel point → "Apex Fuel, East Belasco".
  - Pit Lane point → "Pit Lane, Belasco Motorsports Park".
  - A point in a single zone → that name.
  - A point on a US Route 110 strip inside a district → the strip name once, plus the district.
  - Empty list → `nil`.
  - Untranslated key only → `nil`.
  - Over 32 characters → the larger zone alone.
- **`places.at`** with a stubbed `gameplay_city`: sites missing and loadable, sites missing and not loadable, `getZonesForPosition` throwing, `translateLanguage` missing. Each failure returns `nil` and doesn't raise.
- **Chase-line payload** (`test_hud.lua` and the client tests): every row of the cop table above, in both settings, under every route setting; direct sight under every route setting; no vehicle position; missing runner name; a runner name equal to the id; two consecutive rounds with different runners; a spectator joining mid-chase; the setting changed mid-chase.
- **Runner and spectator HUDs:** the runner's line is unchanged. The spectator payload carries both the watched name and the runner name.
- **Settings:** the new key is declared with its default, and an old settings file loads with the default.
- **Client traces:** recorded client traces change only where the new items appear. The plan names each trace update.
- **`make vuecheck`** for the HUD changes. `luajit -bl` for every changed Lua file.

### Engine assumptions to check in game

These are checked with a temporary GE extension, following the repo's probe rules, before asking a person:

1. In a BeamMP session on West Coast USA, `gameplay_city.getSites()` returns the level's sites without calling `loadSites`. If it doesn't, `places.at` falls back to `loadSites()`; the probe also confirms that call works there.
2. `getZonesForPosition` at the Apex Fuel, Chinatown and Pit Lane points returns the zones the fixture expects.
3. `translateLanguage` returns "Apex Fuel" and "East Belasco" in an English game.
4. A lookup costs well under a millisecond, so once per LIVE message is safe.
5. On Italy, one point returns an Italian zone name. On Industrial, lookups return no zones without errors.

### In-game checks (maintainer)

Only what a player has to see:

1. **Two players, West Coast USA.** The cop reads "Runner: <name>" from the start of the chase, and a named last sighting after losing the runner near downtown. The cop then switches the setting to Distance mid-chase and the line changes at once. Pass: the names are right, the line fits next to the timer without wrapping, and the setting switch works. Resolves: whether the text length and the "near" wording read well in a real chase.
2. **A spectator** cycles cameras during that chase. Pass: "Runner: <name>" stays put while "SPECTATING · …" changes. Resolves: whether the two labels can be confused.

## Constraints and known facts

- **Release overlap:** [PR #206](https://github.com/softbody-arcade/cops-and-robbers/pull/206) (#74, split step 4a) changes the HUD settings and `hud.js`, and adds a `settingsDisplay` hook in `attachGame`. 2.19.1 is built on `main` without it. When **Sync main into develop** runs, the new setting and the HUD changes need a merge with #206's settings work. That merge is part of the sync PR, not this one.
- **BeamNG upgrades:** `docs/DEPENDENCIES.md` gets the zone API (`gameplay_city.getSites`, `loadSites`, `sites:getZonesForPosition`, `zone.name`, `zone.vertices`, `translateLanguage`) and a check to run after an update.
- **Privacy:** no server details. Player names appear only at runtime.

## Left to the builder

- Icon choices for the runner item (from the existing icon set, checked by `make vuecheck`).
- Exact CSS for the truncation and the item spacing.
- Whether `places.lua` caches the zone areas per zone object or per name.
- The fixture format, as long as it records the source file and the BeamNG version.
