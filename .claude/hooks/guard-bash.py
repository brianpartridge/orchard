#!/usr/bin/env python3
"""PreToolUse guard for Bash commands run by agents in the Orchard repo.

Orchard's rule is "move aside, never delete". This hook blocks shell commands
that delete, overwrite, reset, erase or force-push, whatever permission mode
the session runs in. It also keeps the gates that belong to Brian: approved:*
and testflight labels, PR approvals, Xcode Cloud builds and GitHub logins.

It is a seatbelt, not a sandbox. The real boundaries are Claude Code's sandbox
(turned on for workers in .claude/worker-settings.json) and the permission
allowlist. Agents run in Brian's own macOS account, so this hook also refuses
to read secrets from the keychain.

Protocol: Claude Code passes the tool call as JSON on stdin. Exit code 2
blocks the call and shows stderr to the agent. Exit code 0 lets it run.
Anything this guard cannot parse is blocked (fail closed).

Run the tests with: python3 Scripts/tests/test_guard.py
"""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
from dataclasses import dataclass, field

TRASH_HINT = "Use Scripts/pear-trash <path> to move it into ~/Development/pear/quarantine instead."

# Commit statuses the agents post; each belongs to one role.
STATUS_CONTEXTS = ("pear/self-review", "pear/pr-review")

# Labels only Brian applies. A prefix ending in ":" matches the whole family.
BRIAN_ONLY_LABELS = ("approved:", "testflight")

# Commands that only ever destroy data.
ALWAYS_BLOCKED = {
    "rm": TRASH_HINT,
    "rmdir": TRASH_HINT,
    "unlink": TRASH_HINT,
    "shred": TRASH_HINT,
    "srm": TRASH_HINT,
    "trash": TRASH_HINT,
    "dd": "dd can overwrite disks and files.",
    "truncate": "truncate destroys file contents.",
    "mkfs": "mkfs erases a volume.",
    "newfs_apfs": "newfs_apfs erases a volume.",
}

# Words that run the command that follows them.
WRAPPERS = {"sudo", "command", "builtin", "exec", "nohup", "time", "env", "xargs", "nice", "caffeinate", "stdbuf"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "fish"}
PUNCTUATION = set(";&|()<>")
KEYWORDS = {"{", "}", "!", "if", "then", "else", "elif", "do", "while", "until"}
SAFE_REDIRECT_TARGETS = {"/dev/null", "/dev/stdout", "/dev/stderr", "/dev/tty"}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")


class Blocked(Exception):
    pass


@dataclass
class Segment:
    words: list[str] = field(default_factory=list)
    overwrite_targets: list[str] = field(default_factory=list)


def block(reason: str) -> None:
    raise Blocked(reason)


# ---------------------------------------------------------------- parsing


def tokenize(command: str) -> list[str]:
    # Command substitutions and newlines start new commands.
    text = command.replace("$(", " ; ").replace("`", " ; ").replace("\n", " ; ")
    lexer = shlex.shlex(text, posix=True, punctuation_chars=";&|()<>")
    lexer.whitespace_split = True
    try:
        return list(lexer)
    except ValueError as error:
        block(f"could not parse the command ({error}). Simplify it or split it into steps.")
        return []


def segments(command: str) -> list[Segment]:
    result: list[Segment] = []
    current = Segment()
    tokens = tokenize(command)
    index = 0
    while index < len(tokens):
        token = tokens[index]
        if token and set(token) <= PUNCTUATION:
            if ">" in token or "<" in token:
                operand = tokens[index + 1] if index + 1 < len(tokens) else ""
                index += 1
                # A file-descriptor number written before the operator (as in 2>) was read as a word.
                if current.words and current.words[-1].isdigit():
                    current.words.pop()
                appends_or_reads = token.startswith("<") or token.endswith(">>")
                duplicates_descriptor = token.endswith(">&") and operand.isdigit()
                if not appends_or_reads and not duplicates_descriptor and operand:
                    current.overwrite_targets.append(operand)
            else:
                if current.words or current.overwrite_targets:
                    result.append(current)
                current = Segment()
        else:
            current.words.append(token)
        index += 1
    if current.words or current.overwrite_targets:
        result.append(current)
    return result


def strip_prefixes(words: list[str]) -> list[str]:
    words = list(words)
    while words:
        head = os.path.basename(words[0])
        if ASSIGNMENT.match(words[0]) or words[0] in KEYWORDS:
            words.pop(0)
        elif head in WRAPPERS:
            words.pop(0)
            while words and words[0].startswith("-"):
                flag = words.pop(0)
                # Options that take a value: sudo -u user, xargs -n 1, nice -n 10, env -u NAME.
                if flag in {"-u", "-g", "-n", "-I", "-L", "-P", "-s", "-C"} and words:
                    words.pop(0)
        else:
            break
    return words


def short_flags(args: list[str]) -> set[str]:
    letters: set[str] = set()
    for arg in args:
        if arg.startswith("-") and not arg.startswith("--") and len(arg) > 1:
            letters.update(arg[1:])
    return letters


def long_flags(args: list[str]) -> set[str]:
    return {arg.split("=", 1)[0] for arg in args if arg.startswith("--")}


# ---------------------------------------------------------------- rules


def check_git(args: list[str]) -> None:
    # Skip global options such as -C <path>, -c key=value, --no-pager.
    index = 0
    while index < len(args) and args[index].startswith("-"):
        if args[index] in {"-C", "-c"}:
            index += 1
        index += 1
    if index >= len(args):
        return
    sub, rest = args[index], args[index + 1 :]
    short, long = short_flags(rest), long_flags(rest)

    if sub == "reset" and ("--hard" in long or "--merge" in long or "--keep" in long):
        block("git reset --hard discards uncommitted work. Commit or stash it instead.")
    if sub == "clean":
        block("git clean deletes untracked files. " + TRASH_HINT)
    if sub == "checkout" and ("--" in rest or "." in rest or short & {"f", "B"} or "--force" in long):
        block("git checkout of paths discards uncommitted work. Commit it first, or check out a branch.")
    staged = "--staged" in long or "S" in short
    if sub == "restore" and not (staged and "--worktree" not in long and "W" not in short):
        block("git restore discards uncommitted work. Only `git restore --staged` (unstaging) is allowed.")
    if sub == "switch" and ("--discard-changes" in long or "f" in short or "--force" in long):
        block("git switch --discard-changes throws away uncommitted work.")
    if sub == "push":
        if long & {"--force", "--force-with-lease", "--force-if-includes", "--delete", "--mirror", "--prune"} or short & {"f", "d"}:
            block("Force pushes, mirror pushes and remote deletions are not allowed. Merge main into your branch instead of rebasing.")
        if any(arg.startswith("+") or arg.startswith(":") for arg in rest if not arg.startswith("-")):
            block("Refspecs starting with + (force) or : (delete) are not allowed.")
    if sub == "branch" and (short & {"d", "D", "f", "M", "C"} or long & {"--delete", "--force"}):
        block("Deleting or force-moving branches is not allowed.")
    if sub == "tag" and (short & {"d", "f"} or long & {"--delete", "--force"}):
        block("Deleting or moving tags is not allowed.")
    if sub == "stash" and rest and rest[0] in {"drop", "clear"}:
        block("Dropping stashes deletes work. Leave the stash in place.")
    if sub == "worktree" and rest and rest[0] == "remove" and ("f" in short or "--force" in long):
        block("Forced worktree removal discards work. pear moves stale worktrees to quarantine.")
    if sub == "mv" and ("f" in short or "--force" in long):
        block("git mv --force overwrites the destination.")
    if sub == "rm" and ("f" in short or "--force" in long):
        block("git rm --force discards uncommitted changes. Commit them first, then use `git rm`.")
    if sub in {"filter-branch", "filter-repo", "replace"}:
        block(f"git {sub} rewrites history.")
    if sub == "update-ref" and "d" in short:
        block("Deleting refs is not allowed.")
    if sub == "reflog" and rest and rest[0] in {"expire", "delete"}:
        block("Expiring the reflog removes the safety net.")
    if sub == "gc" and any(arg.startswith("--prune") for arg in rest):
        block("git gc --prune can drop unreachable commits.")


def check_overwriting_copy(name: str, args: list[str]) -> None:
    short, long = short_flags(args), long_flags(args)
    no_clobber = "n" in short or "--no-clobber" in long
    forced = "f" in short or "--force" in long
    if not no_clobber or forced:
        block(f"`{name}` without -n can overwrite an existing file. Use `{name} -n`, or move the old file aside with Scripts/pear-trash first.")


def check_sql(text: str) -> None:
    upper = text.upper()
    if re.search(r"\b(DROP|TRUNCATE)\b", upper) or re.search(r"\bDELETE\s+FROM\b", upper):
        block("Destructive SQL (DROP, TRUNCATE, DELETE FROM) is not allowed. Migrations only add.")


def is_brian_only_label(value: str) -> bool:
    labels = [label.strip() for label in value.split(",")]
    return any(
        label.startswith(prefix) if prefix.endswith(":") else label == prefix
        for label in labels
        for prefix in BRIAN_ONLY_LABELS
    )


def labels_added(args: list[str]) -> list[str]:
    """Label values a gh command would add: --add-label, --label and -l, in both spellings."""
    adding = {"--add-label", "--label", "-l"}
    values: list[str] = []
    for index, arg in enumerate(args):
        name, _, inline = arg.partition("=")
        if name in adding:
            if inline:
                values.append(inline)
            elif index + 1 < len(args):
                values.append(args[index + 1])
    return values


def check_gh(args: list[str]) -> None:
    joined = " ".join(args)
    if "approved:" in joined:
        block("Only Brian applies approved:* labels.")
    sub = args[:2]
    if sub in (["issue", "edit"], ["pr", "edit"], ["issue", "create"], ["pr", "create"]):
        if any(is_brian_only_label(value) for value in labels_added(args)):
            block("Only Brian adds the testflight label; it spends Xcode Cloud hours.")
    if args and args[0] == "api" and any("/labels" in arg for arg in args):
        if any("testflight" in arg for arg in args):
            block("Only Brian adds the testflight label; it spends Xcode Cloud hours.")
    if args[:1] == ["auth"] and args[1:2] != ["status"]:
        block("Agents use the GitHub login pear sets up. Only `gh auth status` is allowed.")
    if args[:2] == ["pr", "review"] and ("--approve" in args or "-a" in args):
        block("Agents never approve PRs.")
    if args[:2] == ["pr", "merge"] and "--admin" in args:
        block("Merging with --admin bypasses the gates.")
    if args[:2] in (["repo", "delete"], ["release", "delete"], ["run", "delete"], ["issue", "delete"], ["label", "delete"], ["project", "delete"], ["secret", "delete"], ["variable", "delete"], ["cache", "delete"]):
        block("Deleting GitHub resources is not allowed. Close issues instead of deleting them.")
    if args[:2] == ["variable", "set"]:
        block("Only Brian changes repo variables, such as PEAR_PR_REVIEWER.")
    if args and args[0] == "api":
        method_delete = any(arg.upper() in {"DELETE", "--METHOD=DELETE", "-XDELETE"} for arg in args)
        if method_delete:
            block("DELETE calls to the GitHub API are not allowed.")
        if any("/statuses/" in arg for arg in args):
            role = os.environ.get("PEAR_ROLE")
            own = {"reviewer": "pear/self-review", "critic": "pear/pr-review"}.get(role)
            if own is None:
                block("Only the reviewer and the critic post commit statuses.")
            other = [context for context in STATUS_CONTEXTS if context != own]
            if any(context in arg for arg in args for context in other):
                block(f"The {role} posts only {own}.")


def check_words(words: list[str]) -> None:
    words = strip_prefixes(words)
    if not words:
        return
    name, args = os.path.basename(words[0]), words[1:]

    if name in ALWAYS_BLOCKED:
        block(f"`{name}` is not allowed. {ALWAYS_BLOCKED[name]}")
    if any("PEAR_ROLE" in word for word in words):
        block("PEAR_ROLE is set by the dispatcher, not by agents.")

    if name in SHELLS:
        for index, arg in enumerate(args):
            if arg == "-c" and index + 1 < len(args):
                check_command(args[index + 1])
        return
    if name == "eval":
        check_command(" ".join(args))
        return

    if name == "find":
        if "-delete" in args:
            block("find -delete removes files. " + TRASH_HINT)
        for index, arg in enumerate(args):
            if arg in {"-exec", "-execdir", "-ok", "-okdir"} and index + 1 < len(args):
                check_words(args[index + 1 :])
    elif name == "git":
        check_git(args)
    elif name in {"mv", "cp"}:
        check_overwriting_copy(name, args)
    elif name == "ln" and ("f" in short_flags(args) or "--force" in long_flags(args)):
        block("ln -f replaces an existing file.")
    elif name == "rsync" and (any(arg.startswith("--delete") for arg in args) or "--remove-source-files" in args):
        block("rsync --delete removes files.")
    elif name == "xcrun" and args[:1] == ["simctl"] and len(args) > 1 and args[1] in {"erase", "delete", "unpair"}:
        block("Simulators are never erased or deleted. Create a new one named pear-<worker> instead.")
    elif name == "simctl" and args[:1] and args[0] in {"erase", "delete", "unpair"}:
        block("Simulators are never erased or deleted.")
    elif name == "defaults" and args[:1] == ["delete"]:
        block("defaults delete removes settings.")
    elif name == "security" and args and args[0].startswith("delete-"):
        block("Deleting keychain items is not allowed.")
    elif name == "security" and args and (args[0].startswith("find-") or args[0] in {"dump-keychain", "export", "export-identities"}):
        block("Agents run in Brian's account and never read the keychain. pear passes the credentials a worker needs.")
    elif name == "asc" and args[:2] == ["xcode-cloud", "run"]:
        block("Only pear starts Xcode Cloud builds, when Brian adds the testflight label.")
    elif name == "tmutil" and args and args[0].lower() in {"delete", "deletelocalsnapshots", "thinlocalsnapshots", "disable", "disablelocal", "removedestination", "removeexclusion"}:
        block("Time Machine is not to be touched.")
    elif name == "diskutil" and args and (args[0].lower().startswith("erase") or args[0].lower() in {"zerodisk", "randomdisk", "reformat", "partitiondisk", "secureerase"}):
        block("diskutil erase commands are not allowed.")
    elif name == "sqlite3":
        check_sql(" ".join(args))
    elif name == "gh":
        check_gh(args)
    elif name == "tee" and not ({"a"} & short_flags(args) or "--append" in long_flags(args)):
        for target in (arg for arg in args if not arg.startswith("-")):
            check_overwrite_target(target)


# ---------------------------------------------------------------- redirects


def is_temporary(path: str) -> bool:
    roots = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"]
    tmpdir = os.environ.get("TMPDIR")
    if tmpdir:
        roots.append(os.path.join(os.path.realpath(tmpdir), ""))
    real = os.path.realpath(path)
    return any(real.startswith(root) or path.startswith(root) for root in roots)


def is_tracked_and_clean(path: str) -> bool:
    directory = os.path.dirname(path) or "."
    def git(*arguments: str) -> int:
        return subprocess.run(["git", "-C", directory, *arguments], capture_output=True).returncode
    if git("ls-files", "--error-unmatch", "--", path) != 0:
        return False
    return git("diff", "--quiet", "HEAD", "--", path) == 0


def check_overwrite_target(target: str) -> None:
    if target in SAFE_REDIRECT_TARGETS or target.startswith("/dev/fd/"):
        return
    path = os.path.expanduser(os.path.expandvars(target))
    if not os.path.isabs(path):
        path = os.path.join(CWD, path)
    if not os.path.lexists(path) or is_temporary(path):
        return
    if is_tracked_and_clean(path):
        return  # git can bring it back
    block(f"`> {target}` would overwrite an existing file that git cannot restore. Write to a new file, or append with >>.")


# ---------------------------------------------------------------- entry


def check_command(command: str) -> None:
    for segment in segments(command):
        check_words(segment.words)
        for target in segment.overwrite_targets:
            check_overwrite_target(target)


CWD = os.getcwd()


def main() -> int:
    global CWD
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        print("Blocked by guard-bash: the hook input was not valid JSON.", file=sys.stderr)
        return 2
    if payload.get("tool_name") != "Bash":
        return 0
    CWD = payload.get("cwd") or os.getcwd()
    command = (payload.get("tool_input") or {}).get("command", "")
    try:
        check_command(command)
    except Blocked as reason:
        print(f"Blocked by .claude/hooks/guard-bash.py: {reason}", file=sys.stderr)
        print("If this step is truly needed, stop, comment on the issue, and add the needs:brian label.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
