from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from gate_policy import Observation, busy_reasons  # noqa: E402
from observe import Proc, foreign_builds, job_from_log  # noqa: E402

LAUNCHD = Proc(1, 0, "/sbin/launchd")
SHELL = Proc(100, 1, "/bin/zsh -l", cwd="/Users/me/Developer/app")


class BusyMeans(unittest.TestCase):
    def test_file_events_slower_than_two_seconds_are_busy(self):
        self.assertIn("fs-lag", busy_reasons(Observation(fs_lag_s=2.5)))
        self.assertEqual((), busy_reasons(Observation(fs_lag_s=1.9)))

    def test_file_events_that_never_arrive_are_busy(self):
        self.assertTrue(busy_reasons(Observation(fs_lag_s=None)))

    def test_a_foreign_build_is_busy(self):
        self.assertIn("build:xcodebuild", busy_reasons(Observation(foreign_builds=("xcodebuild",))))

    def test_low_disk_is_busy(self):
        self.assertIn("disk", busy_reasons(Observation(free_disk_gb=24.9)))
        self.assertEqual((), busy_reasons(Observation(free_disk_gb=25.0)))


class ForeignBuilds(unittest.TestCase):
    def test_another_sessions_builds_and_simulator_test_runs_count(self):
        procs = [LAUNCHD, SHELL,
                 Proc(101, 100, "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild test -scheme App", cwd=SHELL.cwd),
                 Proc(102, 100, "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-build", cwd=SHELL.cwd),
                 Proc(103, 100, "/usr/bin/swift-test --parallel", cwd=SHELL.cwd),
                 Proc(104, 100, "xcrun simctl spawn booted xctest /tmp/Foo.xctest", cwd=SHELL.cwd)]
        self.assertEqual(("xcodebuild", "swift-build", "swift-test", "simctl"), foreign_builds(procs))

    def test_an_idle_booted_simulator_and_busy_cpu_do_not_count(self):
        procs = [LAUNCHD,
                 Proc(200, 1, "/Library/Developer/CoreSimulator/Volumes/iOS_24B8117/launchd_sim"),
                 Proc(201, 1, "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"),
                 Proc(202, 1, "/usr/bin/yes"),
                 Proc(203, 1, "/usr/bin/xcrun simctl list devices")]
        self.assertEqual((), foreign_builds(procs))


class OwnJobLeftovers(unittest.TestCase):
    def test_processes_in_a_runner_work_folder_are_ignored(self):
        procs = [LAUNCHD, Proc(300, 1, "/usr/bin/xcodebuild test", cwd="/Users/me/actions-runner-2/_work/kage/kage")]
        self.assertEqual((), foreign_builds(procs))

    def test_processes_a_runner_worker_started_are_ignored(self):
        procs = [LAUNCHD,
                 Proc(400, 1, "/Users/me/actions-runner-1/bin/Runner.Worker spawnclient 1 2"),
                 Proc(401, 400, "/bin/bash -e /tmp/step.sh"),
                 Proc(402, 401, "/usr/bin/xcodebuild build", cwd="/private/tmp/x")]
        self.assertEqual((), foreign_builds(procs))

    def test_file_event_lag_is_ignored_for_two_minutes_after_the_runners_own_job(self):
        self.assertEqual((), busy_reasons(Observation(fs_lag_s=9.0, seconds_since_own_job_ended=119)))
        self.assertIn("fs-lag", busy_reasons(Observation(fs_lag_s=9.0, seconds_since_own_job_ended=121)))

    def test_the_grace_never_hides_a_foreign_build(self):
        self.assertIn("build:xcodebuild", busy_reasons(Observation(foreign_builds=("xcodebuild",), seconds_since_own_job_ended=10)))


class JobFromLog(unittest.TestCase):
    RECEIVED = "[2026-11-30 16:37:37Z INFO BrokerMessageListener] Received job status event. JobState: Busy"
    RUNNING = "[2026-11-30 16:37:37Z INFO Terminal] WRITE LINE: 2026-11-30 16:37:37Z: Running job: Build"
    DONE = "[2026-11-30 16:37:49Z INFO Terminal] WRITE LINE: 2026-11-30 16:37:49Z: Job Build completed with result: Succeeded"
    ONLINE = "[2026-11-30 16:37:49Z INFO BrokerMessageListener] Received job status event. JobState: Online"

    def test_a_job_counts_from_the_moment_the_listener_receives_it(self):
        self.assertEqual((True, None), job_from_log(["noise", self.RECEIVED]))

    def test_a_finished_job_reports_when_it_ended(self):
        self.assertEqual((False, "2026-11-30 16:37:49Z"), job_from_log([self.RECEIVED, self.RUNNING, self.DONE, self.ONLINE]))

    def test_no_job_in_the_log(self):
        self.assertEqual((False, None), job_from_log(["[2026-11-30 16:00:00Z INFO Runner] Listening for Jobs"]))


if __name__ == "__main__":
    unittest.main()
