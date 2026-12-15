#!/usr/bin/env python3
"""Says if a change needs the builds, the tests and the lints of CI.

Use: ci-scope.py <base sha> <head sha>
Prints `code=true` or `code=false`, for $GITHUB_OUTPUT.

A change that touches only Markdown needs none of them: no build, test or lint
reads a Markdown file. Anything else, also a deleted file, needs all of them.
When git cannot compare the two commits, the answer is `true`.
"""

from __future__ import annotations

import subprocess
import sys


def needs_code_checks(paths: list[str]) -> bool:
    return not paths or any(not path.endswith(".md") for path in paths)


def changed_paths(base: str, head: str) -> list[str] | None:
    result = subprocess.run(
        ["git", "diff", "--name-only", "--no-renames", f"{base}...{head}"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return None
    return [line for line in result.stdout.splitlines() if line]


def main(arguments: list[str]) -> int:
    paths = changed_paths(*arguments) if len(arguments) == 2 else None
    code = paths is None or needs_code_checks(paths)
    print(f"code={'true' if code else 'false'}")
    if paths is not None and not code:
        print(f"Only Markdown changed: {', '.join(paths)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
