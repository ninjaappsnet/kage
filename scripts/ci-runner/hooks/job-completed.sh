#!/bin/bash
# GitHub Actions runner job-completed hook (ACTIONS_RUNNER_HOOK_JOB_COMPLETED in each runner's .env).
# Every job starts with actions/checkout's `git clean -ffdx`, so build output left behind is never reused:
# remove it now, keep .git so the next checkout is a quick fetch. Never fails the job.
log() { echo "[cleanup] $*"; }

inside_work() { # true when $1 is a folder below some actions-runner-*/_work/
  case "$1" in */actions-runner-*/_work/?*) [ -d "$1" ];; *) false;; esac
}

clean_workspace() {
  local ws="$1"
  [ -n "$ws" ] || return
  if ! inside_work "$ws"; then log "skipped workspace (not inside a runner _work folder): ${ws:-<unset>}"; return; fi
  local before; before=$(du -sk "$ws" 2>/dev/null | cut -f1)
  if [ -d "$ws/.git" ] || [ -f "$ws/.git" ]; then
    git -C "$ws" clean -ffdxq 2>/dev/null
    git -C "$ws" submodule foreach --recursive --quiet 'git clean -ffdxq' 2>/dev/null
  else
    find "$ws" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  fi
  local after; after=$(du -sk "$ws" 2>/dev/null | cut -f1)
  log "cleaned $ws: $(( (${before:-0} - ${after:-0}) / 1024 )) MB freed"
}

clean_temp() {
  local t="$1"
  if inside_work "$t"; then find "$t" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null; log "emptied $t"; fi
}

clean_workspace "${GITHUB_WORKSPACE:-}"
clean_temp "${RUNNER_TEMP:-}"
exit 0
