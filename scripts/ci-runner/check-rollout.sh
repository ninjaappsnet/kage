#!/bin/zsh
# R9: every Mac but ahmets-mac-mini-2 passed kage's make test under its probation label (a green runner-probation run on that
# runner) before carrying the default labels; ahmets-mac-mini-2 has one runner; kage no longer serializes on macos-runner.
set -u
here=${0:A:h}
root=$here
repo_root=${root:h:h}
fail=0
"$here/check-fleet.sh" >/dev/null || { echo "FAIL the fleet check (check-fleet.sh) does not pass"; fail=1; }
graduated=$(gh api "repos/ninjaappsnet/kage/actions/workflows/runner-probation.yml/runs?status=success&per_page=50" \
  --jq '.workflow_runs[].id' 2>/dev/null | while read -r run; do
    gh api "repos/ninjaappsnet/kage/actions/runs/$run/jobs" --jq '.jobs[] | select(.conclusion == "success") | .runner_name'
  done | sort -u)
while IFS=$'\t' read -r name address laptop extra; do
  [[ -z "$name" || "$name" == \#* || "$name" == ahmets-mac-mini-2 ]] && continue
  echo "$graduated" | grep -qx "$name" || { echo "FAIL $name has no green runner-probation run"; fail=1; }
done < "$root/fleet.tsv"
if grep -q "group: *macos-runner" "$repo_root"/.github/workflows/*.yml; then echo "FAIL kage still serializes on the macos-runner lock"; fail=1; fi
(( fail )) || echo "ok: rollout complete"
exit $fail
