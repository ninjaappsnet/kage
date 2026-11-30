#!/bin/zsh
# R10: the ops doc and the project memory describe the gate, the labels and the runner layout.
set -u
here=${0:A:h}
repo_root=${here:h:h:h}
doc=$repo_root/docs/kage-fork-operations.md
memory=$HOME/.claude/projects/-Users-ahmetcetin-Developer-sides-kage/memory
fail=0
for phrase in "ci-runner-gate" "kage-release" "probation" "one runner per Mac" "scripts/ci-runner"; do
  grep -qi -- "$phrase" "$doc" || { echo "FAIL docs/kage-fork-operations.md does not mention: $phrase"; fail=1; }
done
grep -rqi "ci-runner-gate\|runner gate" "$memory" 2>/dev/null || { echo "FAIL no project memory describes the runner gate"; fail=1; }
grep -qi "runner" "$memory/MEMORY.md" 2>/dev/null || { echo "FAIL MEMORY.md has no pointer to the runner setup"; fail=1; }
(( fail )) || echo "ok: records describe the runner setup"
exit $fail
