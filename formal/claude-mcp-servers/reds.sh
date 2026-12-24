#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: reds.sh <folder for the logs> [<name>...]
Checks the two older designs (Today: Kage 2.7.0; Guess: 5ec63e88) and the design with one of its
rules left out at a time, each against the one property named here, and expects TLC to find the harm.
Exit 0: every one of them was found.
EOF
}

reds='
Today	-	-	OnlyReplacements
Today	-	-	NoOwnCopy
Guess	-	-	OnlyReplacements
Guess	-	-	FoldersAreFilled
noSecondLook	ELSE IF d = obs[cur]	ELSE IF TRUE	NoChangeWrittenOver
noKeep	pc'"'"' = "remove" /\ before'"'"' = [before EXCEPT ![cur] = d]	pc'"'"' = "remove" /\ before'"'"' = before	OnlyReplacements
owedForgotten	obs[p] = 0 /\ (p \in writing \/	obs[p] = 0 /\ (FALSE \/	OnlyReplacements
goneIgnored	~(Design = "own" /\ Gone(p) /\ goal # 0)	TRUE	GoneStaysGone
goneNotWrittenDown	IF Gone(p) THEN 0 ELSE U	U	AllHaveThem
keyNotLookedAt	IsKnown(a) == a \in known /\ seenKey[a]	IsKnown(a) == a \in known	FoldersAreFilled
ownCopyIsAnEdit	IsOwn(p) == p \in writing /\ (obs[p] = Saved(agreed[p[1]]) \/	IsOwn(p) == p \in writing /\ (FALSE \/	NoOwnCopy
putBackIsAnEdit	(p \in adding /\ before[p] # 0 /\ obs[p] = Saved(before[p]))	FALSE	AnEditIsKept
ownAddForgotten	/\ p \notin writing /\ ~Unsure(p)	/\ p \notin writing	NextSyncFills
ownAddForgotten	/\ p \notin writing /\ ~Unsure(p)	/\ p \notin writing	FoldersAreFilled
ownRecordIgnored	IF Of(s, Holds) \cup Of(s, Owed) # {} THEN Kept(s)	IF Of(s, Holds) # {} THEN Kept(s)	NextSyncFills
lateRemoveForgotten	\/ Design = "own" /\ p \in writing /\ goal # 0	\/ FALSE	LateRemoveIsMended
onePass	refused'"'"' = [refused EXCEPT ![cur] = Target] /\ again'"'"' = TRUE	refused'"'"' = [refused EXCEPT ![cur] = Target] /\ again'"'"' = FALSE	NextSyncFills
givenNotWrittenDown	obs[p] = lastRead[p] /\ given[p] = goal	obs[p] = goal /\ given[p] = goal	ThenQuiet
missingTakenForGone	SeenNow == [p \in Pairs |-> IF Missing(p) THEN U ELSE lastRead[p]]	SeenNow == lastRead	NextSyncFills
missingTakenForGone	SeenNow == [p \in Pairs |-> IF Missing(p) THEN U ELSE lastRead[p]]	SeenNow == lastRead	FoldersAreFilled
noPutBack	IF disk[cur] = 0 /\ before[cur] # 0	IF FALSE	OnlyReplacements
refusalForgotten	IsRefused(p, goal) == refused[p] = goal	IsRefused(p, goal) == FALSE	EverySyncEnds
onePass	refused'"'"' = [refused EXCEPT ![cur] = Target] /\ again'"'"' = TRUE	refused'"'"' = [refused EXCEPT ![cur] = Target] /\ again'"'"' = FALSE	ThenQuiet
'

[[ $# -gt 0 && "$1" != -* ]] || { usage; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
logs="$(cd "$1" && pwd)"; shift
failed=0
while IFS=$'\t' read -r name old new property; do
  [[ -n "$name" ]] || continue
  [[ $# -eq 0 || " $* " == *" $name "* || " $* " == *" $property "* ]] || continue
  dir="$logs/$name.$property"
  mkdir -p "$dir"
  if [[ "$old" == - ]]; then
    cp "$here/Servers.tla" "$dir/Servers.tla"
    cp "$here/$name.cfg" "$dir/Servers.cfg"
  else
    cp "$here/Servers.cfg" "$dir/Servers.cfg"
    OLD="$old" NEW="$new" perl -0pe '$n = s/\Q$ENV{OLD}\E/$ENV{NEW}/g; END { exit($n == 1 ? 0 : 9) }' \
      "$here/Servers.tla" > "$dir/Servers.tla" || { printf '%s\tNOT ONE PLACE IN THE MODEL\n' "$name"; failed=1; continue; }
  fi
  kind=INVARIANT
  [[ "$property" != NextSyncFills ]] || kind=PROPERTY
  sed -i "" -e '/^INVARIANTS/,$d' "$dir/Servers.cfg"
  printf '%s %s\nCHECK_DEADLOCK FALSE\n' "$kind" "$property" >> "$dir/Servers.cfg"
  code=0
  bash "$here/tlc.sh" "$dir/Servers.tla" > "$dir/Servers.log" 2>&1 < /dev/null || code=$?
  found="$(sed -nE 's/^Error: (Invariant|Action property) (.*) is violated.*$/\2/p' "$dir/Servers.log" | head -1)"
  if [[ $code -eq 1 && "$found" == "$property" ]]; then
    printf '%s\tfound: %s\n' "$name" "$found"
  else
    printf '%s\tNOT AS EXPECTED: exit %s, %s instead of %s\n' "$name" "$code" "${found:-nothing}" "$property"
    failed=1
  fi
done <<< "$reds"
exit $failed
