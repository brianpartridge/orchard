#!/usr/bin/env python3
"""Tests for Scripts/ci-scope.py, which lets CI skip its work for a change to Markdown only.

Run: python3 Scripts/tests/test_ci_scope.py
"""

from __future__ import annotations

import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "Scripts" / "ci-scope.py"

spec = importlib.util.spec_from_file_location("ci_scope", SCRIPT)
ci_scope = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ci_scope)


class NeedsCodeChecks(unittest.TestCase):
    def test_markdown_only_needs_nothing(self) -> None:
        paths = ["docs/specs/x.md", ".claude/skills/a/SKILL.md", "README.md"]
        self.assertFalse(ci_scope.needs_code_checks(paths))

    def test_any_other_file_needs_everything(self) -> None:
        for other in ("Makefile", ".github/workflows/ci.yml", "OrchardKit/Sources/A.swift", "docs/a.png", "x.md.swift"):
            with self.subTest(other=other):
                self.assertTrue(ci_scope.needs_code_checks(["README.md", other]))

    def test_no_files_needs_everything(self) -> None:
        self.assertTrue(ci_scope.needs_code_checks([]))


class Main(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        self.git("init", "-q", "-b", "main")
        self.commit("README.md", "a")
        self.base = self.git("rev-parse", "HEAD")

    def git(self, *arguments: str) -> str:
        return subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *arguments],
            cwd=self.repo, check=True, capture_output=True, text=True,
        ).stdout.strip()

    def commit(self, name: str, text: str) -> str:
        (self.repo / name).write_text(text)
        self.git("add", name)
        self.git("commit", "-q", "-m", name)
        return self.git("rev-parse", "HEAD")

    def run_scope(self, *arguments: str) -> str:
        return subprocess.run(
            [sys.executable, str(SCRIPT), *arguments],
            cwd=self.repo, check=True, capture_output=True, text=True,
        ).stdout

    def test_a_markdown_change_skips_the_work(self) -> None:
        head = self.commit("README.md", "b")
        self.assertEqual(self.run_scope(self.base, head), "code=false\n")

    def test_a_code_change_does_the_work(self) -> None:
        self.commit("README.md", "b")
        head = self.commit("Makefile", "all:")
        self.assertEqual(self.run_scope(self.base, head), "code=true\n")

    def test_an_unknown_commit_does_the_work(self) -> None:
        self.assertEqual(self.run_scope(self.base, "0" * 40), "code=true\n")

    def test_no_commits_does_the_work(self) -> None:
        self.assertEqual(self.run_scope(), "code=true\n")


if __name__ == "__main__":
    unittest.main()
