import os
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
FACTS = os.path.join(os.path.dirname(HERE), "facts.sh")

HANGS_ON_COMPONENT_QUERIES = """#!/bin/sh
echo "$@" >> "$FAKE_LOG"
case "$*" in *-showComponent*) sleep 600;; esac
"""


def run_facts(home, bin_dir):
    env = {
        "PATH": bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": home,
        "FAKE_LOG": os.path.join(home, "calls.log"),
    }
    return subprocess.run(["/bin/zsh", FACTS], env=env, capture_output=True, text=True, timeout=20).stdout


def fake_xcode(tmp):
    bin_dir = os.path.join(tmp, "bin")
    os.mkdir(bin_dir)
    for tool in ("xcodebuild", "xcrun"):
        path = os.path.join(bin_dir, tool)
        with open(path, "w") as f:
            f.write(HANGS_ON_COMPONENT_QUERIES)
        os.chmod(path, 0o755)
    return bin_dir


class FactsTest(unittest.TestCase):
    def test_finishes_when_xcodebuild_component_queries_hang(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = run_facts(tmp, fake_xcode(tmp))
        metal = [line for line in out.splitlines() if line.startswith("metal=")]
        self.assertEqual(len(metal), 1, out)
        self.assertIn(metal[0], ("metal=installed", "metal=missing"))

    def test_names_runner_folders_that_live_on_another_volume(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = fake_xcode(tmp)
            os.makedirs(os.path.join(tmp, "Library", "Developer", "CoreSimulator"))
            os.makedirs(os.path.join(tmp, "Library", "Caches", "com.apple.dt.Xcode"))
            os.symlink("/usr/share", os.path.join(tmp, "Library", "Developer", "Xcode"))
            os.symlink("/usr/lib", os.path.join(tmp, "Library", "Caches", "org.swift.swiftpm"))
            os.symlink("/usr/bin", os.path.join(tmp, "Library", "org.swift.swiftpm"))
            out = run_facts(tmp, bin_dir)
        line = [line for line in out.splitlines() if line.startswith("external_dev=")]
        self.assertEqual(len(line), 1, out)
        self.assertEqual(sorted(line[0].split("=", 1)[1].split(",")),
                         ["~/Library/Caches/org.swift.swiftpm", "~/Library/Developer/Xcode", "~/Library/org.swift.swiftpm"])

    def test_reports_none_when_every_runner_folder_is_on_the_home_volume(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = fake_xcode(tmp)
            os.makedirs(os.path.join(tmp, "Library", "Developer", "Xcode"))
            out = run_facts(tmp, bin_dir)
        self.assertIn("external_dev=", out.splitlines())


if __name__ == "__main__":
    unittest.main()
