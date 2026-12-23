#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: check-claude-changes.sh [<case>...]
       check-claude-changes.sh --red
Holds the changes recorded in claude-changes/cases.json, which Kage's own are tested against, beside
the diff the installed Claude Code draws in its prompt. Claude Code runs against a stand-in model on
127.0.0.1, in a temporary home and without an account. Every prompt is refused.
Prints each line it could not compare because Claude Code cuts its diff.
--red alters every recorded change and fails unless the check notices.
CLAUDE_PROGRAM names another Claude Code than the one on the PATH.
EOF
}

case "${1:-}" in -h | --help) usage; exit 0 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"
command -v python3 > /dev/null || { echo "check-claude-changes: python3 is missing" >&2; exit 2; }
PYTHONDONTWRITEBYTECODE=1 exec python3 -I "$here/claude-changes/check.py" "$@"
