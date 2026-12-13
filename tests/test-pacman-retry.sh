#!/bin/bash
# scripts/pacman-retry.sh: pacman runs again only when a download was cut, and
# gives back pacman's own status. A fake pacman prints, on each call, the
# stderr a real pacman 7.1 printed in that case, and records its arguments.
#
#   tests/test-pacman-retry.sh

set -uo pipefail

script=$(realpath "$(dirname "$0")/../scripts/pacman-retry.sh")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
failures=0

check() {
  local name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

mkdir "$work/bin"
cat > "$work/bin/pacman" <<'FAKE'
#!/bin/bash
echo "$*" >> "$CALLS"
n=$(wc -l < "$CALLS")
[[ -f $ERRORS/$n ]] || exit 0
cat "$ERRORS/$n" >&2
exit 7
FAKE
chmod +x "$work/bin/pacman"

# The two endings a stream reset gave in real builds, and a failure no rerun fixes.
cut_library='error: failed retrieving file '\''linux-big73-7.3.8-2-x86_64.pkg.tar.zst'\'' from packages.biglinux.com.br : HTTP/2 stream 3 reset by server (error 0x1 PROTOCOL_ERROR)
error: failed to commit transaction (download library error)'
cut_skipped='error: failed retrieving file '\''qt6-webengine-6.140.0-1-x86_64.pkg.tar.zst'\'' from mirrors.manjaro.org : HTTP/2 stream 13 reset by server (error 0x1 PROTOCOL_ERROR)
warning: too many errors from mirrors.manjaro.org, skipping for the remainder of this transaction
warning: failed to retrieve some files
error: failed to commit transaction (unexpected error)'
# A caller's --color=always wins over ours; the color resets inside the line.
cut_colored=$'\e[1;31merror: \e[0mfailed retrieving file '\''base-3-2-any.pkg.tar.zst'\'' from mirrors.manjaro.org : HTTP/2 stream 1 reset by server (error 0x1 PROTOCOL_ERROR)'
conflict='error: failed to commit transaction (conflicting files)'

# runs WANT ERROR...: one ERROR per failing call; WANT is "exit status/calls".
runs() {
  local want=$1 dir n=0 error status=0; shift
  dir=$(mktemp -d "$work/case.XXXXXX")
  mkdir "$dir/errors"
  for error; do
    n=$((n + 1))
    printf '%s\n' "$error" > "$dir/errors/$n"
  done
  : > "$dir/calls"
  CALLS=$dir/calls ERRORS=$dir/errors PATH="$work/bin:$PATH" \
    "$script" -S --noconfirm base > /dev/null 2>&1 || status=$?
  [ "$status/$(wc -l < "$dir/calls")" = "$want" ]
}

check "a clean transaction runs once" runs 0/1
check "a cut download is installed on the rerun" runs 0/2 "$cut_library"
check "a cut with another final error is rerun too" runs 0/2 "$cut_skipped"
check "a cut in color is rerun too" runs 0/2 "$cut_colored"
check "four cuts in a row still install" runs 0/5 "$cut_library" "$cut_library" "$cut_skipped" "$cut_library"
check "five cuts give up with pacman's status" runs 7/5 \
  "$cut_library" "$cut_library" "$cut_library" "$cut_library" "$cut_library"
check "a conflict is not rerun" runs 7/1 "$conflict"
check "a conflict after a cut stops there" runs 7/2 "$cut_library" "$conflict"

: > "$work/calls"
CALLS=$work/calls ERRORS=$work/none PATH="$work/bin:$PATH" "$script" -Syyu --needed --noconfirm
check "pacman gets the arguments as given" [ "$(< "$work/calls")" = '--color=never -Syyu --needed --noconfirm' ]

mkdir "$work/shown"
printf '%s\n' "$cut_library" > "$work/shown/1"
: > "$work/calls"
CALLS=$work/calls ERRORS=$work/shown PATH="$work/bin:$PATH" "$script" -S base 2> "$work/stderr"
check "pacman's errors still reach the log" [ "$(grep -c 'reset by server' "$work/stderr")" = 1 ]

if ((failures)); then echo "$failures failed"; exit 1; fi
echo "all passed"
