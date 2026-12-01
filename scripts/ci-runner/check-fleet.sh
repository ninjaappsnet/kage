#!/bin/zsh
# R7: each Mac in fleet.tsv runs exactly one org runner, online unless its own gate paused it, with the default labels plus
# its extra ones, Homebrew on its PATH, the job-completed hook and an enforcing gate (with --laptop on the laptop); no other
# runner is registered in the org.
set -u
here=${0:A:h}
root=$here
fail=0
runners=$(gh api orgs/ninjaappsnet/actions/runners --paginate --jq '.runners[] | [.name, .status, ([.labels[].name] | sort | join(","))] | @tsv')
expected_names=()
while IFS=$'\t' read -r name address laptop extra; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  expected_names+=$name
  want=$(echo "self-hosted,macOS,ARM64${extra:+,$extra}" | tr , '\n' | sort | paste -sd, -)
  line=$(echo "$runners" | awk -F'\t' -v n="$name" '$1 == n')
  if [[ $(echo "$line" | grep -c .) -ne 1 ]]; then echo "FAIL $name: $(echo "$line" | grep -c .) runners named so"; fail=1; continue; fi
  state=$(echo "$line" | cut -f2); labels=$(echo "$line" | cut -f3)
  [[ "$labels" == "$want" ]] || { echo "FAIL $name: labels $labels, want $want"; fail=1; }
  probe='n=0; for d in ~/actions-runner-[0-9]*(N); do [[ -f $d/.runner ]] && n=$((n+1)); done; echo "runners=$n"
grep -q "^ACTIONS_RUNNER_HOOK_JOB_COMPLETED=" ~/actions-runner-1/.env 2>/dev/null && echo hook=yes || echo hook=no
launchctl print gui/$(id -u)/net.ninjaapps.ci-runner-gate >/dev/null 2>&1 && echo gate=loaded || echo gate=missing
grep -q -- "--laptop" ~/Library/LaunchAgents/net.ninjaapps.ci-runner-gate.plist 2>/dev/null && echo laptop=yes || echo laptop=no
grep -q -- "--enforce" ~/Library/LaunchAgents/net.ninjaapps.ci-runner-gate.plist 2>/dev/null && echo enforce=yes || echo enforce=no
tail -1 ~/Library/Logs/ci-runner-gate.log 2>/dev/null | grep -q "\"paused\": true" && echo gate_paused=yes || echo gate_paused=no
PATH=$(<~/actions-runner-1/.path) whence -p brew >/dev/null && echo brew=yes || echo brew=no'
  if [[ "$address" == local ]]; then facts=$(zsh -c "$probe"); else facts=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$address" zsh -c "${(q)probe}"); fi
  for want_fact in runners=1 hook=yes gate=loaded "laptop=$laptop" brew=yes enforce=yes; do
    echo "$facts" | grep -qx "$want_fact" || { echo "FAIL $name: want $want_fact, has $(echo "$facts" | paste -sd' ' -)"; fail=1; }
  done
  [[ "$state" == online ]] || echo "$facts" | grep -qx gate_paused=yes || { echo "FAIL $name: $state and its gate has not paused it"; fail=1; }
  echo "checked $name"
done < "$root/fleet.tsv"
for other in $(echo "$runners" | cut -f1); do
  (( ${expected_names[(Ie)$other]} )) || { echo "FAIL runner $other is not in fleet.tsv"; fail=1; }
done
exit $fail
