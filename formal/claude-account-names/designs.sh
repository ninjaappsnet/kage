#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: designs.sh <folder for the logs>
Prints which property holds for each of the three designs in each order in which a /login
can write its two places: one login or logout, and no login that ends by itself, unreadable
file or restart. What holds there is then checked together with one of those three too.
EOF
}

[[ $# -eq 1 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"

run() {
  local name="$1" design="$2" order="$3" mishaps="$4" invariants="$5" code=0
  sed -e "s/^  Design = .*/  Design = \"$design\"/" -e "s/^  Orders = .*/  Orders = {\"$order\"}/" \
    -e "s/^  MaxMishaps = .*/  MaxMishaps = $mishaps/" \
    -e '/^INVARIANTS/,/^CHECK/{/^  /d;}' -e "s/^INVARIANTS/INVARIANTS $invariants/" "$here/LoginNames.cfg" > "$logs/$name.cfg"
  bash "$here/tlc.sh" "$here/LoginNames.tla" "$logs/$name.cfg" > "$logs/$name.log" 2>&1 < /dev/null || code=$?
  case $code in 0) echo holds ;; 1) echo FAILS ;; *) echo broken ;; esac
}

for design in asks usageWaits allWait; do
  for order in credFirst fileFirst; do
    held=""
    for invariant in NothingOfTheOneBefore UsageIsTheirs UsageRightAtRest StatusIsTheirs NoFalseAlarm SeenAtTheNextLook NeverBack ThenRight; do
      result="$(run "$design.$order.$invariant" "$design" "$order" 0 "$invariant")"
      printf '%s\t%s\t%s\t%s\n' "$design" "$order" "$invariant" "$result"
      [[ "$result" != holds ]] || held="$held $invariant"
    done
    printf '%s\t%s\tall that hold, with a mishap\t%s\n' "$design" "$order" "$(run "$design.$order.held" "$design" "$order" 1 "$held")"
  done
done
