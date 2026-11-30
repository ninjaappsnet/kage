from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from workflow_labels import problems, runs_on_by_job  # noqa: E402

MAIN = """name: main
jobs:
  test:
    runs-on: [self-hosted, macOS, ARM64]
  build:
    runs-on: [self-hosted, macOS, ARM64, kage-release]
  publish-stable:
    runs-on: [self-hosted, macOS, kage-release]
  publish:
    runs-on: ubuntu-latest
"""


class WorkflowLabels(unittest.TestCase):
    def test_reads_each_jobs_labels(self):
        self.assertEqual(["self-hosted", "macOS", "ARM64", "kage-release"], runs_on_by_job(MAIN)["build"])
        self.assertEqual(["ubuntu-latest"], runs_on_by_job(MAIN)["publish"])

    def test_release_jobs_pinned_and_everything_else_free_passes(self):
        self.assertEqual([], problems({"main.yml": MAIN}, "kage"))

    def test_an_unpinned_release_job_fails(self):
        found = problems({"main.yml": MAIN.replace(", ARM64, kage-release]", ", ARM64]")}, "kage")
        self.assertTrue(any("main.yml/build" in p for p in found), found)

    def test_another_repo_asking_for_the_release_label_fails(self):
        self.assertTrue(problems({"ci.yml": MAIN}, "dayfolio"))

    def test_a_label_no_mac_carries_fails(self):
        self.assertTrue(problems({"ci.yml": "jobs:\n  a:\n    runs-on: [self-hosted, mini-1]\n"}, "dayfolio"))


if __name__ == "__main__":
    unittest.main()
