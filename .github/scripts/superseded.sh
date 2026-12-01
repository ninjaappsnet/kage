#!/usr/bin/env bash
# Decides whether this main.yml run has been overtaken by a newer one, so it can
# stop before the slow part (test, archive, notarization) instead of doing the
# same work twice. A merge followed minutes later by a version bump is the
# common case: both pushes used to run the full pipeline back to back.
#
# Superseded = a newer main.yml run on main exists (queued, running or done,
# but not cancelled or skipped). That run builds this commit's changes too, and
# a push GitHub skipped by paths-ignore starts no run, so it can never take an
# app build's place. Never superseded:
#   - a release commit (the v<MARKETING_VERSION> tag points at GITHUB_SHA);
#   - when the tag or the run list can't be read: building twice is the safe side.
#
# On superseded it appends SUPERSEDED=true to $GITHUB_ENV; the following steps
# are guarded on it. It always exits 0.
set -uo pipefail

repo="${GITHUB_REPOSITORY:?}"
run_number="${GITHUB_RUN_NUMBER:?}"
sha="${GITHUB_SHA:?}"
workflow="${SUPERSEDED_WORKFLOW:-main.yml}"
config="${SUPERSEDED_CONFIG:-Configurations/Project.xcconfig}"

keep() {
  echo "Not superseded: $1"
  exit 0
}

version="$(awk -F' = ' '/^MARKETING_VERSION = /{gsub(/\r/,"",$2); print $2; exit}' "$config" 2>/dev/null)"
[ -n "$version" ] || keep "MARKETING_VERSION not found in $config"

# Both patterns: an annotated tag lists its own object and the commit it peels to.
if ! tags="$(git ls-remote --tags origin "v$version" "v$version^{}" 2>&1)"; then
  keep "could not read tag v$version ($tags)"
fi
if printf '%s\n' "$tags" | awk '{print $1}' | grep -qx "$sha"; then
  keep "this commit is release v$version"
fi

filter=".[] | select(.number > $run_number) | select(.conclusion != \"cancelled\" and .conclusion != \"skipped\") | .number"
if ! newer="$(gh run list -R "$repo" --workflow "$workflow" --branch main --limit 30 \
  --json number,status,conclusion --jq "$filter" 2>&1)"; then
  keep "could not list runs ($newer)"
fi
newer="$(printf '%s\n' "$newer" | grep -E '^[0-9]+$' | head -1)"
[ -n "$newer" ] || keep "no newer run than #$run_number"

echo "Superseded: run #$newer is newer and builds this commit's changes too; stopping here."
echo "SUPERSEDED=true" >> "${GITHUB_ENV:?}"
