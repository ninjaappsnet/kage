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
byId INVARIANT OnlyWhatWasMeant
ownIds INVARIANT OnlyWhatWasMeant
shownIsAsked INVARIANT OnlyWhatWasMeant
settles INVARIANT OnlyWhatWasMeant
settlesAgain INVARIANT OnlyWhatWasMeant
boundAtTheTap INVARIANT OnlyWhatWasMeant
silentEnd INVARIANT NothingWithoutATap
onceOnly INVARIANT AtMostOnce
looksFirst INVARIANT NeverIntoTheVoid
onlySent INVARIANT SaysOnlyWhatIsKnown
staysUnknown INVARIANT SaysOnlyWhatIsKnown
goesWithItsHook INVARIANT ClosedCardsClose
wholeLists INVARIANT ClosedCardsClose
keepsItsPlace PROPERTY ReadInPeace
oneOwner PROPERTY ToldOnlyItsOwner
asksAgain PROPERTY ToldOnlyItsOwner
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r guard kind property; do
  [[ -n "$guard" ]] || continue
  [[ $# -eq 0 || " $* " == *" $guard "* ]] || continue
  name="without-$guard.$property"
  cfg="$logs/$name.cfg"
  sed -e "/Guards = /s/\"$guard\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/' \
    -e '/^INVARIANTS/,$d' "$here/Answer.cfg" > "$cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/Answer.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$logs/$name.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$property"
    failed=1
  fi
done <<< "$expected"
if [[ $# -eq 0 || " $* " == *" byView "* ]]; then
  sed 's/"byView"//' "$here/Sight.cfg" > "$logs/without-byView.cfg"
  code=0
  bash "$here/tlc.sh" "$here/Sight.tla" "$logs/without-byView.cfg" > "$logs/without-byView.log" 2>&1 < /dev/null || code=$?
  if [[ $code -eq 1 ]] && grep -q '^Error: Temporal properties were violated' "$logs/without-byView.log"; then
    printf 'byView\tfound: SettlesInTheEnd\n'
  else
    printf 'byView\tNOT AS EXPECTED: exit %s\n' "$code"
    failed=1
  fi
fi
exit $failed
