#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<guard>...]
Leaves out one guard of the design at a time and expects TLC to find the harm it is there
to prevent. Exit 0: every one of them was found.
EOF
}

expected='
quietMeansNone ANumberIsRight
newRecordCantTell ANumberIsRight
clearEndsAll OnlyWhatWasLastSaidToWork
promptEndsAll OnlyWhatWasLastSaidToWork
promptEndsAllAfterAnError OnlyWhatWasLastSaidToWork
onlyWhenKnown ANumberIsRight
onlyWhileItWorks NoneOfAnEndedSession
clearEndsOne OnlyWhatWasLastSaidToWork
goneEndsAll OnlyWhatWasLastSaidToWork
goneBesideAnotherEndsAll NoneOfAnEndedSession
closingEndsAll NothingIsListedForAClosedTab
restoredCantTell ANumberIsRight
changeCantTell ANumberIsRight
lateCantTell ANumberIsRight
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r guard invariant; do
  [[ -n "$guard" ]] || continue
  [[ $# -eq 0 || " $* " == *" $guard "* ]] || continue
  name="without-$guard.$invariant"
  cfg="$logs/$name.cfg"
  sed -e "/Guards = /s/\"$guard\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/' \
    -e '/^INVARIANTS/,/^CHECK/{/^  /d;}' -e "s/^INVARIANTS/INVARIANTS $invariant/" "$here/Subagents.cfg" > "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/Subagents.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -n 's/^Error: Invariant \(.*\) is violated.*$/\1/p' "$logs/$name.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$invariant" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$invariant"
    failed=1
  fi
done <<< "$expected"
exit $failed
