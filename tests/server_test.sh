#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/repo/scripts" "$tmp/bin"
cp "$root/scripts/server" "$tmp/repo/scripts/server" 2>/dev/null || :
cat > "$tmp/bin/systemctl" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOG"
case "$2" in is-active) test -f "$STATE/$3" ;; stop) rm -f "$STATE/$3" ;; esac
STUB
cat > "$tmp/bin/systemd-run" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOG"
touch "$STATE/${2#--unit=}"
STUB
cat > "$tmp/bin/tail" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOG"
STUB
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" STATE="$tmp/state"
mkdir "$STATE"
cd "$tmp/repo"
git init -q -b develop
git config user.email tester@users.noreply.github.com
git config user.name Tester
mkdir -p server/CopsAndRobbers
printf default > server/CopsAndRobbers/config.json
cat > Makefile <<'STUB'
install-server:
	mkdir -p "$(SERVER)/Resources/Server/CopsAndRobbers"
	cp server/CopsAndRobbers/config.json "$(SERVER)/Resources/Server/CopsAndRobbers/"
STUB
git add . && git commit -qm first
git tag v1.2.0
printf newest > server/CopsAndRobbers/config.json
git add . && git commit -qm newest
git tag v1.10.0
git clone -q --bare . "$tmp/origin.git"
git remote add origin "$tmp/origin.git"
mkdir .testserver
printf binary > .testserver/BeamMP-Server
printf key > .testserver/ServerConfig.toml
chmod +x .testserver/BeamMP-Server
scripts/server start
cmp .testserver/BeamMP-Server .localserver/BeamMP-Server
grep -qx newest .localserver/Resources/Server/CopsAndRobbers/config.json
grep -q 'cnr-localserver' "$LOG"
mkdir -p .localserver/Resources/Server/CopsAndRobbers
printf preserved > .localserver/Resources/Server/CopsAndRobbers/config.json
scripts/server start
grep -qx preserved .localserver/Resources/Server/CopsAndRobbers/config.json
if scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -qi stop "$tmp/out"
scripts/server log
grep -q '.localserver/server-run.out' "$LOG"
scripts/server stop
grep -q 'stop cnr-localserver' "$LOG"
scripts/server start-test
scripts/server log
grep -q ".testserver/server-run.out" "$LOG"
scripts/server stop
grep -q "stop cnr-testserver" "$LOG"
rm -rf .localserver .testserver
if scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'BeamMP-Server' "$tmp/out"
if PLAYTEST=1 scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
grep -q ARCADE_BASE "$tmp/out"
printf 'server checks passed\n'
