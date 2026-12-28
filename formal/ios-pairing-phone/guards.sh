#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<name>...]
Leaves out one part of the design at a time and compares what TLC finds with what is expected.
  without:<guard>[+<guard>]  the design with that left out
  asItIs                     the design unchanged: what isn't cut off must still go
A property is run with Phone.cfg, one about what comes in the end with PhoneEnds.cfg.
A row that ends in "holds" expects TLC to find nothing. Exit 0: everything came out as expected.
EOF
}

expected='
left without:withdrawsWhenLeft INVARIANT NothingGoesAfterItWasCutOff red
closed without:withdrawsWhenClosed INVARIANT NothingGoesAfterItWasCutOff red
startOver without:withdrawsOnStartOver INVARIANT NothingGoesAfterItWasCutOff red
looksFirst without:looksFirst INVARIANT NothingGoesAfterItWasCutOff red
looksInTheTurn without:looksInTheTurn INVARIANT NothingGoesAfterItWasCutOff red
looksBeforeDialling without:looksBeforeDialling INVARIANT NothingGoesAfterItWasCutOff red
looksLast without:looksLast INVARIANT NothingGoesAfterItWasCutOff red
answersOld without:looksBeforeAnswering+answersCompared INVARIANT NothingOldOnTheScreen red
answersCode without:looksBeforeAnswering+answersCompared INVARIANT TheCodeIsOfTheKeysTheDeviceHas red
answersStored without:looksBeforeAnswering+answersCompared INVARIANT StoredAsConfirmed red
onlyLooks without:answersCompared INVARIANT NothingOldOnTheScreen holds
onlyCompares without:looksBeforeAnswering INVARIANT NothingOldOnTheScreen holds
endsBeforeTheNext without:endsBeforeTheNext INVARIANT NoAttemptIsReplaced red
keepsKeys without:keepsKeys INVARIANT ListedMacsKeepTheirKeys red
findsItsPairing without:findsItsPairing INVARIANT ANewSheetIsLeftAlone red
byInvite without:byInvite INVARIANT ItsOwnSheetCloses red
ownCancelIdCode without:ownCancelId PROPERTY ACodeComes red
ownCancelIdPair without:ownCancelId PROPERTY TypedDigitsPair red
storesOutsidePairing without:storesOutsidePairing PROPERTY ConfirmedIsListed red
macsAreListed asItIs INVARIANT NoMacIsEverListed red
newKeysAreUsed asItIs INVARIANT NoNewKeysAreEverUsed red
sameCodeAgain asItIs INVARIANT TheSameCodeAgainIsLeftAlone red
failedWhileNotPaired asItIs INVARIANT NotStoredFindsOnlyThePaired red
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
for name; do
  grep -q "^$name " <<< "$expected" || { printf '%s\tno such name\n' "$name"; exit 2; }
done
while read -r name change kind property outcome; do
  [[ -n "$name" ]] || continue
  [[ $# -eq 0 || " $* " == *" $name "* ]] || continue
  if [[ "$kind" == PROPERTY ]]; then base="$here/PhoneEnds.cfg"; else base="$here/Phone.cfg"; fi
  cfg="$logs/$name.cfg"
  edits=(-e '/^INVARIANTS/,$d' -e '/^PROPERTIES/,$d')
  if [[ "$change" == without:* ]]; then
    for guard in $(printf '%s' "$change" | cut -d: -f2 | tr + ' '); do
      grep -q "Guards = .*\"$guard\"" "$base" || { printf '%s\tNOT AS EXPECTED: no guard %s\n' "$name" "$guard"; failed=1; continue 2; }
      edits+=(-e "/Guards = /s/\"$guard\", //" -e "/Guards = /s/, \"$guard\"}/}/")
    done
  fi
  sed "${edits[@]}" "$base" > "$cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/Phone.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  if [[ "$kind" == PROPERTY ]]; then sign='^Error: Temporal properties were violated'; else sign="^Error: Invariant $property is violated"; fi
  if [[ "$outcome" == red && $code -eq 1 ]] && grep -q "$sign" "$logs/$name.log"; then
    printf '%s\tfound: %s\n' "$name" "$property"
  elif [[ "$outcome" == holds && $code -eq 0 ]]; then
    printf '%s\tholds: %s\n' "$name" "$property"
  else
    printf '%s\tNOT AS EXPECTED: exit %s; expected %s: %s\n' "$name" "$code" "$outcome" "$property"
    failed=1
  fi
done <<< "$expected"
exit $failed
