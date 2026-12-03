#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

archive=dist/Client/CopsAndRobbers.zip
entries=$(unzip -Z1 "$archive")
extensions=lua/ge/extensions
failed=0
for module in world traffic tags locks spectate cars carModes carUtil prefs lights apps placement game clock resets; do
    path="$extensions/arcade/$module.lua"
    if ! grep -Fxq -- "$path" <<< "$entries"; then
        printf '%s is missing %s\n' "$archive" "$path" >&2
        failed=1
    fi
done
for module in traffic hiding inputs spectator modes playerSettings apps placement; do
    path="$extensions/copsAndRobbers/$module.lua"
    if grep -Fxq -- "$path" <<< "$entries"; then
        printf '%s still contains %s\n' "$archive" "$path" >&2
        failed=1
    fi
done
if (( failed )); then exit 1; fi
printf 'Client ZIP contains the arcade services and excludes the moved game modules\n'
