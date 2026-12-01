from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from fleet_requirements import parse_facts, problems, runtime_pins, unserved_pins  # noqa: E402

GOOD = """xcode=Xcode 27.2
first_launch=done
metal=installed
ios_runtimes=27.2
xcodegen=yes
node=yes
gh=yes
jq=yes
jdk17=yes
android=build-tools/37.0.0,cmake/3.22.1,ndk/27.1.12297006,platforms/android-36,platforms/android-37.0
free_gb=77
external_dev=
"""


class MacRequirements(unittest.TestCase):
    def test_a_complete_mac_passes(self):
        self.assertEqual([], problems(parse_facts(GOOD)))

    def test_each_missing_thing_is_named(self):
        facts = parse_facts(GOOD.replace("Xcode 27.2", "Xcode 26.3").replace("first_launch=done", "first_launch=pending")
                            .replace("metal=installed", "metal=uninstalled").replace("ios_runtimes=27.2", "ios_runtimes=27.0")
                            .replace("xcodegen=yes", "xcodegen=no").replace("jdk17=yes", "jdk17=no")
                            .replace("ndk/27.1.12297006,", "").replace("free_gb=77", "free_gb=31"))
        found = " | ".join(problems(facts))
        for expected in ["Xcode 26.3", "first launch", "Metal", "iOS 27.2", "xcodegen", "JDK 17", "ndk/27.1.12297006", "31 GB"]:
            self.assertIn(expected, found)

    def test_a_runner_folder_on_an_external_volume_is_named(self):
        facts = parse_facts(GOOD.replace("external_dev=", "external_dev=~/Library/Developer/Xcode,~/Library/Caches/org.swift.swiftpm"))
        found = " | ".join(problems(facts))
        self.assertIn("~/Library/Developer/Xcode", found)
        self.assertIn("~/Library/Caches/org.swift.swiftpm", found)
        self.assertIn("internal disk", found)

    def test_a_mac_that_does_not_report_its_folder_volumes_fails(self):
        facts = parse_facts(GOOD.replace("external_dev=\n", ""))
        self.assertIn("external_dev", " | ".join(problems(facts)))


class RuntimePins(unittest.TestCase):
    def test_pins_are_read_from_workflows_and_test_pins(self):
        texts = ["RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-26-5",
                 "-destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2'",
                 '    static let systemVersion = "27.0"']
        self.assertEqual({"26.5", "27.2", "27.0"}, runtime_pins(texts))

    def test_a_pin_one_mac_lacks_is_unserved(self):
        self.assertEqual({"26.5"}, unserved_pins({"27.2", "26.5"}, [{"27.2"}, {"27.2", "26.5"}]))
        self.assertEqual(set(), unserved_pins({"27.2"}, [{"27.2"}, {"27.2"}]))


if __name__ == "__main__":
    unittest.main()
