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
    r"trafficStart|roundCars|trafficCars|lightning_flash|lightning_bolt_\w*|thunder_\w*|lightning)|cnrLightningBoltRod)\b"
)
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


def mask_art_path(match):
    return match[0] if ".." in match[2].split("/") else " "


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
        remaining = allowed_names.sub(" ", art_paths.sub(mask_art_path, line))
        if re.search("cnr", remaining, re.IGNORECASE):
            errors.append(f"{path}:{number}: unlisted cnr name: {line.strip()}")
        for identifier in re.findall(r"[A-Za-z]+", remaining):
            words = [word.lower() for word in camel_boundary.split(identifier)]
            if any(word in game_words or word.startswith(game_stems) for word in words):
                errors.append(f"{path}:{number}: game word in {identifier}")
    return errors


with TemporaryDirectory() as directory:
    cases = [
        ("sky.lua", "local lastRunnerPos = nil", False, "lastRunnerPos"),
        ("sky.lua", "local deepcopy, scope", True, "deepcopy and scope"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"\nextensions.load(GAME_EXTENSION)', True, "manager game name constant"),
        ("sky.lua", 'local GAME_EXTENSION = "copsAndRobbers"', False, "game name constant outside manager"),
        ("arcade.lua", 'extensions.isExtensionLoaded("copsAndRobbers")', False, "game name outside the constant"),
        ("arcade.lua", 'local GAME_EXTENSION = "copsAndRobbers"; log("copsAndRobbers")', False, "game name beside the constant"),
        ("arcade.lua", """local text = 'local GAME_EXTENSION = "copsAndRobbers"'""", False, "game name in text"),
        ("sky.lua", 'log("cnr_sky", "cnr_skyExtra")', False, "unlisted cnr name beside allowed name"),
        ("sky.lua", 'local s = "/art/sound/cnr/thunder_1.ogg"', True, "listed art path"),
        ("sky.lua", 'local s = "/art/sound/cnr/../../x/cnrSecret.lua"', False, "art path leaving its folder"),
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
manager = client.with_suffix(".lua")
errors = check_file(manager, "client", True, manager=True)
for folder, side, modules in (
    (server, "server", "sky weather climate strikeSchedule conditions"),
    (client, "client", None),
):
    if modules is None:
        moved = set(folder.rglob("*.lua"))
    else:
        moved = {folder / (name + ".lua") for name in modules.split()}
    for path in sorted(moved.union(folder.rglob("*.lua"))):
        errors.extend(check_file(path, side, path in moved))
game = client.with_name("copsAndRobbers")
for path in [game.with_suffix(".lua"), *sorted(game.rglob("*.lua"))]:
    errors.extend(check_file(path, "game", False))
if errors:
    raise SystemExit("\n".join(errors))
print("ok   moved condition names and arcade module dependencies")
PY
