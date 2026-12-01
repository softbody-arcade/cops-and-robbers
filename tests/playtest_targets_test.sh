#!/usr/bin/env bash
set -euo pipefail
unset SUITE SHA ARCADE_BASE PLAYTEST PLAYTEST_KEEP BEAMNG_USER MAKEFLAGS MFLAGS MAKEOVERRIDES
root=$(cd "$(dirname "$0")/.." && pwd)
self=$root/tests/$(basename "$0")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
base="$tmp/base"
rec="$tmp/rec"
work="$tmp/work"
mkdir -p "$base/probes/playtest" "$rec" "$work/.testserver"
for tool in run clients; do
  cat > "$base/probes/playtest/$tool" <<'STUB'
#!/bin/bash
{ printf '%s\n' "$(basename "$0")"; printf '%s\n' "$@"; } > "$REC/args"
printf 'SUITE=%s\nSHA=%s\nARCADE_BASE=%s\n' "${SUITE-unset}" "${SHA-unset}" "${ARCADE_BASE-unset}" > "$REC/env"
STUB
  chmod +x "$base/probes/playtest/$tool"
done
printf '[General]\nName = "Port = 5"\nPort = 30814\nAuthKey = ""\n' > "$work/.testserver/ServerConfig.toml"
export REC="$rec"
cd "$work"
here=$(pwd)
mk() { make -s -f "$root/Makefile" "$@"; }
mkdir scripts
cat > scripts/server <<'STUB'
#!/bin/bash
printf '%s\n' "$1" "$SHA" "$PLAYTEST" "$ARCADE_BASE" "$BEAMNG_USER" "$PLAYTEST_KEEP" > "$REC/start"
STUB
chmod +x scripts/server
literal='path with spaces/$(flavor MAKE)'
warning_marker='path with spaces/$(CNR142_LITERAL_STAGE_WARNING)'
for target in start start-test; do
  mk "$target" SHA="$literal" PLAYTEST="$literal" ARCADE_BASE="$literal" BEAMNG_USER="$literal" PLAYTEST_KEEP="$literal"
  printf '%s\n' "$target" "$literal" "$literal" "$literal" "$literal" "$literal" | cmp - "$rec/start"
  mk --warn-undefined-variables "$target" SHA="$warning_marker" PLAYTEST="$warning_marker" \
    ARCADE_BASE="$warning_marker" BEAMNG_USER="$warning_marker" PLAYTEST_KEEP="$warning_marker" 2> "$tmp/warnings"
  if grep 'CNR142_LITERAL_STAGE_WARNING' "$tmp/warnings"; then exit 1; fi
  printf '%s\n' "$target" "$warning_marker" "$warning_marker" "$warning_marker" "$warning_marker" "$warning_marker" | cmp - "$rec/start"
done
fresh() { rm -f "$rec/args" "$rec/env"; }
args() { mapfile -t got < "$rec/args"; }
expect_equal() {
  local want=("$@")
  if [[ ${#got[@]} != "${#want[@]}" ]]; then printf 'argument count differs: got %s\n' "${got[*]}" >&2; exit 1; fi
  local i
  for i in "${!want[@]}"; do
    if [[ ${got[$i]} != "${want[$i]}" ]]; then printf 'argument %s differs: got [%s] want [%s]\n' "$i" "${got[$i]}" "${want[$i]}" >&2; exit 1; fi
  done
}
check_suite_call() {
  local suite=$1 sha=${2-}
  args
  local run_dir=${got[7]}
  if [[ ! $run_dir =~ ^\.playtest/.*-[0-9]{8}-[0-9]{6}-[0-9a-f]{4}/suites$ ]]; then printf 'bad keep folder: %s\n' "$run_dir" >&2; exit 1; fi
  local report=${run_dir%/suites}
  if [[ ${got[9]} != "$report" ]]; then printf 'report differs: %s\n' "${got[9]}" >&2; exit 1; fi
  if [[ $report != ".playtest/$suite-"* ]]; then printf 'run folder does not start with the suite: %s\n' "$report" >&2; exit 1; fi
  local want=(run suite --suite "$suite" --checkout "$here" --keep "$run_dir" --report "$report" --server-port 30814 --server-unit cnr-testserver --server-log .testserver/server-run.out --stage ./scripts/server --stage-arg start-test)
  if [[ -n $sha ]]; then want+=(--sha "$sha"); fi
  expect_equal "${want[@]}"
}

fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke
check_suite_call smoke
grep -qx "ARCADE_BASE=$base" "$rec/env"
grep -qx 'SUITE=smoke' "$rec/env"
grep -qx 'SHA=unset' "$rec/env"

fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke SHA=0123456789abcdef0123456789abcdef01234567
check_suite_call smoke 0123456789abcdef0123456789abcdef01234567

fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke SHA=v2.1.0
check_suite_call smoke v2.1.0

fresh
ARCADE_BASE="$base" mk playtest SUITE='a b'
check_suite_call 'a b'

fresh
ARCADE_BASE="$base" mk playtest SUITE='$(touch pwned)'
check_suite_call '$(touch pwned)'
if [[ -e pwned || -e "$rec/pwned" ]]; then exit 1; fi

fresh
ARCADE_BASE="$base" mk playtest SUITE='x"; touch pwned; "'
check_suite_call 'x"; touch pwned; "'
if [[ -e pwned ]]; then exit 1; fi

fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke SHA='$(touch pwned)'
check_suite_call smoke '$(touch pwned)'
if [[ -e pwned ]]; then exit 1; fi

fresh
if ARCADE_BASE="$base" mk playtest SUITE=smoke SHA= > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'SHA is empty' "$tmp/out"
if [[ -e $rec/args ]]; then exit 1; fi

fresh
if ARCADE_BASE="$base" mk playtest > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'SUITE' "$tmp/out"
if [[ -e $rec/args ]]; then exit 1; fi

fresh
ARCADE_BASE="$base" mk game
args
expect_equal run game --checkout "$here" --server-port 30814 --server-unit cnr-testserver --server-log .testserver/server-run.out

printf '[Other]\nPort = 1234\n[ General ] # server\nPort = 30814 # test server\n[Later]\nPort = 1235\n' > .testserver/ServerConfig.toml
fresh
ARCADE_BASE="$base" mk game
args
expect_equal run game --checkout "$here" --server-port 30814 --server-unit cnr-testserver --server-log .testserver/server-run.out

printf 'Port = 30814\n[Other]\nPort = 1234\n' > .testserver/ServerConfig.toml
fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke
check_suite_call smoke

printf '[General]\nPort = 9999\n' > .testserver/ServerConfig.toml
fresh
ARCADE_BASE="$base" mk game
args
expect_equal run game --checkout "$here" --server-port 9999 --server-unit cnr-testserver --server-log .testserver/server-run.out

cat > .testserver/ServerConfig.toml <<'TOML'
[General] # """ and '''
Description = 'a literal """'
Name = "an escaped \" and a literal ''' after #"
Port = 30814 # another """ and '''
TOML
fresh
ARCADE_BASE="$base" mk playtest SUITE=smoke
check_suite_call smoke

for config in '[General]\nPort = "30814"' '[General]\nPort = 30_814' \
  '[General]\nPort = 30814junk' '[General]\nPort = 65536' \
  '[General]\nPort = 100000' '[General]\nPort = 30814\n"Port" = 1234' \
  'Port = 30814\nGeneral.Port = 1234' \
  '[Other]\nPort = 1234' '[Other]\nPort = 1234\n[General]' \
  '[Other]\nName = """\n[General]\nPort = 1234\n"""'; do
  printf '%b\n' "$config" > .testserver/ServerConfig.toml
  fresh
  if ARCADE_BASE="$base" mk playtest SUITE=smoke > "$tmp/out" 2>&1; then
    printf 'unexpectedly accepted port config: %s\n' "$config" >&2
    exit 1
  fi
  grep -q ServerConfig.toml "$tmp/out"
  [[ ! -e $rec/args ]]
done

fresh
ARCADE_BASE="$base" mk game-stop
args
expect_equal run stop

fresh
ARCADE_BASE="$base" mk clients-stop
args
expect_equal clients stop-all

for target in game game-stop clients-stop; do
  fresh
  if mk "$target" > "$tmp/out" 2>&1; then exit 1; fi
  grep -q 'ARCADE_BASE' "$tmp/out"
  if [[ -e $rec/args ]]; then exit 1; fi
done
fresh
if mk playtest SUITE=smoke > "$tmp/out" 2>&1; then exit 1; fi
grep -q 'ARCADE_BASE' "$tmp/out"
if [[ -e $rec/args ]]; then exit 1; fi

mv .testserver/ServerConfig.toml .testserver/ServerConfig.toml.off
for target in game playtest; do
  fresh
  if ARCADE_BASE="$base" mk "$target" SUITE=smoke > "$tmp/out" 2>&1; then exit 1; fi
  grep -q 'ServerConfig.toml' "$tmp/out"
  if [[ -e $rec/args ]]; then exit 1; fi
done
if [[ -z ${ISOLATION_CHILD:-} ]]; then
  mkdir -p "$tmp/decoy/probes/playtest"
  for tool in run clients; do
    printf '#!/bin/bash\ntouch "%s/decoy-called"\n' "$tmp" > "$tmp/decoy/probes/playtest/$tool"
    chmod +x "$tmp/decoy/probes/playtest/$tool"
  done
  printf 'outer:\n\tbash "%s"\n' "$self" > "$tmp/outer.mk"
  env ISOLATION_CHILD=1 make -s -f "$tmp/outer.mk" outer ARCADE_BASE="$tmp/decoy" > "$tmp/outer.log" 2>&1
  if [[ -e $tmp/decoy-called ]]; then exit 1; fi
fi
printf 'playtest target checks passed\n'
