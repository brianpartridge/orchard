#!/usr/bin/env python3
"""Tests for the Makefile and check-package.sh. Run: python3 Scripts/tests/test_makefile.py

Stub programs stand in for Xcode, so no test builds anything or touches a simulator.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK_PACKAGE = ROOT / "Scripts" / "check-package.sh"


class Sandbox(unittest.TestCase):
    """A temporary checkout, with stub programs that record how they were called."""

    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "repo"
        self.bin = Path(temporary.name) / "bin"
        self.calls = Path(temporary.name) / "calls"
        self.root.mkdir()
        self.bin.mkdir()
        self.calls.touch()
        shutil.copy(ROOT / "Makefile", self.root)

    def stub(self, name: str, body: str = "") -> None:
        program = self.bin / name
        program.write_text(f'#!/bin/bash\necho "{name} $*" >>"{self.calls}"\n{body}\n')
        program.chmod(0o755)

    def write(self, path: str, text: str = "") -> None:
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def make(self, *arguments: str, **variables: str) -> subprocess.CompletedProcess[str]:
        # A clean environment, so `make lint` can run these tests under any settings.
        env = {"PATH": f"{self.bin}:/usr/bin:/bin", "HOME": os.environ["HOME"], **variables}
        return subprocess.run(["make", *arguments], cwd=self.root, env=env, capture_output=True, text=True)

    def recorded(self) -> str:
        return self.calls.read_text()


class FailedBuilds(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        (self.root / "Orchard.xcworkspace").mkdir()
        self.stub("xcodebuild", "exit 65")
        self.stub("xcrun", 'echo "    pear-local (ID) (Shutdown)"')

    def test_failed_build_fails_make(self) -> None:
        self.assertNotEqual(self.make("build").returncode, 0)
        self.assertNotEqual(self.make("build-mac").returncode, 0)

    def test_failed_build_behind_xcbeautify_fails_make(self) -> None:
        self.stub("xcbeautify", "cat")
        self.assertNotEqual(self.make("build").returncode, 0)
        self.assertNotEqual(self.make("build-mac").returncode, 0)
        self.assertIn("xcbeautify", self.recorded())

    def test_failed_test_behind_xcbeautify_fails_make(self) -> None:
        self.stub("xcbeautify", "cat")
        self.assertNotEqual(self.make("test-ios").returncode, 0)
        self.assertNotEqual(self.make("test-mac").returncode, 0)
        self.assertIn("xcbeautify", self.recorded())

    def test_good_build_passes(self) -> None:
        self.stub("xcodebuild")
        self.stub("xcbeautify", "cat")
        self.assertEqual(self.make("build").returncode, 0)


class Simulator(Sandbox):
    def test_simulator_uses_the_pinned_runtime(self) -> None:
        self.stub("xcrun")
        self.assertEqual(self.make("simulator").returncode, 0)
        self.assertIn(
            "simctl create pear-local iPhone 17 Pro com.apple.CoreSimulator.SimRuntime.iOS-27-2", self.recorded()
        )

    def test_existing_simulator_is_kept(self) -> None:
        self.stub("xcrun", 'echo "    pear-local (ID) (Shutdown)"')
        self.assertEqual(self.make("simulator").returncode, 0)
        self.assertNotIn("create", self.recorded())
        self.assertIn("simctl list devices iOS 27.2", self.recorded())

    def test_a_longer_name_is_another_simulator(self) -> None:
        self.stub("xcrun", 'echo "    old pear-local (ID) (Shutdown)"')
        self.assertEqual(self.make("simulator").returncode, 0)
        self.assertIn("simctl create pear-local", self.recorded())

    def test_a_failed_create_fails_make(self) -> None:
        self.stub("xcrun", '[ "$2" = list ] || exit 1')
        self.assertNotEqual(self.make("simulator").returncode, 0)


class Flags(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        (self.root / "Orchard.xcworkspace").mkdir()
        self.write("OrchardKit/Package.swift")
        self.stub("xcodebuild")
        self.stub("swift")
        self.stub("xcrun", 'echo "    pear-local (ID) (Shutdown)"')

    def test_outer_sandbox_adds_the_flags(self) -> None:
        self.make("build", PEAR_OUTER_SANDBOX="1")
        self.make("test-host", PEAR_OUTER_SANDBOX="1")
        calls = self.recorded()
        self.assertIn("-IDEPackageSupportDisableManifestSandbox=1", calls)
        self.assertIn("-IDEPackageSupportDisablePluginExecutionSandbox=1", calls)
        self.assertIn("--disable-sandbox", calls)

    def test_the_sandbox_stays_on_by_default(self) -> None:
        self.make("build")
        self.make("test-host")
        calls = self.recorded()
        self.assertIn("xcodebuild", calls)
        self.assertIn("swift test", calls)
        self.assertNotIn("Sandbox=1", calls)
        self.assertNotIn("--disable-sandbox", calls)

    def test_the_lockfile_decides_the_versions(self) -> None:
        self.make("build")
        self.make("test-host")
        self.assertNotIn("esolved", self.recorded())
        self.write("OrchardKit/Package.resolved")
        self.make("build", XCODE_FLAGS="-skipMacroValidation")
        self.make("test-host")
        calls = self.recorded()
        self.assertIn("-skipMacroValidation -onlyUsePackageVersionsFromResolvedFile", calls)
        self.assertIn("--only-use-versions-from-resolved-file", calls)


    def test_flags_on_the_command_line_keep_ours(self) -> None:
        self.write("OrchardKit/Package.resolved")
        self.make("build", "XCODE_FLAGS=-skipMacroValidation", PEAR_OUTER_SANDBOX="1")
        calls = self.recorded()
        self.assertIn("-skipMacroValidation", calls)
        self.assertIn("-onlyUsePackageVersionsFromResolvedFile", calls)
        self.assertIn("-IDEPackageSupportDisableManifestSandbox=1", calls)

    def test_mac_tests_stay_away_from_the_real_app(self) -> None:
        self.make("build-mac", PEAR_WORKER="w1")
        self.make("test-mac", PEAR_WORKER="w1")
        calls = self.recorded().splitlines()
        self.assertEqual(len(calls), 2)
        for call in calls:
            self.assertIn("ORCHARD_BUNDLE_ID=net.brianpartridge.orchard.smoke-w1", call)
            self.assertIn("CODE_SIGN_IDENTITY=-", call)

    def test_ios_tests_run_on_the_pinned_simulator(self) -> None:
        self.make("test-ios")
        self.assertIn("name=pear-local,OS=27.2", self.recorded())

    def test_host_tests_run_one_at_a_time(self) -> None:
        self.make("test-host")
        self.assertIn("swift test --package-path OrchardKit --no-parallel", self.recorded())

    def test_check_deps_follows_the_outer_sandbox(self) -> None:
        self.stub("swift", """echo '{"targets": []}'""")
        self.stub("jq", "cat >/dev/null")
        script = self.root / "Scripts" / "check-deps.sh"
        script.parent.mkdir()
        shutil.copy(ROOT / "Scripts" / "check-deps.sh", script)
        path = {"PATH": f"{self.bin}:/usr/bin:/bin"}
        subprocess.run([str(script)], env=path, check=True, capture_output=True)
        self.assertNotIn("--disable-sandbox", self.recorded())
        subprocess.run([str(script)], env={**path, "PEAR_OUTER_SANDBOX": "1"}, check=True, capture_output=True)
        self.assertIn("--disable-sandbox dump-package", self.recorded())


class OnePackage(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        self.write("OrchardKit/Package.swift")
        self.write("OrchardKit/Package.resolved", "{}")

    def check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(CHECK_PACKAGE), str(self.root)], capture_output=True, text=True)

    def test_a_second_manifest_fails(self) -> None:
        self.write("Tools/pear/Package.swift")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("Tools/pear/Package.swift", result.stdout)

    def test_a_second_lockfile_fails(self) -> None:
        self.write("Orchard.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{}")
        self.assertEqual(self.check().returncode, 1)

    def test_a_link_to_the_lockfile_passes(self) -> None:
        self.link_from_workspace("../../../OrchardKit/Package.resolved")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_link_to_another_file_fails(self) -> None:
        self.link_from_workspace("../../../OrchardKit/Package.swift")
        self.assertEqual(self.check().returncode, 1)

    def test_an_absolute_link_fails(self) -> None:
        self.link_from_workspace(str(self.root.resolve() / "OrchardKit/Package.resolved"))
        self.assertEqual(self.check().returncode, 1)

    def test_a_git_failure_fails(self) -> None:
        folder = self.root.parent / "not-a-repo"
        folder.mkdir()
        result = subprocess.run([str(CHECK_PACKAGE), str(folder)], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)

    def test_lint_runs_this_check(self) -> None:
        self.assertIn("Scripts/check-package.sh", self.make("--dry-run", "lint").stdout)

    def link_from_workspace(self, destination: str) -> None:
        folder = self.root / "Orchard.xcworkspace/xcshareddata/swiftpm"
        folder.mkdir(parents=True)
        (folder / "Package.resolved").symlink_to(destination)


if __name__ == "__main__":
    unittest.main()
