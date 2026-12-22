#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<guard or window>...]
Leaves out one guard of the design at a time (several where any of them is enough) and expects
TLC to find the harm it is there to prevent. Then asks for each window the design leaves open
and expects TLC to find it.
Exit 0: every one of them was found.
EOF
}

expected='
names,compares INVARIANT NamesTheFilesConversation
names,compares,looksAgain PROPERTY OnlyIntoTheFilesSession
compares PROPERTY AsksOnlyForWhatMayGo
looksAgain PROPERTY NothingOnceTheChatShowsAnother
onTop PROPERTY OnlyFromTheTop
closesWithItsChat INVARIANT OnlyOverItsChat
keepsTheText INVARIANT NoTextIsLost
saysWhy PROPERTY SaysWhy
window PROPERTY OnlyIntoTheFilesVersion
window PROPERTY NothingIsTypedOverAFile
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
    -e '/^INVARIANTS/,$d' "$here/Reply.cfg" > "$cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/Reply.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$logs/$name.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$guard" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$guard" "$code" "${found:-nothing}" "$property"
    failed=1
  fi
done <<< "$expected"
exit $failed
