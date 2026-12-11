#!/usr/bin/env bash
set -euo pipefail
unset SUITE SHA ARCADE_BASE PLAYTEST PLAYTEST_KEEP BEAMNG_USER
unset MAKEFLAGS MFLAGS MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
root=$(cd "$(dirname "$0")/.." && pwd)
self=$root/tests/$(basename "$0")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@users.noreply.github.com
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
base="$tmp/runner source"
rec="$tmp/rec"
work="$tmp/game checkout"
mkdir -p "$base/probes/playtest" "$rec" "$work/.testserver"
for tool in run clients; do
  cat > "$base/probes/playtest/$tool" <<'STUB'
#!/bin/bash
{ printf '%s\n' "$(basename "$0")"; printf '%s\n' "$@"; } > "$REC/args"
printf 'SUITE=%s\nSHA=%s\nARCADE_BASE=%s\n' "${SUITE-unset}" "${SHA-unset}" "${ARCADE_BASE-unset}" > "$REC/env"
STUB
  chmod +x "$base/probes/playtest/$tool"
done
cat > "$base/probes/playtest/provision-server" <<'STUB'
#!/bin/bash
set -eu
printf '%s\n' "$@" > "$REC/provision"
if [[ ! -e $1 ]]; then
  mkdir "$1"
  printf '[General]\nPort = 30923\n' > "$1/ServerConfig.toml"
  printf binary > "$1/BeamMP-Server"
  printf 'port=30923\nmanaged=yes\n'
elif [[ -f $1/ServerConfig.toml && -f $1/BeamMP-Server ]]; then
  printf 'port=30814\nmanaged=no\n'
else
  echo 'incomplete test server; expected BeamMP-Server and ServerConfig.toml' >&2
  exit 1
fi
STUB
chmod +x "$base/probes/playtest/provision-server"
printf '[General]\nName = "Port = 5"\nPort = 30814\nAuthKey = ""\n' > "$work/.testserver/ServerConfig.toml"
printf binary > "$work/.testserver/BeamMP-Server"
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
fresh() { rm -f "$rec/args" "$rec/env" "$rec/provision" "$rec/start"; }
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
  local suite=$1 sha=${2-} mode=${3:-fixture}
  args
  local run_dir=${got[7]}
  if [[ ! $run_dir =~ ^\.playtest/.*-[0-9]{8}-[0-9]{6}-[0-9a-f]{4}/suites$ ]]; then printf 'bad keep folder: %s\n' "$run_dir" >&2; exit 1; fi
  local report=${run_dir%/suites}
  if [[ ${got[9]} != "$report" ]]; then printf 'report differs: %s\n' "${got[9]}" >&2; exit 1; fi
  if [[ $report != ".playtest/$suite-"* ]]; then printf 'run folder does not start with the suite: %s\n' "$report" >&2; exit 1; fi
  local want=(run suite --suite "$suite" --checkout "$here" --keep "$run_dir" --report "$report")
  if [[ $mode == managed ]]; then
    want+=(--server-port 30923 --managed-server)
  else
    want+=(--server-port 30814 --server-unit cnr-testserver)
  fi
  want+=(--server-log .testserver/server-run.out --stage ./scripts/server --stage-arg start-test)
  if [[ -n $sha ]]; then want+=(--sha "$sha"); fi
  expect_equal "${want[@]}"
}

git -C "$base" init -q
git -C "$base" add .
git -C "$base" commit -qm runner
pin=$(git -C "$base" rev-parse HEAD)
canonical=https://github.com/softbody-arcade/arcade-base
git init -q
git -c protocol.file.allow=always submodule add -q -- "$base" base
git config -f .gitmodules submodule.base.url "$canonical"
git config submodule.base.url "$canonical"
git -C base remote set-url origin "$canonical"
git add .gitmodules base
git commit -qm 'pin runner'
reviewed=$(git rev-parse HEAD)

mv .testserver "$tmp/fixture"
fresh
mk playtest SUITE=cnr_playtest_smoke SHA="$reviewed"
check_suite_call cnr_playtest_smoke "$reviewed" managed
grep -Fxq "ARCADE_BASE=$here/base" "$rec/env"
grep -Fxq '.testserver' "$rec/provision"
[[ ! -e $rec/start ]]
mv .testserver "$tmp/managed-server"

fresh
mk playtest-sign-in
args
expect_equal run sign-in --checkout "$here"
[[ ! -e $rec/provision && ! -e $rec/start && ! -e .testserver ]]

refuse_pinned() {
  fresh
  if mk playtest SUITE=cnr_playtest_smoke > "$tmp/out" 2>&1; then
    printf 'unexpectedly used default runner with %s\n' "$1" >&2
    exit 1
  fi
  grep -q "$2" "$tmp/out"
  [[ ! -e $rec/args && ! -e $rec/provision && ! -e .testserver ]]
}

mv base "$tmp/pinned-checkout"
refuse_pinned 'no checkout' 'submodule'
mkdir base
cp -a "$base/probes" base/
refuse_pinned 'ordinary directory containing a runner' 'submodule'
rm -rf base
mv "$tmp/pinned-checkout" base
printf 'dirty\n' >> base/probes/playtest/run
refuse_pinned 'modified runner' 'clean'
git -C base restore probes/playtest/run
printf 'untracked\n' > base/extra
refuse_pinned 'untracked local file' 'clean'
rm base/extra
git -C base -c core.hooksPath=/dev/null commit -qm other --allow-empty
refuse_pinned 'different submodule HEAD' 'pin'
other=$(git -C base rev-parse HEAD)
git add base
git -C base checkout -q "$pin"
refuse_pinned 'different staged gitlink' 'pin'
git -C base checkout -q "$other"
refuse_pinned 'checkout matching only the staged gitlink' 'pin'
git -C base checkout -q "$pin"
git add base
git config -f .gitmodules submodule.base.url https://example.invalid/arcade-base
refuse_pinned 'wrong manifest URL' 'URL'
git restore .gitmodules
git config submodule.base.url https://example.invalid/arcade-base
refuse_pinned 'wrong configured submodule URL' 'URL'
git config submodule.base.url "$canonical"
git -C base remote set-url origin https://example.invalid/arcade-base
refuse_pinned 'wrong runner checkout URL' 'URL'
git -C base remote set-url origin "$canonical"

for tool in run provision-server; do
  script="probes/playtest/$tool"
  git -C base update-index --assume-unchanged "$script"
  printf '\n# concealed change\n' >> "base/$script"
  [[ -z $(git -C base status --porcelain) ]]
  refuse_pinned "a changed $tool concealed by the index" 'pinned'
  git -C base update-index --no-assume-unchanged "$script"
  git -C base restore "$script"

  printf '/%s\n' "$script" > base/.gitignore
  git -C base rm --cached -q "$script"
  git -C base add .gitignore
  git -C base commit -qm "pin without $tool"
  git add base
  git commit -qm "pin base without $tool"
  [[ -x base/$script && -z $(git -C base status --porcelain) ]]
  refuse_pinned "an ignored executable $tool missing from the pin" 'pinned'
  git reset -q --hard "$reviewed"
  git -C base checkout -q -f "$pin"
done

git -C base update-index --chmod=-x probes/playtest/run
git -C base -c core.filemode=false commit -qm 'pin with nonexecutable runner'
git add base
git commit -qm 'pin nonexecutable runner'
git -C base config core.filemode false
[[ -x base/probes/playtest/run && -z $(git -C base status --porcelain) ]]
refuse_pinned 'a runner executable locally but not in the pin' 'pinned'
git reset -q --hard "$reviewed"
git -C base checkout -q -f "$pin"
git -C base config core.filemode true

mv "$tmp/fixture" .testserver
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
ARCADE_BASE="$base" mk game
args
expect_equal run game --checkout "$here" --server-port 30814 --server-unit cnr-testserver --server-log .testserver/server-run.out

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
ARCADE_BASE="$base" mk game
args
expect_equal run game --checkout "$here" --server-port 30814 --server-unit cnr-testserver --server-log .testserver/server-run.out

for config in '[General]\nPort = "30814"' '[General]\nPort = 30_814' \
  '[General]\nPort = 30814junk' '[General]\nPort = 65536' \
  '[General]\nPort = 100000' '[General]\nPort = 30814\n"Port" = 1234' \
  'Port = 30814\nGeneral.Port = 1234' \
  '[Other]\nPort = 1234' '[Other]\nPort = 1234\n[General]' \
  '[Other]\nName = """\n[General]\nPort = 1234\n"""'; do
  printf '%b\n' "$config" > .testserver/ServerConfig.toml
  fresh
  if ARCADE_BASE="$base" mk game > "$tmp/out" 2>&1; then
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

mv .testserver/ServerConfig.toml .testserver/ServerConfig.toml.off
for target in game playtest; do
  fresh
  if ARCADE_BASE="$base" mk "$target" SUITE=smoke > "$tmp/out" 2>&1; then exit 1; fi
  grep -q 'ServerConfig.toml' "$tmp/out"
  if [[ -e $rec/args ]]; then exit 1; fi
done
[[ -f .testserver/BeamMP-Server && ! -e .testserver/ServerConfig.toml ]]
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
git -C "$root" check-ignore -q -- ..testserver.arcade-provision.lock
if git -C "$root" check-ignore -q -- ..localserver.arcade-provision.lock; then exit 1; fi
printf 'playtest target checks passed\n'
