#!/usr/bin/env bash
# Runs a Debug Kage that cannot touch the Kage you work in, for agents and
# humans checking UI changes. Isolation:
# - its own bundle id (net.ninjaapps.kage.devsandbox), so its own UserDefaults
#   (sidebar state, layouts, window frames) and its own app instance;
# - HOME, CFFIXED_USER_HOME (Foundation ignores HOME), XDG_CONFIG_HOME and
#   ZMX_DIR under .build/dev-sandbox, so its own config, worktree storage and
#   zmx sessions (it never attaches to yours). The app exits at launch when its
#   home isn't this one (DevSandboxHome).
# - terminals keep that home although login(1) resets HOME (shell_files).
# - The one file outside it is its own preferences domain, which macOS keeps in
#   ~/Library/Preferences/net.ninjaapps.kage.devsandbox.plist: CFPreferences
#   takes the home from the user record, so CFFIXED_USER_HOME doesn't move it,
#   with or without __CFPREFERENCES_AVOID_DAEMON (macOS 27.2). quit deletes it,
#   so what 'defaults' sets lasts until then. Sandboxes of other worktrees share
#   it: while one still runs, quit leaves it and says so.
# - It never checks for updates (no_updates).
# It starts empty. KAGE_SANDBOX_SEED=~/.config/kage copies that folder's remote
# hosts and repository list in once; ssh to such a host uses your real ~/.ssh.
# KAGE_SANDBOX_DIR puts the sandbox somewhere else (zmx needs a short path).
#
#   scripts/dev-sandbox-app.sh prepare     # copy the Debug build (run make build-app first)
#   scripts/dev-sandbox-app.sh launch      # start it (prepares if needed)
#   scripts/dev-sandbox-app.sh snapshot T  # save its windows to .build/dev-sandbox/shots/T-<n>.png
#   scripts/dev-sandbox-app.sh defaults K V # write a bool/string default (e.g. collapse a group)
#   scripts/dev-sandbox-app.sh remote CMD  # drive the remote files UI (RemoteKageFilesDebugCommands)
#   scripts/dev-sandbox-app.sh quit        # quit it, end its zmx sessions, delete its preferences
#   scripts/dev-sandbox-app.sh reset       # quit, delete the sandbox and what older ones left in ~/Library
#
# Extra environment for launch: KAGE_SANDBOX_ENV="KEY=value KEY2=value2", e.g.
# KAGE_REMOTE_CLI_PATH_OVERRIDE=/Users/me/kage-dev/supacode (Debug builds only).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SANDBOX="${KAGE_SANDBOX_DIR:-$ROOT/.build/dev-sandbox}"
APP="$SANDBOX/Kage Sandbox.app"
SOURCE_APP="$ROOT/.build/DerivedData/Build/Products/Debug/Kage.app"
BUNDLE_ID="net.ninjaapps.kage.devsandbox"
PREFERENCES="$HOME/Library/Preferences/net.ninjaapps.kage.devsandbox.plist"
SANDBOX_HOME="$SANDBOX/home"
SHOTS="$SANDBOX/shots"
ZMX_SANDBOX_DIR="$SANDBOX/zmx"

prepare() {
  [ -d "$SOURCE_APP" ] || { echo "No Debug build at $SOURCE_APP; run make build-app" >&2; exit 1; }
  mkdir -p "$SANDBOX"
  rm -rf "$APP"
  cp -cR "$SOURCE_APP" "$APP"
  plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
  plutil -replace CFBundleName -string "Kage Sandbox" "$APP/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Kage Sandbox" "$APP/Contents/Info.plist" 2>/dev/null || true
  # Sparkle must never update or replace the sandbox copy.
  plutil -replace SUEnableAutomaticChecks -bool NO "$APP/Contents/Info.plist" 2>/dev/null || true
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1
  echo "prepared $APP"
}

# Ghostty starts every terminal through login(1), which sets HOME back to the
# real one, and then bash, which reads BASH_ENV before it starts the shell.
shell_files() {
  mkdir -p "$SANDBOX_HOME"
  echo 'export HOME="$KAGE_SANDBOX_HOME"; unset BASH_ENV' >"$SANDBOX_HOME/.terminal-home"
  touch "$SANDBOX_HOME/.zshrc"
}

seed() {
  shell_files
  local config="$SANDBOX_HOME/.config/kage"
  [ -d "$config" ] && return
  mkdir -p "$config" "$SHOTS" "$ZMX_SANDBOX_DIR"
  if [ -n "${KAGE_SANDBOX_SEED:-}" ]; then
    for file in remote-hosts.json repos.json routes.json; do
      if [ -f "$KAGE_SANDBOX_SEED/$file" ]; then cp "$KAGE_SANDBOX_SEED/$file" "$config/$file"; fi
    done
  fi
  # Mark the relocation as done so launch migrations have nothing to move.
  touch "$config/.relocated"
  echo "seeded $config"
}

# Sparkle would offer to replace the sandbox with the release. The setting keeps
# Kage from asking for a check, the launch argument (in launch) Sparkle itself.
no_updates() {
  local settings="$SANDBOX_HOME/.config/kage/config.json"
  if [ -s "$settings" ]; then
    plutil -replace updatesAutomaticallyCheckForUpdates -bool NO "$settings"
  else
    echo '{"appearanceMode":"dark","updatesAutomaticallyCheckForUpdates":false,"updatesAutomaticallyDownloadUpdates":false}' >"$settings"
  fi
}

launch_env() {
  printf '%s\n' \
    "HOME=$SANDBOX_HOME" \
    "CFFIXED_USER_HOME=$SANDBOX_HOME" \
    "KAGE_SANDBOX_HOME=$SANDBOX_HOME" \
    "BASH_ENV=$SANDBOX_HOME/.terminal-home" \
    "XDG_CONFIG_HOME=$SANDBOX_HOME/.config" \
    "ZMX_DIR=$ZMX_SANDBOX_DIR" \
    "KAGE_DEBUG_SNAPSHOT_DIR=$SHOTS"
}

# The app gets only what's listed here: `open` hands on its whole environment,
# and a shell inside Kage carries the running Kage's socket, zmx session and
# Claude account.
open_clean() {
  local name clean=(PATH=/usr/bin:/bin:/usr/sbin:/sbin)
  for name in USER LOGNAME SHELL TMPDIR LANG; do
    if [ -n "${!name:-}" ]; then clean+=("$name=${!name}"); fi
  done
  env -i "${clean[@]}" "$(command -v open)" "$@"
}

# Pid and executable of every running sandbox, other worktrees' too.
sandboxes() {
  ps -axo pid=,comm= | sed -n 's|^ *\([0-9][0-9]* .*/Kage Sandbox\.app/Contents/MacOS/Kage\)$|\1|p'
}

pid() {
  sandboxes | while read -r id executable; do
    case "$executable" in *"$APP/Contents/MacOS/Kage") echo "$id" ;; esac
  done
}

quit_app() {
  local running
  running="$(pid)"
  [ -n "$running" ] || return 0
  kill $running 2>/dev/null || true
  for _ in $(seq 1 40); do
    if [ -z "$(pid)" ]; then echo "quit pid $running"; return 0; fi
    sleep 0.25
  done
  echo "pid $running is still running; $PREFERENCES stays" >&2
  exit 1
}

# Sessions started by the sandbox live only in its own ZMX_DIR.
end_sessions() {
  local zmx="$APP/Contents/Resources/zmx/zmx"
  [ -x "$zmx" ] || return 0
  { ZMX_DIR="$ZMX_SANDBOX_DIR" "$zmx" list 2>/dev/null || true; } \
    | sed -n 's/^.*name=\([^[:space:]]*\).*$/\1/p' \
    | while read -r session; do ZMX_DIR="$ZMX_SANDBOX_DIR" "$zmx" kill "$session" >/dev/null 2>&1 || true; done
}

# cfprefsd can write the file once more after the app is gone, so this returns
# only when it stayed away for 3 seconds.
forget_preferences() {
  local others quiet=0
  for _ in $(seq 1 80); do
    others="$(sandboxes)"
    if [ -n "$others" ]; then
      echo "left $PREFERENCES: another sandbox uses it ($others)"
      return 0
    fi
    if [ "$quiet" -eq 0 ] || [ -e "$PREFERENCES" ]; then
      defaults delete net.ninjaapps.kage.devsandbox >/dev/null 2>&1 || true
      rm -f "$PREFERENCES"
      quiet=0
    elif [ "$quiet" -ge 12 ]; then
      return 0
    fi
    quiet=$((quiet + 1))
    sleep 0.25
  done
  echo "$PREFERENCES keeps coming back" >&2
  exit 1
}

# Sandboxes from before 2026-12-14 kept these in the real home.
remove_leftovers() {
  local others
  others="$(sandboxes)"
  [ -z "$others" ] || return 0
  rm -rf "$HOME/Library/Caches/net.ninjaapps.kage.devsandbox" \
    "$HOME/Library/HTTPStorages/net.ninjaapps.kage.devsandbox" \
    "$HOME/Library/HTTPStorages/net.ninjaapps.kage.devsandbox.binarycookies"
}

case "${1:-}" in
  prepare) prepare ;;
  seed) seed; no_updates ;;
  env) launch_env ;;
  launch)
    # Re-copy when the Debug build is newer, so launch never runs a stale copy.
    if [ ! -d "$APP" ] || [ "$SOURCE_APP/Contents/MacOS/Kage.debug.dylib" -nt "$APP/Contents/MacOS/Kage.debug.dylib" ]; then
      prepare
    fi
    seed
    if [ -n "$(pid)" ]; then echo "already running (pid $(pid))"; exit 0; fi
    no_updates
    extra_env=()
    for pair in ${KAGE_SANDBOX_ENV:-}; do extra_env+=(--env "$pair"); done
    while IFS= read -r pair; do extra_env+=(--env "$pair"); done < <(launch_env)
    open_clean -n -g "$APP" "${extra_env[@]}" \
      --stdout "$SANDBOX/app.log" --stderr "$SANDBOX/app.log" \
      --args -SUEnableAutomaticChecks NO
    for _ in $(seq 1 40); do [ -n "$(pid)" ] && break; sleep 0.25; done
    echo "launched pid $(pid); log $SANDBOX/app.log"
    ;;
  snapshot)
    tag="${2:-snapshot}"
    rm -f "$SHOTS/$tag.done"
    osascript -l JavaScript -e "ObjC.import('Foundation'); \$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('net.ninjaapps.kage.debug.snapshot', '$tag', \$(), true)" >/dev/null
    for _ in $(seq 1 40); do [ -f "$SHOTS/$tag.done" ] && break; sleep 0.25; done
    [ -f "$SHOTS/$tag.done" ] || { echo "no snapshot (is the sandbox app running?)" >&2; exit 1; }
    cat "$SHOTS/$tag.done"; echo
    ;;
  remote)
    command="${2:?usage: remote <command>}"
    osascript -l JavaScript - "$command" >/dev/null <<'JXA'
ObjC.import('Foundation');
function run(argv) {
  $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately(
    'net.ninjaapps.kage.debug.remote-files', argv[0], $(), true);
}
JXA
    ;;
  defaults)
    key="$2"; value="$3"
    case "$value" in
      true|false|YES|NO) defaults write "$BUNDLE_ID" "$key" -bool "$value" ;;
      *) defaults write "$BUNDLE_ID" "$key" -string "$value" ;;
    esac
    ;;
  quit)
    quit_app
    end_sessions
    forget_preferences
    ;;
  reset)
    quit_app
    end_sessions
    forget_preferences
    remove_leftovers
    rm -rf "$SANDBOX"
    echo "sandbox removed"
    ;;
  *) sed -n '2,31p' "$0"; exit 64 ;;
esac
