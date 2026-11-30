from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from gate import parse_args, run_check  # noqa: E402
from gate_policy import GateState, Observation  # noqa: E402

BUSY = Observation(fs_lag_s=5.0)
CALM = Observation(fs_lag_s=0.1)


class FakeControl:
    def __init__(self):
        self.calls = []

    def stop(self):
        self.calls.append("stop")

    def start(self):
        self.calls.append("start")


class LogOnlyByDefault(unittest.TestCase):
    def test_enforce_is_off_unless_asked_for(self):
        self.assertFalse(parse_args(["--runner-dir", "/r"]).enforce)
        self.assertTrue(parse_args(["--runner-dir", "/r", "--enforce"]).enforce)

    def test_log_mode_records_each_decision_and_never_touches_the_runner(self):
        control, lines, state = FakeControl(), [], GateState()
        for obs in [BUSY] + [CALM] * 6:
            state = run_check(state, lambda o=obs: o, lambda: False, control, enforce=False, log=lines.append)
        self.assertEqual([], control.calls)
        self.assertTrue(any("would stop" in line for line in lines), lines)
        self.assertTrue(any("would start" in line for line in lines), lines)
        self.assertEqual(7, len(lines))


class RecheckBeforeStop(unittest.TestCase):
    def test_a_job_seen_on_the_recheck_cancels_the_stop(self):
        control, lines = FakeControl(), []
        state = run_check(GateState(), lambda: BUSY, lambda: True, control, enforce=True, log=lines.append)
        self.assertEqual([], control.calls)
        self.assertFalse(state.paused)

    def test_no_job_on_the_recheck_stops_and_six_calm_checks_start_again(self):
        control, lines, state = FakeControl(), [], GateState()
        for obs in [BUSY] + [CALM] * 6:
            state = run_check(state, lambda o=obs: o, lambda: False, control, enforce=True, log=lines.append)
        self.assertEqual(["stop", "start"], control.calls)


if __name__ == "__main__":
    unittest.main()
