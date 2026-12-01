#!/bin/zsh
# Installs this Mac's one org runner (~/actions-runner-1), the cleanup hooks and the gate.
# Usage: install.sh --name NAME --labels L1,L2 [--no-default-labels] [--laptop] [--enforce] --tarball PATH
# Reads the registration token from the first line of stdin and, when a runner is already configured here, a removal token
# from the second, so neither ever appears in argv or a log.
set -euo pipefail
here=${0:A:h}
name="" labels="" nodefault="" laptop="" enforce="" tarball=""
while (( $# )); do
  case "$1" in
    --name) name=$2; shift 2;;
    --labels) labels=$2; shift 2;;
    --no-default-labels) nodefault=--no-default-labels; shift;;
    --laptop) laptop=--laptop; shift;;
    --enforce) enforce=--enforce; shift;;
    --tarball) tarball=$2; shift 2;;
    *) echo "unknown argument $1" >&2; exit 64;;
  esac
done
[[ -n "$name" && -n "$labels" ]] || { echo "need --name and --labels" >&2; exit 64; }
IFS= read -r token || true
IFS= read -r removal || true
[[ -n "$token" ]] || { echo "no registration token on stdin" >&2; exit 64; }

hooks=$HOME/actions-runner-hooks
runner=$HOME/actions-runner-1
agents=$HOME/Library/LaunchAgents
uid=$(id -u)

mkdir -p "$hooks" "$agents" "$HOME/Library/Logs"
cp "$here"/hooks/{job-completed.sh,daily-sweep.sh,test.sh,README.md} "$hooks"/
chmod +x "$hooks"/*.sh
if [[ ! -f "$agents/local.dev-cleanup.plist" ]]; then
  sed "s|/Users/ahmetcetin|$HOME|g" "$here/hooks/local.dev-cleanup.plist" > "$agents/local.dev-cleanup.plist"
  launchctl bootstrap gui/$uid "$agents/local.dev-cleanup.plist" 2>/dev/null || true
fi

if [[ -f "$runner/.runner" ]]; then
  [[ -n "$removal" ]] || { echo "a runner is configured in $runner: pass a removal token on stdin's second line" >&2; exit 65; }
  (cd "$runner" && ./svc.sh stop >/dev/null 2>&1 || true; ./svc.sh uninstall >/dev/null 2>&1 || true; ./config.sh remove --token "$removal")
fi
if [[ ! -x "$runner/config.sh" ]]; then
  [[ -n "$tarball" ]] || { echo "no runner in $runner: pass --tarball" >&2; exit 64; }
  mkdir -p "$runner"
  tar xzf "$tarball" -C "$runner"
fi
login_path=$(zsh -lc 'print -r -- $PATH' </dev/null 2>/dev/null) && [[ -n "$login_path" ]] && export PATH=$login_path
[[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
cd "$runner"
./config.sh --unattended --url https://github.com/ninjaappsnet --token "$token" --name "$name" --labels "$labels" \
  --work _work --replace ${nodefault:+$nodefault}
grep -q '^ACTIONS_RUNNER_HOOK_JOB_COMPLETED=' .env 2>/dev/null || echo "ACTIONS_RUNNER_HOOK_JOB_COMPLETED=$hooks/job-completed.sh" >> .env
./svc.sh install >/dev/null
./svc.sh start >/dev/null

gate=$HOME/ci-runner-gate
if [[ "$here" != "$gate" ]]; then rm -rf "$gate"; mkdir -p "$gate"; cp -R "$here"/. "$gate"/; fi
mkdir -p "$gate/bin"
swiftc -O -o "$gate/bin/fslag" "$gate/fslag.swift" 2>/dev/null
plist=$agents/net.ninjaapps.ci-runner-gate.plist
cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>net.ninjaapps.ci-runner-gate</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/python3</string><string>$gate/gate.py</string><string>--runner-dir</string><string>$runner</string>${laptop:+<string>$laptop</string>}${enforce:+<string>$enforce</string>}
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/ci-runner-gate.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/ci-runner-gate.log</string>
</dict>
</plist>
EOF
launchctl bootout gui/$uid/net.ninjaapps.ci-runner-gate 2>/dev/null || true
launchctl bootstrap gui/$uid "$plist"
echo "installed runner $name ($labels) with the gate${enforce:+ (enforcing)}"
