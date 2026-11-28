#!/usr/bin/env bash
set -euo pipefail
unset SHA PLAYTEST ARCADE_BASE BEAMNG_USER SYSTEMCTL SYSTEMD_RUN
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
mkdir -p "$tmp/repo/scripts" "$tmp/bin"
cp "$root/scripts/server" "$tmp/repo/scripts/server"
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
mkdir -p server/CopsAndRobbers probes/playtest/suites
printf suite > probes/playtest/suites/fixture
printf default > server/CopsAndRobbers/config.json
cat > Makefile <<'STUB'
package:
	@test -z "$$FAIL_PACKAGE"
	mkdir -p dist/Server/CopsAndRobbers
	cp server/CopsAndRobbers/config.json dist/Server/CopsAndRobbers/
install-server: package
	mkdir -p "$(SERVER)/Resources/Server/CopsAndRobbers"
	cp dist/Server/CopsAndRobbers/config.json "$(SERVER)/Resources/Server/CopsAndRobbers/"
STUB
git add . && git commit -qm first
git tag v1.2.0
printf newest > server/CopsAndRobbers/config.json
git add . && git commit -qm newest
git tag v1.10.0
git branch main
git checkout -qb side
printf untrusted > server/CopsAndRobbers/config.json
git commit -qam side
git tag v99.0.0
git checkout -q develop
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
[[ -p .localserver/console.in ]]
grep -Fq -- "--user --unit=cnr-localserver --collect --working-directory=$PWD/.localserver bash -c" "$LOG"
mkdir -p .localserver/Resources/Server/CopsAndRobbers
printf preserved > .localserver/Resources/Server/CopsAndRobbers/config.json
if FAIL_PACKAGE=1 scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
[[ -f $STATE/cnr-localserver ]]
scripts/server start
grep -qx preserved .localserver/Resources/Server/CopsAndRobbers/config.json
grep -q "stop cnr-localserver" "$LOG"
if scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -qi stop "$tmp/out"
scripts/server log
grep -q '.localserver/server-run.out' "$LOG"
scripts/server stop
grep -q 'stop cnr-localserver' "$LOG"
scripts/server start-test
grep -qx newest .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server log
grep -q ".testserver/server-run.out" "$LOG"
scripts/server stop
grep -q "stop cnr-testserver" "$LOG"
rm .testserver/Resources/Server/CopsAndRobbers/config.json
SHA=v1.2.0 scripts/server start-test
grep -qx default .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
if SHA=origin/develop scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
if SHA=develop scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
scripts/server stop > "$tmp/out"
grep -qi "no server running" "$tmp/out"
mkdir -p "$tmp/base/probes/playtest" "$tmp/snapshots"
cat > "$tmp/base/probes/playtest/install.sh" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$PLAYTEST_LOG"
test -f "$2/fixture"
STUB
chmod +x "$tmp/base/probes/playtest/install.sh"
export PLAYTEST_LOG="$tmp/playtest.log" TMPDIR="$tmp/snapshots"
PLAYTEST=1 ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" scripts/server start-test
grep -Fxq -- '--suites' "$PLAYTEST_LOG"
grep -Fxq -- "$tmp/game" "$PLAYTEST_LOG"
grep -q '/probes/playtest/suites$' "$PLAYTEST_LOG"
[[ -z $(ls -A "$TMPDIR") ]]
scripts/server stop
if PLAYTEST=0 scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'PLAYTEST must be' "$tmp/out"
rm .localserver/ServerConfig.toml
scripts/server start
cmp .testserver/ServerConfig.toml .localserver/ServerConfig.toml
scripts/server stop
rm -rf .localserver .testserver
if scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'BeamMP-Server' "$tmp/out"
if PLAYTEST=1 scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
grep -q ARCADE_BASE "$tmp/out"
if [[ -z ${ISOLATION_CHILD:-} ]]; then
  mkdir -p "$tmp/sentinel"
  printf untouched > "$tmp/sentinel/marker"
  env ISOLATION_CHILD=1 SHA=hostile PLAYTEST=1 ARCADE_BASE="$tmp/sentinel" BEAMNG_USER="$tmp/sentinel" SYSTEMCTL="$tmp/sentinel/ctl" SYSTEMD_RUN="$tmp/sentinel/run" HOME="$tmp/sentinel" bash "$root/tests/server_test.sh" > "$tmp/hostile.log"
  [[ $(find "$tmp/sentinel" -type f | wc -l) == 1 ]]
  grep -qx untouched "$tmp/sentinel/marker"
fi
printf 'server checks passed\n'
