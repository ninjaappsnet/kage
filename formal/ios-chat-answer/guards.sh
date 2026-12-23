#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<guard>...]
Leaves out one guard of the design at a time and expects TLC to find the harm it is there
to prevent. Exit 0: every one of them was found.
afterTheLook is no guard: it shows that what nobody claims, a file nobody touches between
Kage's last look and Claude's writing, really doesn't hold.
EOF
}

expected='
byId Answer INVARIANT OnlyWhatWasMeant
ownIds Answer INVARIANT OnlyWhatWasMeant
shownIsAsked Answer INVARIANT OnlyWhatWasMeant
settles Answer INVARIANT OnlyWhatWasMeant
settlesAgain Answer INVARIANT OnlyWhatWasMeant
boundAtTheTap Answer INVARIANT OnlyWhatWasMeant
silentEnd Answer INVARIANT NothingWithoutATap
onceOnly Answer INVARIANT AtMostOnce
looksFirst Answer INVARIANT NeverIntoTheVoid
onlySent Answer INVARIANT SaysOnlyWhatIsKnown
staysUnknown Answer INVARIANT SaysOnlyWhatIsKnown
goesWithItsHook Answer INVARIANT ClosedCardsClose
wholeLists Answer INVARIANT ClosedCardsClose
keepsItsPlace Answer PROPERTY ReadInPeace
oneOwner Answer PROPERTY ToldOnlyItsOwner
asksAgain Answer PROPERTY ToldOnlyItsOwner
onAtTheAsk Allow PROPERTY NothingAfterTheSwitch
onAtTheAnswer Allow PROPERTY NothingAfterTheSwitch
onlyToThoseWhoAsk Allow INVARIANT OnlyToThoseWhoAsk
saysWhich Allow INVARIANT RunsOnlyWhatWasAllowed
settlesAfterAReply Allow INVARIANT OnlyWhatWasMeant
itsOwnSwitch Change PROPERTY NothingAfterTheSwitch
onAfterReading Change PROPERTY NothingAfterTheSwitch
noticesWhileItReads Change INVARIANT ClosedCardsClose
looksAgain Change INVARIANT OnlyTheFileShown
byPlace Change INVARIANT OnlyTheFileShown
looksLast Change INVARIANT OnlyTheFileShown
inOneStep Change INVARIANT OnlyTheFileShown
onlyAllowLooks Change INVARIANT OnlyAnAllowanceIsDropped
closesAtTheDrop Change INVARIANT ADropIsTheEnd
remembersTheDrop Change INVARIANT TheSameTapHearsTheSame
dropIsNoAnswer Change INVARIANT SaysOnlyWhatIsKnown
dropIsFinal Change PROPERTY NoTapAfterADrop
afterTheLook Change PROPERTY UntouchedUntilWritten
byView Sight PROPERTY SettlesInTheEnd
startsAtTheTop Sight INVARIANT TappedOnlyWhenWhole
belowTheLastLine Sight INVARIANT TappedOnlyWhenWhole
settlesItself Sight INVARIANT NoStrayTap
settlesAfterWords Sight INVARIANT NoStrayTap
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r guard model kind property; do
  [[ -n "$guard" ]] || continue
  [[ $# -eq 0 || " $* " == *" $guard "* ]] || continue
  name="without-$guard.$property"
  cfg="$logs/$name.cfg"
  sed -e "/Guards = /s/\"$guard\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/' \
    -e '/^INVARIANTS/,$d' "$here/$model.cfg" > "$cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  spec=Answer; [[ "$model" != Sight ]] || spec=Sight
  code=0
  bash "$here/tlc.sh" "$here/$spec.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$logs/$name.log" | head -1)"
  if [[ -z "$found" ]] && grep -q '^Error: Temporal properties were violated' "$logs/$name.log"; then found="$property"; fi
  if [[ $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$property"
    failed=1
  fi
done <<< "$expected"
exit $failed
