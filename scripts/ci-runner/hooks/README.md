# Runner and Xcode cleanup (set up 2026-11-13)

Why: every job starts with actions/checkout's `git clean -ffdx`, but only on the next job for the same repo
on the same runner. Until then each runner kept the last build of every repo (about 20 GB on 2026-11-13).

- `job-completed.sh`: the runners' job-completed hook (`ACTIONS_RUNNER_HOOK_JOB_COMPLETED` in each
  `~/actions-runner-N/.env`). It runs `git clean -ffdx` in the job's workspace (keeping `.git`) and empties `_work/_temp`.
  It only acts inside an `actions-runner-*/_work/` folder and always exits 0.
- `daily-sweep.sh`: launchd agent `local.dev-cleanup` (`~/Library/LaunchAgents/local.dev-cleanup.plist`), daily at 04:00,
  logging to `~/Library/Logs/dev-cleanup.log`. It cleans every runner workspace (skipping any runner that is mid-job),
  deletes `_diag` logs older than 14 days and Xcode DerivedData untouched for 7 days, and runs `simctl delete unavailable`.
- `test.sh`: the tests for both scripts. Run them after any change.

These files must stay on the internal disk: launchd services can't read the external SSD.
A new runner needs the same `.env` line, then `launchctl kickstart -k gui/$(id -u)/<label from its .service file>`.
To turn the sweep off: `launchctl bootout gui/$(id -u)/local.dev-cleanup`.
