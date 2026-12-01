"""Pause/resume policy of the CI runner gate: a pure function of the gate's state and one check's observation."""
from __future__ import annotations

from dataclasses import dataclass, replace
from typing import Optional, Tuple

CALM_CHECKS_TO_RESUME = 6
CHECK_INTERVAL_S = 30
FS_LAG_LIMIT_S = 2.0
MIN_FREE_DISK_GB = 25.0
GRACE_AFTER_OWN_JOB_S = 120.0
MIN_IDLE_INPUT_S = 600.0

STOP = "stop"
START = "start"


@dataclass(frozen=True)
class Observation:
    fs_lag_s: Optional[float] = 0.0
    foreign_builds: Tuple[str, ...] = ()
    free_disk_gb: float = 1000.0
    own_job: bool = False
    seconds_since_own_job_ended: Optional[float] = None
    laptop: bool = False
    on_ac_power: bool = True
    idle_input_s: float = 1e9


@dataclass(frozen=True)
class GateState:
    paused: bool = False
    calm_streak: int = 0


def busy_reasons(obs: Observation) -> Tuple[str, ...]:
    reasons = []
    in_grace = obs.seconds_since_own_job_ended is not None and obs.seconds_since_own_job_ended < GRACE_AFTER_OWN_JOB_S
    if not obs.own_job and not in_grace:
        if obs.fs_lag_s is None or obs.fs_lag_s > FS_LAG_LIMIT_S:
            reasons.append("fs-lag" if obs.fs_lag_s is not None else "fs-lag-timeout")
    for build in obs.foreign_builds:
        reasons.append("build:" + build)
    if obs.free_disk_gb < MIN_FREE_DISK_GB:
        reasons.append("disk")
    if obs.laptop and not obs.on_ac_power:
        reasons.append("battery")
    if obs.laptop and obs.idle_input_s < MIN_IDLE_INPUT_S:
        reasons.append("user-active")
    return tuple(reasons)


def decide(state: GateState, obs: Observation) -> Tuple[GateState, Optional[str]]:
    busy = bool(busy_reasons(obs))
    if not state.paused:
        if busy and not obs.own_job:
            return GateState(paused=True, calm_streak=0), STOP
        return state, None
    if busy:
        return replace(state, calm_streak=0), None
    streak = state.calm_streak + 1
    if streak >= CALM_CHECKS_TO_RESUME:
        return GateState(paused=False, calm_streak=0), START
    return replace(state, calm_streak=streak), None


def confirm_stop(before: GateState, after: GateState, own_job_now: bool) -> Tuple[GateState, bool]:
    if own_job_now:
        return before, False
    return after, True
