#!/bin/zsh
# R11: every Mac in fleet.tsv has what the org's self-hosted jobs need, and every simulator runtime the org pins is on all of them.
set -u
here=${0:A:h}
root=${here:h}
cd "$root" && /usr/bin/python3 -m unittest tests.test_fleet_requirements >/dev/null 2>&1 || { /usr/bin/python3 -m unittest tests.test_fleet_requirements; exit 1; }
fail=0
runtimes_file=$(mktemp)
while IFS=$'\t' read -r name address laptop labels; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  if [[ "$address" == local ]]; then facts=$(zsh "$root/facts.sh"); else facts=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$address" zsh -s < "$root/facts.sh"); fi
  if [[ -z "$facts" ]]; then echo "FAIL $name: unreachable"; fail=1; continue; fi
  out=$(FACTS="$facts" /usr/bin/python3 -c 'import os,sys; sys.path.insert(0, sys.argv[1]); from fleet_requirements import parse_facts, problems; f = parse_facts(os.environ["FACTS"]); print("\n".join(problems(f))); print("RUNTIMES " + f.get("ios_runtimes",""), file=sys.stderr)' "$root" 2>>"$runtimes_file")
  if [[ -n "$out" ]]; then echo "FAIL $name:"; echo "$out" | sed 's/^/  /'; fail=1; else echo "ok   $name"; fi
done < "$root/fleet.tsv"
pins_text=$(mktemp)
for repo in $(gh repo list ninjaappsnet --limit 100 --no-archived --json name --jq '.[].name'); do
  for f in $(gh api "repos/ninjaappsnet/$repo/contents/.github/workflows" --jq '.[].path' 2>/dev/null); do
    gh api "repos/ninjaappsnet/$repo/contents/$f" --jq '.content' 2>/dev/null | base64 -D >> "$pins_text" 2>/dev/null
  done
  gh api "repos/ninjaappsnet/$repo/contents/Packages/DayfolioKit/Tests/DayfolioFeaturesIOSTests/Harness/IOSSnapshotPin.swift" --jq '.content' 2>/dev/null | base64 -D >> "$pins_text" 2>/dev/null
done
unserved=$(PINS="$pins_text" RT="$runtimes_file" /usr/bin/python3 -c '
import os, sys
sys.path.insert(0, sys.argv[1])
from fleet_requirements import runtime_pins, unserved_pins
pins = runtime_pins([open(os.environ["PINS"], errors="replace").read()])
fleet = [set(l.split(" ",1)[1].strip().split(",")) for l in open(os.environ["RT"]) if l.startswith("RUNTIMES ")]
print(" ".join(sorted(unserved_pins(pins, fleet))))' "$root")
rm -f "$pins_text" "$runtimes_file"
if [[ -n "$unserved" ]]; then echo "FAIL pinned iOS runtimes no Mac set fully serves: $unserved"; fail=1; else echo "ok   every pinned iOS runtime is on every Mac"; fi
exit $fail
