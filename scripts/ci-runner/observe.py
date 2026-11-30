"""What the gate looks at on one check. Parsing is pure; gathering runs ps, lsof, pmset and ioreg, reads the runner's
listener log and the disk, and times one file event with the fslag helper."""
from __future__ import annotations

import glob
import os
import re
import subprocess
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Dict, Iterable, List, Optional, Tuple

from gate_policy import Observation

BUILD_TOOLS = ("xcodebuild", "swift-build", "swift-test")
SIMCTL_TEST_VERBS = (" spawn ", " launch ")
RUNNER_PROCESSES = ("Runner.Worker", "Runner.Listener")
LOG_TIME = re.compile(r"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}Z) ")


@dataclass(frozen=True)
class Proc:
    pid: int
    ppid: int
    args: str
    cwd: str = ""


def _tool(proc: Proc) -> Optional[str]:
    executable = os.path.basename(proc.args.split(" ", 1)[0])
    if executable in BUILD_TOOLS:
        return executable
    words = proc.args.split()
    if "simctl" in [os.path.basename(w) for w in words[:3]] and any(v in " %s " % proc.args for v in SIMCTL_TEST_VERBS):
        return "simctl"
    return None


def _in_runner_work(path: str) -> bool:
    return "/actions-runner" in path and "/_work" in path


def _started_by_runner(proc: Proc, by_pid: Dict[int, Proc]) -> bool:
    seen = set()
    current: Optional[Proc] = proc
    while current is not None and current.pid not in seen:
        seen.add(current.pid)
        if _in_runner_work(current.cwd) or _in_runner_work(current.args.split(" ", 1)[0]):
            return True
        if any(name in current.args for name in RUNNER_PROCESSES):
            return True
        current = by_pid.get(current.ppid)
    return False


def foreign_builds(procs: Iterable[Proc]) -> Tuple[str, ...]:
    procs = list(procs)
    by_pid = {p.pid: p for p in procs}
    found: List[str] = []
    for proc in procs:
        tool = _tool(proc)
        if tool and not _started_by_runner(proc, by_pid):
            found.append(tool)
    return tuple(found)


def job_from_log(lines: Iterable[str]) -> Tuple[bool, Optional[str]]:
    has_job, ended = False, None
    for line in lines:
        if "JobState: Busy" in line or ": Running job: " in line:
            has_job, ended = True, None
        elif has_job and ("completed with result:" in line or "JobState: Online" in line):
            match = LOG_TIME.match(line)
            has_job, ended = False, match.group(1) if match else None
    return has_job, ended


def processes() -> List[Proc]:
    out = subprocess.run(["ps", "-axww", "-o", "pid=,ppid=,args="], capture_output=True, text=True).stdout
    procs = []
    for line in out.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) == 3 and parts[0].isdigit() and parts[1].isdigit():
            procs.append(Proc(int(parts[0]), int(parts[1]), parts[2]))
    candidates = [p.pid for p in procs if _tool(p)]
    cwds = _cwds(candidates)
    return [Proc(p.pid, p.ppid, p.args, cwds.get(p.pid, "")) for p in procs]


def _cwds(pids: List[int]) -> Dict[int, str]:
    if not pids:
        return {}
    out = subprocess.run(["lsof", "-a", "-d", "cwd", "-Fn", "-p", ",".join(map(str, pids))],
                         capture_output=True, text=True).stdout
    cwds, pid = {}, None
    for line in out.splitlines():
        if line.startswith("p"):
            pid = int(line[1:])
        elif line.startswith("n") and pid is not None:
            cwds[pid] = line[1:]
    return cwds


def latest_listener_log(runner_dir: str) -> List[str]:
    logs = sorted(glob.glob(os.path.join(runner_dir, "_diag", "Runner_*.log")))
    if not logs:
        return []
    with open(logs[-1], "rb") as handle:
        handle.seek(0, os.SEEK_END)
        handle.seek(max(0, handle.tell() - 512 * 1024))
        return handle.read().decode("utf-8", "replace").splitlines()


def worker_running(runner_dir: str, procs: Iterable[Proc]) -> bool:
    return any("Runner.Worker" in p.args and p.args.startswith(runner_dir) for p in procs)


def own_job(runner_dir: str, procs: Iterable[Proc]) -> Tuple[bool, Optional[float]]:
    in_log, ended = job_from_log(latest_listener_log(runner_dir))
    busy = in_log or worker_running(runner_dir, procs)
    since = None
    if not busy and ended:
        stamp = datetime.strptime(ended, "%Y-%m-%d %H:%M:%SZ").replace(tzinfo=timezone.utc)
        since = max(0.0, time.time() - stamp.timestamp())
    return busy, since


def free_disk_gb(path: str = "/") -> float:
    stat = os.statvfs(path)
    return stat.f_bavail * stat.f_frsize / 1e9


def fs_lag_s(helper: str, timeout_s: float = 10.0) -> Optional[float]:
    try:
        out = subprocess.run([helper, str(timeout_s)], capture_output=True, text=True, timeout=timeout_s + 5).stdout
        return float(out.strip()) if out.strip() and out.strip() != "timeout" else None
    except (subprocess.TimeoutExpired, ValueError, OSError):
        return None


def on_ac_power() -> bool:
    out = subprocess.run(["pmset", "-g", "batt"], capture_output=True, text=True).stdout
    return "AC Power" in out


def idle_input_s() -> float:
    out = subprocess.run(["ioreg", "-c", "IOHIDSystem", "-d", "4"], capture_output=True, text=True).stdout
    match = re.search(r'"HIDIdleTime" = (\d+)', out)
    return int(match.group(1)) / 1e9 if match else 0.0


def observe(runner_dir: str, fslag_helper: str, laptop: bool) -> Observation:
    procs = processes()
    job, since = own_job(runner_dir, procs)
    return Observation(
        fs_lag_s=fs_lag_s(fslag_helper),
        foreign_builds=foreign_builds(procs),
        free_disk_gb=free_disk_gb(),
        own_job=job,
        seconds_since_own_job_ended=since,
        laptop=laptop,
        on_ac_power=on_ac_power() if laptop else True,
        idle_input_s=idle_input_s() if laptop else 1e9,
    )
