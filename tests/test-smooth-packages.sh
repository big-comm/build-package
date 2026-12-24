#!/bin/bash
# scripts/smooth-packages.sh: builds only what is missing or for another version than
# the matching Manjaro branch has, and fails when a database or a build does.
#
#   tests/test-smooth-packages.sh

set -uo pipefail

script=$(realpath "$(dirname "$0")/../scripts/smooth-packages.sh")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
failures=0

check() {
  local name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

# packages BRANCH LINE...: what pacman -Sl prints for that branch.
packages() {
  printf '%s\n' "${@:2}" "extra mutter-devkit 1-1" > "$work/$1"
}

run() {
  WORK=$work POLL_SECONDS=0 GITHUB_REPOSITORY=o/r \
    PATH="$work/bin:$PATH" CALLS="$work/calls" BUILD="${1-0}" "$script" >"$work/out" 2>&1
}

# asked: what was asked for, as "package repository manjaro-branch directory".
asked() {
  jq -r '"\(.event_type) \(.client_payload.branch_type) \(.client_payload.manjaro_branch) \(.client_payload.pkgbuild_dir)"' "$work/calls"
}

mkdir "$work/bin"
cat > "$work/bin/gh" <<'FAKE'
#!/bin/bash
case "$*" in
  "api repos/o/r/dispatches --input -") cat >> "$CALLS" ;;
  # Run 7 was there before; each request adds the next one.
  "run list "*) jq -s '[to_entries[] | {databaseId: (.key + 8), displayTitle: .value.event_type}]
    | reverse + [{databaseId: 7, displayTitle: "gjs-smooth"}]' "$CALLS" | jq -r "${*: -1}" ;;
  "run watch "*) echo "$3" >> "$CALLS.watched"; exit "$BUILD" ;;
  *) exit 99 ;;
esac
FAKE
cat > "$work/bin/docker" <<'FAKE'
#!/bin/bash
# The branch is the last argument.
cat "$WORK/${*: -1}"
FAKE
chmod +x "$work/bin/gh" "$work/bin/docker"

manjaro_testing=("extra gjs 2:1.90.2-1" "extra mutter 51.2-2")
manjaro_stable=("extra gjs 2:1.90.2-1" "extra mutter 51.2-1")

: > "$work/calls"
packages testing "${manjaro_testing[@]}" \
  "community-testing gjs-smooth 2:1.90.2.r1-3" "community-testing mutter-smooth 51.2.r2-1"
packages stable "${manjaro_stable[@]}" \
  "community-stable gjs-smooth 2:1.90.2.r1-3" "community-stable mutter-smooth 51.2.r1-1"
run
check "all current: succeeds" [ $? -eq 0 ]
check "and builds nothing" [ ! -s "$work/calls" ]

packages testing "${manjaro_testing[@]}" \
  "community-testing gjs-smooth 2:1.90.2.r1-1" "community-testing mutter-smooth 51.2.r1-4"
packages stable "${manjaro_stable[@]}" \
  "community-stable mutter-smooth 51.2.r1-1"
run
check "outdated and missing: succeeds" [ $? -eq 0 ]
check "and builds only those" \
  [ "$(asked)" = $'mutter-smooth testing testing mutter-smooth\ngjs-smooth stable stable gjs-smooth' ]

check "and waits for those" [ "$(sort "$work/calls.watched" | xargs)" = "8 9" ]

: > "$work/calls"
run 1
check "a failed build is an error" [ $? -ne 0 ]

: > "$work/calls"
unlink "$work/testing"
run
check "an unreadable database is an error" [ $? -ne 0 ]
check "and builds nothing" [ ! -s "$work/calls" ]

exit $((failures > 0))
