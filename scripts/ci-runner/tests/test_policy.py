from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from gate_policy import START, STOP, GateState, Observation, confirm_stop, decide  # noqa: E402

BUSY = Observation(fs_lag_s=5.0)
CALM = Observation(fs_lag_s=0.1)


class NeverStopsDuringJob(unittest.TestCase):
    def test_a_busy_mac_with_a_job_is_not_stopped(self):
        state, action = decide(GateState(), Observation(foreign_builds=("xcodebuild",), own_job=True))
        self.assertIsNone(action)
        self.assertFalse(state.paused)

    def test_a_job_that_arrives_before_the_stop_cancels_it(self):
        before = GateState()
        after, action = decide(before, BUSY)
        self.assertEqual(STOP, action)
        self.assertEqual((before, False), confirm_stop(before, after, own_job_now=True))


class Hysteresis(unittest.TestCase):
    def test_pauses_on_the_first_busy_check(self):
        self.assertEqual((GateState(paused=True), STOP), decide(GateState(), BUSY))

    def test_resumes_after_six_calm_checks_in_a_row(self):
        state, actions = GateState(paused=True), []
        for _ in range(6):
            state, action = decide(state, CALM)
            actions.append(action)
        self.assertEqual([None] * 5 + [START], actions)
        self.assertFalse(state.paused)

    def test_one_busy_check_resets_the_count(self):
        state = GateState(paused=True)
        for obs in [CALM] * 5 + [BUSY] + [CALM] * 5:
            state, action = decide(state, obs)
            self.assertIsNone(action)
        self.assertEqual(START, decide(state, CALM)[1])


class GraceAfterOwnJob(unittest.TestCase):
    def test_lag_right_after_its_own_job_does_not_pause(self):
        self.assertEqual((GateState(), None), decide(GateState(), Observation(fs_lag_s=8.0, seconds_since_own_job_ended=30)))

    def test_lag_after_the_grace_pauses(self):
        self.assertEqual(STOP, decide(GateState(), Observation(fs_lag_s=8.0, seconds_since_own_job_ended=130))[1])


if __name__ == "__main__":
    unittest.main()
