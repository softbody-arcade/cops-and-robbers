#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I - <<'PY'
import re
from pathlib import Path
from tempfile import TemporaryDirectory


game_words = {"runner", "runners", "cop", "cops", "heli", "helis", "helicopter", "helicopters"}
game_stems = ("runner", "heli")
camel_boundary = re.compile(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])")
allowed_names = re.compile(
    r"\b(?:cnr_(?:sky|lightningPositions|lightningClock|precipitation|rain_sound|"
    r"trafficStart|roundCars|trafficCars|spectate|parkBystanderCars|hiding|lightning_flash|lightning|locked|resetKey|parts|lightbar)|cnrLightningBoltRod|cnrOrig|cnrLightSync|"
    r"cnr_(?:clientFault|restorePersonal(?:Ready)?|myVehicle|vehicleRegistration|vehicleReport)|cnr_session(?:Hello|Challenge|Offer|Ack|Restart|Resync|Snapshot|Changed)|cnr_mode|_cnr|cnrAutoPlaced|[Cc]opsAndRobbers(?:Hud|Announcements|HowToPlay|Panel|Leaderboard)|"
    r"settings/cnr_(?:app_placements|help_seen)\.json)\b|^settings/cnr_settings\.json$|^/settings/cnr_vehicle_modes\.json$"
)
allowed_lock_notices = {
    "Teleporting is disabled during a Cops and Robbers round",
    "You can't spawn a car while watching the AI",
    "You can't remove a car while watching the AI",
}
allowed_object_names = re.compile(r"cnr_(?:lightning_bolt_(?:[0-9]+_[0-9]+)?|thunder_[0-9]*)")
art_paths = re.compile(r"""(["'])(/art/(?:shapes/cnrLightning|sound/cnr)/[\w./-]*)\1""")
lua_literals = re.compile(r"""\[(=*)\[.*?\]\1\]|--[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'""", re.S)
game_declaration = re.compile(r"(?:\A|\n)local GAME_EXTENSION = \Z")
game_constant_use = re.compile(r"(?:^local GAME_EXTENSION = \"\"[ \t]*$|[(,][ \t]*GAME_EXTENSION[ \t]*(?=[,)]))", re.M)
require_forbidden = r"""\brequire\b[\s(,]*(?:["']|\[=*\[)"""


def mask_manager_argument(match):
    if match[0][1:-1] != "copsAndRobbers":
        return match[0]
    if game_declaration.search(match.string, 0, match.start()) and re.match(r"[ \t]*(?:\n|\Z)", match.string[match.end():]):
        return '""'
    return match[0]


def mask_allowed_literal(match):
    literal = match[0]
    if literal[0] not in ('"', "'"):
        return literal
    value = literal[1:-1]
    if allowed_names.fullmatch(value) or allowed_object_names.fullmatch(value) or value in allowed_lock_notices:
        return " "
    path = art_paths.fullmatch(literal)
    if path and ".." not in path[2].split("/"):
        return " "
    return literal


def check_file(path, side, names, manager=False):
    source = path.read_text()
    forbidden = {"server": "cnr", "client": "copsAndRobbers", "game": "arcade/"}[side]
    errors = []
    for match in re.finditer(require_forbidden + forbidden, source):
        line = source.count("\n", 0, match.start()) + 1
        errors.append(f"{path}:{line}: require of {forbidden} module")

    if not names:
        return errors
    if manager:
        source = lua_literals.sub(mask_manager_argument, source)
        uses = game_constant_use.sub(" ", source)
        for match in re.finditer(r"\bGAME_EXTENSION\b", uses):
            line = uses.count("\n", 0, match.start()) + 1
            errors.append(f"{path}:{line}: game name constant outside a call argument")
    for number, line in enumerate(source.splitlines(), 1):
        remaining = lua_literals.sub(mask_allowed_literal, line)
        if re.search("cnr", allowed_names.sub(" ", remaining), re.IGNORECASE):
            errors.append(f"{path}:{number}: unlisted cnr name: {line.strip()}")
        for identifier in re.findall(r"[A-Za-z]+", remaining):
            words = [word.lower() for word in camel_boundary.split(identifier)]
            if any(word in game_words or word.startswith(game_stems) for word in words):
                errors.append(f"{path}:{number}: game word in {identifier}")
    return errors


with TemporaryDirectory() as directory:
    cases = [
        ("apps.lua", 'local app, dir = "copsAndRobbersHud", "CopsAndRobbersHud"', True, "app id and folder"),
        ("apps.lua", 'local paths = { "settings/cnr_app_placements.json", "settings/cnr_help_seen.json" }', True, "app settings paths"),
        ("placement.lua", "return app.settings.cnrAutoPlaced == true", True, "layout marker"),
        ("apps.lua", 'local dir = "CopsAndRobbersHudExtra"', False, "unlisted app folder"),
        ("apps.lua", 'local file = "settings/cnr_help_seen_backup.json"', False, "unlisted app settings path"),
        ("tags.lua", 'log("E", "cnr_hiding", "minimap draw failed")', True, "tags log name"),
        ("tags.lua", 'log("E", "cnr_hiding_extra", "minimap draw failed")', False, "unlisted tags log name"),
        ("sky.lua", "local lastRunnerPos = nil", False, "lastRunnerPos"),
        ("sky.lua", "local deepcopy, scope", True, "deepcopy and scope"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"\nextensions.load(GAME_EXTENSION)', True, "manager game name constant"),
        ("sky.lua", 'local GAME_EXTENSION = "copsAndRobbers"', False, "game name constant outside manager"),
        ("arcade.lua", 'extensions.isExtensionLoaded("copsAndRobbers")', False, "game name outside the constant"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"; log("copsAndRobbers")', False, "game name beside the constant"),
        ("arcade.lua", """local text = 'local GAME_EXTENSION = "copsAndRobbers"'""", False, "game name in text"),
        ("sky.lua", 'log("cnr_sky", "cnr_skyExtra")', False, "unlisted cnr name beside allowed name"),
        ("prefs.lua", 'local FILE = "settings/cnr_settings.json"', True, "settings file path"),
        ("carModes.lua", 'local FILE = "/settings/cnr_vehicle_modes.json"', True, "vehicle modes file path"),
        ("carModes.lua", 'local FILE = "settings/cnr_vehicle_modes.json"', False, "vehicle modes file path without leading slash"),
        ("prefs.lua", 'local FILE = "settings/cnr_settings.json.bak"', False, "unlisted settings file path"),
        ("sky.lua", 'local s = "/art/sound/cnr/thunder_1.ogg"', True, "listed art path"),
        ("sky.lua", 'local s = "/art/sound/cnr/../../x/cnrSecret.lua"', False, "art path leaving its folder"),
        ("sky.lua", 'log("cnr_lightning_bolt_2_1", "cnr_thunder_1")', True, "generated object name literals"),
        ("spectate.lua", 'log("W", "cnr_spectate", "parked car")', True, "spectate log tag"),
        ("arcade.lua", 'registerEvent("cnr_parkBystanderCars", handler)', True, "bystander parking event"),
        ("net.lua", 'sendScoped("cnr_clientFault", payload, scope, current)', True, "client fault event"),
        ("arcade.lua", 'net.on("cnr_restorePersonalReady", handler)', True, "personal restore receipt"),
        ("arcade.lua", 'registerEvent("cnr_vehicleRegistration", handler)', True, "vehicle registration"),
        ("cars.lua", 'net.send("cnr_myVehicle", payload, scope)', True, "vehicle replacement"),
        ("net.lua", 'sendScoped("cnr_vehicleReport", payload, scope, current)', True, "scoped vehicle report"),
        ("net.lua", 'sendScoped("cnr_clientFaultExtra", payload, scope, current)', False, "unlisted fault event"),
        ("spectate.lua", 'log("W", "cnr_spectateExtra", "parked car")', False, "unlisted spectate log tag"),
        ("locks.lua", 'local groups = { "cnr_locked", "cnr_resetKey", "cnr_parts", "cnr_lightbar" }', True, "lock groups"),
        ("locks.lua", 'local patch = "if cnrOrig then cnrOrig = nil end"', True, "recovery patch global"),
        ("lights.lua", 'local patch = "{ cnrLightSync = 1 }"', True, "light sync key"),
        ("lights.lua", 'local patch = "{ cnrLightSyncExtra = 1 }"', False, "unlisted light sync key"),
        ("locks.lua", 'local patch = "if cnrOrigExtra then cnrOrigExtra = nil end"', False, "unlisted recovery patch global"),
        ("locks.lua", """notify("Teleporting is disabled during a Cops and Robbers round", "You can't spawn a car while watching the AI", "You can't remove a car while watching the AI")""", True, "lock notices"),
        ("locks.lua", 'notify("Teleporting is disabled during a Cops and Robbers round today")', False, "unlisted lock notice"),
        ("sky.lua", "local HELIState", False, "game word in an acronym"),
        ("sky.lua", "local runners, helipad, runnerpos", False, "plural and joined game words"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"\nprotectedCleanup(f, GAME_EXTENSION, true)', True, "game name constant as a call argument"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"\nlocal hud = require(GAME_EXTENSION .. "/hud")', False, "game name constant built into a module name"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"\nlocal g = _G[GAME_EXTENSION]', False, "game name constant as a table key"),
    ]
    for filename, source, valid, label in cases:
        path = Path(directory) / filename
        path.write_text(source)
        errors = check_file(path, "client", True, manager=filename == "arcade.lua")
        if (not errors) != valid:
            raise SystemExit(f"FAIL self-test: {label}: {errors}")
        print(f"ok   self-test: {'accepted' if valid else 'rejected'} {label}")

    path = Path(directory) / "traffic.lua"
    path.write_text('log("cnr_trafficCars", runnerState)')
    errors = check_file(path, "client", True)
    if len(errors) != 1 or not errors[0].endswith("game word in runnerState"):
        raise SystemExit(f"FAIL self-test: game word beside allowed traffic event: {errors}")
    print("ok   self-test: rejected game word beside allowed traffic event")

    path.write_text("local cnr_thunder_runnerState = 1")
    errors = check_file(path, "client", True)
    if not any(error.endswith("game word in runnerState") for error in errors):
        raise SystemExit(f"FAIL self-test: game word in a thunder-prefixed identifier: {errors}")
    print("ok   self-test: rejected game word in a thunder-prefixed identifier")

    path = Path(directory) / "game.lua"
    path.write_text("return arcade.conditions.units.read()")
    if errors := check_file(path, "game", False):
        raise SystemExit(f"FAIL self-test: game service read: {errors}")
    print("ok   self-test: accepted game service read")

    for side, prefix in (("server", "cnr."), ("client", "copsAndRobbers/"), ("game", "arcade/")):
        for form in ('require("{m}")', "require(\n  '{m}')", 'require "{m}"', 'pcall(require, "{m}")',
                     'require(("{m}"))', "require[[{m}]]"):
            path = Path(directory) / "service.lua"
            source = "return " + form.format(m=prefix + "sky")
            path.write_text(source)
            if not check_file(path, side, False):
                raise SystemExit(f"FAIL self-test: {side} require: {source}")
        print(f"ok   self-test: rejected {side} requires in six forms")


server = Path("server/CopsAndRobbers/arcade")
client = Path("client/lua/ge/extensions/arcade")
game = client.with_name("copsAndRobbers")
manager = client.with_suffix(".lua")

client_modules = sorted(client.rglob("*.lua"))
game_modules = sorted(game.rglob("*.lua"))
for folder, modules in ((client, client_modules), (game, game_modules)):
    if not modules:
        raise SystemExit(f"{folder}: no Lua modules found")

errors = check_file(manager, "client", True, manager=True)
moved_server_modules = {server / (name + ".lua") for name in "sky weather climate strikeSchedule conditions".split()}
for path in sorted(moved_server_modules.union(server.rglob("*.lua"))):
    errors.extend(check_file(path, "server", path in moved_server_modules))
for path in client_modules:
    errors.extend(check_file(path, "client", True))
for path in [game.with_suffix(".lua"), *game_modules]:
    errors.extend(check_file(path, "game", False))
if errors:
    raise SystemExit("\n".join(errors))
print("ok   moved condition names and arcade module dependencies")
PY
