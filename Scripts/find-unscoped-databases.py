#!/usr/bin/env python3
"""Prints file:line:text for each `defaultDatabase(` call with no `path:` argument.

Usage: find-unscoped-databases.py <folder>

lint-sandbox.sh runs it on the applets. A call can span lines, so grep cannot see
whether its arguments have a path. Only the call's own arguments count: a `path:`
inside a nested call does not.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

CALL = re.compile(r"\bdefaultDatabase\(")
PATH_ARGUMENT = re.compile(r"(^|[(,\s])path\s*:")


def own_arguments(text: str, start: int) -> str:
    """The text of the call's arguments from `start`, with every nested bracket left out."""
    depth = 1
    kept = []
    for character in text[start:]:
        if character in "([{":
            depth += 1
        elif character in ")]}":
            depth -= 1
            if depth == 0:
                break
        elif depth == 1:
            kept.append(character)
    return "".join(kept)


def main(folder: Path) -> None:
    for file in sorted(folder.rglob("*.swift")):
        text = file.read_text()
        lines = text.splitlines()
        for match in CALL.finditer(text):
            if PATH_ARGUMENT.search(own_arguments(text, match.end())):
                continue
            number = text.count("\n", 0, match.start()) + 1
            print(f"{file}:{number}:{lines[number - 1]}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
