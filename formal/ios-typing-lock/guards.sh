#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<name>...]
Changes LateActions.cfg in one place at a time and compares what TLC finds with what is expected.
  without:<guard>  the permit's design with that guard left out: TLC must find the harm it prevents
  today:<way>      the design before the permit, with only that way for a cancel to come to nothing
  asItIs           the design unchanged: what isn't cut off must still go
A row that ends in "holds" expects TLC to find nothing. Exit 0: everything came out as expected.
EOF
}

expected='
actionBegun today:actionBegun INVARIANT NothingGoesAfterItWasCutOff red
actionAsked today:actionAsked INVARIANT NothingGoesAfterItWasCutOff red
photosBegun today:photosBegun INVARIANT NothingGoesAfterItWasCutOff red
withdraws without:withdraws INVARIANT NothingGoesAfterItWasCutOff red
looksLast without:looksLast INVARIANT NothingGoesAfterItWasCutOff red
photosToo without:photosToo INVARIANT NothingGoesAfterItWasCutOff red
ownPermit without:ownPermit INVARIANT NothingGoesAfterItWasCutOff red
ownPermitForActions without:ownPermit INVARIANT NoActionGoesAfterItWasCutOff holds
actionsGo asItIs INVARIANT NoActionGoes red
photosGo asItIs PROPERTY NoPhotosGo red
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
  cfg="$logs/$name.cfg"
  what="$(printf '%s' "$change" | cut -d: -f2)"
  case "$change" in
    without:*) edits=(-e "/Guards = /s/\"$what\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/') ;;
    today:*) edits=(-e 's/Design = "permit"/Design = "cancel"/' -e "s/Ways = {}/Ways = {\"$what\"}/") ;;
    asItIs) edits=(-e '') ;;
  esac
  sed "${edits[@]}" -e '/^INVARIANTS/,$d' "$here/LateActions.cfg" > "$cfg"
  if [[ "$change" != asItIs ]] && diff -q <(sed '/^INVARIANTS/,$d' "$here/LateActions.cfg") "$cfg" > /dev/null; then
    printf '%s\tNOT AS EXPECTED: %s changed nothing in LateActions.cfg\n' "$name" "$change"; failed=1; continue
  fi
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/TypingLock.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$logs/$name.log" | head -1)"
  if [[ "$outcome" == red && $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$name" "$found"
  elif [[ "$outcome" == holds && $code -eq 0 ]]; then
    printf '%s\tholds: %s\n' "$name" "$property"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s; expected %s: %s\n' "$name" "$code" "${found:-nothing found}" "$outcome" "$property"
    failed=1
  fi
done <<< "$expected"
exit $failed
