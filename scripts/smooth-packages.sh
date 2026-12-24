#!/bin/bash
# gjs-smooth and mutter-smooth only work with the gjs and mutter they were built
# for. This builds the ones that are missing from our repositories or are for
# another version than Manjaro ships: community-testing follows Manjaro testing,
# community-stable follows Manjaro stable. It waits, and fails when a build does.
#
# Needs GH_TOKEN and GITHUB_REPOSITORY; prints one line per package and repository.

set -euo pipefail

# mirrors.manjaro.org answers 403 to GitHub's runners.
manjaro=${MANJARO_REPO:-https://mirrors.ocf.berkeley.edu/manjaro}
community=${COMMUNITY_REPO:-https://repo.communitybig.org}
source_url=https://github.com/big-comm/big-gnome-center

die() { echo "error: $*" >&2; exit 1; }

# Lists "name version-release" of every package in the database at $1.
list() {
  local entries
  entries=$(curl -fsSL --retry 3 --max-time 120 "$1" | tar -tzf -) || return
  sed -nE 's|^(.+)-([^-]+-[^-]+)/$|\1 \2|p' <<<"$entries"
}

version() {
  awk -v name="$2" '$1 == name { print $2 }' <<<"$1"
}

requests=()
for branch in testing stable; do
  upstream=$(list "$manjaro/$branch/extra/x86_64/extra.db")
  published=$(list "$community/community-$branch/x86_64/community-$branch.db")
  for name in gjs mutter; do
    wanted=$(version "$upstream" "$name")
    [[ -n $wanted ]] || die "Manjaro $branch has no $name"
    # 51.2-2 is built as 51.2.r2-1
    wanted=${wanted%-*}.r${wanted##*-}
    have=$(version "$published" "$name-smooth")

    if [[ ${have%-*} == "$wanted" ]]; then
      echo "$branch: $name-smooth $have is up to date"
    else
      echo "$branch: $name-smooth ${have:-missing}, building $wanted"
      requests+=("$(jq -nc --arg name "$name-smooth" --arg branch "$branch" --arg url "$source_url" '{
        event_type: $name,
        client_payload: {
          url: $url, branch: "main", branch_type: $branch,
          manjaro_branch: $branch, pkgbuild_dir: $name
        }
      }')")
    fi
  done
done
((${#requests[@]})) || exit 0

# builds JQ_FILTER: the ids of the dispatched builds that pass the filter.
builds() {
  gh run list --repo "$GITHUB_REPOSITORY" --workflow build-package.yml \
    --event repository_dispatch --json databaseId,displayTitle --jq "$1"
}

last=$(builds '.[0].databaseId // 0')
names=$(printf '%s\n' "${requests[@]}" | jq -c .event_type | sort -u | paste -sd,)
for request in "${requests[@]}"; do
  gh api "repos/$GITHUB_REPOSITORY/dispatches" --input - <<<"$request"
done

# A dispatch does not say which run it started: take the ones that appear.
runs=()
for ((try = 0; try < 12 && ${#runs[@]} < ${#requests[@]}; try++)); do
  sleep "${POLL_SECONDS:-10}"
  found=$(builds ".[] | select(.databaseId > $last and (.displayTitle | IN($names))) | .databaseId")
  mapfile -t runs < <(printf '%s' "$found")
done
((${#runs[@]} >= ${#requests[@]})) || die "only ${#runs[@]} of ${#requests[@]} builds started"

failed=()
for run in "${runs[@]}"; do
  gh run watch "$run" --repo "$GITHUB_REPOSITORY" --interval 30 --exit-status >/dev/null ||
    failed+=("https://github.com/$GITHUB_REPOSITORY/actions/runs/$run")
done
((${#failed[@]} == 0)) || die "these builds failed: ${failed[*]}"
echo "All ${#runs[@]} builds succeeded."
