#!/usr/bin/env python3
"""Tests for check-privacy-manifest.py.

Run: python3 Scripts/tests/test_privacy_manifest.py

Each test makes a small checkout in a temporary folder, with a manifest and a few
Swift files, and runs the check on it.
"""

from __future__ import annotations

import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK = ROOT / "Scripts" / "check-privacy-manifest.py"

USER_DEFAULTS = "NSPrivacyAccessedAPICategoryUserDefaults"
FILE_TIMESTAMP = "NSPrivacyAccessedAPICategoryFileTimestamp"
DISK_SPACE = "NSPrivacyAccessedAPICategoryDiskSpace"
BOOT_TIME = "NSPrivacyAccessedAPICategorySystemBootTime"
KEYBOARDS = "NSPrivacyAccessedAPICategoryActiveKeyboards"


class PrivacyManifest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.declare({USER_DEFAULTS: ["CA92.1"]})
        self.write("OrchardKit/Sources/Platform/Defaults.swift", "let d = UserDefaults(suiteName: name)\n")

    def write(self, path: str, text: str) -> None:
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def declare(self, categories: dict[str, list[str]]) -> None:
        manifest = {
            "NSPrivacyTracking": False,
            "NSPrivacyTrackingDomains": [],
            "NSPrivacyCollectedDataTypes": [],
            "NSPrivacyAccessedAPITypes": [
                {"NSPrivacyAccessedAPIType": category, "NSPrivacyAccessedAPITypeReasons": reasons}
                for category, reasons in categories.items()
            ],
        }
        file = self.root / "App" / "PrivacyInfo.xcprivacy"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(plistlib.dumps(manifest))

    def check(self) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(CHECK), str(self.root)], capture_output=True, text=True
        )

    def assertFails(self, category: str, location: str) -> None:
        result = self.check()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(category, result.stdout)
        self.assertIn(location, result.stdout)

    def test_a_declared_use_passes(self) -> None:
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_new_use_with_no_entry_fails(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Notes/Item.swift",
            "let attributes = try FileManager.default.attributesOfItem(atPath: path)\n"
            "let date = attributes[.modificationDate] as? Date\n",
        )
        self.assertFails(FILE_TIMESTAMP, "OrchardKit/Sources/Applets/Notes/Item.swift:2")

    def test_the_same_use_passes_with_its_entry(self) -> None:
        self.write(
            "OrchardKit/Sources/Applets/Notes/Item.swift",
            "let date = attributes[.modificationDate] as? Date\n",
        )
        self.declare({USER_DEFAULTS: ["CA92.1"], FILE_TIMESTAMP: ["C617.1"]})
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_the_app_target_counts(self) -> None:
        self.write("App/OrchardApp.swift", "@AppStorage(\"x\") var x = 1\n")
        self.declare({})
        self.assertFails(USER_DEFAULTS, "App/OrchardApp.swift:1")

    def test_each_category_is_found(self) -> None:
        self.declare({USER_DEFAULTS: ["CA92.1"]})
        uses = {
            FILE_TIMESTAMP: [
                "values.contentModificationDate",
                "[.creationDateKey]",
                "NSFileModificationDate",
                "NSURLCreationDateKey",
                "NSURLContentModificationDateKey",
                "lstat(path, &info)",
                "fstat(descriptor, &info)",
            ],
            DISK_SPACE: [
                "[.volumeAvailableCapacityForImportantUsageKey]",
                "NSURLVolumeAvailableCapacityKey",
                "NSURLVolumeTotalCapacityKey",
                "attributes[.systemFreeSize]",
                "statfs(path, &info)",
                "statvfs(path, &info)",
            ],
            BOOT_TIME: ["ProcessInfo.processInfo.systemUptime", "mach_absolute_time()"],
            KEYBOARDS: ["UITextInputMode.activeInputModes"],
        }
        for category, lines in uses.items():
            for line in lines:
                with self.subTest(line=line):
                    self.write("OrchardKit/Sources/Shell/Use.swift", f"let x = {line}\n")
                    self.assertFails(category, "OrchardKit/Sources/Shell/Use.swift:1")

    def test_getattrlist_needs_one_of_its_two_categories(self) -> None:
        self.write("OrchardKit/Sources/Platform/Attributes.swift", "getattrlist(path, &list, &buffer, size, 0)\n")
        self.assertFails(FILE_TIMESTAMP, "OrchardKit/Sources/Platform/Attributes.swift:1")
        self.declare({USER_DEFAULTS: ["CA92.1"], DISK_SPACE: ["E174.1"]})
        self.assertEqual(self.check().returncode, 0)

    def test_reading_only_the_file_type_passes(self) -> None:
        self.write(
            "OrchardKit/Sources/Platform/Paths.swift",
            "let attributes = try? FileManager.default.attributesOfItem(atPath: path)\n"
            "return attributes?[.type] as? FileAttributeType == .typeSymbolicLink\n",
        )
        self.assertEqual(self.check().returncode, 0)

    def test_comments_do_not_count(self) -> None:
        self.write(
            "OrchardKit/Sources/Shell/Host.swift",
            "/// Platform keeps the file's `.modificationDate`.\n// mach_absolute_time()\n",
        )
        self.assertEqual(self.check().returncode, 0)

    def test_a_block_comment_does_not_count(self) -> None:
        self.write(
            "OrchardKit/Sources/Shell/Host.swift",
            "/*\n * mach_absolute_time()\n * .modificationDate\n */\n/* statfs(path, &info) */\n",
        )
        self.assertEqual(self.check().returncode, 0)

    def test_an_operator_continuation_line_counts(self) -> None:
        self.write(
            "OrchardKit/Sources/Shell/Uptime.swift",
            "let seconds = scale\n    * ProcessInfo.processInfo.systemUptime\n",
        )
        self.assertFails(BOOT_TIME, "OrchardKit/Sources/Shell/Uptime.swift:2")

    def test_code_after_a_block_comment_counts(self) -> None:
        self.write(
            "OrchardKit/Sources/Shell/Uptime.swift",
            "/* note\n */ let seconds = ProcessInfo.processInfo.systemUptime\n",
        )
        self.assertFails(BOOT_TIME, "OrchardKit/Sources/Shell/Uptime.swift:2")

    def test_the_mac_tool_is_left_out(self) -> None:
        self.write("OrchardKit/Sources/PearCore/Tick.swift", "let d = log?[.modificationDate] as? Date\n")
        self.write("OrchardKit/Sources/pear/Main.swift", "statfs(path, &info)\n")
        self.assertEqual(self.check().returncode, 0)

    def test_tests_are_left_out(self) -> None:
        self.write("OrchardKit/Tests/PlatformTests/ZipTests.swift", "let d = attributes[.modificationDate]\n")
        self.assertEqual(self.check().returncode, 0)

    def test_an_entry_with_no_reason_fails(self) -> None:
        self.declare({USER_DEFAULTS: []})
        self.assertFails(USER_DEFAULTS, "no reason")

    def test_a_missing_manifest_fails(self) -> None:
        (self.root / "App" / "PrivacyInfo.xcprivacy").unlink()
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("App/PrivacyInfo.xcprivacy", result.stdout)

    def test_the_repo_passes(self) -> None:
        result = subprocess.run([sys.executable, str(CHECK)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_lint_runs_the_check_and_its_tests(self) -> None:
        dry_run = subprocess.run(
            ["make", "--dry-run", "lint"], cwd=ROOT, capture_output=True, text=True
        ).stdout
        self.assertIn("python3 Scripts/check-privacy-manifest.py", dry_run)
        self.assertIn("python3 Scripts/tests/test_privacy_manifest.py", dry_run)


if __name__ == "__main__":
    unittest.main()
