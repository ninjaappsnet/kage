#!/bin/bash
# Tests for job-completed.sh and daily-sweep.sh. Builds a fake runner layout in a temp dir.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
fails=0
ok()   { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fails=$((fails+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }

t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkrepo() { # $1 = dir
  mkdir -p "$1" && git -C "$1" init -q && echo "build/" > "$1/.gitignore" && echo src > "$1/main.swift"
  git -C "$1" add -A && git -C "$1" -c user.email=t@t -c user.name=t commit -qm init
  mkdir -p "$1/build/DerivedData" && head -c 1000 /dev/zero > "$1/build/DerivedData/big.o" && echo junk > "$1/untracked.txt"
}

# --- job-completed.sh -------------------------------------------------------
r="$t/actions-runner-1"; ws="$r/_work/app/app"; mkrepo "$ws"
mkdir -p "$r/_work/_temp" && echo x > "$r/_work/_temp/script.sh"
GITHUB_WORKSPACE="$ws" RUNNER_TEMP="$r/_work/_temp" RUNNER_WORKSPACE="$r/_work/app" "$here/job-completed.sh" >/dev/null 2>&1
code=$?
check "hook exits 0" '[ $code -eq 0 ]'
check "hook removes ignored build output" '[ ! -e "$ws/build" ]'
check "hook removes untracked files" '[ ! -e "$ws/untracked.txt" ]'
check "hook keeps tracked files and .git" '[ -f "$ws/main.swift" ] && [ -d "$ws/.git" ]'
check "hook empties RUNNER_TEMP but keeps the folder" '[ -d "$r/_work/_temp" ] && [ -z "$(ls -A "$r/_work/_temp")" ]'

# a workspace without .git is emptied
ws2="$r/_work/nogit/nogit"; mkdir -p "$ws2/out" && echo y > "$ws2/out/f"
GITHUB_WORKSPACE="$ws2" RUNNER_TEMP="$r/_work/_temp" "$here/job-completed.sh" >/dev/null 2>&1
check "hook empties a workspace with no .git" '[ -d "$ws2" ] && [ -z "$(ls -A "$ws2")" ]'

# refuses anything not inside a runner _work folder
outside="$t/precious"; mkrepo "$outside"
GITHUB_WORKSPACE="$outside" RUNNER_TEMP="$outside" "$here/job-completed.sh" >/dev/null 2>&1
code=$?
check "hook refuses a workspace outside _work (and still exits 0)" '[ $code -eq 0 ] && [ -e "$outside/build/DerivedData/big.o" ] && [ -e "$outside/untracked.txt" ]'
GITHUB_WORKSPACE="" RUNNER_TEMP="" "$here/job-completed.sh" >/dev/null 2>&1
check "hook with no env exits 0" '[ $? -eq 0 ]'

# --- daily-sweep.sh ---------------------------------------------------------
home="$t/home"; mkdir -p "$home"
r1="$home/actions-runner-1"; mkrepo "$r1/_work/app/app"; mkdir -p "$r1/_work/_temp" "$r1/_diag"
echo x > "$r1/_work/_temp/left"; echo old > "$r1/_diag/Runner_old.log"; echo new > "$r1/_diag/Runner_new.log"
touch -t 202001010000 "$r1/_diag/Runner_old.log"
dd="$home/DerivedData"; mkdir -p "$dd/Old-abc/Logs/Build" "$dd/New-def/Logs/Build" "$dd/ModuleCache.noindex"
find "$dd/Old-abc" -exec touch -t 202001010000 {} +
touch -t 202001010000 "$dd/ModuleCache.noindex"
SWEEP_HOME="$home" SWEEP_DERIVED_DATA="$dd" SWEEP_SKIP_SIMCTL=1 SWEEP_BUSY_CHECK=never "$here/daily-sweep.sh" >/dev/null 2>&1
code=$?
check "sweep exits 0" '[ $code -eq 0 ]'
check "sweep cleans runner workspaces" '[ ! -e "$r1/_work/app/app/build" ] && [ -f "$r1/_work/app/app/main.swift" ]'
check "sweep empties runner _temp" '[ -z "$(ls -A "$r1/_work/_temp")" ]'
check "sweep deletes runner logs older than 14 days only" '[ ! -e "$r1/_diag/Runner_old.log" ] && [ -e "$r1/_diag/Runner_new.log" ]'
check "sweep deletes DerivedData untouched for 7 days" '[ ! -e "$dd/Old-abc" ]'
check "sweep keeps recent DerivedData" '[ -d "$dd/New-def" ]'
check "sweep keeps ModuleCache.noindex" '[ -d "$dd/ModuleCache.noindex" ]'

# when a job is running, runner workspaces are left alone
mkrepo "$r1/_work/busy/busy"
SWEEP_HOME="$home" SWEEP_DERIVED_DATA="$dd" SWEEP_SKIP_SIMCTL=1 SWEEP_BUSY_CHECK=always "$here/daily-sweep.sh" >/dev/null 2>&1
check "sweep skips runner workspaces while a job runs" '[ -e "$r1/_work/busy/busy/build/DerivedData/big.o" ]'

# auto mode: only the runner whose own bin/Runner.Worker is running is skipped
ra="$home/actions-runner-7"; rb="$home/actions-runner-8"; mkrepo "$ra/_work/x/x"; mkrepo "$rb/_work/y/y"
mkdir -p "$ra/bin" && cp /bin/sleep "$ra/bin/Runner.Worker" && codesign -f -s - "$ra/bin/Runner.Worker" 2>/dev/null && "$ra/bin/Runner.Worker" 30 & wpid=$!
sleep 0.5
SWEEP_HOME="$home" SWEEP_DERIVED_DATA="$dd" SWEEP_SKIP_SIMCTL=1 "$here/daily-sweep.sh" >/dev/null 2>&1
kill $wpid 2>/dev/null; wait $wpid 2>/dev/null
check "sweep (auto) skips the busy runner" '[ -e "$ra/_work/x/x/build/DerivedData/big.o" ]'
check "sweep (auto) cleans an idle runner" '[ ! -e "$rb/_work/y/y/build" ]'

echo; [ $fails -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
