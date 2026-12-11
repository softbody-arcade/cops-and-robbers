#!/usr/bin/env bash
set -euo pipefail
unset SHA PLAYTEST PLAYTEST_KEEP ARCADE_BASE BEAMNG_USER SYSTEMCTL SYSTEMD_RUN MAKE_SUITES
unset PLAYTEST_SERVER_UNIT PLAYTEST_SERVER_BIND_TO PLAYTEST_SERVER_OWNER
unset MANAGED_BOOT
unset MAKEFLAGS MFLAGS MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME="$tmp"
mkdir -p "$HOME"
mkdir -p "$tmp/repo/scripts" "$tmp/bin"
cp "$root/scripts/server" "$tmp/repo/scripts/server"
cat > "$tmp/bin/systemctl" <<'STUB'
#!/bin/bash
set -eu
echo "$*" >> "$LOG"
case "$2" in
  is-active)
    [[ -f $STATE/$3 ]] && [[ $(head -n 1 "$STATE/$3") != activating ]]
    ;;
  stop) rm -f "$STATE/$3" ;;
  list-units)
    [[ -z ${FAIL_UNIT_LIST:-} ]] || exit 1
    for path in "$STATE"/arcade-*-server.service; do
      [[ -f $path ]] || continue
      printf '%s loaded %s running\n' "${path##*/}" "$(head -n 1 "$path")"
    done
    ;;
  show)
    unit=${!#}
    working_dir=
    state=inactive
    if [[ -f $STATE/$unit ]]; then
      { read -r state; read -r working_dir; } < "$STATE/$unit" || :
      state=${state:-active}
    fi
    case " $* " in
      *' --property=SubState '*)
        case ${MANAGED_BOOT:-} in
          delayed)
            if [[ -e $PLAYTEST_KEEP/COMMIT ]]; then
              echo 'Managed staging published the suite before BeamMP was ready.' >&2
              exit 1
            fi
            if [[ -e $STATE/$unit.poll ]]; then
              printf '[01/01/00 00:00:02] [INFO] %s\n' "$BEAMMP_READY_MESSAGE" > "$working_dir/server-run.out"
            else
              touch "$STATE/$unit.poll"
            fi
            ;;
          exited) printf 'exited\n'; exit 0 ;;
          stalled)
            sleep .4
            printf '[01/01/00 00:00:02] [INFO] %s\n' "$BEAMMP_READY_MESSAGE" > "$working_dir/server-run.out"
            ;;
        esac
        printf 'running\n'
        ;;
      *' --value '*) printf '%s\n' "$state" ;;
      *) printf 'ActiveState=%s\nWorkingDirectory=%s\n' "$state" "$working_dir" ;;
    esac
    ;;
  *) exit 99 ;;
esac
STUB
cat > "$tmp/bin/systemd-run" <<'STUB'
#!/bin/bash
set -eu
echo "$*" >> "$LOG"
unit=${2#--unit=}
while [[ $1 != --working-directory=* ]]; do shift; done
working_dir=${1#--working-directory=}
shift
if [[ $unit == arcade-*-server.service ]]; then
  [[ ! -e $STATE/$unit ]] || exit 1
  cd "$working_dir"
  if [[ -z ${MANAGED_BOOT:-} ]]; then
    "$@"
    printf '[01/01/00 00:00:02] [INFO] %s\n' "$BEAMMP_READY_MESSAGE" >> server-run.out
  fi
fi
printf 'active\n%s\n' "$working_dir" > "$STATE/$unit"
STUB
cat > "$tmp/bin/tail" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOG"
STUB
cat > "$tmp/bin/timeout" <<'STUB'
#!/bin/bash
if [[ ${MANAGED_BOOT:-} == stalled && $1 == --foreground ]]; then
  shift 2
  exec /usr/bin/timeout --foreground .05 "$@"
fi
exec /usr/bin/timeout "$@"
STUB
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" STATE="$tmp/state"
export BEAMMP_READY_MESSAGE='ALL SYSTEMS STARTED SUCCESSFULLY, EVERYTHING IS OKAY'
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
	@if [ -n "$$CHECK_STAGE_ENV" ]; then test -z "$${SHA+x}$${PLAYTEST+x}$${PLAYTEST_KEEP+x}$${ARCADE_BASE+x}$${BEAMNG_USER+x}$${PLAYTEST_SERVER_UNIT+x}$${PLAYTEST_SERVER_BIND_TO+x}$${PLAYTEST_SERVER_OWNER+x}"; fi
	@if [ -n "$$PACKAGE_GATE" ]; then touch "$$PACKAGE_GATE.ready" && timeout 15 cat "$$PACKAGE_GATE" >/dev/null; fi
	@pwd > "$$PACKAGE_MARKER"
	@if [ -n "$$MAKE_SUITES" ]; then mkdir -p probes/playtest/suites; fi
	mkdir -p dist/Server/CopsAndRobbers
	cp server/CopsAndRobbers/config.json dist/Server/CopsAndRobbers/
install-server: package
	@test -z "$$FAIL_INSTALL"
	@if [ -n "$$CHECK_STAGE_ENV" ]; then test -z "$${SHA+x}$${PLAYTEST+x}$${PLAYTEST_KEEP+x}$${ARCADE_BASE+x}$${BEAMNG_USER+x}$${PLAYTEST_SERVER_UNIT+x}$${PLAYTEST_SERVER_BIND_TO+x}$${PLAYTEST_SERVER_OWNER+x}"; fi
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
printf local > server/CopsAndRobbers/config.json
git commit -qam local
git tag v90.0.0
git clone -q --bare . "$tmp/origin.git"
git remote add origin "$tmp/origin.git"
printf remote > server/CopsAndRobbers/config.json
git commit -qam remote
git push -q origin develop
git reset -q --hard HEAD^
sed -i 's/@pwd > /@printf checkout > /' Makefile
export PACKAGE_MARKER="$tmp/package-marker"
mkdir .testserver
printf binary > .testserver/BeamMP-Server
printf key > .testserver/ServerConfig.toml
chmod +x .testserver/BeamMP-Server
scripts/server start
cmp .testserver/BeamMP-Server .localserver/BeamMP-Server
grep -qx newest .localserver/Resources/Server/CopsAndRobbers/config.json
grep -q 'cnr-localserver' "$LOG"
[[ -p .localserver/console.in ]]
grep -Fxq -- "--user --unit=cnr-localserver --collect --working-directory=$PWD/.localserver bash -c tail -f console.in | ./BeamMP-Server > server-run.out 2>&1" "$LOG"
tmp_root=$(printf %s "${TMPDIR:-/tmp}" | tr -s /)
[[ $(cat "$PACKAGE_MARKER") == "${tmp_root%/}"/* ]]
mkdir -p .localserver/Resources/Server/CopsAndRobbers
printf preserved > .localserver/Resources/Server/CopsAndRobbers/config.json
if FAIL_PACKAGE=1 scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
[[ -f $STATE/cnr-localserver ]]
if PLAYTEST=1 ARCADE_BASE="$tmp/missing" scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
[[ -f $STATE/cnr-localserver ]]
mv .localserver/Resources/Server/CopsAndRobbers/config.json .localserver/Resources/Server/CopsAndRobbers/config.json.saving-backup
if scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
[[ -f $STATE/cnr-localserver ]]
mv .localserver/Resources/Server/CopsAndRobbers/config.json.saving-backup .localserver/Resources/Server/CopsAndRobbers/config.json
scripts/server start
grep -qx preserved .localserver/Resources/Server/CopsAndRobbers/config.json
grep -q "stop cnr-localserver" "$LOG"
if scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q "make stop" "$tmp/out"
scripts/server log
grep -q '.localserver/server-run.out' "$LOG"
scripts/server stop
grep -q 'stop cnr-localserver' "$LOG"
scripts/server start-test
grep -qx remote .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server log
grep -q ".testserver/server-run.out" "$LOG"
if FAIL_INSTALL=1 scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'Server is down; run make start-test' "$tmp/out"
[[ ! -f $STATE/cnr-testserver ]]
scripts/server start-test
scripts/server stop
grep -q "stop cnr-testserver" "$LOG"
rm .testserver/Resources/Server/CopsAndRobbers/config.json
SHA=v1.2.0 scripts/server start-test
grep -qx default .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
full=$(git rev-parse v1.2.0^{commit})
short=${full:0:7}
git tag "$short" v99.0.0
git branch v2-wip v99.0.0
rm .testserver/Resources/Server/CopsAndRobbers/config.json
SHA="$full" scripts/server start-test
grep -qx default .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
rm .testserver/Resources/Server/CopsAndRobbers/config.json
SHA="${full^^}" scripts/server start-test
grep -qx default .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
git tag -a -m annotated annotated-release "$full"
annotated=$(git rev-parse annotated-release)
if SHA="$annotated" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'ID of a commit' "$tmp/out"
if SHA=v99.0.0 scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'not a release on origin/main' "$tmp/out"
git tag v50.0.0 v1.2.0
if SHA=v50.0.0 scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'not a release tag on origin' "$tmp/out"
git tag -d v50.0.0 >/dev/null
scripts/server stop
for bad in HEAD @ FETCH_HEAD origin/develop develop "$short" v2-wip; do
  if SHA="$bad" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
done
if SHA= scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'SHA is empty' "$tmp/out"
if make -s -f "$root/Makefile" start-test SHA= > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'SHA is empty' "$tmp/out"
if make -s -f "$root/Makefile" start-test 'SHA=path with spaces/$(flavor MAKE)' > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'SHA must be a full 40-character commit ID' "$tmp/out"
if make -s -f "$root/Makefile" start SHA=v1.2.0 > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'start always runs the latest release' "$tmp/out"
if SHA=v1.2.0 scripts/server start > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'start always runs the latest release' "$tmp/out"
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
cat > "$tmp/base/probes/playtest/provision-server" <<'STUB'
#!/bin/bash
set -eu
if [[ -f $1/.arcade-playtest-server ]]; then
  printf 'port=30814\nmanaged=yes\n'
else
  printf 'port=30814\nmanaged=no\n'
fi
STUB
chmod +x "$tmp/base/probes/playtest/"*
export PLAYTEST_LOG="$tmp/playtest.log" TMPDIR="$tmp/snapshots"

unit=arcade-cnr_playtest_smoke-20261211-123456-ab1234-server.service
bind=arcade-playtest-cnr_playtest_smoke-20261211-123456-ab1234.service
owner=0123456789abcdef01234567
managed_stage() {
  env PLAYTEST=1 ARCADE_BASE="$tmp/base" PLAYTEST_KEEP="$tmp/managed suites" \
    PLAYTEST_SERVER_UNIT="$unit" PLAYTEST_SERVER_BIND_TO="$bind" PLAYTEST_SERVER_OWNER="$owner" \
    SHA="$(git rev-parse HEAD)" "$@" scripts/server start-test
}
cp .testserver/BeamMP-Server "$tmp/conventional-binary"
cat > .testserver/BeamMP-Server <<'STUB'
#!/bin/bash
printf '%s\n' "${BEAMMP_IP-unset}" "${BEAMMP_PROVIDER_DISABLE-unset}" > observed-beammp.env
STUB
touch .testserver/.arcade-playtest-server
: > "$LOG"
managed_stage CHECK_STAGE_ENV=1 BEAMMP_IP=wildcard BEAMMP_PROVIDER_DISABLE=0
expected="--user --unit=$unit --remain-after-exit --description=Arcade playtest server $owner -p BindsTo=$bind -p After=$bind --working-directory=$PWD/.testserver"
grep -Fq -- "$expected " "$LOG"
if grep -E 'stop |--collect' "$LOG"; then exit 1; fi
[[ -f $STATE/$unit && ! -f $STATE/cnr-testserver ]]
printf 'unset\nunset\n' | cmp - .testserver/observed-beammp.env
grep -Fxq "$(git rev-parse HEAD)" "$tmp/managed suites/COMMIT"
rm -rf "$tmp/managed suites"
if managed_stage > "$tmp/out" 2>&1; then exit 1; fi
[[ -f $STATE/$unit && ! -e $tmp/managed\ suites/COMMIT ]]
if grep -q "stop $unit" "$LOG"; then exit 1; fi

refuse_without_server_writes() {
  printf 'untouched\n' > "$PACKAGE_MARKER"
  : > "$LOG"
  if "$@" > "$tmp/out" 2>&1; then
    printf 'unexpectedly staged a server: %s\n' "$*" >&2
    exit 1
  fi
  grep -Fxq untouched "$PACKAGE_MARKER"
  if grep -E ' --unit=| stop ' "$LOG"; then exit 1; fi
  grep -Fxq 'unset' .testserver/observed-beammp.env
}

refuse_without_server_writes scripts/server start-test
grep -Fq "$unit" "$tmp/out"
refuse_without_server_writes managed_stage
grep -Fq "$unit" "$tmp/out"
ln -s "$PWD/.testserver" "$tmp/server alias"
printf 'activating\n%s\n' "$tmp/server alias" > "$STATE/$unit"
refuse_without_server_writes scripts/server start-test
grep -Fq "$unit" "$tmp/out"

mv .localserver "$tmp/saved-local-server"
for state in active activating reloading deactivating; do
  printf '%s\n%s\n' "$state" "$tmp/server alias" > "$STATE/$unit"
  refuse_without_server_writes scripts/server start
  grep -Fq "$unit is $state" "$tmp/out"
  [[ ! -e .localserver && -f $STATE/$unit ]]
done
ln -s .testserver .localserver
refuse_without_server_writes scripts/server start
grep -Fq "$unit" "$tmp/out"
rm .localserver
rm "$STATE/$unit"
refuse_without_server_writes scripts/server start
grep -Fq 'Put the BeamMP-Server binary and ServerConfig.toml' "$tmp/out"
[[ ! -e .localserver/BeamMP-Server && ! -e .localserver/ServerConfig.toml ]]
if [[ -d .localserver ]]; then rmdir .localserver; fi
mv "$tmp/saved-local-server" .localserver
rm "$tmp/server alias"

mkdir "$tmp/different server"
printf 'active\n%s\n' "$tmp/different server" > "$STATE/$unit"
scripts/server start
[[ -f $STATE/$unit && -f $STATE/cnr-localserver ]]
scripts/server stop
scripts/server start-test
[[ -f $STATE/$unit && -f $STATE/cnr-testserver ]]
scripts/server stop
rm "$STATE/$unit"

printf '[01/01/00 00:00:01] [INFO] %s\n' "$BEAMMP_READY_MESSAGE" > .testserver/server-run.out
managed_stage MANAGED_BOOT=delayed timeout 5
if ! grep -Fxq "[01/01/00 00:00:02] [INFO] $BEAMMP_READY_MESSAGE" .testserver/server-run.out; then
  echo 'Managed staging returned before the current BeamMP launch was ready.' >&2
  exit 1
fi
grep -Fxq "$(git rev-parse HEAD)" "$tmp/managed suites/COMMIT"
rm -rf "$tmp/managed suites"
rm "$STATE/$unit" "$STATE/$unit.poll"

if managed_stage MANAGED_BOOT=exited timeout 5 > "$tmp/out" 2>&1; then
  echo 'Managed staging accepted an exited BeamMP unit.' >&2
  exit 1
fi
grep -Fq "$unit" "$tmp/out"
grep -Fq 'server-run.out' "$tmp/out"
[[ ! -e $tmp/managed\ suites/COMMIT ]]
rm "$STATE/$unit"

if managed_stage MANAGED_BOOT=stalled timeout 5 > "$tmp/out" 2>&1; then
  echo 'Managed staging accepted BeamMP readiness after the state check timed out.' >&2
  exit 1
fi
grep -Fq 'did not finish starting within 60 seconds' "$tmp/out"
grep -Fq "$unit" "$tmp/out"
grep -Fq 'server-run.out' "$tmp/out"
[[ ! -e $tmp/managed\ suites/COMMIT ]]
rm "$STATE/$unit"

refuse_without_server_writes env FAIL_UNIT_LIST=1 scripts/server start-test
grep -q 'systemd' "$tmp/out"

git clone -q --shared "$PWD" "$tmp/alias checkout"
ln -s "$PWD/.testserver" "$tmp/alias checkout/.testserver"
for first_kind in managed conventional; do
  gate="$tmp/server-$first_kind-gate"
  mkfifo "$gate"
  if [[ $first_kind == managed ]]; then
    managed_stage PACKAGE_GATE="$gate" > "$tmp/first" 2>&1 &
  else
    PACKAGE_GATE="$gate" scripts/server start-test > "$tmp/first" 2>&1 &
  fi
  first=$!
  for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -e $gate.ready ]] || break
    sleep .05
  done
  [[ -e $gate.ready ]]
  if [[ $first_kind == managed ]]; then
    refuse_without_server_writes scripts/server start-test
    grep -q 'already staging' "$tmp/out"
    refuse_without_server_writes env SHA="$(git rev-parse HEAD)" "$tmp/alias checkout/scripts/server" start-test
  else
    refuse_without_server_writes managed_stage
  fi
  grep -q 'already staging' "$tmp/out"
  [[ ! -e $STATE/$unit && ! -e $STATE/cnr-testserver ]]
  timeout 5 bash -c 'printf go > "$1"' bash "$gate"
  wait "$first"
  if [[ $first_kind == managed ]]; then
    refuse_without_server_writes scripts/server start-test
    rm -rf "$tmp/managed suites"
    rm "$STATE/$unit"
  else
    refuse_without_server_writes managed_stage
    scripts/server stop
  fi
done

for bad in PLAYTEST_SERVER_UNIT=cnr-testserver PLAYTEST_SERVER_BIND_TO=unrelated.service PLAYTEST_SERVER_OWNER=wrong; do
  : > "$LOG"
  if managed_stage "$bad" > "$tmp/out" 2>&1; then exit 1; fi
  grep -q 'managed server handoff' "$tmp/out"
  [[ ! -s $LOG && ! -e $tmp/managed\ suites ]]
done

for state in active activating; do
  printf '%s\n%s\n' "$state" "$PWD/.testserver" > "$STATE/cnr-testserver"
  refuse_without_server_writes managed_stage
  [[ -f $STATE/cnr-testserver && ! -f $STATE/$unit ]]
  rm "$STATE/cnr-testserver"
done
printf 'activating\n%s\n' "$PWD/.testserver" > "$STATE/cnr-testserver"
refuse_without_server_writes scripts/server start-test
grep -q 'cnr-testserver is activating' "$tmp/out"
rm "$STATE/cnr-testserver"
rm .testserver/.arcade-playtest-server .testserver/observed-beammp.env
if managed_stage > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'managed test server' "$tmp/out"
[[ ! -f $STATE/$unit && ! -e $tmp/managed\ suites ]]
mv "$tmp/conventional-binary" .testserver/BeamMP-Server
PLAYTEST=1 PLAYTEST_KEEP="$PWD/checkout suites" ARCADE_BASE="$tmp/base" scripts/server start-test
grep -Fxq "$(git rev-parse origin/develop)" 'checkout suites/COMMIT'
rm -rf 'checkout suites'
scripts/server stop
git checkout -q -b noprobes develop
git rm -rq probes
git commit -qm noprobes
git tag v0.1.0
git checkout -q develop
scripts/server start-test
if PLAYTEST=1 ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" SHA="$(git rev-parse v0.1.0^{commit})" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'no probes/playtest/suites' "$tmp/out"
[[ -f $STATE/cnr-testserver ]]
scripts/server stop
PLAYTEST=1 ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" scripts/server start-test
grep -Fxq -- '--suites' "$PLAYTEST_LOG"
grep -Fxq -- "$tmp/game" "$PLAYTEST_LOG"
suite_path=$(sed -n '2p' "$PLAYTEST_LOG")
[[ $suite_path == "$(cat "$PACKAGE_MARKER")/probes/playtest/suites" ]]
[[ -z $(ls -A "$TMPDIR") ]]
scripts/server stop
git checkout -q -b keepsuites develop
mkdir -p probes/playtest/suites
printf 'a-lua' > probes/playtest/suites/x.lua
printf '{"a":1}' > probes/playtest/suites/x.clients.json
printf 'a-lib' > probes/playtest/suites/x_lib.lua
printf 'note' > probes/playtest/suites/x.txt
git add probes
git commit -qm keep-a
keep_a=$(git rev-parse HEAD)
printf 'b-lua' > probes/playtest/suites/x.lua
printf '{"b":2}' > probes/playtest/suites/x.clients.json
printf 'b-lib' > probes/playtest/suites/x_lib.lua
git commit -qam keep-b
keep_b=$(git rev-parse HEAD)
[[ $keep_a != "$keep_b" ]]
literal='$(flavor MAKE)'
cp -a "$tmp/base" "$tmp/base $literal"
CHECK_STAGE_ENV=1 make -s -f "$root/Makefile" start-test SHA="$keep_a" PLAYTEST=1 ARCADE_BASE="$tmp/base $literal" BEAMNG_USER="$tmp/user $literal" PLAYTEST_KEEP="$tmp/kept $literal"
grep -qx "$keep_a" "$tmp/kept $literal/COMMIT"
scripts/server stop

for failure in FAIL_PACKAGE FAIL_INSTALL; do
  retry="$tmp/retry-$failure"
  mkdir "$retry"
  printf host > "$retry.host"
  if env "$failure=1" PLAYTEST=1 PLAYTEST_KEEP="$retry" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
  [[ -d $retry && -z $(ls -A -- "$retry") ]]
  grep -qx host "$retry.host"
  [[ -z $(find "$tmp" -maxdepth 1 -name '.cnr-suites.*' -print -quit) ]]
  PLAYTEST=1 PLAYTEST_KEEP="$retry" ARCADE_BASE="$tmp/base" SHA="$keep_b" scripts/server start-test
  grep -qx "$keep_b" "$retry/COMMIT"
  grep -qx b-lua "$retry/x.lua"
  scripts/server stop
done

mkdir "$tmp/contested"
mkfifo "$tmp/package-gate"
PACKAGE_GATE="$tmp/package-gate" PLAYTEST=1 PLAYTEST_KEEP="$tmp/contested" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test > "$tmp/first" 2>&1 &
first=$!
for ((attempt=0; attempt<100; attempt++)); do
  [[ ! -e $tmp/package-gate.ready ]] || break
  sleep .05
done
[[ -e $tmp/package-gate.ready ]]
empty_while_packaging=$(ls -A -- "$tmp/contested")
if PLAYTEST=1 PLAYTEST_KEEP="$tmp/./contested" ARCADE_BASE="$tmp/base" SHA="$keep_b" scripts/server start-test > "$tmp/second" 2>&1; then exit 1; fi
timeout 5 bash -c 'printf go > "$1"' bash "$tmp/package-gate"
wait "$first"
[[ -z $empty_while_packaging ]]
grep -q 'already staging' "$tmp/second"
grep -qx "$keep_a" "$tmp/contested/COMMIT"
grep -qx a-lua "$tmp/contested/x.lua"
grep -Fxq '{"a":1}' "$tmp/contested/x.clients.json"
scripts/server stop

rm -f "$PLAYTEST_LOG"
PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep" ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" SHA="$keep_a" scripts/server start-test
[[ $(cat "$tmp/keep/x.lua") == a-lua ]]
[[ $(cat "$tmp/keep/x.clients.json") == '{"a":1}' ]]
[[ $(cat "$tmp/keep/x_lib.lua") == a-lib ]]
if [[ -e $tmp/keep/x.txt ]]; then exit 1; fi
grep -qx "$keep_a" "$tmp/keep/COMMIT"
if grep -q "$keep_b" "$tmp/keep/COMMIT"; then exit 1; fi
if [[ -e $PLAYTEST_LOG ]]; then exit 1; fi
[[ -f $STATE/cnr-testserver ]]
scripts/server stop
PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep-tag" ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" SHA=v1.2.0 scripts/server start-test
grep -qx "$(git rev-parse v1.2.0^{commit})" "$tmp/keep-tag/COMMIT"
scripts/server stop
rm -f "$PLAYTEST_LOG"
PLAYTEST=1 ARCADE_BASE="$tmp/base" BEAMNG_USER="$tmp/game" SHA="$keep_a" scripts/server start-test
grep -Fxq -- '--suites' "$PLAYTEST_LOG"
scripts/server stop
rm -f "$PLAYTEST_LOG"
if PLAYTEST_KEEP="$tmp/keep-alone" ARCADE_BASE="$tmp/base" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'PLAYTEST_KEEP requires PLAYTEST=1' "$tmp/out"
if [[ -e $tmp/keep-alone || -e $PLAYTEST_LOG || -f $STATE/cnr-testserver ]]; then exit 1; fi
if PLAYTEST=1 PLAYTEST_KEEP= ARCADE_BASE="$tmp/base" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'PLAYTEST_KEEP is empty' "$tmp/out"
mkdir "$tmp/stale-suite" "$tmp/stale-clients" "$tmp/empty-keep"
printf stale > "$tmp/stale-suite/old.lua"
printf '{}' > "$tmp/stale-clients/old.clients.json"
printf file > "$tmp/keep-file"
for stale in "$tmp/stale-suite" "$tmp/stale-clients" "$tmp/keep-file"; do
  if PLAYTEST=1 PLAYTEST_KEEP="$stale" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
  grep -q 'PLAYTEST_KEEP must be an empty or missing folder' "$tmp/out"
  if [[ -f $STATE/cnr-testserver ]]; then exit 1; fi
done
[[ $(ls -A "$tmp/stale-suite") == old.lua ]]
[[ $(ls -A "$tmp/stale-clients") == old.clients.json ]]
PLAYTEST=1 PLAYTEST_KEEP="$tmp/empty-keep" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test
grep -qx "$keep_a" "$tmp/empty-keep/COMMIT"
scripts/server stop
mkdir "$tmp/link-target"
ln -s "$tmp/link-target" "$tmp/keep-link"
if PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep-link" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'PLAYTEST_KEEP must be an empty or missing folder' "$tmp/out"
if [[ -n $(ls -A "$tmp/link-target") || -f $STATE/cnr-testserver ]]; then exit 1; fi
if PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep-link/" ARCADE_BASE="$tmp/base" SHA="$keep_a" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'PLAYTEST_KEEP must not end in a slash' "$tmp/out"
if [[ -n $(ls -A "$tmp/link-target") || -f $STATE/cnr-testserver ]]; then exit 1; fi
if MAKE_SUITES=1 PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep-nosuites" ARCADE_BASE="$tmp/base" SHA="$(git rev-parse v0.1.0^{commit})" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'no probes/playtest/suites' "$tmp/out"
if [[ -e $tmp/keep-nosuites/COMMIT || -f $STATE/cnr-testserver ]]; then exit 1; fi
mkdir -p "$tmp/outside/suites"
printf evil > "$tmp/outside/suites/e.lua"
git checkout -q -b linkprobes keepsuites
git rm -rq probes/playtest
mkdir -p probes
mkdir -p probes
ln -s "$tmp/outside" probes/playtest
git add probes
git commit -qm linkprobes
link_commit=$(git rev-parse HEAD)
git checkout -q keepsuites
if PLAYTEST=1 PLAYTEST_KEEP="$tmp/keep-linked" ARCADE_BASE="$tmp/base" SHA="$link_commit" scripts/server start-test > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'symbolic link' "$tmp/out"
if [[ -e $tmp/keep-linked/e.lua || -e $tmp/keep-linked/COMMIT || -f $STATE/cnr-testserver ]]; then exit 1; fi
mkdir "$tmp/movebin"
real_make=$(command -v make)
cat > "$tmp/movebin/make" <<STUB
#!/bin/bash
if [[ -n \${MOVE_CMD:-} ]]; then eval "\$MOVE_CMD"; fi
exec "$real_make" "\$@"
STUB
chmod +x "$tmp/movebin/make"
archived=$(git --git-dir="$tmp/origin.git" rev-parse develop)
[[ $archived != "$keep_b" ]]
PATH="$tmp/movebin:$PATH" MOVE_CMD="git update-ref refs/remotes/origin/develop $keep_b" PLAYTEST=1 PLAYTEST_KEEP="$tmp/moved" ARCADE_BASE="$tmp/base" scripts/server start-test
grep -qx "$archived" "$tmp/moved/COMMIT"
if grep -q "$keep_b" "$tmp/moved/COMMIT"; then exit 1; fi
[[ $(git rev-parse refs/remotes/origin/develop) == "$keep_b" ]]
scripts/server stop
git checkout -q develop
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
scripts/server stop > /dev/null
git tag -f v1.10.0 "$(git rev-parse v99.0.0^{commit})" > /dev/null
git config remote.origin.fetch '+refs/heads/develop:refs/remotes/origin/develop'
git update-ref -d refs/remotes/origin/main 2> /dev/null || :
for d in .localserver .testserver; do mkdir -p "$d"; printf binary > "$d/BeamMP-Server"; printf key > "$d/ServerConfig.toml"; chmod +x "$d/BeamMP-Server"; done
rm -f .localserver/Resources/Server/CopsAndRobbers/config.json
scripts/server start
grep -qx newest .localserver/Resources/Server/CopsAndRobbers/config.json
rm -f .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
SHA=v1.10.0 scripts/server start-test
grep -qx newest .testserver/Resources/Server/CopsAndRobbers/config.json
scripts/server stop
if [[ -z ${ISOLATION_CHILD:-} ]]; then
  mkdir -p "$tmp/sentinel"
  printf untouched > "$tmp/sentinel/marker"
  printf 'outer:\n\tbash "%s"\n' "$root/tests/server_test.sh" > "$tmp/outer.mk"
  env ISOLATION_CHILD=1 SHA=hostile PLAYTEST_KEEP="$tmp/sentinel/keep" ARCADE_BASE="$tmp/sentinel" BEAMNG_USER="$tmp/sentinel" SYSTEMCTL="$tmp/sentinel/ctl" SYSTEMD_RUN="$tmp/sentinel/run" HOME="$tmp/sentinel" make -s -f "$tmp/outer.mk" outer PLAYTEST=1 > "$tmp/hostile.log"
  [[ $(find "$tmp/sentinel" -type f | wc -l) == 1 ]]
  grep -qx untouched "$tmp/sentinel/marker"
fi
printf 'server checks passed\n'
