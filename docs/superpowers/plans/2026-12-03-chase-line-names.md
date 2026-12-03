# Chase line names Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the runner's name to cops and spectators, and name the runner's LIVE and last-seen position by the map's zones, with a personal setting to keep distance and direction instead.

**Architecture:** A new client module, `copsAndRobbers/places.lua`, has two parts. The pure part, `pick`, ranks the zones containing a point by the map's own zone priority. The adapter, `at`, asks BeamNG's `gameplay_city` which zones contain the point. `copsAndRobbers.lua` looks up a place once per sighting message and keeps the runner's name for the round. `hudfeed.lua` chooses place or distance at each HUD push from the player setting. `hud.lua` and the Vue HUD render the new items.

**Tech Stack:** Lua 5.1/LuaJIT (game side), the repo's own Lua test runner (`tests/run.lua`), Vue 3 HUD app (BeamNG UI), `make test`, `make vuecheck`.

**Spec:** [docs/superpowers/specs/2026-12-03-chase-line-names-design.md](../specs/2026-12-03-chase-line-names-design.md). Read it first. Its "Design" section is the requirement.

## Global Constraints

- Work in the worktree `.worktrees/chase-line-names` on branch `feature/chase-line-names`, based on `main` at 2.19.0. The PR targets `release/2.19.1`.
- Server code doesn't change. Nothing under `server/` is edited.
- The runner's own HUD is unchanged.
- IN SIGHT is unchanged in every setting.
- The setting key is `sighting`, with choices `place` (default) and `distance`.
- The HUD text is exact:
  - `Runner: <name>`
  - `Runner near <place>` (LIVE)
  - `Runner seen near <place>` plus ` · <age>` (last seen)
  - `<place>` is `Apex Fuel` or `Apex Fuel, Sunray Logistics Park`
  - Settings row: name `Runner's position`, description `As a cop`, buttons `Place name` and `Distance`
- Every engine call in `places.lua` is guarded with `pcall`. Any failure means "no place", which falls back to today's distance and direction.
- Zone lookups run only when a `cnr_lastSeen` message arrives, never per frame or per HUD push.
- Vue renders names with text interpolation only, never `v-html`.
- No source comments (repo rule).
- Every changed game-side Lua file passes `luajit -bl <file> >/dev/null`.
- Every commit ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` when a Claude agent writes it.

## Review Focus

- **The engine lookup throws or is missing mid-round** (a BeamNG update, a map without `city.sites.json`). The expected behaviour is today's distance line and no Lua error. Pinned in Task 2 (`at returns nil when getZonesForPosition throws`, `at returns nil without gameplay_city`).
- **The setting is switched between two LIVE reports.** The line changes on the next HUD push, and Distance shows the distance stored from the last report, not a recomputed one. Pinned in Task 4 (`switching the setting between LIVE reports changes the line at once`).
- **The map changes within one session** (the host switches maps). Areas cached for the old map's zones must not be reused, and `loadSites` is tried again for the new level. Pinned in Task 2 (`at retries loadSites on a new level and drops the old cache`).
- **A spectator joins mid-chase, or the next round has a different runner.** The label shows the current runner, never the previous one. Pinned in Task 3 (`the runner label follows the round` and `a spectator sees the runner apart from the watched car`).
- **An AI runner in Practice.** The label reads `Runner: AI runner`, and a runner name equal to the runner id counts as unknown. Pinned in Task 3 (`the runner label hides an id-only name and shows AI runner`).

---

### Task 1: `places.pick`, the place and district rule

**Files:**
- Create: `client/lua/ge/extensions/copsAndRobbers/places.lua`
- Create: `tests/zone_fixture.lua`
- Test: `tests/test_places.lua`

**Interfaces:**
- Produces:
  - `places.pick(zones, levelId) -> { place = string, district = string|nil } | nil`. `zones` is an array of `{ key = string, name = string, priority = number, area = number }`, one per polygon: `key` is the raw zone name and `name` the translated display text. `levelId` is a string such as `"italy"`, or `nil`.
  - `places.text(result) -> string|nil` returns `"Apex Fuel"` or `"Apex Fuel, Sunray Logistics Park"`, or `nil` for `nil`.

- [ ] **Step 1: Create the fixture `tests/zone_fixture.lua`**

The points and zones were recorded from the installed BeamNG.drive 0.40.5 `levels/west_coast_usa/city.sites.json` and `levels/italy/city.sites.json`. Priority is the zone's `customFields.values.priority`, with a missing value counted as 0. Area is the 2D shoelace area in m², rounded. The display names are the English translations.

```lua
return {
  source = "BeamNG.drive 0.40.5, levels/<map>/city.sites.json, English",
  points = {
    apex_fuel_sunray = { level = "west_coast_usa", pos = { -211.0, -67.1, 121.3 }, zones = {
      { key = "levels.west_coast_usa.zones.apex_fuel", name = "Apex Fuel", priority = 5, area = 481 },
      { key = "levels.west_coast_usa.zones.sunray_logistics_park", name = "Sunray Logistics Park", priority = -95, area = 40956 },
    } },
    apex_fuel_east = { level = "west_coast_usa", pos = { -198.0, 540.8, 74.7 }, zones = {
      { key = "levels.west_coast_usa.zones.apex_fuel", name = "Apex Fuel", priority = 0, area = 1362 },
      { key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 },
      { key = "levels.west_coast_usa.zones.oceancrest", name = "Oceancrest", priority = -180, area = 27612 },
    } },
    garage_in_park = { level = "west_coast_usa", pos = { -217.5, -60.5, 121.3 }, zones = {
      { key = "levels.west_coast_usa.zones.apex_fuel", name = "Apex Fuel", priority = 5, area = 481 },
      { key = "levels.west_coast_usa.zones.commercial_garage", name = "Commercial Garage", priority = 0, area = 4773 },
      { key = "levels.west_coast_usa.zones.sunray_logistics_park", name = "Sunray Logistics Park", priority = -95, area = 40956 },
    } },
    chinatown = { level = "west_coast_usa", pos = { -735.3, 566.1, 125.9 }, zones = {
      { key = "levels.west_coast_usa.zones.chinatown", name = "Chinatown", priority = 0, area = 8280 },
      { key = "levels.west_coast_usa.zones.north_belasco", name = "North Belasco", priority = -200, area = 306845 },
    } },
    pit_lane_paddock = { level = "west_coast_usa", pos = { 596.0, -208.0, 146.0 }, zones = {
      { key = "levels.west_coast_usa.zones.belasco_motorsports_park", name = "Belasco Motorsports Park", priority = -200, area = 825769 },
      { key = "levels.west_coast_usa.zones.bmra_paddock", name = "BMRA Paddock", priority = 0, area = 39611 },
      { key = "levels.west_coast_usa.zones.pit_lane", name = "Pit Lane", priority = 0, area = 13549 },
    } },
    pit_lane = { level = "west_coast_usa", pos = { 481.8, -232.1, 141.0 }, zones = {
      { key = "levels.west_coast_usa.zones.belasco_motorsports_park", name = "Belasco Motorsports Park", priority = -200, area = 825769 },
      { key = "levels.west_coast_usa.zones.pit_lane", name = "Pit Lane", priority = 0, area = 13549 },
    } },
    oceancrest = { level = "west_coast_usa", pos = { -336.9, 649.7, 74.6 }, zones = {
      { key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 },
      { key = "levels.west_coast_usa.zones.oceancrest", name = "Oceancrest", priority = -180, area = 27612 },
    } },
    north_east_border = { level = "west_coast_usa", pos = { -273.9, 981.6, 96.9 }, zones = {
      { key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 },
      { key = "levels.west_coast_usa.zones.north_belasco", name = "North Belasco", priority = -200, area = 306845 },
    } },
    road_crossing = { level = "west_coast_usa", pos = { 930.1, 880.3, 127.0 }, zones = {
      { key = "levels.west_coast_usa.zones.mojave_road", name = "Mojave Road", priority = 0, area = 2090 },
      { key = "levels.west_coast_usa.zones.us_route_110_north", name = "US Route 110 North", priority = 0, area = 890 },
    } },
    route_in_district = { level = "west_coast_usa", pos = { 138.3, 497.1, 30.0 }, zones = {
      { key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 },
      { key = "levels.west_coast_usa.zones.us_route_110_south", name = "US Route 110 South", priority = 0, area = 13672 },
    } },
    italy_town = { level = "italy", pos = { 172.6, -292.7, 200.4 }, zones = {
      { key = "levels.italy.zones.island_center", name = "Island Center", priority = -10, area = 2103061 },
      { key = "levels.italy.zones.italy", name = "Italy", priority = -100, area = 16190598 },
      { key = "levels.italy.zones.lucera", name = "Lucera", priority = 0, area = 87790 },
    } },
  },
}
```

- [ ] **Step 2: Write the failing tests in `tests/test_places.lua`**

Load with `local places = require("copsAndRobbers/places")` and `local fx = dofile("tests/zone_fixture.lua")`. Synthetic zones in the tests below set `key` equal to `name` unless a test gives a key. A helper runs `places.pick(fx.points[k].zones, fx.points[k].level)` and compares `place` and `district`. Use `assertEq` from `tests/run.lua`.

| Test name | Input | Expected `place`, `district` |
|---|---|---|
| `pick: landmark with its district` | `apex_fuel_sunray` | `"Apex Fuel"`, `"Sunray Logistics Park"` |
| `pick: district is the lowest priority area` | `apex_fuel_east` | `"Apex Fuel"`, `"East Belasco"` |
| `pick: highest priority wins over a larger landmark` | `garage_in_park` | `"Apex Fuel"`, `"Sunray Logistics Park"` |
| `pick: chinatown` | `chinatown` | `"Chinatown"`, `"North Belasco"` |
| `pick: pit lane` | `pit_lane` | `"Pit Lane"`, `"Belasco Motorsports Park"` |
| `pick: equal priority goes to the smaller zone` | `pit_lane_paddock` | `"Pit Lane"`, `"Belasco Motorsports Park"` |
| `pick: an area gets no district` | `oceancrest` | `"Oceancrest"`, `nil` |
| `pick: district border shows one district` | `north_east_border` | `"East Belasco"`, `nil` |
| `pick: crossing roads show the smaller road only` | `road_crossing` | `"US Route 110 North"`, `nil` |
| `pick: road inside a district` | `route_in_district` | `"US Route 110 South"`, `"East Belasco"` |
| `pick: the map's own zone is never a district` | `italy_town` | `"Lucera"`, `"Island Center"` |

Also add these tests:

- **`pick: equal priority and area falls back to name order`**
  - Input: `{ { key = "B", name = "B", priority = 0, area = 10 }, { key = "A", name = "A", priority = 0, area = 10 } }` with `nil` level.
  - Expected: place `"A"`, district `nil`.
- **`pick: duplicate names are one zone`**
  - Input: two `{ name = "US Route 110 North", priority = 0 }` entries with areas 649 and 11895, plus `{ name = "East Belasco", priority = -199, area = 394620 }`.
  - Expected: place `"US Route 110 North"`, district `"East Belasco"`.
- **`pick: a district equal to the place is dropped`**
  - Input: `{ { key = "Harbor", name = "Harbor", priority = 0, area = 5 }, { key = "Harbor", name = "Harbor", priority = -10, area = 500 } }`.
  - Expected: place `"Harbor"`, district `nil`.
- **`pick: the map-wide zone is matched by key, in any language and case`**
  - Input: `italy_town` zones with the names translated to Simplified Chinese (`"意大利"` for the `italy` key, `"卢切拉"` for `lucera`, `"岛中心"` for `island_center`), and level `"ITALY"`.
  - Expected: place `"卢切拉"`, district `"岛中心"`.
  - Expected: district `"Island Center"`.
- **`pick: a lone map-wide zone is still a place`**
  - Input: `{ { key = "levels.italy.zones.italy", name = "Italy", priority = -100, area = 16190598 } }` with level `"italy"`.
  - Expected: place `"Italy"`, district `nil`. The map-wide rule only excludes districts.
- **`pick: empty and nil give nil`**
  - Input: `places.pick({}, nil)` and `places.pick(nil, nil)`.
  - Expected: both return `nil`.
- **`text joins place and district`**
  - `places.text({ place = "Apex Fuel", district = "Sunray Logistics Park" })` is `"Apex Fuel, Sunray Logistics Park"`.
  - `places.text({ place = "Oceancrest" })` is `"Oceancrest"`.
  - `places.text(nil)` is `nil`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `lua5.3 tests/run.lua tests/test_places.lua` (or `lua` if `lua5.3` is missing)
Expected: `FAIL tests/test_places.lua: ... module 'copsAndRobbers/places' not found on its side`

- [ ] **Step 4: Implement `pick` and `text` in `places.lua`**

The rule, from the spec's "Naming a place":

```
place    = zone with the highest priority; ties: smaller area, then name ascending
district = only if place.priority >= 0:
           among zones with priority < 0, whose lower(key) ~= "levels." .. lower(levelId) .. ".zones." .. lower(levelId) and name ~= place.name,
           the lowest priority; ties: larger area, then name ascending
```

Skip entries whose `name` isn't a non-empty string. Treat a non-number priority as 0 and a non-number area as `math.huge`. The module returns `M` and has no engine calls in this task.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `lua5.3 tests/run.lua tests/test_places.lua`, then `luajit -bl client/lua/ge/extensions/copsAndRobbers/places.lua >/dev/null`
Expected: `N passed, 0 failed`, and luajit exits 0.

- [ ] **Step 6: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers/places.lua tests/zone_fixture.lua tests/test_places.lua
git commit -m "feat: pick a place and district from map zones (#134)"
```

---

### Task 2: `places.at`, the engine adapter

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers/places.lua`
- Modify: `tests/test_places.lua`
- Modify: `docs/DEPENDENCIES.md`, in the "BeamNG.drive: game engine Lua (GE)" section

**Interfaces:**
- Consumes: `places.pick(zones, levelId)` from Task 1.
- Produces:
  - `places.at(pos) -> { place, district } | nil`. `pos` is any table with numeric `x`, `y`, `z` (a `vec3` in game).
  - `places.reset()` clears the module's caches. It is used by tests and by nothing else.

The engine API, from the installed game:
- `gameplay_city.getSites()` returns the sites object or `nil`.
- `gameplay_city.loadSites()` loads the level's sites and returns nothing.
- `sites:getZonesForPosition(pos)` returns an array of zones.
- A zone has:
  - `zone.name`, a translation key like `levels.west_coast_usa.zones.apex_fuel`, or a literal name;
  - `zone.vertices`, an array of `{ pos = { x, y, z } }`;
  - `zone.customFields:get("priority")`, a number or `nil`.
- `_tr(key)` returns the translation, or the key itself when it has none. The older `translateLanguage(key, fallback, true)` is deprecated.
- `getCurrentLevelIdentifier()` returns the level id, such as `"west_coast_usa"`.

- [ ] **Step 1: Write the failing tests**

Add the stubs to `tests/test_places.lua`, then the tests below. Every test calls `places.reset()` first, and restores the globals it changed afterwards.
- **Zone stub:** a zone built from a fixture entry is `{ name = <key or literal>, vertices = <square with the fixture's area>, customFields = { get = function(_, k) return k == "priority" and p or nil end } }`.
- **Sites stub:** `{ getZonesForPosition = function(self, pos) ... end }` returns zones by matching `pos.z` and `pos.x`.
- **Globals:** `_G.gameplay_city`, `_G._tr`, `_G.translateLanguage` and `_G.getCurrentLevelIdentifier` are set per test.

Tests:

- **`at names a West Coast point through the engine`**
  - Setup: sites return the `apex_fuel_sunray` zones with keys `levels.west_coast_usa.zones.apex_fuel` and `levels.west_coast_usa.zones.sunray_logistics_park`. `_tr` maps them to "Apex Fuel" and "Sunray Logistics Park".
  - Expected: `at({x=-211,y=-67.1,z=121.3})` gives place `"Apex Fuel"`, district `"Sunray Logistics Park"`.
- **`at loads sites once when the module has none`**
  - Setup: `getSites` returns `nil` until `loadSites()` is called. `loadSites` returns nothing and counts its calls.
  - Expected: two `at` calls make 1 `loadSites` call, and both return the place.
- **`at returns nil when sites can't be loaded`**
  - Setup: `getSites` always returns `nil`.
  - Expected: `at` returns `nil`. A second `at` on the same level makes no second `loadSites` call.
- **`at retries loadSites on a new level and drops the old cache`**
  - Setup: switch `getCurrentLevelIdentifier` from `"west_coast_usa"` to `"italy"`. The new level's sites return a zone object with the same name but a different area.
  - Expected: `loadSites` is called again, and the result uses the new zone's area.
- **`at returns nil when getZonesForPosition throws`**
  - Setup: the stub calls `error("boom")`.
  - Expected: the result is `nil`, and the test doesn't raise.
- **`at returns nil without gameplay_city`**
  - Setup: `_G.gameplay_city = nil`.
  - Expected: `nil`.
- **`at uses translateLanguage when _tr is missing`**
  - Setup: `_G._tr = nil`, and `translateLanguage` returns the English name.
  - Expected: the same place as the first test.
- **`at skips an untranslated zone key but keeps a literal name`**
  - Setup: zones are `levels.west_coast_usa.zones.unknown_spot` (priority 5), which `_tr` returns unchanged, and the literal `"Old Mill"` (priority 0), which `_tr` also returns unchanged.
  - Expected: place `"Old Mill"`.
- **`at gives nil with neither _tr nor translateLanguage for keys, but keeps literals`**
  - Setup: both are `nil`. Run once with zones that are all keys, and once with the literal zone `"Old Mill"`.
  - Expected: `nil` with keys only, and `"Old Mill"` with the literal.
- **`at passes the full position, so heights count`**
  - Setup: sites return the `pit_lane` zones only when `pos.z` is within 1 m of 141, and none otherwise.
  - Expected: `at({x=481.8,y=-232.1,z=141})` gives place `"Pit Lane"`. `at({x=481.8,y=-232.1,z=100})` gives `nil`.
- **`at ranks each polygon by its own area`**
  - Setup: two zone objects named `levels.west_coast_usa.zones.apex_fuel`, with areas 1362 and 481 and priority 0, plus one 0-priority zone `"Commercial Garage"` with area 900. Call `at` for the point holding the 481 polygon and the garage, then for the point holding the 1362 polygon and the garage, then the first point again.
  - Expected: "Apex Fuel", then "Commercial Garage", then "Apex Fuel". Each polygon is ranked by its own area, not by a cached area for the name.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `lua5.3 tests/run.lua tests/test_places.lua`
Expected: the new tests FAIL with `attempt to call a nil value (field 'at')`. The Task 1 tests still pass.

- [ ] **Step 3: Implement `places.at(pos)` and `places.reset()`**

- **Sites:** read `gameplay_city.getSites()` under `pcall`. If it is `nil` and `loadSites` hasn't been tried for the current `getCurrentLevelIdentifier()`, call `gameplay_city.loadSites()` under `pcall`, then `getSites()` again. Remember the level that was tried.
- **Area cache:** keyed by zone object (`setmetatable({}, { __mode = "k" })`). Replace it when the sites object differs from the last one seen.
- **Zones:** call `sites:getZonesForPosition(pos)` under `pcall`.
- **Each zone:**
  - Display name: `_tr` if it is a function, else `translateLanguage(name, name, true)`.
  - A name matching `^levels%.[^.]+%.zones%.` whose translation is missing or equals the raw name is skipped.
  - Any other name whose translation is missing or equals the raw name is used as written.
  - Priority: `customFields:get("priority")` under `pcall`, or 0.
  - Area: shoelace over `vertices[i].pos.x/.y`.
- **Result:** `places.pick(list, level)`, where each entry's `key` is the raw `zone.name` and `level` is `getCurrentLevelIdentifier()` (under `pcall`).

- [ ] **Step 4: Run the tests to verify they pass**

Run: `lua5.3 tests/run.lua tests/test_places.lua && luajit -bl client/lua/ge/extensions/copsAndRobbers/places.lua >/dev/null`
Expected: `N passed, 0 failed`, and exit 0.

- [ ] **Step 5: Add the zone API to `docs/DEPENDENCIES.md`**

Add a bullet in the GE section, in the style of its neighbours. It lists:
- `gameplay_city.getSites`, `gameplay_city.loadSites` and `sites:getZonesForPosition`;
- the zone fields `zone.name`, `zone.vertices` (`.pos`) and `zone.customFields:get("priority")`;
- `_tr`, with `translateLanguage` as the fallback.

It says the zone lookup checks a zone's top and bottom planes, so height counts. It says `places.lua` falls back to distance when any of these is missing. As the after-update check, rerun the fixture points with a GE probe: the probe calls `gameplay_city.getSites():getZonesForPosition(vec3(-211.0, -67.1, 121.3))` and expects Apex Fuel and Sunray Logistics Park.

- [ ] **Step 6: Run the full suite**

Run: `make test`
Expected: the last line is `N passed, 0 failed`.

- [ ] **Step 7: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers/places.lua tests/test_places.lua docs/DEPENDENCIES.md
git commit -m "feat: look up map zones through gameplay_city (#134)"
```

---

### Task 3: The runner's name on cop and spectator HUDs

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers.lua`:
  - `onRoundSetup` (around line 292);
  - `onSpectate` (around line 370);
  - `endRound` (around line 655);
  - the reset near line 133;
  - the `hudfeed.update` call (around line 1056).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hudfeed.lua`, the `hud.payload` info table (around line 219).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hud.lua`: `statusBlock` (line 176) and `spectateBlock` (line 201).
- Modify: `client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue` and `HudSpectate.vue`.
- Test: `tests/test_hud.lua`, `tests/test_client.lua`.
- Update: the recorded `tests/client_traces/*.txt`, as Step 7 says.

**Interfaces:**
- Produces:
  - The `hud.payload` info key `runnerName` (string or nil), set by `hudfeed.update` from the frame info `runnerName`.
  - `payload.status.runner` (string or nil), present only for `role == "cop"`.
  - `payload.spectate.runner` (string or nil).

- [ ] **Step 1: Write the failing HUD tests in `tests/test_hud.lua`**

- **`status carries the runner name for cops only`**
  - `hud.payload(hud.new(), 10, { active = true, role = "cop", chaseStart = 0, runnerName = "Bob" }).status.runner` is `"Bob"`.
  - With `role = "runner"` it is `nil`.
- **`spectate carries the runner apart from the watched name`**
  - Info: `{ spectate = { name = "Alice" }, runnerName = "Bob", chaseStart = 0 }`.
  - Expected: `.spectate.name` is `"Alice"` and `.spectate.runner` is `"Bob"`.
- **`an empty runner name is hidden`**
  - Expected: `runnerName = ""` gives `status.runner == nil`.

- [ ] **Step 2: Write the failing client tests in `tests/test_client.lua`**

Use the existing `bootClient`, `SETUP`, `copInChase` and `copy` helpers.

- **`the runner label follows the round`**
  - Setup: a cop round with `SETUP` plus `runnerName = "Bob"`. Tick 0.2.
  - Expected: `env.hud().status.runner == "Bob"`.
  - Then: fire `cnr_roundEnd`, then a new cop setup with `runnerId = 3, runnerName = "Cara"`. Tick.
  - Expected: `status.runner == "Cara"`. During the result screen between them, `status` is `nil`, so no stale name is shown.
- **`the runner label falls back to the player name`**
  - Setup: no `runnerName` in the setup, and the player list maps id 2 to `"Bob"`, as other tests in the file stub it.
  - Expected: `status.runner == "Bob"`.
- **`the runner label hides an id-only name and shows AI runner`**
  - Expected: `runnerName = "2"` with `runnerId = 2` gives `status.runner == nil`. `runnerName = "AI runner"` with `runnerId = -10` gives `"AI runner"`.
- **`a spectator sees the runner apart from the watched car`**
  - Setup: fire `cnr_spectate` with `{ runnerId = 2, runnerName = "Bob", phase = "running", chaseElapsed = 25 }`. Tick.
  - Expected: `env.hud().spectate.runner == "Bob"`, and `env.hud().spectate.name` is the watched label.
- **`the runner's own HUD has no runner label`**
  - Setup: role `runner` with `runnerName = "Bob"`.
  - Expected: `status.runner == nil`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `lua5.3 tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: the new tests FAIL with `expected Bob, got nil`.

- [ ] **Step 4: Implement**

- **`copsAndRobbers.lua`:**
  - Add a module local `runnerName`.
  - In `onRoundSetup` and `onSpectate`, set it to `d.runnerName or playerName(d.runnerId)`. Treat a result that isn't a non-empty string, or that equals `tostring(d.runnerId)`, as `nil`.
  - Clear it wherever `runnerId` is cleared (`endRound`, and the reset near line 133).
  - Pass `runnerName = runnerName` in the `hudfeed.update` info table.
- **`hudfeed.lua`:** pass `runnerName = info.runnerName` into `hud.payload`.
- **`hud.lua`:**
  - In `statusBlock`, set `status.runner = info.role == "cop" and knownName(info.runnerName) or nil`.
  - In `spectateBlock`, set `block.runner = knownName(info.runnerName)`.
- **`HudChase.vue`:** after the timer item and before the tag, add `<span v-if="status.runner" class="item runner" :title="status.runner"><BngIcon :type="<icon>" /><span class="runner-name">Runner: {{ status.runner }}</span></span>`.
  - `.runner-name` gets `max-width: 20ch; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; display: inline-block; vertical-align: bottom`.
  - Pick the icon from the icon set `make vuecheck` checks. A person or user icon fits.
- **`HudSpectate.vue`:** after the "SPECTATING" item, add the same `Runner: {{ spectate.runner }}` item with the same truncation.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `lua5.3 tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: `N passed, 0 failed`.

- [ ] **Step 6: Check the Vue and Lua syntax**

Run: `make vuecheck && for f in client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua; do luajit -bl $f >/dev/null || echo BAD $f; done`
Expected: vuecheck exits 0, and no `BAD` lines.

- [ ] **Step 7: Update the client traces**

Run `make test`. The trace tests in `tests/test_client_traces.lua` will now fail where a cop or spectator HUD payload gains `["runner"]=`.
- Re-record the `3b_*` traces with `RECORD_CLIENT_TRACES=3b lua5.3 tests/run.lua tests/test_client_traces.lua`.
- The other trace files (`clear_day`, `mission_end`, `new_sky`, `rain_night`, `server_leave`, `spectator`, `thunderstorm`, `unload`) can't be re-recorded. Edit them so they match the new output: for each failing line, the test prints `expected` and `actual`. Replace the expected line with the actual line only when the two differ solely by an added `["runner"]="<name>",` key.
- Run `git diff --word-diff=porcelain tests/client_traces | grep '^[+-][^+-]' | grep -v 'runner'`.
- Expected: no output, meaning every trace change is a runner key.

- [ ] **Step 8: Run the full suite**

Run: `make test`
Expected: `N passed, 0 failed`.

- [ ] **Step 9: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue client/ui/modules/apps/CopsAndRobbersHud/HudSpectate.vue tests/test_hud.lua tests/test_client.lua tests/client_traces
git commit -m "feat: show the runner's name to cops and spectators (#150)"
```

---

### Task 4: Places on the chase line, and the setting

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers.lua`:
  - `onLastSeen` (line 550);
  - `prefs.declare` (line 1214);
  - the cleanup points that clear `lastSighting` (lines 133, 305, 558, 705);
  - the `hudfeed.update` call.
- Modify: `client/lua/ge/extensions/copsAndRobbers/hudfeed.lua`, the parts selection (lines 216–221).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hud.lua`: `statusBlock` (line 190) and the `settings` table (line 273).
- Modify: `client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue` and `HudSettings.vue`.
- Test: `tests/test_client.lua`, `tests/test_hud.lua`.
- Update: `tests/client_traces/*.txt`, as Step 7 says.

**Interfaces:**
- Consumes: `places.at(pos)` and `places.text(result)` from Tasks 1–2, and `status.runner` from Task 3.
- Produces:
  - The setting `sighting` (`"place"` or `"distance"`) in `prefs` and in `payload.settings.sighting`.
  - The info part `{ before = string, place = string }` from hudfeed.
  - The payload field `status.info.place`, the joined text.

- [ ] **Step 1: Write the failing HUD test in `tests/test_hud.lua`**

- **`a place info renders as place text with its age`**
  - `statusBlock` is reached through `hud.payload(... { active = true, role = "cop", chaseStart = 0, infoParts = { before = "Runner seen", place = { place = "Apex Fuel", district = "Sunray Logistics Park" } }, infoSeenAt = 7 }, now = 10)`.
  - Expected: `status.info.before == "Runner seen"`, `status.info.place == "Apex Fuel, Sunray Logistics Park"`, `status.info.dist == nil` and `status.info.age == "3 s ago"`.
- **`settings carry sighting with place as default`**
  - Expected: `payload.settings.sighting` is `"place"` for `settings = {}` and for `{ sighting = "bogus" }`, and `"distance"` for `{ sighting = "distance" }`.

- [ ] **Step 2: Write the failing client tests in `tests/test_client.lua`**

Use a helper `stubZones(fn)` that sets `_G.gameplay_city = { getSites = function() return { getZonesForPosition = function(_, pos) return fn(pos) end } end }` and `_G._tr = function(k) return k end`. Zones use literal names, such as `{ name = "Apex Fuel", vertices = <square 481>, customFields = { get = function(_, k) return k == "priority" and 5 or nil end } }`. Call `require("copsAndRobbers/places").reset()` and clear the stubs at the end of each test. With no stub, `gameplay_city` is `nil`, so the existing tests keep the distance line.

- **`a last sighting shows the place and keeps its age`**
  - Setup: a stub that returns the Apex Fuel and Sunray Logistics Park zones for any position. Cop in chase, `env.veh.pos = vec3(0,0,0)`. Fire `{ pos = {x=0,y=640,z=0} }`. Tick 0.2.
  - Expected: `info.before == "Runner seen"`, `info.place == "Apex Fuel, Sunray Logistics Park"`, `info.dist == nil` and `info.age == "0 s ago"`.
  - Then: tick 3.
  - Expected: `info.age == "3 s ago"`, and the stub was called exactly once.
- **`a LIVE report shows the place`**
  - Setup: the same stub. Fire `{ live = true, route = true, pos = ... }`. Tick.
  - Expected: `status.tag == "LIVE"`, `info.before == "Runner"`, `info.place == "Apex Fuel, Sunray Logistics Park"` and `info.age == nil`.
- **`no zone keeps distance and direction`**
  - Setup: a stub that returns `{}`. Fire the LIVE and last-seen messages as in the existing test "a live update without route shows IN SIGHT, with route the live distance".
  - Expected: the same `640 m`, `N`, `Runner` and `Runner seen` values as that test.
- **`IN SIGHT never shows a place`**
  - Setup: the stub returns zones. Fire `{ live = true, route = false, pos = ... }`.
  - Expected: `info == nil` and `tag == "IN SIGHT"`.
  - Then: with `prefs.route = "always"` (set through `env.ui({ action = "setting", key = "route", value = "always" })`, or the file's existing setting helper), fire the same message.
  - Expected: `info.dist == "640 m"` and `info.place == nil`.
- **`switching the setting between LIVE reports changes the line at once`**
  - Setup: the stub returns zones. Fire LIVE at y=640 and tick: the place shows. Send the UI setting `sighting = "distance"`, move `env.veh.pos` to `vec3(0,100,0)` and tick 0.2 with no new message.
  - Expected: `info.dist == "640 m"` (stored from the report, not 540 m) and `info.place == nil`.
  - Then: switch back to `"place"` and tick.
  - Expected: the place shows again.
- **`a LIVE place disappears on IN SIGHT`**
  - Setup: LIVE with place, then `{ live = true, route = false }`.
  - Expected: `info == nil`.
- **`the place survives losing the cop's car`**
  - Setup: last seen with place, then `getPlayerVehicle` returns `nil`, as in the existing "one lost sighting" test. Tick.
  - Expected: `info.place` is still set.
- **`a new round forgets the place`**
  - Setup: last seen with place, then `cnr_roundEnd` and a new cop setup. Tick.
  - Expected: `info == nil`.
- **`the sighting setting is declared with place as default`**
  - Expected: after boot, `env.hud().settings.sighting == "place"`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `lua5.3 tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: the new tests FAIL. For example: `expected Apex Fuel, Sunray Logistics Park, got nil`.

- [ ] **Step 4: Implement**

- **`copsAndRobbers.lua`:**
  - `local places = require("copsAndRobbers/places")`.
  - Declare `sighting = { default = "place", choices = { place = true, distance = true } }` next to `route`.
  - Add a module local `livePlace`.
  - In `onLastSeen`:
    - set `livePlace = nil` at the top;
    - after `target` is built, when `d.live` and not `inSight`, set `livePlace = places.at(target)`;
    - for a last sighting, set `lastSighting = { pos = target, at = clock, place = places.at(target) }`.
    - The IN SIGHT early return keeps `livePlace = nil`.
  - Clear `livePlace` everywhere `lastSighting` is cleared.
  - Pass `livePlace = livePlace` in the `hudfeed.update` info.
- **`hudfeed.lua`**, replacing the parts selection at lines 216–218:

```lua
local parts = info.infoParts
local sighting = info.lastSighting
local names = not (prefs and prefs.sighting == "distance")
if sighting then
  parts = (names and sighting.place) and { before = "Runner seen", place = sighting.place } or game.directionTo(sighting.pos, "Runner seen")
elseif names and info.infoTag == "LIVE" and info.livePlace then
  parts = { before = "Runner", place = info.livePlace }
end
```

- **`hud.lua`:**
  - In `statusBlock`, build `status.info` with `place = p.place and places.text(p.place) or nil`, and require `copsAndRobbers/places`.
  - Keep `age` when `info.infoSeenAt` is set.
  - In the `settings` table, add `sighting = prefs.sighting == "distance" and "distance" or "place"`.
- **`HudChase.vue`:** inside `.info-text`, after the `before` span, add `<span v-if="status.info.place" class="place" :title="status.info.place">{{ (status.info.before ? ' ' : '') + 'near ' + status.info.place }}</span>`.
  - `.place` gets `max-width: 28ch; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; display: inline-block; vertical-align: bottom`.
  - The age span stays outside `.place`, so it is never cut.
- **`HudSettings.vue`:** after the "Route to the runner" row, add a row in the same markup:
  - name `Runner's position`, description `As a cop`;
  - buttons from `const SIGHTINGS = [{ value: "place", label: "Place name" }, { value: "distance", label: "Distance" }]`;
  - accent `main` when `(settings.sighting || 'place') === c.value`;
  - `@click="emit('setting', 'sighting', c.value)"`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `lua5.3 tests/run.lua tests/test_hud.lua tests/test_client.lua tests/test_places.lua`
Expected: `N passed, 0 failed`.

- [ ] **Step 6: Check the Vue and Lua syntax**

Run: `make vuecheck && for f in client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua; do luajit -bl $f >/dev/null || echo BAD $f; done`
Expected: exit 0, and no `BAD` lines.

- [ ] **Step 7: Update the client traces**

Same procedure as Task 3, Step 7. The allowed differences are now an added `["sighting"]="place",` in every HUD payload that already has `["settings"]` (result payloads have none, and must stay without it) and in every `jsonWriteFile "settings/cnr_settings.json"` line.
- Re-record the `3b_*` files with `RECORD_CLIENT_TRACES=3b`.
- Hand-update the others under the same "only this key differs" rule.
- Run `git diff --word-diff=porcelain tests/client_traces | grep '^[+-][^+-]' | grep -v 'sighting'`.
- Expected: no output.

- [ ] **Step 8: Run the full suite**

Run: `make test && make vuecheck`
Expected: `N passed, 0 failed`, and vuecheck exits 0.

- [ ] **Step 9: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue client/ui/modules/apps/CopsAndRobbersHud/HudSettings.vue tests/test_hud.lua tests/test_client.lua tests/client_traces
git commit -m "feat: name the runner's position by map zone, with a setting (#134)"
```

---

## After the tasks (coordinator, not an implementer task)

1. **Whole-branch checks:** run `make test`, `make vuecheck`, `make package` and `make privacy` on the branch head.
2. **Release branch:** from the maintainer's checkout of `develop`, run `make version V=2.19.1 FROM=main`. Open the PR from `feature/chase-line-names` into `release/2.19.1` with `Fixes #150` and `Fixes #134`, labelled `needs-playtest`.
3. **Final review:** Codex and Claude review the whole branch diff in parallel. Fix their findings, then move the cards to Review.
4. **Engine probe:** a temporary GE extension in the user folder checks the spec's five engine assumptions, run in a BeamMP session on West Coast USA, then on Italy and Industrial. It logs tagged lines to `beamng.log`, which the coordinator reads.
5. **Staging and playtest:** stage with `make start-test SHA=<head>` and `scripts/board move <n> playtest --staged <head>`. The maintainer runs the spec's two in-game checks.
6. **Release and deploy:** merge the feature PR, then the release PR, with the maintainer's go. Merge **Sync main into develop**. After the maintainer's explicit go, deploy, then check the server log for `Cops and Robbers 2.19.1 loaded` and no Lua errors.
