#!/usr/bin/env python3
"""Tests for the Makefile and check-package.sh. Run: python3 Scripts/tests/test_makefile.py

Stub programs stand in for Xcode, so no test builds anything.
"""

from __future__ import annotations

import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK_PACKAGE = ROOT / "Scripts" / "check-package.sh"
# The keys of HomeKit in App/Orchard.entitlements, which the local Mac build cannot have.
HOMEKIT_ENTITLEMENTS = {
    "com.apple.developer.homekit",
    "com.apple.security.personal-information.home",
}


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

    def test_failed_build_fails_make(self) -> None:
        self.assertNotEqual(self.make("build").returncode, 0)
        self.assertNotEqual(self.make("build-mac").returncode, 0)

    def test_failed_build_behind_xcbeautify_fails_make(self) -> None:
        self.stub("xcbeautify", "cat")
        self.assertNotEqual(self.make("build").returncode, 0)
        self.assertNotEqual(self.make("build-mac").returncode, 0)
        self.assertIn("xcbeautify", self.recorded())

    def test_good_build_passes(self) -> None:
        self.stub("xcodebuild")
        self.stub("xcbeautify", "cat")
        self.assertEqual(self.make("build").returncode, 0)


class Flags(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        (self.root / "Orchard.xcworkspace").mkdir()
        self.write("OrchardKit/Package.swift")
        self.stub("xcodebuild")
        self.stub("swift")

    def test_outer_sandbox_adds_the_flags(self) -> None:
        self.make("build", PEAR_OUTER_SANDBOX="1")
        self.make("test-host", PEAR_OUTER_SANDBOX="1")
        calls = self.recorded()
        self.assertIn("-IDEPackageSupportDisableManifestSandbox=1", calls)
        self.assertIn("-IDEPackageSupportDisablePluginExecutionSandbox=1", calls)
        self.assertIn("--disable-sandbox", calls)
        self.assertIn("OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox", calls)

    def test_a_worker_builds_outside_its_worktree(self) -> None:
        self.make("build", PEAR_OUTER_SANDBOX="1", HOME="/home")
        self.make("test-host", PEAR_OUTER_SANDBOX="1", HOME="/home")
        calls = self.recorded()
        self.assertIn("-derivedDataPath /home/Development/pear/builds/repo/xcode ", calls)
        self.assertIn("--scratch-path /home/Development/pear/builds/repo/swiftpm", calls)
        self.assertIn("-packageCachePath /home/Development/pear/builds/package-cache", calls)
        self.assertIn("--cache-path /home/Development/pear/builds/package-cache", calls)

    def test_the_sandbox_stays_on_by_default(self) -> None:
        self.make("build")
        self.make("test-host")
        calls = self.recorded()
        self.assertIn("xcodebuild", calls)
        self.assertIn("swift test", calls)
        self.assertNotIn("Sandbox=1", calls)
        self.assertNotIn("-disable-sandbox", calls)
        self.assertIn("-derivedDataPath .build/xcode ", calls)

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

    def test_install_pear_writes_down_its_commit(self) -> None:
        self.stub("swift", 'mkdir -p OrchardKit/.build/release')
        self.stub("git", "echo abc123")
        self.assertEqual(self.make("install-pear").returncode, 0)
        self.assertEqual((self.root / "OrchardKit/.build/release/pear.commit").read_text(), "abc123\n")
        self.assertIn("-- OrchardKit/Sources/PearCore OrchardKit/Sources/pear", self.recorded())

    def test_the_mac_build_stays_away_from_the_real_app(self) -> None:
        self.make("build-mac", PEAR_WORKER="w1")
        self.assertIn("ORCHARD_BUNDLE_ID=net.brianpartridge.orchard.smoke-w1", self.recorded())
        self.assertIn("ORCHARD_URL_SCHEME=orchard-smoke-w1", self.recorded())
        self.assertIn("CODE_SIGN_IDENTITY=-", self.recorded())

    def test_local_mac_build_has_no_icloud(self) -> None:
        # macOS refuses to start an ad hoc signed app with iCloud or push.
        self.make("build-mac")
        mac = self.recorded()
        self.assertIn("ORCHARD_CLOUDKIT=NO", mac)
        # On the command line it would apply to every package target too.
        self.assertNotIn("CODE_SIGN_ENTITLEMENTS", mac)
        self.make("build")
        ios = self.recorded().splitlines()[-1]
        self.assertNotIn("ORCHARD_CLOUDKIT", ios)

        settings = (ROOT / "App" / "Config" / "Shared.xcconfig").read_text().splitlines()
        self.assertIn("ORCHARD_CLOUDKIT = YES", settings)
        self.assertIn("ORCHARD_ENTITLEMENTS_YES = App/Orchard.entitlements", settings)
        self.assertIn("ORCHARD_ENTITLEMENTS_NO = App/OrchardLocal.entitlements", settings)
        self.assertIn("CODE_SIGN_ENTITLEMENTS = $(ORCHARD_ENTITLEMENTS_$(ORCHARD_CLOUDKIT))", settings)

        with open(ROOT / "App" / "Orchard.entitlements", "rb") as file:
            real = plistlib.load(file)
        with open(ROOT / "App" / "OrchardLocal.entitlements", "rb") as file:
            local = plistlib.load(file)
        cloud = {
            "com.apple.developer.icloud-services",
            "com.apple.developer.icloud-container-identifiers",
            "aps-environment",
        }
        self.assertTrue(cloud <= real.keys())
        # Every other entitlement stays the same, so the local build stays in a sandbox.
        # HomeKit's keys are left out too; see test_local_mac_build_has_no_homekit.
        kept = {key: value for key, value in real.items() if key not in cloud | HOMEKIT_ENTITLEMENTS}
        self.assertEqual(local, kept)
        self.assertTrue(local["com.apple.security.app-sandbox"])

    def test_local_mac_build_has_no_homekit(self) -> None:
        # macOS refuses to start an ad hoc signed app with HomeKit, a restricted
        # entitlement. The flag keeps HomeKitClient from making a home manager there.
        self.make("build-mac")
        mac = self.recorded()
        self.assertIn("ORCHARD_HOMEKIT=NO", mac)
        # ORCHARD_CLOUDKIT=NO picks App/OrchardLocal.entitlements (see the test above).
        self.assertIn("ORCHARD_CLOUDKIT=NO", mac)
        self.make("build")
        ios = self.recorded().splitlines()[-1]
        self.assertNotIn("ORCHARD_HOMEKIT", ios)

        with open(ROOT / "App" / "Orchard.entitlements", "rb") as file:
            real = plistlib.load(file)
        with open(ROOT / "App" / "OrchardLocal.entitlements", "rb") as file:
            local = plistlib.load(file)
        self.assertTrue(HOMEKIT_ENTITLEMENTS <= real.keys())
        self.assertFalse(HOMEKIT_ENTITLEMENTS & local.keys())
        self.assertFalse([key for key in local if "homekit" in key.lower()])

    def test_verify_never_starts_a_simulator(self) -> None:
        commands = self.make("--dry-run", "verify").stdout
        builds = [line for line in commands.splitlines() if "xcodebuild" in line]
        self.assertEqual(len(builds), 2)
        for line in builds:
            self.assertIn(" build -destination 'generic/", line)
        self.assertNotIn("simctl", commands)

    def test_archives_need_no_signing(self) -> None:
        self.assertEqual(self.make("archive").returncode, 0)
        self.assertEqual(self.make("archive-mac").returncode, 0)
        archives = [line for line in self.recorded().splitlines() if " archive " in line]
        self.assertEqual(len(archives), 2)
        self.assertIn("-destination generic/platform=iOS -archivePath .build/xcode/Archives/Orchard-iOS.xcarchive", archives[0])
        self.assertIn("-destination generic/platform=macOS,variant=Mac Catalyst -archivePath .build/xcode/Archives/Orchard-Mac.xcarchive", archives[1])
        for line in archives:
            self.assertIn("CODE_SIGNING_ALLOWED=NO", line)

    def test_a_failed_archive_fails_make(self) -> None:
        self.stub("xcodebuild", "exit 65")
        self.stub("xcbeautify", "cat")
        self.assertNotEqual(self.make("archive").returncode, 0)
        self.assertNotEqual(self.make("archive-mac").returncode, 0)

    def test_host_tests_run_one_at_a_time(self) -> None:
        self.make("test-host")
        self.assertIn("swift test --package-path OrchardKit --no-parallel", self.recorded())

    def test_host_tests_check_the_budget(self) -> None:
        self.stub("python3")
        self.assertEqual(self.make("test-host").returncode, 0)
        calls = self.recorded()
        self.assertIn("--xunit-output .build/test-results/host.xml", calls)
        self.assertIn(
            "python3 Scripts/check-test-budget.py .build/test-results/host.xml --since .build/test-results/started",
            calls,
        )
        self.assertTrue((self.root / ".build/test-results/started").is_file())

    def test_a_failed_test_skips_the_budget(self) -> None:
        self.stub("swift", "exit 1")
        self.stub("python3")
        self.assertNotEqual(self.make("test-host").returncode, 0)
        self.assertNotIn("check-test-budget", self.recorded())

    def test_a_slow_test_fails_make(self) -> None:
        self.stub("python3", "exit 1")
        self.assertNotEqual(self.make("test-host").returncode, 0)

    def test_check_deps_follows_the_outer_sandbox(self) -> None:
        self.stub("swift", """echo '{"targets": []}'""")
        self.stub("jq", "cat >/dev/null")
        script = self.root / "Scripts" / "check-deps.sh"
        script.parent.mkdir()
        shutil.copy(ROOT / "Scripts" / "check-deps.sh", script)
        path = {"PATH": f"{self.bin}:/usr/bin:/bin", "HOME": "/home"}
        subprocess.run([str(script)], env=path, check=True, capture_output=True)
        self.assertNotIn("--disable-sandbox", self.recorded())
        subprocess.run([str(script)], env={**path, "PEAR_OUTER_SANDBOX": "1"}, check=True, capture_output=True)
        self.assertIn("--disable-sandbox --cache-path /home/Development/pear/builds/package-cache dump-package", self.recorded())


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

    def test_lint_runs_the_lint_tests(self) -> None:
        self.assertIn("python3 Scripts/tests/test_lints.py", self.make("--dry-run", "lint").stdout)

    def link_from_workspace(self, destination: str) -> None:
        folder = self.root / "Orchard.xcworkspace/xcshareddata/swiftpm"
        folder.mkdir(parents=True)
        (folder / "Package.resolved").symlink_to(destination)


if __name__ == "__main__":
    unittest.main()
