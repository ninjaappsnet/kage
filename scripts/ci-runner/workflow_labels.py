"""R8: which runner labels each self-hosted job of a workflow asks for."""
from __future__ import annotations

import re
import sys
from typing import Dict, List

KAGE_RELEASE_JOBS = {("main.yml", "build"), ("main.yml", "publish-stable")}
FLEET_LABELS = {"self-hosted", "macOS", "ARM64"}
RELEASE_LABEL = "kage-release"


def runs_on_by_job(text: str) -> Dict[str, List[str]]:
    jobs, current, in_jobs = {}, None, False
    for line in text.splitlines():
        if re.match(r"^jobs:\s*$", line):
            in_jobs = True
            continue
        if in_jobs and re.match(r"^\S", line):
            in_jobs = False
        if not in_jobs:
            continue
        job = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if job:
            current = job.group(1)
            continue
        runs_on = re.match(r"^    runs-on:\s*(.+?)\s*$", line)
        if runs_on and current:
            value = runs_on.group(1)
            labels = [s.strip().strip("'\"") for s in value.strip("[]").split(",")] if value.startswith("[") else [value.strip("'\"")]
            jobs[current] = labels
    return jobs


def problems(workflows: Dict[str, str], repo: str) -> List[str]:
    found = []
    for name, text in sorted(workflows.items()):
        for job, labels in runs_on_by_job(text).items():
            if "self-hosted" not in labels:
                continue
            release = repo == "kage" and (name, job) in KAGE_RELEASE_JOBS
            if release and RELEASE_LABEL not in labels:
                found.append("%s %s/%s: a release job must request %s, requests %s" % (repo, name, job, RELEASE_LABEL, labels))
            if not release and RELEASE_LABEL in labels:
                found.append("%s %s/%s: only kage's release jobs may request %s" % (repo, name, job, RELEASE_LABEL))
            extra = set(labels) - FLEET_LABELS - ({RELEASE_LABEL} if release else set())
            if extra:
                found.append("%s %s/%s: requests labels no fleet Mac carries: %s" % (repo, name, job, sorted(extra)))
    return found
