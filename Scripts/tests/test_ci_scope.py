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


# GitHub counts a job that its `if` skipped as passed, also for a required check.
# So `lint` and `test` may skip only on the answer `code=false` of the scope job:
# when that job fails, or says nothing, they run.
SAFE_CONDITION = "${{ !cancelled() && needs.scope.outputs.code != 'false' }}"
REQUIRED_JOBS = ("lint", "test")


def workflow_jobs(text: str) -> dict[str, dict[str, str]]:
    """The keys of each job of a workflow, with their values on one line.

    Reads only what the check below needs: the lines indented by two spaces under
    `jobs:` start a job, and those indented by four are its keys. A key whose value
    is on the next lines, such as `steps:`, has an empty value.
    """
    jobs: dict[str, dict[str, str]] = {}
    in_jobs = False
    current: dict[str, str] | None = None
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip(" "))
        if indent == 0:
            in_jobs = line.rstrip() == "jobs:"
            current = None
        elif in_jobs and indent == 2:
            current = jobs.setdefault(line.strip().removesuffix(":"), {})
        elif in_jobs and indent == 4 and current is not None:
            key, _, value = line.strip().partition(":")
            current[key] = value.split(" #")[0].strip()
    return jobs


def skip_problems(text: str) -> list[str]:
    """Each way the workflow lets `lint` or `test` skip without `code=false`."""
    problems = []
    triggers = text.split("\njobs:", 1)[0]
    if "paths-ignore:" in triggers or "paths:" in triggers:
        problems.append("a path filter on the workflow: the required checks would never report")
    jobs = workflow_jobs(text)
    for name in REQUIRED_JOBS:
        job = jobs.get(name)
        if job is None:
            problems.append(f"no job {name}")
            continue
        condition = job.get("if")
        needs = job.get("needs")
        if needs is None and condition is None:
            continue
        if needs != "scope":
            problems.append(f"{name} needs {needs!r}, not only scope")
        if condition != SAFE_CONDITION:
            problems.append(f"{name} has the condition {condition!r}, not {SAFE_CONDITION}")
    scope = jobs.get("scope")
    if any(jobs[name].get("needs") for name in REQUIRED_JOBS if name in jobs):
        if scope is None:
            problems.append("no job scope")
        elif "if" in scope or "needs" in scope or "continue-on-error" in scope:
            problems.append("the scope job can skip, wait or pass when it fails")
    return problems


class Workflow(unittest.TestCase):
    def test_lint_and_test_skip_only_on_code_false(self) -> None:
        text = (ROOT / ".github" / "workflows" / "ci.yml").read_text()
        self.assertEqual(skip_problems(text), [])
        jobs = workflow_jobs(text)
        for name in REQUIRED_JOBS:
            with self.subTest(job=name):
                self.assertEqual(jobs[name].get("needs"), "scope")

    def test_a_plain_needs_is_refused(self) -> None:
        text = self.workflow(lint="    needs: scope\n")
        self.assertEqual(len(skip_problems(text)), 1)

    def test_a_condition_on_true_is_refused(self) -> None:
        text = self.workflow(lint="    needs: scope\n    if: needs.scope.outputs.code == 'true'\n")
        self.assertEqual(len(skip_problems(text)), 1)

    def test_a_condition_that_skips_after_a_failure_is_refused(self) -> None:
        text = self.workflow(test="    needs: scope\n    if: ${{ needs.scope.outputs.code != 'false' }}\n")
        self.assertEqual(len(skip_problems(text)), 1)

    def test_a_path_filter_is_refused(self) -> None:
        text = self.workflow().replace("  pull_request:\n", "  pull_request:\n    paths-ignore: ['**.md']\n")
        self.assertEqual(len(skip_problems(text)), 1)

    def test_a_scope_job_with_a_condition_is_refused(self) -> None:
        text = self.workflow(scope="    if: github.event_name == 'pull_request'\n")
        self.assertEqual(len(skip_problems(text)), 1)

    def test_the_safe_condition_is_accepted(self) -> None:
        self.assertEqual(skip_problems(self.workflow()), [])

    def workflow(self, scope: str = "", lint: str | None = None, test: str | None = None) -> str:
        safe = f"    needs: scope\n    if: {SAFE_CONDITION}\n"
        return (
            "on:\n  pull_request:\njobs:\n"
            f"  scope:\n    runs-on: ubuntu-latest\n{scope}    steps:\n      - run: true\n"
            f"  lint:\n    runs-on: ubuntu-latest\n{safe if lint is None else lint}    steps:\n      - run: true\n"
            f"  test:\n    runs-on: xcode-27\n{safe if test is None else test}    steps:\n      - run: true\n"
        )


if __name__ == "__main__":
    unittest.main()
