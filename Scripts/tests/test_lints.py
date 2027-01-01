#!/usr/bin/env python3
"""Tests for lint-sandbox.sh, check-deps.sh, check-fixtures.sh and check-test-budget.py.

Run: python3 Scripts/tests/test_lints.py

Each test makes a small source tree in a temporary folder and runs a script on it.
A stub `swift` stands in for SwiftPM, so no test builds anything.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LINT_SANDBOX = ROOT / "Scripts" / "lint-sandbox.sh"
CHECK_DEPS = ROOT / "Scripts" / "check-deps.sh"
CHECK_FIXTURES = ROOT / "Scripts" / "check-fixtures.sh"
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

    def test_raw_defaults_in_an_app_with_no_sources_fail(self) -> None:
        app_only = self.root.parent / "app-only"
        (app_only / "App").mkdir(parents=True)
        (app_only / "App/OrchardApp.swift").write_text("let defaults = UserDefaults.standard\n")
        result = self.run_script(LINT_SANDBOX, str(app_only))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("App/OrchardApp.swift:1:", result.stdout)

    def test_a_clean_app_with_no_sources_passes(self) -> None:
        app_only = self.root.parent / "app-only"
        (app_only / "App").mkdir(parents=True)
        (app_only / "App/OrchardApp.swift").write_text("import SwiftUI\n")
        result = self.run_script(LINT_SANDBOX, str(app_only))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("lint-sandbox: clean", result.stdout)

    def test_homekit_is_imported_only_in_homekitclient(self) -> None:
        self.write("OrchardKit/Sources/HomeKitClient/Live.swift", "#if canImport(HomeKit)\n  import HomeKit\n#endif\n")
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)
        for path in (
            "OrchardKit/Sources/Applets/HomeKitBrowser/Root/RootView.swift",
            "OrchardKit/Sources/Platform/Homes.swift",
            "OrchardKit/Tests/HomeKitBrowserAppletTests/RootTests.swift",
            "App/OrchardApp.swift",
        ):
            with self.subTest(path=path):
                self.write(path, "import HomeKit\n")
                result = self.lint()
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"{path}:1:", result.stdout)
                self.write(path)

    def test_an_indented_preconcurrency_import_of_homekit_fails(self) -> None:
        path = "OrchardKit/Sources/Applets/HomeKitBrowser/Root/RootView.swift"
        for line in (
            "  import HomeKit",
            "@preconcurrency import HomeKit",
            "  @preconcurrency import HomeKit",
            "@_spi(Private) @preconcurrency import HomeKit",
            "internal import HomeKit",
            "import class HomeKit.HMHome",
            "import HomeKit // for HMHome",
        ):
            with self.subTest(line=line):
                self.write(path, f"#if canImport(HomeKit)\n{line}\n#endif\n")
                result = self.lint()
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"{path}:2:", result.stdout)

    def test_an_applet_may_import_homekitclient(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/HomeKitBrowser/Root/RootFeature.swift",
            "import HomeKitClient\n@testable import HomeKitClient\n",
        )
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_homekit_writer_is_used_only_in_comfort_zone(self) -> None:
        for path in (
            "OrchardKit/Sources/HomeKitClient/HomeKitWriter.swift",
            "OrchardKit/Sources/Applets/ComfortZone/Climate/ClimateFeature.swift",
            "OrchardKit/Tests/HomeKitClientTests/HomeKitWriterTests.swift",
        ):
            self.write(path, "@Dependency(\\.homeKitWriter) var writer: HomeKitWriter\n")
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)
        for path in (
            "OrchardKit/Sources/Applets/Counter/CounterFeature.swift",
            "OrchardKit/Sources/Applets/ComfortZoneExtra/Feature.swift",
            "OrchardKit/Sources/Shell/Launcher.swift",
            "OrchardKit/Tests/ShellTests/LauncherTests.swift",
            "App/OrchardApp.swift",
        ):
            for line in ("let writer = HomeKitWriter()", "@Dependency(\\.homeKitWriter) var writer"):
                with self.subTest(path=path, line=line):
                    self.write(path, line + "\n")
                    result = self.lint()
                    self.assertEqual(result.returncode, 1)
                    self.assertIn(f"{path}:1:", result.stdout)
                    self.write(path)

    def test_comfort_zone_tests_may_use_the_writer(self) -> None:
        self.write(
            "OrchardKit/Tests/ComfortZoneAppletTests/ApplyTests.swift",
            "$0.homeKitWriter.write = { _, _ in }\nlet writer = HomeKitWriter()\n",
        )
        result = self.lint()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_homekit_browser_may_not_use_the_writer(self) -> None:
        for path in (
            "OrchardKit/Sources/Applets/HomeKitBrowser/Root/RootFeature.swift",
            "OrchardKit/Tests/HomeKitBrowserAppletTests/RootTests.swift",
        ):
            with self.subTest(path=path):
                self.write(path, "import HomeKitClient\n@Dependency(\\.homeKitWriter) var writer\n")
                result = self.lint()
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"{path}:2:", result.stdout)
                self.assertIn("Only Comfort Zone writes to HomeKit", result.stdout)
                self.write(path)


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

    def test_only_the_homekit_applets_may_depend_on_homekitclient(self) -> None:
        homekit = {"byName": ["HomeKitClient", None]}
        self.package(
            target("HomeKitClient"),
            target("HomeKitBrowserApplet", homekit),
            target("ComfortZoneApplet", homekit),
        )
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        for name in ("CounterApplet", "Shell", "Platform", "DesignSystem", "AppletRegistry", "AppletKit"):
            with self.subTest(name=name):
                self.package(target("HomeKitClient"), target(name, homekit))
                result = self.check()
                self.assertEqual(result.returncode, 1)
                self.assertIn(f"{name} must not depend on HomeKitClient", result.stdout)

    def test_a_test_target_may_depend_on_homekitclient(self) -> None:
        self.package(
            target("HomeKitClient"),
            target("HomeKitClientTests", {"byName": ["HomeKitClient", None]}, kind="test"),
            target("CounterAppletTests", {"target": ["HomeKitClient", None]}, kind="test"),
        )
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_homekitclient_depends_on_no_module(self) -> None:
        library = {"product": ["Dependencies", "swift-dependencies", None, None]}
        self.package(target("HomeKitClient", library), target("Platform"))
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.package(target("HomeKitClient", library, {"byName": ["Platform", None]}), target("Platform"))
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("HomeKitClient depends on no other module, not on Platform", result.stdout)


def target(name: str, *dependencies: dict[str, object], kind: str = "regular") -> dict[str, object]:
    return {"name": name, "type": kind, "dependencies": list(dependencies)}


class CheckFixtures(Tree):
    """The script looks at its own checkout, so each test has a copy in a new repository."""

    MERGED = "OrchardKit/Tests/CounterAppletTests/ShippedSchemas/CounterV1.swift"

    def setUp(self) -> None:
        super().setUp()
        self.write("Scripts/check-fixtures.sh")
        shutil.copy(CHECK_FIXTURES, self.root / "Scripts" / "check-fixtures.sh")
        self.write(self.MERGED, "version one\nwith more\nthan one line\n")
        self.write("OrchardKit/Tests/CounterAppletTests/CounterSchemaTests.swift", "tests\n")
        self.git("init", "-q")
        self.commit()
        self.git("branch", "base")

    def git(self, *arguments: str) -> None:
        user = ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", *user, *arguments], cwd=self.root, check=True, capture_output=True)

    def commit(self) -> None:
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "Change")

    def check(self) -> subprocess.CompletedProcess[str]:
        self.commit()
        return self.run_script(self.root / "Scripts" / "check-fixtures.sh", "base")

    def assert_refused(self) -> None:
        result = self.check()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(self.MERGED, result.stdout)

    def test_a_new_version_and_a_changed_test_pass(self) -> None:
        self.write(self.MERGED.replace("V1", "V2"), "version two\n")
        self.write("OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/QuotesV1.swift", "version one\n")
        self.write("OrchardKit/Tests/CounterAppletTests/CounterSchemaTests.swift", "more tests\n")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_changed_shipped_schema_fails(self) -> None:
        self.write(self.MERGED, "another version one\n")
        self.assert_refused()

    def test_a_renamed_shipped_schema_fails(self) -> None:
        (self.root / self.MERGED).rename(self.root / self.MERGED.replace("V1", "V3"))
        self.assert_refused()

    def test_a_deleted_shipped_schema_fails(self) -> None:
        (self.root / self.MERGED).unlink()
        self.assert_refused()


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

    def check(self, *arguments: str, **variables: str) -> subprocess.CompletedProcess[str]:
        env = {"PATH": os.environ["PATH"], **variables}
        return subprocess.run(
            [sys.executable, str(CHECK_BUDGET), str(self.root / "results/host.xml"), *arguments],
            env=env, capture_output=True, text=True,
        )

    def age(self, file: str, seconds: int) -> None:
        """Sets the time of a file `seconds` back, with no wait."""
        path = self.root / file
        then = path.stat().st_mtime - seconds
        os.utime(path, (then, then))

    def test_results_from_an_earlier_run_are_skipped(self) -> None:
        self.results(61.0, file="host.xml")
        self.age("results/host.xml", 60)
        self.write("results/started")
        self.results(0.1)
        result = self.check("--since", str(self.root / "results/started"))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("written before this run", result.stdout)
        self.assertIn("1 tests", result.stdout)

    def test_results_of_this_run_count(self) -> None:
        self.write("results/started")
        self.age("results/started", 60)
        self.results(0.1)
        self.results(61.0, file="host.xml")
        result = self.check("--since", str(self.root / "results/started"))
        self.assertIn("2 tests in 61.1s", result.stdout)

    def test_only_stale_results_fail(self) -> None:
        self.results(0.1)
        self.age("results/host-swift-testing.xml", 60)
        self.write("results/started")
        result = self.check("--since", str(self.root / "results/started"))
        self.assertEqual(result.returncode, 1)
        self.assertIn("no test results", result.stdout)

    def test_a_fast_suite_passes(self) -> None:
        self.results(0.2, 0.9, 1.0)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("3 tests", result.stdout)

    def test_one_slow_test_is_named_and_does_not_fail(self) -> None:
        self.results(0.2, 5.25)
        result = self.check(GITHUB_ACTIONS="true")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("Slowest: PlatformTests.KeychainTests.test1() (5.25s)", result.stdout)
        self.assertNotIn("::error", result.stdout)

    def test_a_slow_suite_warns_and_names_the_slowest_tests(self) -> None:
        # Halves add up with no rounding error.
        self.results(*[0.5] * 120, 0.75)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("! the host suite took 60.8s; it has 60 seconds", result.stdout)
        self.assertIn("PlatformTests.KeychainTests.test120() (0.75s)", result.stdout)

    def test_xctest_results_count_too(self) -> None:
        self.results(0.1)
        self.results(61.0, file="host.xml")
        self.assertIn("! the host suite took 61.1s", self.check().stdout)

    def test_no_results_fail(self) -> None:
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("no test results", result.stdout)

    def test_ci_gets_a_warning_and_no_error(self) -> None:
        self.results(61.0)
        result = self.check(GITHUB_ACTIONS="true")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("::warning title=Test budget::the host suite took 61.0s", result.stdout)
        self.assertNotIn("::error", result.stdout)

    def test_ci_gets_the_slowest_tests_of_a_run_that_passes(self) -> None:
        self.results(0.25, 0.5)
        result = self.check(GITHUB_ACTIONS="true")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(
            "::notice title=Test times::2 tests in 0.8s. Slowest: "
            "PlatformTests.KeychainTests.test1() (0.50s), PlatformTests.KeychainTests.test0() (0.25s)",
            result.stdout,
        )

    def test_every_module_has_the_test_budget(self) -> None:
        self.results(61.0, suite="PearCoreTests.SupervisorTests")
        result = self.check()
        self.assertIn("! the host suite took 61.0s", result.stdout)


if __name__ == "__main__":
    unittest.main()
