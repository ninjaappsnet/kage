"""R11: what every Mac in the fleet must have for the org's self-hosted jobs, and the simulator runtimes the org pins."""
from __future__ import annotations

import re
from typing import Dict, Iterable, List, Set

XCODE = "Xcode 27.2"
IOS_RUNTIME = "27.2"
TOOLS = ("xcodegen", "node", "gh", "jq")
ANDROID = ("platforms/android-37.0", "build-tools/37.0.0", "ndk/27.1.12297006", "cmake/3.22.1")
MIN_FREE_GB = 50

PIN_PATTERNS = (
    re.compile(r"SimRuntime\.iOS-(\d+)-(\d+)"),
    re.compile(r"\bOS=(\d+)\.(\d+)\b"),
    re.compile(r'static let systemVersion = "(\d+)\.(\d+)"'),
)


def parse_facts(text: str) -> Dict[str, str]:
    facts = {}
    for line in text.splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            facts[key.strip()] = value.strip()
    return facts


def problems(facts: Dict[str, str]) -> List[str]:
    found = []
    if facts.get("xcode") != XCODE:
        found.append("Xcode is %r, not %s" % (facts.get("xcode"), XCODE))
    if facts.get("first_launch") != "done":
        found.append("Xcode's first launch is not done (sudo xcodebuild -runFirstLaunch)")
    if facts.get("metal") != "installed":
        found.append("the Metal Toolchain is not installed (xcodebuild -downloadComponent MetalToolchain)")
    if IOS_RUNTIME not in facts.get("ios_runtimes", "").split(","):
        found.append("no iOS %s simulator runtime (xcodebuild -downloadPlatform iOS)" % IOS_RUNTIME)
    for tool in TOOLS:
        if facts.get(tool) != "yes":
            found.append("%s is missing" % tool)
    if facts.get("jdk17") != "yes":
        found.append("JDK 17 is missing (brew install openjdk@17)")
    have = set(facts.get("android", "").split(","))
    for package in ANDROID:
        if package not in have:
            found.append("Android SDK package %s is missing" % package)
    try:
        free = int(facts.get("free_gb", "0"))
    except ValueError:
        free = 0
    if free < MIN_FREE_GB:
        found.append("only %d GB free (needs %d)" % (free, MIN_FREE_GB))
    if "external_dev" not in facts:
        found.append("facts.sh did not report external_dev (where the runner's folders live)")
    elif facts["external_dev"]:
        found.append("runner folders on another volume, which macOS gates behind a consent the runner loses on every "
                     "re-register; move them to the internal disk: %s" % facts["external_dev"].replace(",", ", "))
    return found


def runtime_pins(texts: Iterable[str]) -> Set[str]:
    pins = set()
    for text in texts:
        for pattern in PIN_PATTERNS:
            for major, minor in pattern.findall(text):
                pins.add("%s.%s" % (major, minor))
    return pins


def unserved_pins(pins: Set[str], fleet_runtimes: Iterable[Set[str]]) -> Set[str]:
    fleet = list(fleet_runtimes)
    return {pin for pin in pins if not fleet or any(pin not in runtimes for runtimes in fleet)}
