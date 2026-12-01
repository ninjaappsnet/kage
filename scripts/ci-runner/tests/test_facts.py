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


class FactsTest(unittest.TestCase):
    def test_finishes_when_xcodebuild_component_queries_hang(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = os.path.join(tmp, "bin")
            os.mkdir(bin_dir)
            for tool in ("xcodebuild", "xcrun"):
                path = os.path.join(bin_dir, tool)
                with open(path, "w") as f:
                    f.write(HANGS_ON_COMPONENT_QUERIES)
                os.chmod(path, 0o755)
            env = {
                "PATH": bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": tmp,
                "FAKE_LOG": os.path.join(tmp, "calls.log"),
            }
            out = subprocess.run(["/bin/zsh", FACTS], env=env, capture_output=True, text=True, timeout=20).stdout
        metal = [line for line in out.splitlines() if line.startswith("metal=")]
        self.assertEqual(len(metal), 1, out)
        self.assertIn(metal[0], ("metal=installed", "metal=missing"))


if __name__ == "__main__":
    unittest.main()
