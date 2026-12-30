#!/usr/bin/env bash
set -euo pipefail

# --help and what the owner says yes to are in claude-plan-trial/trial_plan.py.
here="$(cd "$(dirname "$0")" && pwd)"
command -v python3 > /dev/null || { echo "trial-claude-plan: python3 is missing" >&2; exit 2; }
exec python3 -I "$here/claude-plan-trial/trial_plan.py" "$@"
