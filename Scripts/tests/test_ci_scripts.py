#!/usr/bin/env python3
"""Tests for the Xcode Cloud scripts and the app's TestFlight settings.

Run: python3 Scripts/tests/test_ci_scripts.py

A stub `defaults` stands in for the real one, so no test changes Xcode's settings.
"""

from __future__ import annotations

import json
import plistlib
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POST_CLONE = ROOT / "ci_scripts" / "ci_post_clone.sh"
INFO_PLIST = ROOT / "App" / "Info.plist"
SHARED_XCCONFIG = ROOT / "App" / "Config" / "Shared.xcconfig"
ICON_SET = ROOT / "App" / "Assets.xcassets" / "AppIcon.appiconset"
SHA = "0123456789abcdef0123456789abcdef01234567"


class PostClone(unittest.TestCase):
    """Runs ci_post_clone.sh in a temporary checkout, as Xcode Cloud would."""

    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name) / "repo"
        self.bin = Path(temporary.name) / "bin"
        self.home = Path(temporary.name) / "home"
        self.calls = Path(temporary.name) / "calls"
        (self.repo / "App" / "Config").mkdir(parents=True)
        (self.repo / "ci_scripts").mkdir()
        self.bin.mkdir()
        self.home.mkdir()
        self.calls.touch()
        shutil.copy(POST_CLONE, self.repo / "ci_scripts")
        defaults = self.bin / "defaults"
        defaults.write_text(f'#!/bin/bash\necho "defaults $*" >>"{self.calls}"\n')
        defaults.chmod(0o755)

    def run_post_clone(self, **variables: str) -> subprocess.CompletedProcess[str]:
        # zsh reads .zshenv from ZDOTDIR, or else HOME, for every shell. An empty
        # home means no startup file can put the real `defaults` before the stub.
        env = {
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "HOME": str(self.home),
            "ZDOTDIR": str(self.home),
            "CI_PRIMARY_REPOSITORY_PATH": str(self.repo),
            **variables,
        }
        # Xcode Cloud starts the script from the ci_scripts folder.
        return subprocess.run(
            [str(self.repo / "ci_scripts" / "ci_post_clone.sh")],
            cwd=self.repo / "ci_scripts",
            env=env,
            capture_output=True,
            text=True,
        )

    def generated(self) -> str:
        return (self.repo / "App" / "Config" / "Generated.xcconfig").read_text()

    def test_post_clone_writes_the_sha(self) -> None:
        result = self.run_post_clone(CI_COMMIT=SHA, CI_BUILD_NUMBER="42")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"ORCHARD_GIT_SHA = {SHA}\n", self.generated())

    def test_post_clone_writes_the_build_number(self) -> None:
        result = self.run_post_clone(CI_COMMIT=SHA, CI_BUILD_NUMBER="42")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CURRENT_PROJECT_VERSION = 42\n", self.generated())

    def test_post_clone_replaces_an_earlier_file(self) -> None:
        (self.repo / "App" / "Config" / "Generated.xcconfig").write_text("ORCHARD_GIT_SHA = old\n")
        self.run_post_clone(CI_COMMIT=SHA, CI_BUILD_NUMBER="42")
        self.assertNotIn("old", self.generated())

    def test_post_clone_fails_without_a_commit(self) -> None:
        result = self.run_post_clone(CI_BUILD_NUMBER="42")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.repo / "App" / "Config" / "Generated.xcconfig").exists())

    def test_post_clone_fails_without_a_build_number(self) -> None:
        result = self.run_post_clone(CI_COMMIT=SHA)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.repo / "App" / "Config" / "Generated.xcconfig").exists())

    def test_post_clone_turns_off_macro_checks(self) -> None:
        result = self.run_post_clone(CI_COMMIT=SHA, CI_BUILD_NUMBER="42")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(
            "defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES",
            self.calls.read_text(),
        )


class AppSettings(unittest.TestCase):
    """What TestFlight and App Store Connect check, read from the files in the repo."""

    def test_info_plist_is_ready_for_testflight(self) -> None:
        with INFO_PLIST.open("rb") as file:
            info = plistlib.load(file)
        self.assertIs(info.get("ITSAppUsesNonExemptEncryption"), False)
        self.assertEqual(info.get("LSApplicationCategoryType"), "public.app-category.productivity")
        self.assertEqual(info.get("OrchardGitSHA"), "$(ORCHARD_GIT_SHA)")

    def test_info_plist_explains_home_data(self) -> None:
        # iOS ends an app that asks for Home data without it. The text is spec 0002's.
        with INFO_PLIST.open("rb") as file:
            info = plistlib.load(file)
        self.assertEqual(
            info.get("NSHomeKitUsageDescription"),
            "Orchard shows and controls the accessories in your home.",
        )

    def test_info_plist_turns_homekit_on(self) -> None:
        # HomeKitClient makes a home manager only when OrchardHomeKit is YES.
        with INFO_PLIST.open("rb") as file:
            info = plistlib.load(file)
        self.assertEqual(info.get("OrchardHomeKit"), "$(ORCHARD_HOMEKIT)")
        settings = SHARED_XCCONFIG.read_text().splitlines()
        self.assertIn("ORCHARD_HOMEKIT = YES", settings)

    def test_entitlements_allow_homekit(self) -> None:
        with (ROOT / "App" / "Orchard.entitlements").open("rb") as file:
            entitlements = plistlib.load(file)
        self.assertIs(entitlements.get("com.apple.developer.homekit"), True)
        # App Store Connect refuses the Mac app with this key (error 90285).
        self.assertNotIn("com.apple.security.personal-information.home", entitlements)

    def test_the_icon_is_one_opaque_1024_point_image(self) -> None:
        contents = json.loads((ICON_SET / "Contents.json").read_text())
        images = [image for image in contents["images"] if image.get("size") == "1024x1024"]
        self.assertTrue(images, "the icon set has no 1024x1024 image")
        for image in images:
            self.assertIn("filename", image, "an icon slot has no image")
            icon = ICON_SET / image["filename"]
            self.assertTrue(icon.is_file(), f"{icon.name} is missing")
            width, height, color_type = png_header(icon)
            self.assertEqual((width, height), (1024, 1024))
            # App Store Connect rejects an icon with an alpha channel. Type 2 is RGB.
            self.assertEqual(color_type, 2, "the icon must have no alpha channel")

    def test_a_local_build_shows_local(self) -> None:
        settings = SHARED_XCCONFIG.read_text().splitlines()
        self.assertIn("ORCHARD_GIT_SHA = local", settings)
        # The include comes after the default, so Xcode Cloud's value wins.
        self.assertGreater(settings.index('#include? "Generated.xcconfig"'), settings.index("ORCHARD_GIT_SHA = local"))

    def test_git_ignores_the_generated_settings(self) -> None:
        result = subprocess.run(
            ["git", "check-ignore", "--quiet", "--no-index", "App/Config/Generated.xcconfig"],
            cwd=ROOT,
        )
        self.assertEqual(result.returncode, 0)

    def test_lint_runs_these_tests(self) -> None:
        makefile = (ROOT / "Makefile").read_text()
        self.assertTrue("python3 Scripts/tests/test_ci_scripts.py" in makefile, "make lint does not run these tests")


def png_header(path: Path) -> tuple[int, int, int]:
    """Width, height and colour type from a PNG's IHDR chunk."""
    data = path.read_bytes()[:26]
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise AssertionError(f"{path.name} is not a PNG")
    width, height = struct.unpack(">II", data[16:24])
    return width, height, data[25]


if __name__ == "__main__":
    unittest.main()
