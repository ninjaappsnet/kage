#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<guard or window>...]
Leaves out one guard of the design at a time (two where either one is enough) and expects
TLC to find the harm it is there to prevent. Then asks for each window the design leaves open
and expects TLC to find it.
Exit 0: every one of them was found.
EOF
}

expected='
oneTabPerId PROPERTY OneEmptyTab
oneTabPerId INVARIANT OnlyIntoItsTab
oneTabPerId,opensOnce INVARIANT AtMostOneTabPerTap
oneAtATime INVARIANT OnlyIntoItsTab
opensOnce PROPERTY NothingAgainWithoutATap
doubtsTheTab INVARIANT SaysOnlyWhatIsKnownOfTheTab
asksForTheSameId PROPERTY OneEmptyTab
absenceProvesNothing PROPERTY OneEmptyTab
keepsTheTab PROPERTY OneEmptyTab
keepsTheTab PROPERTY TheNextSendGoesToTheEmptyTab
waits INVARIANT ACalmStartArrives
staysWithTheTap PROPERTY OnlyWhileThePersonLooks
boundToItsTab INVARIANT OnlyIntoItsTab
onlyWhileItWaits PROPERTY AnOutcomeStays
onlyWhileItWaits PROPERTY OnlyWhileThePersonLooks
looks INVARIANT NothingWithoutALook
namesTheTalk INVARIANT OnlyTheClaudeThatWasIdle
saysOnce INVARIANT AtMostOncePerTap
doubtsTheMessage INVARIANT BackMeansNothingWasTyped
learnsFromTheList INVARIANT ShowsATabTheMacLists
laterList PROPERTY OneEmptyTab
letsGoOfAClosedTab PROPERTY AClosedTabIsLetGo
window INVARIANT NothingChangesAfterTheLook
window PROPERTY NoTabComesLate
window INVARIANT OnlyIntoATabOfTheSameTap
window PROPERTY AnEndedAppLeavesNoEmptyTab
window INVARIANT OnlyTheFirstTapEverTypes
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r guard kind property; do
  [[ -n "$guard" ]] || continue
  [[ $# -eq 0 || " $* " == *" $guard "* || " $* " == *" $property "* ]] || continue
  name="without-$guard.$property"
  cfg="$logs/$name.cfg"
  sed -E -e "/Guards = /s/\"($(printf '%s' "$guard" | tr , '|'))\"(, )?//g" -e '/Guards = /s/, \}/}/' \
    -e '/^INVARIANTS/,$d' "$here/Start.cfg" > "$cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/Start.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$logs/$name.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$property"
    failed=1
  fi
done <<< "$expected"
exit $failed
