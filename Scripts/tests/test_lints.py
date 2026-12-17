#!/usr/bin/env python3
"""Tests for lint-sandbox.sh, check-deps.sh and check-test-budget.py.

Run: python3 Scripts/tests/test_lints.py

Each test makes a small source tree in a temporary folder and runs a script on it.
A stub `swift` stands in for SwiftPM, so no test builds anything.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LINT_SANDBOX = ROOT / "Scripts" / "lint-sandbox.sh"
CHECK_DEPS = ROOT / "Scripts" / "check-deps.sh"
CHECK_BUDGET = ROOT / "Scripts" / "check-test-budget.py"


class Tree(unittest.TestCase):
    """A temporary checkout with the folders the lints look at."""

    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "repo"
        self.bin = Path(temporary.name) / "bin"
        self.root.mkdir()
        self.bin.mkdir()

    def write(self, path: str, text: str = "") -> None:
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def run_script(self, script: Path, *arguments: str) -> subprocess.CompletedProcess[str]:
        env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}"}
        env.pop("PEAR_OUTER_SANDBOX", None)
        return subprocess.run([str(script), *arguments], env=env, capture_output=True, text=True)


class LintSandbox(Tree):
    def setUp(self) -> None:
        super().setUp()
        self.write("OrchardKit/Sources/AppletKit/Applet.swift", "import SwiftUI\n")

    def lint(self) -> subprocess.CompletedProcess[str]:
        return self.run_script(LINT_SANDBOX, str(self.root))

    def test_a_clean_tree_passes(self) -> None:
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_database_with_no_path_fails(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Counter/Persistence/Database.swift",
            "func open() throws -> any DatabaseWriter {\n  try defaultDatabase()\n}\n",
        )
        result = self.lint()
        self.assertEqual(result.returncode, 1)
        self.assertIn("OrchardKit/Sources/Applets/Counter/Persistence/Database.swift:2:", result.stdout)

    def test_a_database_with_other_arguments_but_no_path_fails(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Counter/Persistence/Database.swift",
            "let database = try SQLiteData.defaultDatabase(configuration: configuration)\n",
        )
        self.assertEqual(self.lint().returncode, 1)

    def test_a_path_inside_another_argument_does_not_count(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Counter/Persistence/Database.swift",
            "let database = try defaultDatabase(configuration: make(path: url))\n",
        )
        self.assertEqual(self.lint().returncode, 1)

    def test_a_database_with_a_path_passes(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Counter/Persistence/Database.swift",
            "let a = try defaultDatabase(path: url.path(), configuration: configuration)\n"
            "let b = try defaultDatabase(\n  path: url.path()\n)\n",
        )
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_raw_defaults_in_app_fail(self) -> None:
        self.write("App/OrchardApp.swift", "let defaults = UserDefaults.standard\n")
        result = self.lint()
        self.assertEqual(result.returncode, 1)
        self.assertIn("App/OrchardApp.swift:1:", result.stdout)

    def test_other_raw_storage_in_app_fails(self) -> None:
        for line in (
            "let store = NSUbiquitousKeyValueStore.default",
            "let files = FileManager.default",
            "SecItemAdd(query, nil)",
            "let center = UNUserNotificationCenter.current()",
            "BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { _ in }",
        ):
            with self.subTest(line=line):
                self.write("App/OrchardApp.swift", line + "\n")
                self.assertEqual(self.lint().returncode, 1)

    def test_the_app_without_raw_storage_passes(self) -> None:
        self.write("App/OrchardApp.swift", "import Shell\nimport SwiftUI\n")
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_tree_with_no_sources_is_skipped(self) -> None:
        empty = self.root.parent / "empty"
        empty.mkdir()
        result = self.run_script(LINT_SANDBOX, str(empty))
        self.assertEqual(result.returncode, 0)
        self.assertIn("skipping", result.stdout)


class CheckDeps(Tree):
    def setUp(self) -> None:
        super().setUp()
        self.write("OrchardKit/Package.swift")

    def package(self, *targets: dict[str, object]) -> None:
        """Makes the stub `swift package dump-package` print these targets."""
        dump = self.root.parent / "dump.json"
        dump.write_text(json.dumps({"targets": list(targets)}))
        program = self.bin / "swift"
        program.write_text(f'#!/bin/bash\ncat "{dump}"\n')
        program.chmod(0o755)

    def check(self) -> subprocess.CompletedProcess[str]:
        return self.run_script(CHECK_DEPS, str(self.root))

    def test_appletkit_may_not_import_platform(self) -> None:
        self.package(
            target("AppletKit", {"byName": ["Platform", None]}),
            target("Platform", {"byName": ["AppletKit", None]}),
        )
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("AppletKit", result.stdout)
        self.assertIn("Platform", result.stdout)

    def test_appletkit_may_not_import_the_design_system(self) -> None:
        self.package(
            target("AppletKit", {"target": ["DesignSystem", None]}),
            target("DesignSystem"),
        )
        self.assertEqual(self.check().returncode, 1)

    def test_appletkit_with_libraries_only_passes(self) -> None:
        self.package(
            target("AppletKit", {"product": ["Dependencies", "swift-dependencies", None, None]}),
            target("Platform", {"byName": ["AppletKit", None]}),
            target("AppletKitTests", {"byName": ["AppletKit", None]}, kind="test"),
        )
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)


def target(name: str, *dependencies: dict[str, object], kind: str = "regular") -> dict[str, object]:
    return {"name": name, "type": kind, "dependencies": list(dependencies)}


class TestBudget(Tree):
    """check-test-budget.py reads the files that `swift test --xunit-output` writes."""

    def results(
        self, *times: float, file: str = "host-swift-testing.xml", suite: str = "PlatformTests.KeychainTests"
    ) -> None:
        cases = "".join(
            f'<testcase classname="{suite}" name="test{index}()" time="{time}"/>'
            for index, time in enumerate(times)
        )
        self.write(f"results/{file}", f'<?xml version="1.0"?><testsuites><testsuite name="TestResults">{cases}</testsuite></testsuites>')

    def check(self, **variables: str) -> subprocess.CompletedProcess[str]:
        env = {"PATH": os.environ["PATH"], **variables}
        return subprocess.run(
            [sys.executable, str(CHECK_BUDGET), str(self.root / "results/host.xml")],
            env=env, capture_output=True, text=True,
        )

    def test_a_fast_suite_passes(self) -> None:
        self.results(0.2, 0.9, 1.0)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("3 tests", result.stdout)

    def test_a_slow_test_fails_the_budget(self) -> None:
        self.results(0.2, 1.25)
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("PlatformTests.KeychainTests.test1()", result.stdout)
        self.assertNotIn("test0()", result.stdout)

    def test_a_slow_suite_fails_the_budget_and_names_the_slowest_tests(self) -> None:
        # Halves add up with no rounding error.
        self.results(*[0.5] * 120, 0.75)
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("60.8s", result.stdout)
        self.assertIn("PlatformTests.KeychainTests.test120() (0.75s)", result.stdout)

    def test_xctest_results_count_too(self) -> None:
        self.results(0.1)
        self.results(2.0, file="host.xml")
        self.assertEqual(self.check().returncode, 1)

    def test_no_results_fail(self) -> None:
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("no test results", result.stdout)

    def test_ci_gets_an_annotation(self) -> None:
        self.results(1.5)
        result = self.check(GITHUB_ACTIONS="true")
        self.assertIn("::error title=Test budget::PlatformTests.KeychainTests.test0()", result.stdout)

    def test_a_slow_pear_test_has_only_the_suite_budget(self) -> None:
        self.results(2.5, suite="PearCoreTests.SupervisorTests")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("1 tests", result.stdout)

    def test_slow_pear_tests_still_count_for_the_suite(self) -> None:
        self.results(*[2.5] * 25, suite="PearCoreTests.SupervisorTests")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("62.5s", result.stdout)
        self.assertIn("PearCoreTests.SupervisorTests.test0() (2.50s)", result.stdout)

    def test_only_the_pear_module_is_exempt(self) -> None:
        self.results(2.5, suite="PearCoreTestsHelpers.SupervisorTests")
        self.assertEqual(self.check().returncode, 1)


if __name__ == "__main__":
    unittest.main()
