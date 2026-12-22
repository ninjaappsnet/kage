#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: check-claude-answers.sh [<fact>...]
       check-claude-answers.sh --red [<fact>...]
Runs the installed Claude Code against a stand-in model on 127.0.0.1, in a temporary home and
without an account, and fails when something changed that Kage's answers from a device rely on.
It answers questions and refuses; it never allows a permission prompt.
--red takes away what each fact needs and fails unless the check notices.
CLAUDE_PROGRAM names another Claude Code than the one on the PATH.
EOF
}

case "${1:-}" in -h | --help) usage; exit 0 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"
command -v python3 > /dev/null || { echo "check-claude-answers: python3 is missing" >&2; exit 2; }
PYTHONDONTWRITEBYTECODE=1 exec python3 -I "$here/claude-answers/check.py" "$@"
