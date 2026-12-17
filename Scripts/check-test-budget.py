#!/usr/bin/env python3
"""Fails when a host test takes over 1 second, or the whole suite over 60 seconds.

Usage: check-test-budget.py <results.xml>

`swift test --xunit-output <results.xml>` writes the XCTest results there, and the
Swift Testing results next to it in `<results>-swift-testing.xml`. This reads both.
The budget is in the testing skill. The modules in SUITE_BUDGET_ONLY have only the
60-second suite budget.
"""

from __future__ import annotations

import os
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

TEST_BUDGET = 1.0
SUITE_BUDGET = 60.0
SLOWEST_SHOWN = 5

# These test modules have only the suite budget, not the 1-second one. PearCoreTests
# starts real git, tar and python3 processes for the Mac tool, and on GitHub's runner
# many of its tests take 1 to 3 seconds. Issue 97 makes them faster and removes this.
SUITE_BUDGET_ONLY = ("PearCoreTests",)


def has_test_budget(name: str) -> bool:
    return name.split(".", 1)[0] not in SUITE_BUDGET_ONLY


def result_files(path: Path) -> list[Path]:
    swift_testing = path.with_name(f"{path.stem}-swift-testing{path.suffix}")
    return [file for file in (path, swift_testing) if file.is_file()]


def read_times(files: list[Path]) -> list[tuple[str, float]]:
    times = []
    for file in files:
        for case in ElementTree.parse(file).iter("testcase"):
            name = f"{case.get('classname', '')}.{case.get('name', '')}".lstrip(".")
            times.append((name, float(case.get("time", "0"))))
    return times


def fail(message: str) -> None:
    print(f"x {message}")
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::error title=Test budget::{message}")


def main(path: Path) -> int:
    files = result_files(path)
    if not files:
        fail(f"no test results at {path}")
        return 1
    times = read_times(files)
    total = sum(time for _, time in times)
    slowest = sorted(times, key=lambda item: item[1], reverse=True)

    broken = False
    for name, time in slowest:
        if time > TEST_BUDGET and has_test_budget(name):
            fail(f"{name} took {time:.2f}s; a test has {TEST_BUDGET:.0f} second")
            broken = True
    if total > SUITE_BUDGET:
        names = ", ".join(f"{name} ({time:.2f}s)" for name, time in slowest[:SLOWEST_SHOWN])
        fail(f"the host suite took {total:.1f}s; it has {SUITE_BUDGET:.0f} seconds. Slowest: {names}")
        broken = True

    if broken:
        return 1
    print(f"check-test-budget: {len(times)} tests in {total:.1f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1])))
