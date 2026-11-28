#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

package=dist/Server/CopsAndRobbers
plugins=testserver/Resources/Server
installed=$plugins/CopsAndRobbers
mkdir -p "$package/arcade" "$package/cnr" dist/Client "$plugins/OtherPlugin"
touch dist/Client/CopsAndRobbers.zip "$plugins/OtherPlugin/main.lua"
printf '%s\n' '{"port": 1}' > "$package/config.json"
printf '%s\n' 'return true' > "$package/main.lua"

install_server() {
    make -s -f "$repo/Makefile" -o package install-server SERVER=testserver
}

install_server
cmp "$package/config.json" "$installed/config.json"
cmp "$package/main.lua" "$installed/main.lua"

mkdir -p "$installed/data" "$installed/cnr/data"
touch "$installed/old.lua" "$installed/arcade/config.json" "$installed/cnr/data/x"
printf '%s\n' '{"port": 12345}' > "$installed/config.json"
recovery_files=(config.json.corrupt-20261128-101500 config.json.tmp config.json.bak)
for file in "${recovery_files[@]}"; do
    printf '%s\n' "$file" > "$installed/$file"
done
printf '%s\n' 'player score' > "$installed/data/scores"
install_server

failures=0
check() {
    if ! "${@:2}"; then
        printf 'FAIL: %s\n' "$1" >&2
        failures=$((failures + 1))
    fi
}
check 'stale old.lua survived install-server' test ! -e "$installed/old.lua"
check 'packaged config.json was not installed' cmp -s "$package/config.json" "$installed/config.json"
for file in "${recovery_files[@]}"; do
    check "lost recovery file $file" grep -Fxq "$file" "$installed/$file"
done
check 'installed data was lost' grep -Fxq 'player score' "$installed/data/scores"
check 'stale nested config.json survived' test ! -e "$installed/arcade/config.json"
check 'stale nested data survived' test ! -e "$installed/cnr/data"
check 'another server plugin was removed' test -f "$plugins/OtherPlugin/main.lua"

rm -rf "$installed/data"
mkdir "$tmp/shared-data"
ln -s "$tmp/shared-data" "$installed/data"
install_server
check 'data symlink was removed' test -L "$installed/data"
rm -f "$installed/config.json"
printf '%s\n' 'last good config' > "$installed/config.json.saving-backup"
if install_server > "$tmp/out" 2>&1; then
    check 'install-server ran over a stranded config.json.saving-backup' false
fi
check 'install-server replaced a missing config.json beside its recovery file' test ! -e "$installed/config.json"
check 'the recovery file changed' grep -Fxq 'last good config' "$installed/config.json.saving-backup"
check 'the refusal does not name the recovery file' grep -Fq 'config.json.saving-backup' "$tmp/out"
check 'the refusal does not say to copy the restored config into the snapshot' grep -Fq 'copy that file to server/CopsAndRobbers/config.json in the snapshot' "$tmp/out"
cp "$installed/config.json.saving-backup" "$tmp/recovered"

snapshot="$tmp/snap shot"
mkdir -p "$snapshot/server/CopsAndRobbers" "$snapshot"/client/{scripts,lua,mod_info,ui,art}
touch "$snapshot/client/lua/stub.lua"
printf '%s\n' 'return true' > "$snapshot/server/CopsAndRobbers/main.lua"
printf '%s\n' '{"port": 1}' > "$snapshot/server/CopsAndRobbers/config.json"
mv "$installed/config.json.saving-backup" "$installed/config.json"
cp "$installed/config.json" "$snapshot/server/CopsAndRobbers/config.json"
make -s -C "$snapshot" -f "$repo/Makefile" install-server SERVER="$tmp/testserver" > /dev/null
check 'the recovered config did not survive the install' cmp -s "$tmp/recovered" "$installed/config.json"
(( failures == 0 )) || exit 1
printf 'install-server: all checks passed\n'
