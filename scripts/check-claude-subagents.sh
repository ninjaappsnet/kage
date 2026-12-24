#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: check-claude-subagents.sh [<case>...]
       check-claude-subagents.sh --red [<case>...]
       check-claude-subagents.sh --record <folder>
Lets the installed Claude Code start made-up subagents against a stand-in model on 127.0.0.1, in a
temporary home and without an account, and fails when it no longer reports them (OSC 7501) the way
Kage reads them. No tool that could ask for a permission is ever called.
--red takes something out of what Claude Code reported and fails unless the check notices.
--record writes the reports of every case into a folder, for SubagentPresenceTests.
CLAUDE_PROGRAM names another Claude Code than the one on the PATH.
EOF
}

case "${1:-}" in -h | --help) usage; exit 0 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"
command -v python3 > /dev/null || { echo "check-claude-subagents: python3 is missing" >&2; exit 2; }
PYTHONDONTWRITEBYTECODE=1 exec python3 -I "$here/claude-subagents/check.py" "$@"
