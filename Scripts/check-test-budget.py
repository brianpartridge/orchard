#!/usr/bin/env python3
"""Warns when the whole host suite takes over 60 seconds, and prints the slowest tests.

Usage: check-test-budget.py <results.xml> [--since <marker>]

`swift test --xunit-output <results.xml>` writes the XCTest results there, and the
Swift Testing results next to it in `<results>-swift-testing.xml`. This reads both.
Each file is written only when the run has tests of its kind, so a file can stay
from an earlier run. With `--since`, a file older than the marker is skipped.
The budget is in the testing skill. No slow run fails until #168 decides the limits again:
only a run with no results does.
The suite total is the sum of the test times, so one-time setup in a suite trait,
such as `.gitTemplate` in PearCoreTests, is outside the budget.
"""

from __future__ import annotations

import argparse
import os
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

SUITE_BUDGET = 60.0
SLOWEST_SHOWN = 10


def result_files(path: Path, since: Path | None) -> list[Path]:
    swift_testing = path.with_name(f"{path.stem}-swift-testing{path.suffix}")
    files = [file for file in (path, swift_testing) if file.is_file()]
    if since is None:
        return files
    start = since.stat().st_mtime_ns
    fresh = []
    for file in files:
        if file.stat().st_mtime_ns < start:
            print(f"check-test-budget: skipped {file}, written before this run")
        else:
            fresh.append(file)
    return fresh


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


def main(path: Path, since: Path | None = None) -> int:
    files = result_files(path, since)
    if not files:
        fail(f"no test results at {path}")
        return 1
    times = read_times(files)
    total = sum(time for _, time in times)
    slowest = sorted(times, key=lambda item: item[1], reverse=True)

    names = ", ".join(f"{name} ({time:.2f}s)" for name, time in slowest[:SLOWEST_SHOWN])
    summary = f"{len(times)} tests in {total:.1f}s. Slowest: {names}"
    print(f"check-test-budget: {summary}")
    # A notice shows on the run's page, so the times are there also when every test passes.
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::notice title=Test times::{summary}")

    if total > SUITE_BUDGET:
        warning = f"the host suite took {total:.1f}s; it has {SUITE_BUDGET:.0f} seconds"
        print(f"! {warning}")
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::warning title=Test budget::{warning}")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Checks the host tests against the speed budget.")
    parser.add_argument("results", type=Path)
    parser.add_argument("--since", type=Path, help="a file that the run touched before it started")
    arguments = parser.parse_args()
    sys.exit(main(arguments.results, arguments.since))
