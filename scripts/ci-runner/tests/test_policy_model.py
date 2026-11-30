"""Exhaustive explorer over the real gate policy (R6): every sequence of checks up to DEPTH, each check one of
busy/calm x job/no-job, with a job that may arrive between the decision and the stop."""
from __future__ import annotations

import itertools
import os
import sys
import unittest
from collections import deque

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from gate_policy import CALM_CHECKS_TO_RESUME, START, STOP, GateState, Observation, confirm_stop, decide  # noqa: E402

DEPTH = 16
BUSY = Observation(fs_lag_s=5.0)
CALM = Observation(fs_lag_s=0.1)
EVENTS = [
    (name, obs if not job else Observation(fs_lag_s=obs.fs_lag_s, own_job=True), job_arrives)
    for (name, obs), job, job_arrives in itertools.product([("busy", BUSY), ("calm", CALM)], [False, True], [False, True])
]


class Run:
    """What the model tracks besides the gate's own state: whether the runner is stopped, whether it has a job, and how
    many checks ago it was stopped."""

    def __init__(self, gate=GateState(), stopped=False, has_job=False, since_stop=None, calm_run=0):
        self.gate, self.stopped, self.has_job, self.since_stop, self.calm_run = gate, stopped, has_job, since_stop, calm_run

    def key(self):
        return (self.gate, self.stopped, self.has_job, min(self.since_stop, 99) if self.since_stop is not None else None,
                min(self.calm_run, CALM_CHECKS_TO_RESUME + 1))


def step(run, event):
    name, obs, job_arrives = event
    if run.stopped and obs.own_job:
        return None
    violations = []
    gate, action = decide(run.gate, obs)
    stopped, since_stop = run.stopped, None if run.since_stop is None else run.since_stop + 1
    calm_run = run.calm_run + 1 if name == "calm" and not obs.own_job else 0
    if action == STOP:
        gate, really = confirm_stop(run.gate, gate, own_job_now=obs.own_job or job_arrives)
        if really:
            if obs.own_job or job_arrives:
                violations.append("stopped a runner with a job")
            stopped, since_stop = True, 0
    elif action == START:
        if since_stop is not None and since_stop < CALM_CHECKS_TO_RESUME:
            violations.append("started within %d checks of its stop" % since_stop)
        if calm_run < CALM_CHECKS_TO_RESUME:
            violations.append("started after only %d calm checks in a row" % calm_run)
        stopped = False
    if run.stopped and stopped and calm_run >= CALM_CHECKS_TO_RESUME:
        violations.append("still stopped after %d calm checks with no job" % calm_run)
    return Run(gate, stopped, obs.own_job and not stopped, since_stop, calm_run), violations


def explore(step_fn=step, depth=DEPTH):
    start = Run()
    seen = {start.key()}
    queue = deque([(start, [])])
    states = 0
    while queue:
        run, path = queue.popleft()
        states += 1
        if len(path) >= depth:
            continue
        for event in EVENTS:
            out = step_fn(run, event)
            if out is None:
                continue
            nxt, violations = out
            trail = path + [event[0] + ("+job" if event[1].own_job else "") + ("+job-arrives" if event[2] else "")]
            if violations:
                return violations, trail, states
            if nxt.key() not in seen:
                seen.add(nxt.key())
                queue.append((nxt, trail))
    return None, None, states


class PolicyModelTests(unittest.TestCase):
    def test_every_order_of_events_keeps_the_policy_safe_and_live(self):
        violations, trail, states = explore()
        self.assertIsNone(violations, "shortest failing sequence: %s -> %s" % (" , ".join(trail or []), violations))
        self.assertGreater(states, 20)


if __name__ == "__main__":
    unittest.main()
