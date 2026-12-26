#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: guards.sh <folder for the logs> [<name>...]
Changes one thing in LoginNames.cfg at a time and expects TLC to find the harm. Exit 0:
every one of them was found.
  -<guard>    the design without that guard
  <name>=<n>  a bound of the world
  reached     the model does get to another login with its usage shown
  unseen      the one false "logged out" the design lets through
EOF
}

expected='
-look SeenAtTheNextLook
-after UsageIsTheirs
-after StatusIsTheirs
-cancel NothingOfTheOneBefore
-readOrder NeverBack
-pollsWait StatusIsTheirs
-fetchOnlyIn UsageIsTheirs
-throttle ThenRight
-identity StatusIsTheirs
-youngFile UsageIsTheirs
-unread UsageIsTheirs
Gap=2 UsageIsTheirs
Rest=0 UsageIsTheirs
reached NobodyNew
unseen NotEvenAnUnseenOne
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while read -r change invariant; do
  [[ -n "$change" ]] || continue
  [[ $# -eq 0 || " $* " == *" $change "* ]] || continue
  name="$change.$invariant"
  cfg="$logs/$name.cfg"
  edit=(-e '/^INVARIANTS/,/^CHECK/{/^  /d;}' -e "s/^INVARIANTS/INVARIANTS $invariant/")
  case "$change" in
    -*) edit+=(-e "/Guards = /s/\"${change#-}\"//" -e '/Guards = /s/, ,/,/' -e '/Guards = /s/{, /{/' -e '/Guards = /s/, }/}/') ;;
    *=*) edit+=(-e "s/^  ${change%=*} = .*/  ${change%=*} = ${change#*=}/") ;;
  esac
  sizes=(LoginNames)
  [[ "$change" != Rest=0 ]] || sizes=(TwoLogins)
  sed "${edit[@]}" "$here/${sizes[0]}.cfg" > "$cfg"
  code=0
  bash "$here/tlc.sh" "$here/LoginNames.tla" "$cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  found="$(sed -n 's/^Error: Invariant \(.*\) is violated.*$/\1/p' "$logs/$name.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$invariant" ]]; then
    printf '%s\tfound: %s\n' "$change" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$change" "$code" "${found:-nothing}" "$invariant"
    failed=1
  fi
done <<< "$expected"
exit $failed
