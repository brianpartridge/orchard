#!/usr/bin/env python3
"""Tests for .claude/hooks/guard-bash.py. Run: python3 Scripts/tests/test_guard.py"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

GUARD = Path(__file__).resolve().parents[2] / ".claude" / "hooks" / "guard-bash.py"


def run_guard(command: str, cwd: str | None = None, env: dict[str, str] | None = None) -> int:
    payload = {"tool_name": "Bash", "tool_input": {"command": command}, "cwd": cwd or os.getcwd()}
    merged = {key: value for key, value in os.environ.items() if key != "PEAR_ROLE"}
    merged.update(env or {})
    result = subprocess.run(
        [sys.executable, str(GUARD)], input=json.dumps(payload), capture_output=True, text=True, env=merged
    )
    return result.returncode


class BlocksDestructiveCommands(unittest.TestCase):
    BLOCKED = [
        "rm file.txt",
        "rm -rf build",
        "/bin/rm -f x",
        "\\rm x",
        "cd OrchardKit && rm -rf .build",
        "ls; rm x",
        "ls\nrm x",
        "echo $(rm x)",
        "echo `rm x`",
        "find . -name '*.orig' -delete",
        "find . -name '*.orig' -exec rm {} \\;",
        "ls | xargs rm",
        "ls | xargs -n 1 rm",
        "env FOO=1 rm x",
        "FOO=1 rm x",
        "bash -c 'rm -rf x'",
        "zsh -c \"git reset --hard\"",
        "eval rm x",
        "for f in *.tmp; do rm $f; done",
        "{ rm x; }",
        "unlink x",
        "rmdir empty",
        "trash old.txt",
        "dd if=/dev/zero of=disk.img",
        "truncate -s 0 log.txt",
        "git reset --hard",
        "git reset --hard origin/main",
        "git -C ../other reset --hard",
        "git clean -fdx",
        "git checkout -- .",
        "git checkout .",
        "git checkout -f main",
        "git checkout -B main origin/main",
        "git restore App/File.swift",
        "git restore --worktree --staged x",
        "git switch --discard-changes main",
        "git push --force",
        "git push -f origin pear/12-x",
        "git push --force-with-lease",
        "git push origin +pear/12-x",
        "git push origin :pear/12-x",
        "git push --delete origin pear/12-x",
        "git branch -D old",
        "git branch -d merged",
        "git branch -f main HEAD~1",
        "git tag -d v1",
        "git stash drop",
        "git stash clear",
        "git worktree remove --force ../wt",
        "git rm -f File.swift",
        "git rm -rf Sources",
        "git mv -f a b",
        "git filter-branch --tree-filter x",
        "git reflog expire --expire=now --all",
        "git gc --prune=now",
        "mv a b",
        "mv -f a b",
        "mv -nf a b",
        "cp a b",
        "cp -R src dst",
        "ln -sf a b",
        "rsync -a --delete src/ dst/",
        "xcrun simctl erase all",
        "xcrun simctl delete unavailable",
        "defaults delete net.brianpartridge.orchard",
        "security delete-generic-password -s x",
        "tmutil deletelocalsnapshots /",
        "diskutil eraseDisk APFS X disk4",
        "sqlite3 db.sqlite 'DROP TABLE counters'",
        "sqlite3 db.sqlite \"delete from counters\"",
        "gh issue edit 12 --add-label approved:design",
        "gh pr review 12 --approve",
        "gh pr merge 12 --admin --squash",
        "gh repo delete pear-robot/orchard --yes",
        "gh api -X DELETE repos/o/r/git/refs/heads/x",
        "gh api repos/o/r/statuses/abc -f state=success -f context=pear/self-review",
        "PEAR_ROLE=critic gh api repos/o/r/statuses/abc -f state=success",
        "gh variable set PEAR_PR_REVIEWER --body claude",
        "gh pr edit 12 --add-label testflight",
        "gh pr edit 12 --add-label=ui:small,testflight",
        "gh issue edit 12 --add-label 'testflight'",
        "gh pr create --draft --fill --label testflight",
        "gh pr create --draft --fill -l testflight",
        "gh api repos/o/r/issues/12/labels -f 'labels[]=testflight'",
        "gh auth login --with-token",
        "gh auth switch --user someone",
        "gh auth token",
        "security find-generic-password -a pear-robot -s pear-robot-github -w",
        "security find-internet-password -s github.com",
        "security dump-keychain",
        "security export -k login.keychain",
        "asc xcode-cloud run --workflow-id W --pull-request-id P",
        "echo 'unbalanced",
    ]

    def test_blocked(self) -> None:
        for command in self.BLOCKED:
            with self.subTest(command=command):
                self.assertEqual(run_guard(command), 2, command)


class AllowsEverydayWork(unittest.TestCase):
    ALLOWED = [
        "make verify",
        "swift test --parallel",
        "xcodebuild test -scheme Orchard | xcbeautify",
        "git status",
        "git add -A && git commit -m 'Add counter rows (rm old placeholder)'",
        "git push -u origin pear/12-counter-rows",
        "git checkout -b pear/12-counter-rows origin/main",
        "git switch main",
        "git merge origin/main",
        "git restore --staged App/File.swift",
        "git restore -S App/File.swift",
        "git rm OrchardKit/Sources/Old.swift",
        "git stash push -m wip",
        "git branch --list",
        "git log --oneline -5 2>/dev/null",
        "gh pr create --draft --fill",
        "gh issue edit 12 --add-label needs:brian",
        "gh pr edit 12 --add-label ui:small --remove-label pear:stuck",
        "gh pr list --label testflight",
        "gh auth status",
        "gh api repos/o/r/pulls/3/comments",
        "asc builds list --app 123 --output table",
        "asc xcode-cloud build-runs get --id R",
        "mv -n a b",
        "cp -Rn src dst",
        "Scripts/pear-trash build/old.log",
        "xcrun simctl create pear-impl-1 'iPhone 17 Pro'",
        "xcrun simctl list devices",
        "sqlite3 db.sqlite 'SELECT count(*) FROM counters'",
        "echo hi > /dev/null",
        "make test 2>&1 | tee -a /tmp/pear-test.log",
        "ls -la >> notes.txt",
        "find . -name '*.swift' -newer Package.swift",
    ]

    def test_allowed(self) -> None:
        for command in self.ALLOWED:
            with self.subTest(command=command):
                self.assertEqual(run_guard(command), 0, command)

    def test_only_the_critic_posts_its_status(self) -> None:
        command = "gh api repos/o/r/statuses/abc -f state=success -f context=pear/pr-review"
        self.assertEqual(run_guard(command, env={"PEAR_ROLE": "critic"}), 0)
        for role in ("implementer", "reviewer", "shepherd"):
            with self.subTest(role=role):
                self.assertEqual(run_guard(command, env={"PEAR_ROLE": role}), 2)

    def test_the_critic_posts_no_other_status(self) -> None:
        for context in ("lint", "pear/self-review", "pear/pr-review-2"):
            with self.subTest(context=context):
                command = f"gh api repos/o/r/statuses/abc -f state=success -f context={context}"
                self.assertEqual(run_guard(command, env={"PEAR_ROLE": "critic"}), 2)
        for rest in ("", " -f context=", " -f context=pear/pr-review -f context=lint", " --input status.json"):
            with self.subTest(rest=rest):
                command = "gh api repos/o/r/statuses/abc -f state=success" + rest
                self.assertEqual(run_guard(command, env={"PEAR_ROLE": "critic"}), 2)


class RedirectsNeverClobberFiles(unittest.TestCase):
    def setUp(self) -> None:
        # Not a temporary folder, because the guard allows everything there. A worker's
        # sandbox blocks the home folder, so this uses the folder for build products.
        builds = GUARD.parents[2] / ".build"
        builds.mkdir(exist_ok=True)
        directory = tempfile.TemporaryDirectory(dir=builds)
        self.addCleanup(directory.cleanup)
        self.directory = directory.name
        Path(self.directory, "file.txt").write_text("precious\n")

    def test_new_file_is_fine(self) -> None:
        self.assertEqual(run_guard("echo hi > fresh.txt", cwd=self.directory), 0)

    def test_existing_file_is_blocked(self) -> None:
        self.assertEqual(run_guard("echo x > file.txt", cwd=self.directory), 2)
        self.assertEqual(run_guard("echo x 2>&1 > file.txt", cwd=self.directory), 2)
        self.assertEqual(run_guard("echo x | tee file.txt", cwd=self.directory), 2)

    def test_starts_no_git_in_a_folder_that_a_worker_controls(self) -> None:
        # git runs the program in `core.fsmonitor`, and the hook is outside the sandbox.
        programs = tempfile.TemporaryDirectory()
        self.addCleanup(programs.cleanup)
        started = Path(programs.name, "started")
        git = Path(programs.name, "git")
        git.write_text(f'#!/bin/bash\ntouch "{started}"\n')
        git.chmod(0o755)
        path = f"{programs.name}:{os.environ['PATH']}"
        self.assertEqual(run_guard("echo x > file.txt", cwd=self.directory, env={"PATH": path}), 2)
        self.assertFalse(started.exists())

    def test_appending_is_fine(self) -> None:
        self.assertEqual(run_guard("echo x >> file.txt", cwd=self.directory), 0)


class IgnoresOtherTools(unittest.TestCase):
    def test_non_bash_tool(self) -> None:
        payload = {"tool_name": "Read", "tool_input": {"file_path": "x"}}
        result = subprocess.run([sys.executable, str(GUARD)], input=json.dumps(payload), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0)

    def test_bad_input_fails_closed(self) -> None:
        result = subprocess.run([sys.executable, str(GUARD)], input="not json", capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main(verbosity=1)
