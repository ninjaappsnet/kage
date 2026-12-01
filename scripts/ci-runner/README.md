# CI runner gate

One org runner per Mac (`~/actions-runner-1`), each with the job-completed cleanup hook (`hooks/`) and a gate
(launchd agent `net.ninjaapps.ci-runner-gate`, log in `~/Library/Logs/ci-runner-gate.log`) that pauses the runner while
the Mac is busy and resumes it after 6 calm checks 30 s apart. See docs/kage-fork-operations.md for the fleet and labels.

- `gate_policy.py`: the pause/resume policy (pure). `observe.py`: what one check sees. `gate.py`: the loop.
- `install.sh`: installs or re-registers this Mac's runner, the hooks and the gate (tokens on stdin).
- `fleet.tsv`: the Macs. `check-fleet.sh`, `check-rollout.sh`, `tests/check-*.sh`: the fleet checks.
- Tests: `cd scripts/ci-runner && /usr/bin/python3 -m unittest discover -s tests`.
