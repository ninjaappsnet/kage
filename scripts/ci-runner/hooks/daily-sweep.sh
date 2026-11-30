#!/bin/bash
# Daily sweep (launchd agent local.dev-cleanup): catches what the job-completed hook missed
# and caps things that grow over time. Touches only the internal disk.
#   - runner workspaces: git clean -ffdx (skipped for a runner while it runs a job), _temp emptied
#   - runner _diag logs older than 14 days
#   - Xcode DerivedData folders untouched for 7 days (*.noindex caches are left to Xcode)
#   - simulators whose runtime is gone (simctl delete unavailable)
home="${SWEEP_HOME:-$HOME}"
derived="${SWEEP_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData}"
hook="$(cd "$(dirname "$0")" && pwd)/job-completed.sh"
echo "[sweep] $(date '+%Y-%m-%d %H:%M:%S')"

busy() { # $1 = runner folder; true while that runner is running a job
  case "${SWEEP_BUSY_CHECK:-auto}" in
    always) return 0;; never) return 1;;
    *) ps -axo comm= | grep -Fxq "$1/bin/Runner.Worker";;
  esac
}

for r in "$home"/actions-runner-*/; do
  r="${r%/}"; [ -d "$r/_work" ] || continue
  if busy "$r"; then
    echo "[sweep] a runner job is running; leaving workspaces in $r alone"
  else
    for ws in "$r"/_work/*/*/; do
      ws="${ws%/}"; case "$(basename "$(dirname "$ws")")" in _*) continue;; esac
      GITHUB_WORKSPACE="$ws" RUNNER_TEMP="" "$hook"
    done
    [ -d "$r/_work/_temp" ] && GITHUB_WORKSPACE="" RUNNER_TEMP="$r/_work/_temp" "$hook"
  fi
  [ -d "$r/_diag" ] && find "$r/_diag" -type f -name '*.log' -mtime +14 -delete 2>/dev/null
done

if [ -d "$derived" ]; then
  for d in "$derived"/*/; do
    d="${d%/}"; case "$d" in *.noindex) continue;; esac
    if [ -z "$(find "$d" -maxdepth 3 -mtime -7 -print -quit 2>/dev/null)" ]; then
      echo "[sweep] removing stale DerivedData $(basename "$d")"; rm -rf "$d"
    fi
  done
fi

[ -n "${SWEEP_SKIP_SIMCTL:-}" ] || xcrun simctl delete unavailable 2>/dev/null
exit 0
