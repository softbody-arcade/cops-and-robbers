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
- `$LUA` in every command means the Makefile's interpreter. Set it once per shell: `export LUA=$(command -v lua5.3 2>/dev/null || command -v lua)`.
- `make test` passing means it exits 0. Its output ends with the shell checks, after the Lua line `N passed, 0 failed`.
- Every commit ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` when a Claude agent writes it.

## Review Focus

- **The engine lookup throws or is missing mid-round** (a BeamNG update, a map without `city.sites.json`). The expected behaviour is today's distance line and no Lua error. Pinned in Task 2 (`at returns nil when getZonesForPosition throws`, `at returns nil without gameplay_city`).
- **The setting is switched between two LIVE reports.** The line changes on the next HUD push, and Distance shows the distance stored from the last report, not a recomputed one. Pinned in Task 4 (`switching the setting between LIVE reports changes the line at once`).
- **The map changes within one session** (the host switches maps). Areas cached for the old map's zones must not be reused, and `loadSites` is tried again for the new level. Pinned in Task 2 (`at retries loadSites on a new level and drops the old cache`).
- **The chase starts, a spectator joins mid-chase, or the next round has a different runner.** The label survives the start of the chase and shows the current runner, never the previous one. Pinned in Task 3 (`the runner label shows from the chase on`, `the runner label follows the round` and `a spectator sees the runner apart from the watched car`).
- **An AI runner in Practice, or a server name equal to the runner id.** The label reads `Runner: AI runner`. An id-only name falls back to the player list, and is hidden when that has no name. Pinned in Task 3 (`an id-only server name falls back to the player name`, `the runner label hides an unknown runner and shows AI runner`).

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
  - Input: two `{ key = "levels.west_coast_usa.zones.us_route_110_north", name = "US Route 110 North", priority = 0 }` entries with areas 649 and 11895, plus `{ key = "levels.west_coast_usa.zones.east_belasco", name = "East Belasco", priority = -199, area = 394620 }`, with level `"west_coast_usa"`.
  - Expected: place `"US Route 110 North"`, district `"East Belasco"`.
- **`pick: a district equal to the place is dropped`**
  - Input: `{ { key = "Harbor", name = "Harbor", priority = 0, area = 5 }, { key = "Harbor", name = "Harbor", priority = -10, area = 500 } }`.
  - Expected: place `"Harbor"`, district `nil`.
- **`pick: the district is ranked first, then dropped if it repeats the place`**
  - Input: `{ { key = "Harbor", name = "Harbor", priority = 0, area = 5 }, { key = "HarborArea", name = "Harbor", priority = -10, area = 500 }, { key = "County", name = "County", priority = -5, area = 900 } }`.
  - Expected: place `"Harbor"`, district `nil`. The winning district is Harbor (-10), which repeats the place. County is not used as a fallback.
- **`pick: the map-wide zone is matched by key, in any language and case`**
  - Input: `italy_town` zones with the names translated to Simplified Chinese (`"意大利"` for the `italy` key, `"卢切拉"` for `lucera`, `"岛中心"` for `island_center`), and level `"ITALY"`.
  - Expected: place `"卢切拉"`, district `"岛中心"`.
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

Run: `$LUA tests/run.lua tests/test_places.lua`
Expected: `FAIL tests/test_places.lua: ... module 'copsAndRobbers/places' not found on its side`

- [ ] **Step 4: Implement `pick` and `text` in `places.lua`**

The rule, from the spec's "Naming a place":

```
place    = zone with the highest priority; ties: smaller area, then name ascending
district = only if place.priority >= 0:
           among zones with priority < 0 whose lower(key) ~= "levels." .. lower(levelId) .. ".zones." .. lower(levelId),
           the lowest priority; ties: larger area, then name ascending.
           If that zone's name equals place.name, district = nil (no fallback to the next zone).
```

Skip entries whose `name` isn't a non-empty string. Treat a non-number priority as 0 and a non-number area as `math.huge`. The module returns `M` and has no engine calls in this task.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `$LUA tests/run.lua tests/test_places.lua`, then `luajit -bl client/lua/ge/extensions/copsAndRobbers/places.lua >/dev/null`
Expected: `N passed, 0 failed`, and luajit exits 0.

- [ ] **Step 6: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers/places.lua tests/zone_fixture.lua tests/test_places.lua
git commit -m "feat: pick a place and district from map zones (#134)"
```

---


## Trace update procedure (used by Tasks 3 and 4)

The client traces in `tests/client_traces/` record every HUD payload and settings write. Tasks 3 and 4 add fields to them. Update them only this way:

1. **Allow recording every trace, temporarily.** In `tests/client_trace.lua`, change the body of `recordableName(name)` to `return name:match("^[%w_.%-]+$") ~= nil and not name:find("..", 1, true)`. This edit is never committed.
2. **Record.** Run `RECORD_CLIENT_TRACES=3b $LUA tests/run.lua tests/test_client_traces.lua`. Ignore failures in this run; it rewrites every trace file under `tests/client_traces/`.
3. **Undo the edit.** Run `git checkout tests/client_trace.lua`.
4. **Check the changes.** Write this script to a scratch directory outside the repo (not committed). Run it from the worktree root as `python3 check_traces.py <mode>`, where `<mode>` is `runner` (Task 3) or `sighting` (Task 4). It compares **every** line of every trace with the committed version. A line may differ only by exactly one allowed token, inside its allowed block. For `sighting`, every line that must gain the token has it.

```python
import re, subprocess, sys, glob
mode = sys.argv[1]
RUNNER = re.compile(r'\["runner"\]=\{\["full"\]="[^"]*",\["name"\]="[^"]*"\},?')
SIGHT = re.compile(r'\["sighting"\]="place",?')
tok, blocks = (RUNNER, ('["status"]={', '["spectate"]={')) if mode == "runner" else (SIGHT, ('["settings"]={',))

def inside(line, pos, openers):
    for op in openers:
        start = line.rfind(op, 0, pos)
        while start != -1:
            depth = 0
            for ch in line[start + len(op) - 1:pos]:
                depth += 1 if ch == "{" else -1 if ch == "}" else 0
            if depth == 1:
                return True
            start = line.rfind(op, 0, start)
    return False

def strip(new, m):
    s = new[:m.start()] + new[m.end():]
    return s.replace(",}", "}")

def needs(old):
    if mode != "sighting": return False
    return ('"CnRHud"' in old and '["settings"]={' in old) or old.startswith('jsonWriteFile "settings/cnr_settings.json"')

bad = 0
for f in sorted(glob.glob("tests/client_traces/*.txt")):
    old = subprocess.run(["git", "show", "HEAD:" + f], capture_output=True, text=True).stdout.splitlines()
    new = open(f).read().splitlines()
    if len(old) != len(new):
        print(f, "line count", len(old), len(new)); bad += 1; continue
    for i, (o, n) in enumerate(zip(old, new), 1):
        hits = list(tok.finditer(n))
        if o == n:
            if needs(o): print(f, i, "missing token"); bad += 1
            continue
        openers = (('jsonWriteFile "settings/cnr_settings.json" {',) if mode == "sighting" and o.startswith("jsonWriteFile") else blocks)
        ok = len(hits) == 1 and strip(n, hits[0]) == o and inside(n, hits[0].start(), openers)
        if not ok: print(f, i, "unexpected change"); bad += 1
print("bad", bad)
sys.exit(1 if bad else 0)
```

   Expected: `bad 0` and exit 0. Any other difference is a bug in the task's code, not a trace to accept. In step 2's recording run, the test `3b recording never rewrites an earlier file` (`tests/test_client_traces.lua:473`) is expected to fail while `recordableName` is widened. Any other failure in that run is investigated.
5. **Confirm.** `$LUA tests/run.lua tests/test_client_traces.lua` ends with `N passed, 0 failed`.

---

### Task 2: `places.at`, the engine adapter

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers/places.lua`
- Modify: `tests/test_places.lua`
- Modify: `docs/DEPENDENCIES.md`, in the "BeamNG.drive: game engine Lua (GE)" section

**Interfaces:**
- Consumes: `places.pick(zones, levelId)` from Task 1.
- Produces:
  - `places.at(pos) -> { place, district } | nil`. `pos` is passed unchanged to `sites:getZonesForPosition(pos)`. In game it is the sighting's `vec3`, which is FFI cdata, not a Lua table. The engine's plane check does vector arithmetic on it, so `at` never copies, converts or type-checks `pos` beyond `pos ~= nil`.
  - `places.reset()` clears the module's caches (the tried levels, the last sites object and the area cache).

The engine API, from the installed game:
- `gameplay_city.getSites()` returns the sites object or `nil`.
- `gameplay_city.loadSites()` loads the level's sites and returns nothing.
- `sites:getZonesForPosition(pos)` returns an array of zones.
- A zone has:
  - `zone.name`, a key like `levels.west_coast_usa.zones.apex_fuel`, or a literal;
  - `zone.vertices`, an array of `{ pos = { x, y, z } }`;
  - `zone.customFields:get("priority")`, a number or `nil`.
- `_tr(key)` returns the translation, or the key itself. The deprecated fallback is `translateLanguage(key, fallback, true)`.
- `getCurrentLevelIdentifier()` returns the level id.

- [ ] **Step 1: Write the failing tests in `tests/test_places.lua`**

Every test starts with `if places.reset then places.reset() end`, so the red run fails on `at`, not on `reset`. Each test restores the globals it sets: `gameplay_city`, `_tr`, `translateLanguage` and `getCurrentLevelIdentifier`. Positions in tests are plain `{ x, y, z }` tables. A zone stub is `{ name = <key or literal>, vertices = <four vertices of an axis-aligned rectangle with the wanted area>, customFields = { get = function(_, k) if k == "priority" then return <p> end end } }`.

- **`at names a West Coast point through the engine`**
  - Setup: sites return the `apex_fuel_sunray` zones (keys from the fixture). `_tr` maps the keys to "Apex Fuel" and "Sunray Logistics Park". The level is `"west_coast_usa"`.
  - Expected: `at({x=-211,y=-67.1,z=121.3})` gives place `"Apex Fuel"`, district `"Sunray Logistics Park"`.
- **`at passes the position through unchanged`**
  - Setup: the sites stub records the `pos` argument it receives.
  - Expected: `rawequal(received, pos)` is `true`.
- **`at loads sites once when the module has none`**
  - Setup: `getSites` returns `nil` until `loadSites()` runs. `loadSites` returns nothing and counts its calls.
  - Expected: two `at` calls make 1 load, and both return the place.
- **`at tries a throwing loader once per level`**
  - Setup: `getSites` returns `nil`. `loadSites` counts its calls, then raises.
  - Expected: two `at` calls both return `nil`, and `loadSites` was called once.
- **`at returns nil when sites can't be loaded`**
  - Setup: `getSites` always returns `nil`.
  - Expected: `nil`. A second `at` on the same level makes no second load.
- **`at retries loadSites on a new level and drops the old cache`**
  - Setup: one zone object Z (literal `"Depot"`, priority 0, area 100) and a competitor C (literal `"Yard"`, priority 0, area 200). On level `"a"`, `getSites` returns nil until loaded, then sites S1 holding Z and C: the result is `"Depot"`. Switch `getCurrentLevelIdentifier` to `"b"`. `getSites` again returns nil until loaded, then sites S2 holding the same Z, whose vertices are now changed to area 300, and C.
  - Expected: `loadSites` was called twice in total, and the result is `"Yard"`. An area cached from S1 would wrongly keep `"Depot"`.
- **`at returns nil when getZonesForPosition throws`**
  - Setup: the stub calls `error("boom")`.
  - Expected: `nil`, and no error.
- **`at returns nil when a priority lookup throws`**
  - Setup: one zone's `customFields.get` raises.
  - Expected: `nil`, not a place that treats the error as priority 0.
- **`at treats a missing priority as 0`**
  - Setup: `get` returns `nil` for literal `"Old Mill"`, next to a literal `"Shire"` with priority -10.
  - Expected: place `"Old Mill"`, district `"Shire"`.
- **`at returns nil without gameplay_city`**
  - Setup: `_G.gameplay_city = nil`.
  - Expected: `nil`.
- **`at uses translateLanguage when _tr is missing`**
  - Setup: `_G._tr = nil`, with `translateLanguage` returning the English names.
  - Expected: the same place as the first test.
- **`at skips untranslated zone keys but keeps literal names`**
  - Setup: zones `levels.west_coast_usa.zones.unknown_spot` (priority 5), `levels.custom.region.zones.depot` (priority 4), and the literal `"Old Mill"` (priority 0). `_tr` returns its input unchanged.
  - Expected: place `"Old Mill"`.
- **`at with neither translator keeps literals only`**
  - Setup: `_tr` and `translateLanguage` are both `nil`.
  - Expected: `nil` for zones that are all keys, and `"Old Mill"` for the literal zone.
- **`at passes heights through to the lookup`**
  - Setup: the stub returns both `apex_fuel_sunray` zones when `math.abs(pos.z - 121.3) < 1`, and only the Apex Fuel zone when `math.abs(pos.z - 100) < 1`. These are the recorded engine results at x -211, y -67.1, with Sunray Logistics Park's planes.
  - Expected: `at({x=-211,y=-67.1,z=121.3})` gives Apex Fuel plus Sunray Logistics Park. `at({x=-211,y=-67.1,z=100})` gives Apex Fuel with no district.
- **`at ranks each polygon by its own area`**
  - Setup: two distinct zone objects with the key `levels.west_coast_usa.zones.apex_fuel`, areas 1362 and 481, priority 0, and a literal `"Commercial Garage"` (priority 0, area 900). Point A holds the 481 polygon and the garage. Point B holds the 1362 polygon and the garage.
  - Expected: A, then B, then A gives "Apex Fuel", "Commercial Garage", "Apex Fuel".

- [ ] **Step 2: Run the tests to verify they fail**

Run: `$LUA tests/run.lua tests/test_places.lua`
Expected: the new tests FAIL with `attempt to call a nil value (field 'at')`. The Task 1 tests pass.

- [ ] **Step 3: Implement `places.at(pos)` and `places.reset()`**

- **Errors:** any engine call that raises (`getSites`, `loadSites`, `getZonesForPosition`, `customFields:get`, `getCurrentLevelIdentifier`, `_tr`) makes `at` return `nil`. Run the whole lookup inside one `pcall`. A `get` that succeeds and returns a non-number counts as priority 0.
- **Sites:** read `gameplay_city.getSites()`. If it is `nil` and loading hasn't been tried for the current level, first record that level as tried, then call `gameplay_city.loadSites()`, then read `getSites()` again. Recording first means a loader that throws is still tried only once per level.
- **Area cache:** a weak-keyed table (`{ __mode = "k" }`) keyed by zone object, replaced whenever the sites object differs from the last one seen.
- **Names:** translate with `_tr`, or else `translateLanguage(name, name, true)`. A raw name matching `^levels%..+%.zones%.` whose translation is missing or equals the raw name is skipped. Any other name is used as written when untranslated.
- **Area:** the shoelace area of `vertices[i].pos.x/.y`.
- **Result:** `places.pick(list, level)`, where each entry's `key` is the raw `zone.name`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `$LUA tests/run.lua tests/test_places.lua && luajit -bl client/lua/ge/extensions/copsAndRobbers/places.lua >/dev/null`
Expected: `N passed, 0 failed`, and exit 0.

- [ ] **Step 5: Add the zone API to `docs/DEPENDENCIES.md`**

Add one bullet in the GE section, in the style of its neighbours. It names:
- `gameplay_city.getSites`, `loadSites` and `sites:getZonesForPosition`;
- `zone.name`, `zone.vertices` and `zone.customFields:get("priority")`;
- `_tr`, with `translateLanguage` as the fallback.

It says the lookup checks the zones' top and bottom planes, so the full `vec3` must be passed. It says `places.lua` falls back to distance on any failure. As the after-update check, the `cnr_chase_names` playtest suite's engine steps (Task 5) cover this API.

- [ ] **Step 6: Run the full suite**

Run: `make test`
Expected: exit 0.

- [ ] **Step 7: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers/places.lua tests/test_places.lua docs/DEPENDENCIES.md
git commit -m "feat: look up map zones through gameplay_city (#134)"
```

---

### Task 3: The runner's name on cop and spectator HUDs

**Files:**
- Modify: `client/lua/ge/extensions/copsAndRobbers.lua`: `onRoundSetup` (around line 292), `onSpectate` (around line 370), `endRound` (around line 655) and the `hudfeed.update` call (around line 1056).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hudfeed.lua`, the `hud.payload` info table (around line 219).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hud.lua`: `statusBlock` (line 176) and `spectateBlock` (line 201).
- Modify: `client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue` and `HudSpectate.vue`.
- Test: `tests/test_hud.lua`, `tests/test_client.lua` (extend the `copInChase` helper at line 667).
- Update: `tests/client_traces/*.txt`, by the trace update procedure.

**Interfaces:**
- Produces:
  - The frame info key `runnerName` (string or nil), passed to `hud.payload` as info `runnerName`.
  - `payload.status.runner = { name = <shown text>, full = <full name> }` or nil, for cops only.
  - `payload.spectate.runner`, the same shape.
  - `hud.runnerLabel(name) -> { name, full } | nil`. `name` is the first 20 UTF-8 characters plus `"…"` when the full name is longer than 20 characters.

- [ ] **Step 1: Write the failing HUD tests in `tests/test_hud.lua`**

Use the real signature `hud.payload(hud.new(), now, info)`.

- **`status carries the runner label for cops only`**
  - `hud.payload(hud.new(), 10, { active = true, role = "cop", chaseStart = 0, runnerName = "Bob" }).status.runner` deep-equals `{ name = "Bob", full = "Bob" }`.
  - With `role = "runner"`, it is `nil`.
- **`spectate carries the runner apart from the watched name`**
  - Info: `{ spectate = { name = "Alice" }, runnerName = "Bob", chaseStart = 0 }`.
  - Expected: `.spectate.name == "Alice"` and `.spectate.runner.name == "Bob"`.
- **`an empty runner name is hidden`**
  - Expected: `runnerName = ""` gives `status.runner == nil`.
- **`runnerLabel cuts at 20 characters, counting UTF-8`**
  - `hud.runnerLabel("ABCDEFGHIJKLMNOPQRSTU")` (21 characters) gives name `"ABCDEFGHIJKLMNOPQRST…"` and the full input as `full`.
  - `hud.runnerLabel("ÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄÄ")` (20 `Ä`) is unchanged.
  - 21 `Ä` gives 20 `Ä` plus `"…"`.

- [ ] **Step 2: Write the failing client tests in `tests/test_client.lua`**

First change `copInChase(env)` to `copInChase(env, overrides)`. It copies each `overrides` key into its setup table before firing `cnr_roundSetup`, and existing callers are unchanged. Call `env.fire("cnr_mode", { version = CNR_VERSION })` before any spectator assertion. Every read of `env.hud().status` happens after an `env.tick(0.2)` that follows `copInChase`. The HUD is pushed on the tick, not on release. Player names are stubbed with `env.mpPlayers[<id>] = { name = "<name>" }`.

- **`the runner label shows from the chase on`**
  - Setup: `copInChase(env, { runnerName = "Bob" })`, then tick 0.2.
  - Expected: `env.hud().status.runner.name == "Bob"`. This works because `copInChase` fires `cnr_release`, which runs `startStatus()`, and the name must survive it.
- **`the runner label follows the round`**
  - Setup: as above, then `cnr_roundEnd` with `{ reason = "cancelled" }`, then `copInChase(env, { runnerId = 3, runnerName = "Cara" })`, then tick 0.2.
  - Expected: `status.runner.name == "Cara"`.
- **`the runner label falls back to the player name`**
  - Setup: `env.mpPlayers[2] = { name = "Bob" }`, and `copInChase(env)` with no `runnerName`, then tick 0.2.
  - Expected: `status.runner.name == "Bob"`.
- **`an id-only server name falls back to the player name`**
  - Setup: `env.mpPlayers[2] = { name = "Bob" }`, and `copInChase(env, { runnerName = "2" })`, then tick 0.2.
  - Expected: `"Bob"`.
- **`the runner label hides an unknown runner and shows AI runner`**
  - `copInChase(env, { runnerName = "2" })` with no player stub, then tick 0.2, gives `status.runner == nil`.
  - In a fresh client, `copInChase(env, { runnerId = -10, runnerName = "AI runner" })`, then tick 0.2, gives `"AI runner"`.
- **`a spectator sees the runner apart from the watched car`**
  - Setup: fire `cnr_mode`, then `cnr_spectate` with `{ runnerId = 2, runnerName = "Bob", phase = "running", chaseElapsed = 25 }`, then tick 1.
  - Expected: `env.hud().spectate.runner.name == "Bob"`, and `env.hud().spectate.name` is not `nil`.
- **`the runner's own HUD has no runner label`**
  - Setup: `copInChase(env, { role = "runner", runnerName = "Bob" })`, then tick.
  - Expected: `status.runner == nil`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `$LUA tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: the new tests FAIL, with errors such as `attempt to index a nil value (field 'runner')` or `attempt to call a nil value (field 'runnerLabel')`.

- [ ] **Step 4: Implement**

- **`copsAndRobbers.lua`:**
  - Add a module local `runnerName`, and `local function runnerNameOf(d)`. It tries `d.runnerName`, then `playerName(d.runnerId)`, and returns the first that is a non-empty string not equal to `tostring(d.runnerId)`, else `nil`.
  - Set `runnerName = runnerNameOf(d)` in `onRoundSetup` and `onSpectate`.
  - Clear it only in `endRound`, never in `startStatus()`.
  - Pass `runnerName = runnerName` in the `hudfeed.update` info.
- **`hudfeed.lua`:** pass `runnerName = info.runnerName` to `hud.payload`.
- **`hud.lua`:**
  - Add `M.runnerLabel`.
  - `statusBlock` sets `status.runner = info.role == "cop" and M.runnerLabel(info.runnerName) or nil`.
  - `spectateBlock` sets `block.runner = M.runnerLabel(info.runnerName)`. The label is `nil` for a name that isn't a non-empty string.
- **`HudChase.vue`:** after the timer item and before the tag, add `<span v-if="status.runner" class="item"><BngIcon :type="<icon>" /><span>Runner: {{ status.runner.name }}</span></span>`. Pick the icon from the set `make vuecheck` checks, for example a person icon.
- **`HudSpectate.vue`:** after the "SPECTATING" item, add the same item for `spectate.runner`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `$LUA tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: `N passed, 0 failed`.

- [ ] **Step 6: Check the Vue and Lua syntax**

Run: `make vuecheck && for f in client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua; do luajit -bl $f >/dev/null || echo BAD $f; done`
Expected: vuecheck exits 0, and no `BAD` lines.

- [ ] **Step 7: Update the client traces**

Follow the trace update procedure with the allowed patterns `'\["runner"\]=\{\["full"\]="[^"]*",\["name"\]="[^"]*"\},'` and `',\["runner"\]=\{\["full"\]="[^"]*",\["name"\]="[^"]*"\}'`.
Expected: `bad 0`.

- [ ] **Step 8: Run the full suite**

Run: `make test`
Expected: exit 0.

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
  - the points that clear `lastSighting` (lines 133, 305, 558 and 705);
  - the `hudfeed.update` call.
- Modify: `client/lua/ge/extensions/copsAndRobbers/hudfeed.lua`, the parts selection (lines 216–221).
- Modify: `client/lua/ge/extensions/copsAndRobbers/hud.lua`: `statusBlock` (lines 190–193) and the `settings` table (line 273).
- Modify: `client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue` and `HudSettings.vue`.
- Modify: `probes/playtest/suites/cnr_177_displays.lua`. Its HUD reader (around line 245) matches `.info-text` ending in `· N s ago`, and the age moves to a sibling. Read the text of the whole `.hud-chase .info` item instead, so the distance and the age come from the same visible item.
- Modify: `probes/playtest/suites/cnr_lib.lua`. Add `sighting` to the expected preference table in `legacyPreferences` (around line 200) and to the reload check that compares saved preferences (around line 1394), keeping the check for unexpected keys. Also update the matching static fixture in `tests/playtest_suites_test.lua` (around line 1898).
- Test: `tests/test_client.lua`, `tests/test_hud.lua`, `tests/playtest_suites_test.lua`.
- Update: `tests/client_traces/*.txt`, by the trace update procedure.

**Interfaces:**
- Consumes: `places.at(pos)` and `places.text(result)` from Tasks 1–2, and the `copInChase(env, overrides)` helper from Task 3.
- Produces:
  - The setting `sighting` (`"place"` or `"distance"`), in `prefs` and as `payload.settings.sighting`.
  - From `hudfeed`, the info parts `{ before = string, place = { place = string, district = string|nil } }`. The table is passed through `hudfeed` unchanged.
  - In the payload, `status.info.place`, a **string**: `places.text` of that table, joined only in `hud.lua`.

- [ ] **Step 1: Write the failing HUD tests in `tests/test_hud.lua`**

- **`a place info renders as place text with its age`**
  - `hud.payload(hud.new(), 10, { active = true, role = "cop", chaseStart = 0, infoParts = { before = "Runner seen", place = { place = "Apex Fuel", district = "Sunray Logistics Park" } }, infoSeenAt = 7 })`.
  - Expected: `status.info.before == "Runner seen"`, `status.info.place == "Apex Fuel, Sunray Logistics Park"`, `status.info.dist == nil` and `status.info.age == "3 s ago"`.
- **`settings carry sighting with place as default`**
  - Expected: `payload.settings.sighting` is `"place"` for `settings = {}` and for `{ sighting = "bogus" }`, and `"distance"` for `{ sighting = "distance" }`.

- [ ] **Step 2: Write the failing client tests in `tests/test_client.lua`**

**Helper.** Add `stubZones(env, zonesFor)`.
- It sets `_G.gameplay_city = { getSites = function() return { getZonesForPosition = function(_, pos) env.zoneLookups = (env.zoneLookups or 0) + 1; return zonesFor(pos) end } end }` and `_G._tr = function(k) return k end`.
- It calls `require("copsAndRobbers/places").reset()`.
- Each test ends by setting both globals back to `nil`.
- The zones are literal-named rectangles. The Apex Fuel pair is `"Apex Fuel"` (priority 5, area 481) and `"Sunray Logistics Park"` (priority -95, area 40956). They are returned for every position unless a test says otherwise.

**Setting changes** go through `arcade.ui({ action = "setting", key = "sighting", value = ... })`, as the existing "Never clears a route left from before" test does for `route`.

**`the chase line matrix`** is table-driven. It loops over `sighting` in `{ "place", "distance" }` and `route` in `{ "always", "sight", "never" }`. Each combination boots with `bootClient({ files = { ["settings/cnr_settings.json"] = { route = <route>, sighting = <sighting> } } })` and runs `copInChase(env)` with `env.veh.pos = vec3(0,0,0)` and the Apex Fuel stub. It then fires each message below and ticks 0.2 after each:

| Message | sighting = place | sighting = distance |
|---|---|---|
| `{ live = true, route = true, pos = {x=0,y=640,z=0} }` | tag `LIVE`; info `before = "Runner"`, `place = "Apex Fuel, Sunray Logistics Park"`, `dist = nil` | tag `LIVE`; info `before = "Runner"`, `dist = "640 m"`, `after = "N"` |
| `{ live = true, route = false, pos = {x=0,y=100,z=0} }` | tag `IN SIGHT`; info `nil`, or with route `always`: `dist = "100 m"` and `place = nil` | same as place |
| `{ pos = {x=0,y=640,z=0} }` | no tag; info `before = "Runner seen"`, `place = "Apex Fuel, Sunray Logistics Park"`, `age = "0 s ago"` | no tag; `before = "Runner seen"`, `dist = "640 m"`, `after = "N"`, `age = "0 s ago"` |

The matrix also checks the lookup counts: `env.zoneLookups` is 1 after the LIVE message, still 1 after IN SIGHT (no lookup on IN SIGHT), and 2 after the last sighting.

The same loop runs three more fixtures, each in all six combinations:
- **Chase start, before any report:** tick 0.2 after `copInChase`. `status.info == nil`, `status.tag == nil`, and `status.runner` is set.
- **Single zone:** the stub returns only a literal `"Sunset Beach"` (priority -70, area 100000). LIVE with place reads `place = "Sunset Beach"`, and the last sighting reads `place = "Sunset Beach"`. Distance mode is as in the table.
- **No zone:** the stub returns `{}`. Every row reads as the distance column, in both settings.

The other tests, each with the Apex Fuel stub unless it says otherwise:

- **`switching the setting between LIVE reports changes the line at once`**
  - Setup: fire LIVE at y=640 and tick: the place shows. Set `sighting = "distance"`, move `env.veh.pos` to `vec3(0,100,0)`, and tick 0.2 with no new message.
  - Expected: `info.dist == "640 m"` (the stored distance, not 540 m) and `info.place == nil`. After setting `"place"` and ticking, the place shows again.
- **`switching the setting on a last sighting changes the line at once`**
  - Setup: a last sighting with place, then set `"distance"` and tick.
  - Expected: `info.dist == "640 m"` and `info.age` still set. Set `"place"` and the place returns.
- **`a LIVE place disappears on IN SIGHT`**
  - Setup: LIVE with place, then `{ live = true, route = false }`.
  - Expected: `info == nil`.
- **`the place survives losing the cop's car`**
  - Setup: a last sighting with place, then `_G.getPlayerVehicle = function() return nil end` (restore it after), and tick.
  - Expected: `info.place` is still set.
- **`a new round forgets the place`**
  - Setup: a last sighting with place, then `cnr_roundEnd` with `{ reason = "cancelled" }`, then `copInChase(env)`, then tick.
  - Expected: `info == nil`.
- **`an old settings file defaults to place`**
  - Setup: `bootClient({ files = { ["settings/cnr_settings.json"] = { route = "sight" } } })`, then fire `cnr_mode` and tick.
  - Expected: `env.hud().settings.sighting == "place"`. After any setting write, `env.written["settings/cnr_settings.json"].sighting == "place"`.
- **`a saved Distance choice survives a restart`**
  - Setup: boot, `cnr_mode`, set `sighting = "distance"`, and read the written settings file. Boot a new client with that file as its `files` entry, then `cnr_mode` and tick.
  - Expected: `settings.sighting == "distance"`.

- [ ] **Step 3: Run the tests to verify they fail**

Run: `$LUA tests/run.lua tests/test_hud.lua tests/test_client.lua`
Expected: the new tests FAIL. For example: `expected Apex Fuel, Sunray Logistics Park, got nil`.

- [ ] **Step 4: Implement**

- **`copsAndRobbers.lua`:**
  - `local places = require("copsAndRobbers/places")`.
  - Declare `sighting = { default = "place", choices = { place = true, distance = true } }` next to `route`.
  - Add a module local `livePlace`, cleared everywhere `lastSighting` is cleared.
  - In `onLastSeen`:
    - set `livePlace = nil` at the top;
    - after `target` is built, when `d.live and not inSight`, set `livePlace = places.at(target)`, passing the `vec3` itself;
    - for a last sighting, set `lastSighting = { pos = target, at = clock, place = places.at(target) }`.
  - Pass `livePlace = livePlace` in the `hudfeed.update` info.
- **`hudfeed.lua`**, replacing lines 216–218:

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
  - In `statusBlock`, when `p.place` is set, `status.info = { before = p.before, place = places.text(p.place) }`. Otherwise it is as today. Keep `age` when `infoSeenAt` is a number. Require `copsAndRobbers/places`.
  - In `settings`, add `sighting = prefs.sighting == "distance" and "distance" or "place"`.
- **`HudChase.vue`:** keep the age out of the clipped text.
  - Inside `.info-text`, after the `before` span, add `<span v-if="status.info.place">{{ (status.info.before ? ' ' : '') + 'near ' + status.info.place }}</span>`.
  - Move the age span out of `.info-text`, to a sibling right after it inside the `.info` item: `<span v-if="status.info.age" class="info-age">{{ '· ' + status.info.age }}</span>`, with `.info-age { flex: 0 0 auto; white-space: nowrap; }`.
  - `.info-text` keeps its `overflow: hidden; text-overflow: ellipsis` and gets `white-space: nowrap`, so a long place shortens with "…" while the age stays visible.
  - `.chase-top` changes from `flex-wrap: wrap` to `flex-wrap: nowrap`, and `.info` from `flex: 0 1 auto` to `flex: 1 1 0` (keeping `min-width: 0`). The info item then takes the remaining width of the one row and shrinks, rather than wrapping to a second row.
  - No `title` attributes: the HUD root has `pointer-events: none`, so a tooltip can't be hovered. The ellipsis is the behaviour.
- **`HudSettings.vue`:** after the "Route to the runner" row, add a row with the same markup:
  - name `Runner's position`, description `As a cop`;
  - `const SIGHTINGS = [{ value: "place", label: "Place name" }, { value: "distance", label: "Distance" }]`;
  - accent `ACCENTS.main` when `(settings.sighting || 'place') === c.value`;
  - `@click="emit('setting', 'sighting', c.value)"`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `$LUA tests/run.lua tests/test_hud.lua tests/test_client.lua tests/test_places.lua`
Expected: `N passed, 0 failed`.

- [ ] **Step 6: Check the Vue and Lua syntax**

Run: `make vuecheck && for f in client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua; do luajit -bl $f >/dev/null || echo BAD $f; done`
Expected: exit 0, and no `BAD` lines.

- [ ] **Step 7: Update the client traces**

Follow the trace update procedure with the allowed patterns `'\["sighting"\]="place",'` and `',\["sighting"\]="place"'`. Result payloads have no `settings` and must not change.
Expected: `bad 0`.

- [ ] **Step 8: Run the full suite**

Run: `make test && make vuecheck`. `make test` includes `tests/playtest_suites_test.lua`, so the updated `cnr_177_displays` reader and the reload preferences are checked statically too.
Expected: both exit 0.

- [ ] **Step 9: Commit**

```bash
git add client/lua/ge/extensions/copsAndRobbers.lua client/lua/ge/extensions/copsAndRobbers/hudfeed.lua client/lua/ge/extensions/copsAndRobbers/hud.lua client/ui/modules/apps/CopsAndRobbersHud/HudChase.vue client/ui/modules/apps/CopsAndRobbersHud/HudSettings.vue probes/playtest/suites/cnr_177_displays.lua probes/playtest/suites/cnr_lib.lua tests/playtest_suites_test.lua tests/test_hud.lua tests/test_client.lua tests/client_traces
git commit -m "feat: name the runner's position by map zone, with a setting (#134)"
```

---

### Task 5: The `cnr_chase_names` playtest suite

This task replaces manual in-game checks. The coordinator runs the suite with `ARCADE_BASE=<arcade-base checkout> make playtest SUITE=cnr_chase_names SHA=<head>`. The tooling stages the test server, starts the maintainer's game and the guest clients, and writes `.playtest/cnr_chase_names-…/report.txt` with screenshots. Nobody plays. The suite has no `h.ask` steps.

**Files:**
- Create: `probes/playtest/suites/cnr_chase_names.lua`
- Create: `probes/playtest/suites/cnr_chase_names.clients.json` containing `{"you":"own","runner":"extra","cop":"extra"}`
- Modify: `tests/playtest_suites_test.lua`. Add `"cnr_chase_names"` to `suiteNames` (line 296) and add a load test in the style of the `cnr_177_displays` one (line 681).

**Interfaces:**
- Consumes: the rendered HUD from Tasks 3–4 (`.hud-chase`, `.hud-spectate`, the runner item, `.info`, `.info-text` and `.info-age`), the setting `sighting` through `arcade.ui`, and `require("copsAndRobbers/places").at`.
- Model: `probes/playtest/suites/cnr_177_displays.lua` and its helpers in `cnr_lib.lua`. Use them to start a round, move cars (`move`), read the DOM (`readDom`), signal between roles, sit out (`sitOut`) and restore state in `cleanup`. Copy their patterns; don't invent new transport.

**Preconditions and state (role `you`):**
- **First step:** the level must be `west_coast_usa`, or the run FAILs fatally with "stage the test server on West Coast USA". The suite never switches maps while the guests are connected. The coordinator sets the test server's map before the run.
- **Save and restore:** save the player's `sighting` preference and `uiUnitLength`, then set `sighting = "place"` (through `arcade.ui`) and metric units, as `cnr_177_displays` does for units. Restore both in `steps.cleanup` on every exit.
- **Expected names:** build each expected place from the game's own translations (`_tr("levels.west_coast_usa.zones.chinatown") .. ", " .. _tr("levels.west_coast_usa.zones.north_belasco")`), so the run doesn't depend on the game language.

**Sightings are delivered, not driven.** The server's sight path doesn't change in this work, and `cnr_177_displays` already covers it. To make each named point reproducible, the suite delivers `cnr_lastSeen` messages to its own client with the existing `deliver` helper (`TriggerClientEvent`), at the fixture positions, during a real round. Both round cars stay parked far apart, out of sight, as `cnr_177_displays` parks them. The suite asserts that no server `cnr_lastSeen` arrives between a delivered message and its reading. If one does, it re-delivers once, then FAILs.

**Required checks**, each a named step that PASSes or FAILs. "Point" means a fixture point from `tests/zone_fixture.lua`.

1. **The engine** (role `you`, before the round):
   - `gameplay_city.getSites()` is non-nil without calling `loadSites`. If it is nil, NOTE it and check that `places.at` still answers.
   - `places.at(vec3(<point>))` for `apex_fuel_sunray`, `chinatown`, `pit_lane` and `road_crossing` gives the fixture's places, compared through `_tr`.
   - Time 100 lookups with `os.clock()`: PASS under 1 ms each.
2. **The round:** start a round as `cnr_177_displays` does, with `you` as cop, `runner` as runner and `cop` sitting out.
   - PASS when `.hud-chase` shows `Runner: <runner's name>`, where the name is the `runnerName` from the `cnr_roundSetup` event the suite listened to.
3. **LIVE:**
   - Deliver `{ live = true, route = true, pos = <chinatown point> }`.
   - PASS when the `.hud-chase .info` text is `Runner near <Chinatown, North Belasco>`.
4. **Last seen:**
   - Deliver `{ pos = <chinatown point> }`.
   - PASS when the info text is `Runner seen near <…>` and `.info-age` reads `· N s ago`, with N counting up over two reads.
5. **The setting:**
   - Set `sighting = "distance"`.
   - PASS when the info text, with no new delivery, matches `^Runner seen [%d.,]+ k?m [NESW]+`.
   - Set it back to `place`.
6. **Width:**
   - Deliver a last sighting at the `pit_lane` point.
   - Through the DOM bridge, set `.hud-chase`'s `max-width` to `30rem`, enough to force the ellipsis. Then read one numeric verdict, computed in JavaScript, that is true when all of these hold:
     - the role chip and every `.item` in `.chase-top` share one `offsetTop`;
     - `.info-text`'s `scrollWidth > clientWidth` (truncated);
     - `.info-age`'s rectangle lies inside `.chase-top`'s rectangle.
   - Remove the style. Take one screenshot before removing it.
7. **Spectator:**
   - End the round. `you` sits out (`sitOut(true)`), then `runner` and `cop` play a round started by `you` through the panel.
   - On `you`, add two distinct steps: `h.on("you", h.input("spectate next 1", "switch_next_vehicle"))` and `h.on("you", h.input("spectate next 2", "switch_next_vehicle"))`. Each is followed by a DOM read returning one numeric verdict, true when the `.hud-spectate` runner item reads `Runner: <runner name>`.
   - Also record the watched label after each switch. PASS when it changed at least once.
   - Screenshot once.
8. **Other maps, last** (role `you`, after the rounds end and `sitOut(false)`):
   - Load Italy in local freeroam, as `cnr_mapchange` does. The session ends there, and the run doesn't return to the server.
   - Check that `places.at(vec3(172.6, -292.7, 200.4))` gives Lucera with Island Center, compared through `_tr`.
   - Load Industrial. `places.at` at the player's position returns `nil` without errors.
   - Cleanup restores the preferences and leaves the game in freeroam. The conductor closes it.

- [ ] **Step 1: Write the static test first**

In `tests/playtest_suites_test.lua`, add `"cnr_chase_names"` to `suiteNames`. Add a load test that loads the suite with the file's existing `loadSuite(name, env)` and asserts that every check name above is a step.

- [ ] **Step 2: Run it to verify it fails**

Run: `$LUA tests/playtest_suites_test.lua`
Expected: FAIL, because `probes/playtest/suites/cnr_chase_names.lua` is missing.

- [ ] **Step 3: Write the suite and its clients file**

- [ ] **Step 4: Run the static test and the full suite**

Run: `$LUA tests/playtest_suites_test.lua && make test`
Expected: both exit 0.

- [ ] **Step 5: Commit**

```bash
git add probes/playtest/suites/cnr_chase_names.lua probes/playtest/suites/cnr_chase_names.clients.json tests/playtest_suites_test.lua
git commit -m "test: playtest suite for runner names and named places (#150, #134)"
```

---

## After the tasks (coordinator, not an implementer task)

1. **Whole-branch checks:** run `make test`, `make vuecheck`, `make package` and `make privacy` on the branch head.
2. **Release branch:** from the maintainer's checkout of `develop`, run `make version V=2.19.1 FROM=main`. Open the PR from `feature/chase-line-names` into `release/2.19.1` with `Fixes #150` and `Fixes #134`, labelled `needs-playtest`.
3. **Final review:** Codex and Claude review the whole branch diff in parallel. Fix their findings, then move the cards to Review.
4. **Playtest:** check that `.testserver/ServerConfig.toml` has West Coast USA as its map (set it if not). Tell the maintainer, because the run closes and restarts their game. Then run `ARCADE_BASE=~/Projects/beammp-arcade-base make playtest SUITE=cnr_chase_names SHA=<head>`, read `report.txt` and the screenshots, and record the staged SHA with `scripts/board move <n> playtest --staged <head>`. Report the result to the maintainer. `board result` needs their word.
5. **Release and deploy:** merge the feature PR, then the release PR, with the maintainer's go. Merge **Sync main into develop**. After the maintainer's explicit go, deploy, then check the server log for `Cops and Robbers 2.19.1 loaded` and no Lua errors.
