#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<guard>...]
Leaves out one guard of the design at a time and expects TLC to find the harm it is there
to prevent: an invariant, or ForgetFinishes for the temporal one. Exit 0: every one of them was found.
EOF
}

expected='
answerFirst NothingIsSentAfterForgetFinished
oncePerMac NoAlertAfterAConfirmedRemoval
pinnedOnly NoSilentAccess
asksOnce ForgetFinishes
cutOffAnswers ForgetFinishes
sparesOwn NoAnswerIsCutOffByTheGate
forgetFirst NothingIsServedAfterTheRemoval
recordFirst NothingIsServedAfterTheRemoval
viewRefusalCounts AnAlertHasAReason
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r guard harm; do
  [[ -n "$guard" ]] || continue
  [[ $# -eq 0 || " $* " == *" $guard "* ]] || continue
  name="without-$guard.$harm"
  cfg="$logs/$name.cfg"
  if [[ "$harm" == "ForgetFinishes" ]]; then
    sed -e "/Guards = /s/\"$guard\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/' \
      -e '/^INVARIANTS/,/^PROPERTIES/{/^  /d;}' -e '/^INVARIANTS/d' "$here/Forget.cfg" > "$cfg"
  else
    sed -e "/Guards = /s/\"$guard\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/' \
      -e '/^INVARIANTS/,/^CHECK/{/^  /d;}' -e '/^PROPERTIES/d' -e "s/^INVARIANTS/INVARIANTS $harm/" \
      "$here/Forget.cfg" > "$cfg"
  fi
  code=0
  bash "$here/tlc.sh" "$here/Forget.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  if [[ "$harm" == "ForgetFinishes" ]]; then
    found="$(grep -m1 -o 'Temporal properties were violated' "$logs/$name.log" | sed 's/.*/ForgetFinishes/' || true)"
  else
    found="$(sed -n 's/^Error: Invariant \(.*\) is violated.*$/\1/p' "$logs/$name.log" | head -1)"
  fi
  if [[ $code -eq 1 && "$found" == "$harm" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$harm"
    failed=1
  fi
done <<< "$expected"
exit $failed
