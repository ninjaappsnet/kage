"""The CI runner gate: one check every 30 s, which pauses this Mac's runner while the Mac is busy and resumes it after 3 calm
minutes. It only logs its decisions unless started with --enforce."""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from typing import Callable

from gate_policy import CHECK_INTERVAL_S, START, STOP, GateState, Observation, busy_reasons, confirm_stop, decide


class SvcControl:
    def __init__(self, runner_dir: str):
        self.runner_dir = runner_dir

    def _svc(self, verb: str):
        subprocess.run(["./svc.sh", verb], cwd=self.runner_dir, check=True, capture_output=True)

    def stop(self):
        self._svc("stop")

    def start(self):
        self._svc("start")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runner-dir", required=True)
    parser.add_argument("--enforce", action="store_true", help="really stop and start the runner (default: log only)")
    parser.add_argument("--laptop", action="store_true", help="also require AC power and 10 minutes without user input")
    parser.add_argument("--fslag", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "bin", "fslag"))
    parser.add_argument("--interval", type=float, default=CHECK_INTERVAL_S)
    parser.add_argument("--once", action="store_true")
    return parser.parse_args(argv)


def run_check(state: GateState, observe: Callable[[], Observation], job_now: Callable[[], bool], control, enforce: bool,
              log: Callable[[str], None]) -> GateState:
    obs = observe()
    after, action = decide(state, obs)
    record = {"time": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "mode": "enforce" if enforce else "log",
              "busy": list(busy_reasons(obs)), "own_job": obs.own_job, "fs_lag_s": obs.fs_lag_s,
              "free_disk_gb": round(obs.free_disk_gb, 1), "paused": after.paused, "calm_streak": after.calm_streak}
    if action == STOP:
        after, really = confirm_stop(state, after, own_job_now=job_now())
        if not really:
            record.update(decision="stop cancelled: a job arrived", paused=after.paused)
        elif enforce:
            control.stop()
            record["decision"] = "stopped"
        else:
            record["decision"] = "would stop"
    elif action == START:
        if enforce:
            control.start()
        record["decision"] = "started" if enforce else "would start"
    else:
        record["decision"] = "none"
    log(json.dumps(record))
    return after


def main(argv=None):
    from observe import observe, own_job, processes

    args = parse_args(sys.argv[1:] if argv is None else argv)
    control = SvcControl(args.runner_dir)

    def log(line):
        print(line, flush=True)

    state = GateState()
    while True:
        state = run_check(state, lambda: observe(args.runner_dir, args.fslag, args.laptop),
                          lambda: own_job(args.runner_dir, processes())[0], control, args.enforce, log)
        if args.once:
            return
        time.sleep(args.interval)


if __name__ == "__main__":
    main()
