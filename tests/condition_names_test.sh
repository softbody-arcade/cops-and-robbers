#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I - <<'PY'
import re
from pathlib import Path
from tempfile import TemporaryDirectory


game_words = {"runner", "cop", "cops", "heli", "helicopter"}
camel_boundary = re.compile(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])")
allowed_names = re.compile(
    r"\b(?:cnr_(?:sky|lightningPositions|lightningClock|precipitation|rain_sound|"
    r"lightning_flash|lightning_bolt_\w*|thunder_\w*|lightning)|cnrLightningBoltRod)\b"
)
art_paths = re.compile(r"""(["'])(/art/(?:shapes/cnrLightning|sound/cnr)/[\w./-]*)\1""")
lua_literals = re.compile(r"""\[(=*)\[.*?\]\1\]|--[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'""", re.S)
extension_call = re.compile(
    r"(?<![\w.:])(?:extensions\.(?:load|unload|isExtensionLoaded)\s*\(|"
    r"pcall\s*\(\s*extensions\.unload\s*,|setExtensionUnloadMode\s*\()\s*\Z"
)
cache_prefix = re.compile(
    r"\bfor\s+(?P<key>\w+)\s+in\s+pairs\s*\(\s*package\.loaded\s*\)\s+do\s+"
    r"if\s+(?P=key):find\s*\(\s*\Z"
)


def mask_manager_argument(match):
    value = match[0][1:-1]
    if value == "copsAndRobbers":
        context = extension_call
    elif value == "^copsAndRobbers":
        context = cache_prefix
    else:
        return match[0]
    if context.search(match.string, 0, match.start()) and re.match(r"\s*[,)]", match.string[match.end():]):
        return '""'
    return match[0]


def mask_art_path(match):
    return match[0] if ".." in match[2].split("/") else " "


def check_file(path, side, names, manager=False):
    source = path.read_text()
    forbidden = "cnr" if side == "server" else "copsAndRobbers"
    errors = []
    for match in re.finditer(r"""\brequire\s*(?:\(\s*)?["']""" + forbidden, source):
        line = source.count("\n", 0, match.start()) + 1
        errors.append(f"{path}:{line}: require of {forbidden} module")

    if not names:
        return errors
    if manager:
        source = lua_literals.sub(mask_manager_argument, source)
    for number, line in enumerate(source.splitlines(), 1):
        remaining = allowed_names.sub(" ", art_paths.sub(mask_art_path, line))
        if re.search("cnr", remaining, re.IGNORECASE):
            errors.append(f"{path}:{number}: unlisted cnr name: {line.strip()}")
        for identifier in re.findall(r"[A-Za-z]+", line):
            if any(word.lower() in game_words for word in camel_boundary.split(identifier)):
                errors.append(f"{path}:{number}: game word in {identifier}")
    return errors


with TemporaryDirectory() as directory:
    cases = [
        ("sky.lua", "local lastRunnerPos = nil", False, "lastRunnerPos"),
        ("sky.lua", "local deepcopy, scope", True, "deepcopy and scope"),
        ("arcade.lua", 'extensions.isExtensionLoaded("copsAndRobbers")', True, "manager extension lookup"),
        ("sky.lua", 'extensions.isExtensionLoaded("copsAndRobbers")', False, "extension lookup outside manager"),
        ("arcade.lua", 'extensions.load("copsAndRobbers"); log("copsAndRobbers")', False, "game name outside call"),
        ("arcade.lua", """local text = 'extensions.load("copsAndRobbers")'""", False, "game name in text"),
        ("sky.lua", 'log("cnr_sky", "cnr_skyExtra")', False, "unlisted cnr name beside allowed name"),
    ]
    for filename, source, valid, label in cases:
        path = Path(directory) / filename
        path.write_text(source)
        errors = check_file(path, "client", True, manager=filename == "arcade.lua")
        if (not errors) != valid:
            raise SystemExit(f"FAIL self-test: {label}: {errors}")
        print(f"ok   self-test: {'accepted' if valid else 'rejected'} {label}")

    for side, module in (("server", "cnr.sky"), ("client", "copsAndRobbers/sky")):
        path = Path(directory) / "service.lua"
        path.write_text(f"return require(\n  '{module}')")
        if not check_file(path, side, False):
            raise SystemExit(f"FAIL self-test: {side} require")
        print(f"ok   self-test: rejected {side} require")


server = Path("server/CopsAndRobbers/arcade")
client = Path("client/lua/ge/extensions/arcade")
manager = client.with_suffix(".lua")
errors = check_file(manager, "client", True, manager=True)
for folder, side, modules in (
    (server, "server", "sky weather climate strikeSchedule conditions"),
    (client, "client", "sky skyChanges rain surfaces wind lightning lightningScene strikes "
                       "strikeClock thunderClips streetLights units roof"),
):
    moved = {folder / (name + ".lua") for name in modules.split()}
    for path in sorted(moved.union(folder.rglob("*.lua"))):
        errors.extend(check_file(path, side, path in moved))
if errors:
    raise SystemExit("\n".join(errors))
print("ok   moved condition names and arcade module dependencies")
PY
