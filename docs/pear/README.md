# Pear Programming files

This folder explains the factory files in this repo. The founding spec is `docs/specs/0000-orchard-and-pear-programming.md` (exported from the "Software Factory and Everything App" doc).

## Before the first merge

Create the lockfile on the Mac mini and commit it with the scaffold: `cd ~/Development/orchard && mise install && mise lock`. CI installs exactly what `mise.lock` records.

The bundle ID is `net.brianpartridge.orchard`. PR builds are the same app.

Copy `inbox-repo/.github/` into the private `orchard-inbox` repo. Leave `inbox-repo/` out of the `orchard` commit; it only travels in the zip.

## What runs where

| File | Used by |
| --- | --- |
| `AGENTS.md` | Every Claude Code session in the repo (read automatically; there is no `CLAUDE.md`) |
| `.claude/settings.json` | Every session: allowlist, denylist, guard hook |
| `.claude/worker-settings.json` | Headless workers and question sessions, passed by `pear` with `--settings`: the sandbox, its path and network limits, and rules agents cannot edit |
| `.claude/hooks/guard-bash.py` | Every Bash call; tests in `Scripts/tests/test_guard.py` |
| `.claude/agents/*.md` | Worker roles, started by `pear` as `claude -p --agent <role>` |
| `.claude/skills/*/SKILL.md` | Loaded on demand by any session |
| `.claude/scheduled/*.md` | Prompts for the two Claude Desktop scheduled tasks |
| `mise.toml`, `mise.lock`, `.xcode-version` | Tool and Xcode versions for the Mac mini and CI |
| `Tools/pear/launchd/*.plist` | launchd agents: the Pear Remote Control server, the status page, and `pear tick` |
| `.github/workflows/ci.yml` | `lint` and `test` checks on the `xcode-27` runner, including the Mac Catalyst build |
| `ci_scripts/ci_post_xcodebuild.sh` | Xcode Cloud: tester notes for Release, Release Mac and PR Build |

## Folders on the Mac mini

Everything lives under `~/Development`, in Brian's own macOS account:

| Path | Holds |
| --- | --- |
| `~/Development/orchard` | The main clone; `pear` and Claude Desktop run here |
| `~/Development/orchard-inbox` | The private idea inbox |
| `~/Development/pear/worktrees/<issue>` | One git worktree per running ticket. `pear` runs `tmutil addexclusion` on each worktree's `.build` folder so Time Machine skips build products. |
| `~/Development/pear/logs/<issue>/` | Run logs |
| `~/Development/pear/quarantine/` | Everything `Scripts/pear-trash` and salvage moved aside |
| `~/Development/pear/www/` | `status.json` and run log tails for the status page |
| `~/Development/pear/state/` | Run history, and pear-robot's `gh` and git config |

## Commands

`pear` is an executable in `OrchardKit`. Its code is in `PearCore`, which the app never imports. `pear` finds `gh` in `PATH`, and uses the account that `gh` is signed in with, or the one in `GH_TOKEN`. That account needs the `read:project` scope.

| Command | Use |
| --- | --- |
| `pear status` | Shows the number of ready tickets, running tickets and open PRs. It also names each ticket that has a part missing. It changes nothing. |

To run it from the repo, without an install: `swift run --package-path OrchardKit pear status`.

## How pear decides what runs next

`Dispatcher.plan` in `PearCore` has the rules. It gets the GitHub state and the runs on this Mac, and returns a list of actions. `pear` does not call it yet. `pear tick` will.

- **A ticket with an assignee** belongs to that person. `pear` starts nothing for it, also when it has `pear:claimed`. With that label, its modules stay in use until its PR merges. Without it, `pear` can start another ticket with the same modules.
- **A PR** counts only when `pear-robot` opened it in this repo and it closes the ticket.
- **A worker that ends before it did its job** starts again once. After two such runs for the same commit, the ticket gets `pear:stuck` and a comment with the end of the log.
- **To free a stuck ticket,** write a comment on it, then remove `pear:stuck`. The comment starts the count again.
- **To answer a question,** comment on the ticket, not on the PR, also when the question is on the PR. `pear` then removes `needs:brian`, and the work goes on in the next tick.
- **When GitHub cuts off a list,** `pear` leaves that ticket or PR alone. When a whole ticket or PR can be hidden, `pear` starts no new ticket.

## How pear starts a worker

Workers act on GitHub as `pear-robot`, never as Brian. `pear` reads pear-robot's token from Brian's login keychain (saved in setup phase 2 with `security add-generic-password -a pear-robot -s pear-robot-github -w`) and hands it to the worker in the environment:

```
cd ~/Development/pear/worktrees/<issue>
GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)" \
GH_CONFIG_DIR=~/Development/pear/state/gh \
GIT_CONFIG_GLOBAL=~/Development/pear/state/gitconfig \
GIT_CONFIG_NOSYSTEM=1 \
PEAR_ROLE=<role> PEAR_WORKER=<worker> \
claude -p \
  --agent <role> \
  --settings .claude/worker-settings.json \
  --permission-mode dontAsk \
  "Work on issue #<issue>. Follow AGENTS.md." \
  >> ~/Development/pear/logs/<issue>/<timestamp>-<role>.log 2>&1
```

`pear` writes `~/Development/pear/state/gitconfig` once:

```
[user]
  name = pear-robot
  email = 368086097+pear-robot@users.noreply.github.com
[credential "https://github.com"]
  helper = !gh auth git-credential
```

`GIT_CONFIG_NOSYSTEM=1` skips the system git config, so the macOS keychain credential helper (and Brian's GitHub login stored there) is never consulted. `GH_CONFIG_DIR` keeps `gh` away from Brian's own `~/.config/gh`, which the sandbox also hides.

### Models and effort

| Role | Normal run | When Claude Code refuses a Fable run |
| --- | --- | --- |
| shaper, planner | Fable at default effort (the agent file) | `--model opus --effort xhigh`, and the PR gets `model:fallback` |
| reviewer, critic | the agent file: Opus, high effort | none needed |
| reviewer, critic on `risk:high` | `--model fable`, with the agent file's high effort | the agent file, and the PR gets `model:fallback` |
| designer, implementer, shepherd | the agent file | none needed |

Command-line flags override an agent file's `model` and `effort`. The next run tries Fable first again. Check the flags against `claude --help` for the installed version when building `pear`.

### Reviews

`pear` starts the reviewer when a PR has `pear:needs-self-review`, and the PR reviewer when `pear/self-review` turns success on the PR's head commit. The repo variable `PEAR_PR_REVIEWER` picks the PR reviewer: `claude`, which is also the default, or `copilot`. Until ticket 49 of plan 0000 merges, `pear` knows only the critic. The reviewer and the critic run with `PEAR_ROLE` set to their role, which is what lets the guard hook accept `pear/self-review` from the reviewer and `pear/pr-review` from the critic, and nothing else. To run the critic by hand, for example on the phase 3 gate test PR:

```
cd ~/Development/orchard
GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)" \
PEAR_ROLE=critic \
claude -p --agent critic --settings .claude/worker-settings.json --permission-mode dontAsk \
  "Review PR #<number>."
```

#### Copilot by hand

GitHub bills the account that requests the review, so `pear-robot` needs the Copilot plan. Its own Copilot settings decide the review effort. Keep its budget for additional usage at $0, so that the critic takes over when the credits run out. Brian runs these commands in his own terminal. Request the review:

```
GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)" \
gh api -X POST repos/brianpartridge/orchard/pulls/<number>/copilot-code-review
```

When Copilot has reviewed the head commit and every one of its threads is resolved, set the gate:

```
gh api repos/brianpartridge/orchard/statuses/<head sha> \
  -f state=success -f context=pear/pr-review -f description="Copilot: no open threads"
```

A push needs both steps again. Keep automatic Copilot reviews off, in the ruleset and in the settings of `pear-robot`, so that Copilot runs only after self-review. In the repo's Copilot settings, keep "Block reviews requested with an external Copilot license" off, because `pear-robot` has its own plan. Keep Copilot approvals off.

### Questions in the Claude app

When a worker posts a question with `needs:brian`, `pear` opens a Remote Control session named for the issue (for example "Question: #42 Counter totals") with the same role, `PEAR_SESSION=question` and the same settings. The agent asks with `AskUserQuestion`; Brian gets a push and answers with a tap. The agent copies the answer onto the issue, removes `needs:brian`, and carries on. An answer on GitHub closes the open session.

If the session cannot open, `pear` @-mentions Brian on the GitHub comment instead, so each question reaches him once. Milestone 0 confirms that `pear` can open a session without a terminal attached; if it cannot, the standing "Pear" server (`Tools/pear/launchd/net.brianpartridge.pear.remote-control.plist`) is the Claude-app path and the digest lists what is waiting.

### TestFlight builds from a PR

When Brian adds the `testflight` label to an open PR, `pear` checks the label event's actor is Brian (agents cannot add it: the guard hook blocks it), then starts the Xcode Cloud workflow PR Build with the App Store Connect key in the keychain:

```
asc xcode-cloud run --workflow-id "<PR Build workflow id>" --pull-request-id "<Xcode Cloud pull request id>"
```

PR Build archives the normal Orchard scheme, so the build is the same app and goes to "Orchard Internal" like any other. Each new push to a labelled PR starts one more build; removing the label stops them. When TestFlight has processed the build, `pear` comments its number on the PR. Check the exact flags with `asc xcode-cloud run --help`.

## The sandbox

`.claude/worker-settings.json` turns on Claude Code's sandbox with `failIfUnavailable`, so a worker never runs unsandboxed. On macOS it uses Seatbelt, and it covers every command a worker runs and their child processes.

- **Writes:** the worktree, `~/Development/pear`, `~/Development/orchard/.git` (worktree commits live there), and Xcode's and SwiftPM's folders in `~/Library`. Nothing else in Brian's home folder, including his other projects in `~/Development`.
- **Reads:** blocked for personal folders (Documents, Desktop, Downloads, Pictures, Mail, Messages, iCloud Drive), the keychains, `~/.ssh`, `~/.config/gh` and other credential files. Deny rules give the Read and Edit tools the same limits, since the sandbox covers only commands.
- **Network:** GitHub only, for `gh`, `git` and Swift packages. Anything else is refused without a prompt.

Milestone 0 checks three things in a sandboxed worker: `make verify`, `gh pr list`, and `git push`. Go programs such as `gh` can fail TLS verification under Seatbelt on macOS; if that happens, exclude `gh` too. The guard hook still checks excluded commands. Exempt only what fails, and update the founding spec when you do.
