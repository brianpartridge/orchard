#!/usr/bin/env python3
"""Fails when the app's code uses a required reason API that its privacy manifest
does not declare.

Apple lists the APIs, and the reasons for each, in "Describing use of required
reason API". An app that uses one declares its category, with a reason, in
`App/PrivacyInfo.xcprivacy`. This check reads the Swift files of the app target
and of each module that the app links, and prints file:line for every use whose
category the manifest leaves out. It also fails for an entry with no reason.

The Mac tool (`PearCore`, `pear`) and the tests are not in the app, so it leaves
them out. Packages declare their own uses in their own manifests.

Usage: check-privacy-manifest.py [root]. The root is the repo by default; tests
pass a small tree of their own.
"""

from __future__ import annotations

import plistlib
import re
import sys
from pathlib import Path

MANIFEST = Path("App") / "PrivacyInfo.xcprivacy"
NOT_IN_THE_APP = {"PearCore", "pear"}

FILE_TIMESTAMP = "NSPrivacyAccessedAPICategoryFileTimestamp"
SYSTEM_BOOT_TIME = "NSPrivacyAccessedAPICategorySystemBootTime"
DISK_SPACE = "NSPrivacyAccessedAPICategoryDiskSpace"
ACTIVE_KEYBOARDS = "NSPrivacyAccessedAPICategoryActiveKeyboards"
USER_DEFAULTS = "NSPrivacyAccessedAPICategoryUserDefaults"

# Each pattern, and the categories that it needs. One of them is enough: Apple
# lists getattrlist in two categories, and the reason depends on what it reads.
RULES: list[tuple[re.Pattern[str], tuple[str, ...]]] = [
    (re.compile(r"\b(NS)?UserDefaults\b|@AppStorage\b"), (USER_DEFAULTS,)),
    (
        re.compile(
            r"\.(creationDate|modificationDate|contentModificationDate|fileModificationDate)\b"
            r"|\b(creationDateKey|contentModificationDateKey)\b"
            r"|\bNSFile(Creation|Modification)Date\b"
            r"|\bNSURL(CreationDate|ContentModificationDate)Key\b"
            r"|\b[fl]?stat(at)?\s*\("
        ),
        (FILE_TIMESTAMP,),
    ),
    (
        re.compile(
            r"\b(NSURLV|v)olume(Available|Total)Capacity\w*"
            r"|\.(systemFreeSize|systemSize)\b"
            r"|\bNSFileSystem(Free)?Size\b"
            r"|\bf?statv?fs\s*\("
        ),
        (DISK_SPACE,),
    ),
    (re.compile(r"\bf?getattrlist(at|bulk)?\s*\("), (FILE_TIMESTAMP, DISK_SPACE)),
    (re.compile(r"\bsystemUptime\b|\bmach_absolute_time\b"), (SYSTEM_BOOT_TIME,)),
    (re.compile(r"\bactiveInputModes\b"), (ACTIVE_KEYBOARDS,)),
]


def app_sources(root: Path) -> list[Path]:
    """The folders whose code ships in the app."""
    folders = [root / "App"]
    sources = root / "OrchardKit" / "Sources"
    if sources.is_dir():
        folders += [m for m in sorted(sources.iterdir()) if m.is_dir() and m.name not in NOT_IN_THE_APP]
    return [folder for folder in folders if folder.is_dir()]


def declared(manifest: dict) -> tuple[set[str], list[str]]:
    """The categories in the manifest, and a message for each entry with no reason."""
    categories: set[str] = set()
    problems: list[str] = []
    for entry in manifest.get("NSPrivacyAccessedAPITypes", []):
        category = entry.get("NSPrivacyAccessedAPIType", "")
        if entry.get("NSPrivacyAccessedAPITypeReasons"):
            categories.add(category)
        else:
            problems.append(f"x {MANIFEST} declares {category} with no reason")
    return categories, problems


def code(line: str) -> str:
    """The line without a comment that fills the whole line."""
    stripped = line.lstrip()
    return "" if stripped.startswith(("//", "/*", "*")) else line


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]).resolve()
    manifest_path = root / MANIFEST
    if not manifest_path.is_file():
        print(f"x {MANIFEST} is missing; the app declares its required reason APIs there")
        return 1
    with manifest_path.open("rb") as file:
        categories, problems = declared(plistlib.load(file))

    missing: dict[str, list[str]] = {}
    for folder in app_sources(root):
        for path in sorted(folder.rglob("*.swift")):
            for number, line in enumerate(path.read_text(errors="replace").splitlines(), start=1):
                text = code(line)
                for pattern, needs in RULES:
                    if pattern.search(text) and not categories.intersection(needs):
                        location = f"{path.relative_to(root)}:{number}: {line.strip()}"
                        missing.setdefault(" or ".join(needs), []).append(location)

    for needs, locations in missing.items():
        problems.append(f"x {MANIFEST} has no entry for {needs}, which this code uses:")
        problems += [f"    {location}" for location in locations]

    if problems:
        print("\n".join(problems))
        print(
            "check-privacy-manifest: declare each category with its reason in the same PR; "
            "Apple's reasons are in 'Describing use of required reason API'"
        )
        return 1
    print("check-privacy-manifest: clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
