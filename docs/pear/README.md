# Pear Programming files

This folder explains the factory files in this repo. The founding spec is `docs/specs/0000-orchard-and-pear-programming.md` (exported from the "Software Factory and Everything App" doc).

## Before the first merge

Create the lockfile on the Mac mini and commit it with the scaffold: `cd ~/Development/orchard && mise install && mise lock`. CI installs exactly what `mise.lock` records.

The bundle ID is `net.brianpartridge.orchard`. PR builds are the same app.

Copy `inbox-repo/.github/` into the private `orchard-inbox` repo. Leave `inbox-repo/` out of the `orchard` commit; it only travels in the zip.

## What runs where

| File | Used by |
| --- | --- |
| `AGENTS.md` | Every Claude Code session in the repo (read automatically; there is no `CLAUDE.md`). A worker gets the copy from `main` and reads none in its worktree; see *Where a worker's rules come from*. |
| `.claude/settings.json` | Every session: allowlist, denylist, guard hook |
| `.claude/worker-settings.json` | Headless workers and question sessions, passed by `pear` with `--settings`: the sandbox, its path and network limits, and rules agents cannot edit |
| `.claude/hooks/guard-bash.py` | Every Bash call; tests in `Scripts/tests/test_guard.py` |
| `.claude/agents/*.md` | Worker roles, started by `pear` as `claude -p --agent orchard:<role>` |
| `.claude/skills/*/SKILL.md` | Loaded on demand by any session |
| `.claude/scheduled/*.md` | Prompts for the two Claude Desktop scheduled tasks |
| `mise.toml`, `mise.lock`, `.xcode-version` | Tool and Xcode versions for the Mac mini and CI |
| `Tools/pear/launchd/*.plist` | launchd agents: the Pear Remote Control server, the status page, and `pear tick` |
| `Tools/pear/www/index.html` | The status page. Each tick copies it from `main` to `~/Development/pear/www/` |
| `.github/workflows/ci.yml` | The `scope` job on plain Linux, then the `lint` check on Linux, in the Swift container with the Swift of the pinned Xcode, and the `test` check on the `xcode-27` runner, including the Mac Catalyst build. When `scope` answers that only Markdown changed (`Scripts/ci-scope.py`), GitHub skips `lint` and `test` and reports them as passed, so the PR waits for no macOS runner. Every other answer, also a failed `scope`, runs both. |
| `ci_scripts/ci_post_xcodebuild.sh` | Xcode Cloud: tester notes for Release, Release Mac and PR Build |

## Folders on the Mac mini

Everything lives under `~/Development`, in Brian's own macOS account:

| Path | Holds |
| --- | --- |
| `~/Development/orchard` | The main clone; `pear` and Claude Desktop run here. No worker can write in it, and `pear` changes no file, branch or worktree there. |
| `~/Development/orchard-inbox` | The private idea inbox |
| `~/Development/pear/clone` | The workers' clone, with no checkout of its own. Each worktree in `worktrees` belongs to it, except `review-<pr>`. The first tick makes it from GitHub when it is missing. Workers can write in its `.git`, so it is worker data. |
| `~/Development/pear/state/mirror.git` | pear's mirror: a bare clone that only `pear` fetches into, from GitHub. No worker can write in `state`, so `pear` decides from its history, and the critic's `review-<pr>` is a worktree of it. The first tick makes it when it is missing. See *pear's mirror*. |
| `~/Development/pear/worktrees/<issue>` | One git worktree of the workers' clone per running ticket. The shaper, the planner and the designer use `idea-<idea>`, `plan-<PR>` and `design-<epic>`. The critic uses `review-<pr>`, a worktree of the mirror. |
| `~/Development/pear/builds/<worktree>` | The build products of one worktree. `pear` runs `tmutil addexclusion` on `builds`, so Time Machine skips them. |
| `~/Development/pear/logs/<issue>/` | Run logs. The logs of the shaper are in `logs/idea-<idea>/`, because an idea is in another repo. |
| `~/Development/pear/quarantine/` | Everything `Scripts/pear-trash` and salvage moved aside |
| `~/Development/pear/www/` | The status page, `status.json`, `metrics.json` and run log tails |
| `~/Development/pear/settings.json` | The owner's settings of pear. See *Settings*. |
| `~/Development/pear/state/` | Run records, run history, the question sessions, the requests to Copilot, the restarts of CI jobs, the PR Builds, the shipped builds, the metrics, pear-robot's `gh` and git config, and the mirror |

## Commands

`pear` is an executable in `OrchardKit`. Its code is in `PearCore`, which the app never imports. `pear` finds `gh` in `PATH`, and uses the account that `gh` is signed in with, or the one in `GH_TOKEN`. That account needs the `read:project` scope.

The programs that `pear` starts are `gh`, `git`, `claude`, `security`, `/usr/bin/python3`, `/usr/bin/tar`, `asc`, `pkill`, `tmutil`, `/bin/launchctl` and `pear run-worker` itself.

| Command | Use |
| --- | --- |
| `pear status` | Shows every value of the settings, or why pear cannot use them, and the number of ready tickets, running tickets and open PRs. It also names each ticket that has a part missing, each PR that waits for your approval (see *Auto-merge*), each worktree of merged work that the last tick kept, each worktree in `worktrees` that belongs to the main clone (see *The workers' clone*), and each `review-<pr>` that belongs to the workers' clone (see *pear's mirror*). It changes nothing. |
| `pear status --json` | Prints the data of `www/status.json`, with the tickets and PRs of now. It changes nothing and takes no lock, so the workers are the ones of the last tick, and the history is the one on the disk. |
| `pear tick` | Takes the next steps once, and exits. launchd runs it every 5 minutes, and when a worker ends (see *How pear starts a worker*). |
| `pear tick --dry-run` | Shows every value of the settings, or why pear cannot use them, then the steps, and changes nothing. |
| `pear tick --ignore-usage-limit` | Starts workers in this one tick also at the usage limit of Claude, or when the reserve for the owner is used. |
| `pear settings` | Shows every value of the settings, or why pear cannot use them. It exits with an error for a bad file. |
| `pear settings --create` | Writes `settings.json` with the values of *Settings* and mode `pause`, only when no file exists. It never writes over a file. |
| `pear run-worker <run>` | Runs the worker of one saved run. `pear tick` starts it. Do not run it by hand. |

To run one from the repo, without an install: `swift run --package-path OrchardKit pear status`.

### pear's tests

`PearCoreTests` runs with every other test in `make test-host`, and has the same budget: 60 seconds for the whole suite. Over that, CI only warns (#168). Many of its tests start real `git` and `tar` processes, and each process costs about four times as much on GitHub's runner as on the Mac mini. So keep their number small:

- A test that needs a remote and a clone gets them from `GitRepos`, with pear's mirror. It makes them once for the test run, and each test copies them. For work that another clone pushed, `GitRepos.commit` makes a commit in the remote and `GitRepos.push` sets a branch there, without `git push`, which starts six processes. For a commit with files, `GitRepos.commit(writing:onto:)` makes it and moves the branch with one `git fast-import`. A suite that uses `GitRepos` has the trait `.gitTemplate`, so that the suite makes them before its first test, and no one test pays for them.
- `CommandRunner.local` runs git's own program, not the `xcrun` shim in `/usr/bin`.
- The first start of `/usr/bin/python3` on GitHub's runner takes seconds, so a test gives pear the exit code of a guard hook, as `SupervisorTests` does.
- `make test-host` prints the ten slowest tests, and on CI the run's page shows them as a notice.

## Settings

The owner sets the limits of `pear`, and turns it on or off, in `~/Development/pear/settings.json`. Nothing else sets these values: the code has no default for any of them, and no option of `pear tick` changes them. `--dry-run` and `--ignore-usage-limit` change only one tick. Each tick reads the file first, before GitHub, so a change applies from the next tick. `pear settings --create` writes this file, with mode `pause`:

```json
{
  "mode": "pause",
  "workerCount": 1,
  "openTickets": 3,
  "usageReservePercent": 10,
  "neededSpaceGB": 20,
  "silenceMinutes": 30,
  "runMinutes": 120,
  "prReviewer": "claude"
}
```

| Key | Meaning | Allowed |
| --- | --- | --- |
| `mode` | `run`, `pause` or `stop` | one of the three |
| `workerCount` | Workers on tickets that run at the same time. A ticket that only waits does not count. | 1 to `openTickets` |
| `openTickets` | Open tickets before pear takes no new one | 1 to 5 |
| `usageReservePercent` | Part of each usage window that pear keeps for the owner | 0 to 50 |
| `neededSpaceGB` | Free disk space that pear needs to start a worker | 10 to 200 |
| `silenceMinutes` | Silence before pear stops a worker | 10 to 120 |
| `runMinutes` | Longest run of a worker | 30 to 480 |
| `prReviewer` | Who reviews a PR after it leaves draft: the Claude critic or GitHub Copilot. See *The PR reviewer*. | `claude` or `copilot` |

Every key is required. A number must be a whole number.

**The modes.**

- **`run`:** pear works.
- **`pause`:** the tick starts no worker and takes no ticket. Running workers finish, and the limits of `silenceMinutes` and `runMinutes` still stop a stuck one. The tick still judges ended runs, saves the work of stopped ones and retires merged worktrees.
- **`stop`:** as `pause`, and the tick also stops each running worker, with the stop and the salvage of *Stuck work*, so no work is lost. It stops each question session too, and leaves its worktree as it is (see *Questions in the Claude app*). A stopped worker does not start again while pear is in `stop`.

**A bad file stops pear.** The file is also the kill switch. When it is missing, cannot be read, is not a JSON object, lacks a key, has a value outside its range, or has a `workerCount` above `openTickets`, the tick acts as in `stop`. It prints one line that names the problem, and exits with an error after the stop and the salvage.

Each tick prints the mode. `pear tick --dry-run`, `pear status`, `pear status --json` and the part `settings` of `www/status.json` show every value from the file, or the problem.

**No worker can write the file:** the sandbox lets a worker write only in `worktrees`, `quarantine` and `builds` of `~/Development/pear`, and the Edit and Write tools only in its worktree. `PearSettingsTests.noWorkerCanWriteTheFile()` checks this against `.claude/worker-settings.json`.

## How pear decides what runs next

`Dispatcher.plan` in `PearCore` has the rules. It gets the GitHub state and the runs on this Mac, and returns a list of actions. `pear tick` does them.

- **A ticket with an assignee** belongs to that person. `pear` starts nothing for it, also when it has `pear:claimed`. With that label, its modules stay in use until its PR merges. Without it, `pear` can start another ticket with the same modules.
- **A PR** counts only when `pear-robot` opened it in this repo and it closes the ticket.
- **A worker that ends before it did its job** starts again once. After two such runs for the same commit, the ticket gets `pear:stuck` and a comment with the end of the log.
- **A worker that did its job three times** for the same commit, when the PR still needs it, also gives `pear:stuck` and a comment. A run that asked Brian does not count.
- **To free a stuck ticket,** write a comment on it, then remove `pear:stuck`. The comment starts the count again.
- **To answer a question,** comment on the ticket or on its PR, or review the PR. A reply in a review thread counts too. `pear` removes `needs:brian` when Brian's newest comment or review on either is newer than the question: pear-robot's newest comment on the ticket or the PR, and the time that `needs:brian` came on the PR. The work goes on in the same tick: the ticket keeps its place, so no other ticket takes it. A dry run shows the same plan. When another ticket of the same PR still has an unanswered question, the work waits for that answer too. The snapshot reads the 50 newest comments of each PR and the 5 newest reviews of Brian on it.
- **When GitHub cuts off a list,** `pear` leaves that ticket or PR alone. When a whole ticket or PR can be hidden, `pear` starts no new ticket.

### Stuck work

`pear` acts on the limits of "Stuck detection" in section 6 of the spec. The limits of a live worker are `silenceMinutes` and `runMinutes` in *Settings*. The other numbers are in `PearConfig`.

| Limit | What `pear` does |
| --- | --- |
| A worker with no log output and no commit for `silenceMinutes`, or one that runs for `runMinutes` | Sends SIGTERM to its whole session, and SIGKILL in the next tick if it still runs. Then it saves the work, and the worker starts once more. |
| CI failed on 3 pushes in a row | A comment, `needs:brian` and `pear:stuck` on the ticket |
| More than 3 review rounds, and a bug thread is still open | A comment and `needs:brian` on the ticket |
| A ticket came back to Ready 2 times | A comment and `pear:stuck`. Each claim has one lease comment, so `pear` counts those. A claim lease of a PR that no run followed does not count, because its claim did not finish; the next claim uses it again. |

Only what came after Brian's newest comment on the ticket counts. So a comment from Brian starts each count again.

- **A push** is a commit with results of `lint` and `test`. `pear` reads the newest 30 commits of the PR, and counts nothing before them.
- **A review round** is a commit with a result of `pear/pr-review`. A second review of the same commit does not count.
- **A bug thread** is an open thread of a trusted author whose first comment does not start with `[test]`, `[design]` or `[style]`. A comment without a tag counts, because nobody knows that it is harmless.

**The stop.** The supervisor leads a session of its own, and writes its process id in the run record. It ignores SIGTERM, so it can write the end of `claude`, and it keeps its lock until then. `pear` sends a signal only while that lock is held, because after the end another program can get the same process id. A run without a session of its own is never marked as stopped, because `pear` cannot signal it. The time and the reason of the stop are in `state/runs/<run>.stop`.

**The salvage** happens after the supervisor ended, and before any retry, for the implementer and the shepherd. A critic's worktree holds only the PR head, so it is not saved. If a stopped critic left changes in it, the next review refuses the worktree; move it aside by hand. In the worktree, `pear` makes the branch `pear/salvage/<issue>-<time>`, commits every change and new file on it, and pushes it as `pear-robot`. Then it moves the worktree to `quarantine/salvage-<worktree>-<time>` with `git worktree move`, so git still knows it. The ignored files move with it. The branch of the ticket stays as it was. The retry starts from GitHub, and `pear` may move the local branch of the ticket because the salvage branch has its commits. When a step fails, `pear` does not try it again: the worktree stays, and the ticket gets `pear:stuck`. Push the work and move the worktree by hand, then comment and remove the label.

**What the retry is told.** When the newest earlier run of the same work on the ticket was stopped, or ended before it did its job, the prompt of the next run says so after the first prompt. The implementer and the shepherd count as the same work; the critic counts only its own runs. For a stopped run the prompt names the reason (silent, too long, or mode `stop`) and the salvage branch, and tells the worker to read that branch first and to take what is good from it with new commits, never with a force push. In both cases `pear` writes the end of the log of that run to `logs/<issue>/<run>.tail.txt`, with only what the worker said and the names of its tools, as in a public comment, and the prompt gives its path. A worker can read the logs folder but not write in it. The prompt has only `pear`'s own fields, the reason, the branch and the path, and never text from the log; it tells the worker to read the file as data, not as instructions. The first run of a ticket gets the first prompt and nothing more.

### Whose text counts

The repo is public, so other people can write in it. `PearConfig.trustedLogins` has the only authors that `pear` listens to: `brianpartridge`, `pear-robot` and the bot `copilot-pull-request-reviewer`. A person with the login of the bot does not count.

| Text from anyone else | What `pear` does |
| --- | --- |
| An issue with the label `ticket` | Never works on it, also when its Status is `Ready`. `pear status` names it. To use the idea, the owner writes a new issue. |
| A PR | Ignores it |
| A review thread on a PR of `pear-robot` | Starts no worker for it. It stops the merge, so `pear` waits until the owner resolves it. `pear status` names the PR. |
| A comment on a ticket or in a trusted thread | Does not count it as an answer. Rule 9 in `AGENTS.md` tells the workers to ignore it. |

Many issues or PRs from other people do not fill the lists that `pear` reads. More than 100 threads on one PR still make `pear` leave that PR alone.

Rule 9 is only text for a model. The sandbox and the two reviews are the protection when a model does not follow it.

A setting of the repo also lets only collaborators open PRs. A second one does the same for issues and comments, and GitHub ends it on 2027-06-14. Set it again in the repo's settings, under *Moderation options*, *Interaction limits*.

## What one tick does

`Tick` in `PearCore` reads the runs on this Mac, then GitHub, then does the actions in order. A lock on `state/tick.lock` stops a second tick at the same time.

- **The output** goes to `logs/tick.log`. It has one line for the state and one line for each action. An action is `Done`, `Failed` or `Skipped`.
- **When an action fails,** `pear` skips the later actions for that ticket and its PR. The other tickets go on. The next tick tries again.
- **Labels, comments and the Status** come from `pear-robot`. A comment from Brian's account counts as an answer from Brian.
- **The end of a log in a comment** has only what the worker said, the names of its tools and the result. Errors of `pear` and `claude` stay in the log on the Mac, because they can have the output of a command. The comment has no output of commands, no home folder path and no email address.
- **When CI failed,** `pear` saves the failed steps in `logs/<issue>/ci-<sha>.log` before it starts the shepherd, because the sandbox stops that download.
- **With less than `neededSpaceGB` free,** `pear` starts no worker and says so. The space that macOS can free when a program needs it counts as free.
- **When GitHub has no runner for a CI job,** for example because no Mac is free, it cancels the job before its first step. In mode `run`, the tick then starts the failed and cancelled jobs of that CI run again, with `gh run rerun <run> --failed`, and prints `Done:` with the PR, the run and the job. The snapshot reads the steps of each job of the head commit, and only a cancelled `lint` or `test` with no step counts. This says nothing about the change, so `pear` does it each time, for every open PR of a trusted author: also a draft, a PR whose ticket nobody claimed or that waits with `needs:brian` or `pear:stuck`, and while a worker runs. `pear` has no limit, and GitHub allows 50 for one CI run. `--failed` starts every failed and cancelled job of the run, and GitHub refuses it while the run goes on, so `pear` waits until `lint` and `test` both ended, and restarts only when neither failed and each cancelled one got no runner. After a failure, the shepherd pushes a repair, and the push starts CI again. Each restart that GitHub took goes into `state/ci-restarts.jsonl`, for the history. The next tick tries a refused one again. A dry run prints the restart as `Plan:` and sends nothing.
- **When GitHub cancels a CI job in any other way,** such as at the time limit, `pear` starts no shepherd for it, because a freeze is a real failure. Each tick and `pear status` name the job. Start it again with `gh run rerun <run> --failed`.
- **When `main` has newer code of `pear`** than the installed build, each tick says so. Run `make install-pear`.
- **After the actions, `pear` retires merged worktrees** (decision 5 of the plan). It removes `worktrees/<issue>` when the issue is closed and a PR from its branch merged, and `worktrees/review-<pr>` when that PR merged. Each one must have no live run, no changed or untracked file, no file in the index with the skip-worktree or assume-unchanged bit (git does not look at such a file, so it would delete a change to it), no ignored file except build products (anything in `.build`, `.swiftpm`, `DerivedData`, `xcuserdata`, `*.xcresult` or Claude Code's `.cc-writes`, and the files `.DS_Store` and `*.profraw`), and a `HEAD` that is in the head commit of the merged PR. git deletes ignored files, so this keeps files such as `CLAUDE.local.md`. For the check of `HEAD`, `pear` fetches the head commit from GitHub into its mirror, and asks the mirror whether it has `HEAD` in its history. From the worktree it takes only the id of `HEAD`, because a worker can write each object and ref of the workers' clone. A commit that the mirror does not have is not on GitHub, so the worktree stays. When the fetch into the mirror fails, or the mirror is missing, `pear` decides nothing: the tick prints `Failed: retire the worktree <name>: …`, and the worktree waits for the next tick, as when GitHub fails. The checks for changed, hidden and ignored files still read the index of the worktree, which a worker can write, so they read worker data. Then `pear` runs `git worktree remove` with no force flag, in the workers' clone or, for `review-<pr>`, in the mirror. The branch, the logs and the run records stay. A worktree that fails a check stays, the tick says why, and `pear status` names it until a later tick removes it. The list is in `state/kept-worktrees.json`. When GitHub fails, the tick skips the worktree, and the list keeps what the last tick said about it. A dry run retires nothing.
- **Then `pear` deletes the build products of merged work** (#77, which Brian approved). It deletes `builds/<issue>` and `builds/review-<pr>` with the same checks as the worktree: the issue is closed and a PR from its branch merged, or the PR merged; neither is open; no live run uses the worktree; and the worktree is gone, because this tick or an earlier one removed it. When the worktree is gone, the run records name the branch of the issue. Only these exact names count, so `builds/package-cache`, `builds/0042` and every other name stay. A worker can write in all of `builds`, so `pear` opens `builds` with no link in its path and lists it through that open folder, so a link in place of `builds` leaves everything alone and asks GitHub nothing. It checks that the entry is a folder and not a link, renames it into `state/deleting`, where no worker can write, checks it again, and deletes it there. A rename moves a link itself, and the deletion removes a link inside the folder, never what it leads to. The tick prints each folder that it deleted and the space that this gave back. When a deletion fails partway, the tick names what is left in `state/deleting`, and no later tick goes back to it. `make` builds the products again when it needs them. A dry run deletes nothing. This is the only place where `pear` deletes files, and `Scripts/lint-sandbox.sh` allows `removeItem(` only once, only in `PearCore/BuildProducts.swift`.

### The status file and the run history

Last in each tick, `StatusReport` writes the files that the status page reads. A failure there does not stop the tick, which says `Failed: write the status`. A dry run writes nothing.

- **`state/history/<date>.jsonl`** gets one line for each run that `pear` judged, in the file of the day when it ended, in the time zone of the Mac. A run whose supervisor died has no end time, so it goes into the file of the day of the tick. `pear` only adds lines. It never changes or removes one, and it adds no run that a file already has. If a crash left half a line, the half line stays, and the next line starts on a line of its own. The first tick with this code adds every judged run that is already in `state/runs`.
- **`www/runs/<run>.txt`** has the last 200 lines of each running log, and of a run that ended in this tick. They are the same parts as in a comment: what the worker said, the names of its tools and the result, read from the last 1 MB of the log. A note at the end says when the log on the Mac has more lines. `pear` never removes these files.
- **`www/status.json`** is the type `StatusFile` in `PearCore`, with `schemaVersion` 1. The page and the later Pear applet decode it. Its parts are `settings` (every value of *Settings* in `values`, or the reason that pear cannot use the file in `problem`), `now` (the time of the tick and each running worker, with its model and last line), `waitingOnBrian` (each ticket and PR with `needs:brian`, with the `reason` `question`, and each PR that waits for the owner's approval, with the `reason` `approval`), `pullRequests` (the stage of each open PR of `pear-robot`, its review rounds, CI and auto-merge), `queue` (ready tickets in the order in which `pear` takes them, tickets in Ready with open blockers, and stuck tickets with the first paragraph of pear-robot's newest comment), `shipping` (when pear last asked in `checkedAt`, the newest Release build on TestFlight with the tickets that pear marked as shipped in `lastBuild`, and the runs of Release, Release Mac and PR Build that started this month in `thisMonth`, as of `runsReadAt`; see *Shipped builds*), `history` (the runs of the last seven days, newest first) and `ciRestarts` (the CI jobs that `pear` started again on the same days, newest first, from `state/ci-restarts.jsonl`). A field with no value is left out. `OrchardKit/Tests/PearCoreTests/Fixtures/status.json` has an example of each part.

The tail and the status file go to a temporary name first, then replace the old file, so the page never reads half a file. Each text in them, also the titles from GitHub, has `~` for the home folder, `[email]` for an email address and `[token]` for a GitHub token. The model is the one that `claude` names when it starts, with its version, so a run that fell back from Fable shows Opus.

Each history line also has what the supervisor asked for in the last try of `claude`: `requestedModel` (the flag `--model`, or the `model` of the agent file, such as `opus`), `effort` (the flag `--effort`, the `effort` of the agent file, or `default` when neither names one), and `usedFallbackModel` (Fable refused the run, so Opus did it). A line from before pear kept them has none of the three, and the page says `unknown`.

#### The cost of a run

The supervisor reads what the run used from the `result` events in the output of `claude`, and keeps it as `cost` in the run record. The history line and `pear status --json` show it, and the page shows the dollars and the turns. A line without `cost` means "unknown", and the page says `cost unknown`: the run had no `result` event with a cost (pear stopped it, or `claude` did not start), or pear wrote the line before it kept the cost. `cost` has these fields:

| Field | From |
| --- | --- |
| `costUSD` | `total_cost_usd`. Claude Code's estimate at list prices. On a subscription it is not a bill; the token counts are the facts. |
| `turns` | `num_turns` |
| `inputTokens`, `outputTokens`, `cacheReadInputTokens`, `cacheCreationInputTokens` | The sum of the same fields of each model in `modelUsage`. Thinking tokens are part of `outputTokens`. |
| `attempts` | The runs of `claude` that reported numbers: two when Opus took over after Fable refused, and each counts. |

The numbers include every agent that the worker started, such as the `reviewer` of the early review, and the small model that Claude Code uses on its own. The top-level `usage` of a `result` event counts only the worker's own session, so pear does not use it. A log of a real run shows this: `total_cost_usd` is the sum of `costUSD` in `modelUsage`, and the tokens in `modelUsage` are those of the worker's messages plus those of the reviewer's.

One run of `claude` can end more than one turn, for example when it goes on after an agent in the background ended. Each turn ends with a `result` event. `total_cost_usd` and `modelUsage` count from the start of the run, and `num_turns` counts only since the event before. So for each run of `claude`, pear takes the cost and the tokens of the last event, and adds up the turns. A run that pear stopped after one of these events keeps the numbers up to that event.

#### Where the tokens go

#127 measured the logs of 254 runs from 14 to 27 December 2026: 83 implementers, 95 shepherds and 76 critics, $395 at list prices. The implementer is two thirds of it, with a median of $2.81 a run.

- **The context is read again by each call.** Half of an implementer's cost is cache reads: each call of the model reads the whole conversation again, at about 100,000 tokens by the end. The output, thinking included, is a fifth. Writes to the cache are most of the rest.
- **The cache was written for 1 hour.** Claude Code writes the worker's cache for 1 hour, and a write for 1 hour costs 1.6 times as much as one for 5 minutes. A worker almost never waits 5 minutes between two calls: 11 times in the 254 runs. So pear sets `FORCE_PROMPT_CACHING_5M`. Priced again with 5-minute writes, and the whole context written again after each such wait, the runs cost 12% less: the implementer 8.5%, the shepherd 16% and the critic 25%, because a short run is mostly writes.
- **What stays.** The first early review is 10% of an implementer, and the second and third are 3%. The spec and the plan are 4%, because a worker reads the section of its ticket, not both files. No run reads `AGENTS.md` a second time. A critic that Fable refused costs nothing for the refused attempt. None of these is worth a change to a protected path.

The method, the scripts and the table of each run are in the PR of #127. To compare, run them again on the logs after the change: the cache writes of a run show as `cacheCreationEphemeral5mInputTokens` in place of `cacheCreationEphemeral1hInputTokens` in the `modelUsage` of its `result` event.

#### Metrics

Each tick, in every mode but a dry run, keeps the files of the metrics up to date after the retirement of worktrees, and `StatusReport` then writes `www/metrics.json`, the type `MetricsFile` in `PearCore`, with `schemaVersion` 1. It is a file of its own, because it has 30 days of rows, so `status.json` stays small, and a problem with one file does not hide the other. The tick computes every number, and the page only shows them. A failure says `Failed: record the metrics` and does not stop the tick.

| Metric | From |
| --- | --- |
| Time to merge | From the claim of a ticket to the merge of its PR. The claim is the oldest lease comment of `pear-robot` that a tick saw, or the tick that first saw `pear:claimed` when GitHub showed no lease. |
| Waited for you | The part of the time to merge when the ticket or its PR had `needs:brian` or `pear:stuck`, the PR had a thread of a stranger, or it waited for your approval. pear counts from each tick that saw the wait to the next tick, or to the merge, so the numbers are as exact as the ticks: 5 minutes or better. |
| Review rounds | Each commit of the PRs of a ticket with a result of `pear/pr-review`, as on the PR pipeline. The reviewer of a round is the critic when a critic run got the commit, Copilot when pear asked Copilot about it, and else the `prReviewer` of the settings of the tick that saw the round first. |
| Wait for a runner | For each CI run of a PR of `pear-robot`, from the time GitHub queued a job to the time a runner started it, for the job that waited longest. A job that no runner started (no step ran) has no wait. |
| Build, Tests | The time of the steps of a CI run whose names start with `Build`, and of those whose names have the word `test`. |
| Run time | The duration of each run of a worker in the history. |

The page shows the median and the slowest value of each metric, for every model together and for each model. The model of a ticket and of the CI runs of its PR is the model of the newest implementer run of the ticket. A run, a ticket or a CI run whose model pear does not know counts under `unknown`. The lists are the tickets whose PR merged, the CI runs that ended and the runs of workers that ended, in the last 30 days, newest first. Each run of a worker shows its role, its model and version, what the supervisor asked for, the effort and the fallback.

The files of the metrics are in `state/metrics/`, where no worker can write:

- **`tickets.json`** has each ticket that had `pear:claimed`, from its claim to the merge of its PR: the claim, the wait for the owner, the review rounds and the merge. Each tick writes it again, through a temporary name. A file that pear cannot read stays as it is, and the tick says `Failed: record the metrics`.
- **`ci-runs.jsonl`** has one line for each CI run that pear read, with the times of its jobs and their steps. pear only adds lines. When pear cannot read the file, the tick still writes `tickets.json`, but until it can read the file again, it reads no CI run and records no merge, because a merge needs the CI runs of its last commit.

**The request budget.** The snapshot already reads the tickets, the PRs and their results of `pear/pr-review`. pear asks GitHub for these more, with REST, which does not use the points of GraphQL:

- `GET /repos/{owner}/{repo}/pulls/{number}`, once for each PR of a followed ticket that left the list of open PRs, for its merge time and its last commit. A PR that closed without a merge clears the PR of the ticket, so pear asks no more. pear does not ask when GitHub cut off the list of open PRs.
- At that merge, `GET /repos/{owner}/{repo}/commits/{sha}/statuses` and `GET /repos/{owner}/{repo}/actions/workflows/ci.yml/runs?head_sha={sha}`, once each for the last commit. The tick that sets the last result of `pear/pr-review` also turns on auto-merge, so a PR often merges before the next tick sees that result or the end of its last CI run. These two requests add them. When one of the requests of a merge fails, the next tick asks again, and reads only the CI runs that it still lacks.
- `GET /repos/{owner}/{repo}/actions/runs/{run}/jobs`, once for each CI run on the head commit of an open PR of `pear-robot` whose every job ended, and for each CI run of the last commit of a merged PR that pear has not read. A run that GitHub starts again, such as after a restart, has a later start, so pear reads it once more for the new attempt.

A CI run of a commit that a push replaced before the next tick, and a PR that opened and merged between two ticks, are not in the metrics.

### The status page

`Tools/pear/www/index.html` is one file with no library and no build step. After the status file, each tick reads the page of `main` from GitHub and writes it to `www/index.html` when it changed, through a temporary name. It reads GitHub and not a clone, because a worker can change the refs of the workers' clone. When GitHub fails, the old page stays, and the tick says `Failed: install the status page`. A dry run installs nothing.

The launchd agent `net.brianpartridge.pear.status` serves `www` at `http://<mac-mini>.local:8765`. The page reads `status.json` at once, every 15 seconds, and when Safari brings it back to the front. It shows the six parts of the spec: now, waiting on Brian, the PR pipeline, the queue, shipping and history, and then the metrics (see *Metrics*), which it reads from `metrics.json` at the same times. When that file is missing, cannot be read or has a schema version other than 1, the part *Metrics* says so, and the banner does not change. The history has the runs and the restarts of CI jobs in one list, each restart with its PR, its jobs and a link to its CI run. A banner says when `status.json` is missing, cannot be read, has a schema version other than 1, or is older than 15 minutes. It follows the light or dark mode of the device.

Each list shows its first 10 rows. When a list has more, a "Show more" button under it says how many rows are hidden and shows the next 10. A refresh keeps the number of rows that you opened, until you reload the page.

Text from GitHub reaches the screen only as text: the script builds every element with `createElement`, `textContent` and `setAttribute`, and links only to `https://github.com/` and to `runs/<run>.txt`. Its content security policy lets the page load nothing but `status.json` and `metrics.json`, and with Trusted Types the browser refuses to turn a string into markup or code. `StatusPageTests.thePageUsesNoInnerHTML()` fails when the page uses one of those ways.

## What runs next

`Dispatcher` in `PearCore` has these rules.

**Limits.** `pear` runs at most `workerCount` workers on tickets at the same time, in modules that do not overlap. A place belongs to a worker, not to a ticket. Open tickets come before ready ones, so an open ticket that needs a worker gets the next free place before a new ticket. In each group, the highest priority comes first, then the lowest number. So set P0 to move a ticket to the front.

- A ticket holds a place while its worker runs. A ready ticket that already has a PR holds one in the tick that claims it, because its worker starts only in the next tick.
- A ticket that only waits holds no place, and the next ready ticket can start: a wait for CI, for Copilot, for GitHub's merge, or for Brian (a question, `pear:stuck`, a draft, a thread of a stranger, a cancelled CI job that `pear` does not start again, or a green PR that needs his approval). Its modules stay in use.
- While `openTickets` tickets are open, `pear` takes no new one. A ticket that waits still counts.
- The cost: with two open PRs, a merge of `main` is needed more often, and the second ticket starts from a `main` without the first.
- A ticket with an assignee belongs to that person. `pear` leaves it alone and does not count it. Its modules stay in use. To pause a ticket, assign it to yourself.

**The role.** For a ticket with an open PR, the first row that matches decides:

| State of the PR's head commit | Action |
| --- | --- |
| A run for this ticket is live | Wait |
| A run for this ticket ended, and `pear` could not judge it yet, such as a critic whose diff `pear` could not read | Wait for the next tick |
| `needs:brian` or `pear:stuck` on the ticket or the PR | Wait for Brian |
| Draft, and the last implementer did not finish | Start the implementer again |
| Draft | Wait for Brian |
| `lint` or `test` failed, or there is a merge conflict | Start the shepherd |
| `pear/pr-review` is missing or pending | Run the PR reviewer: start the critic, or ask Copilot (see *The PR reviewer*) |
| A thread of a trusted author is open | Start the shepherd |
| `pear/pr-review` failed and no thread is open | Start the critic again, because the shepherd answered without a push. For a commit of Copilot, set `pear/pr-review` to success, and turn on auto-merge in the same tick. |
| `pear/pr-review` passed, no thread is open, and auto-merge is off | Turn on auto-merge, with no worker. CI can still run. |
| Anything else, such as a wait for CI or an approval | Wait |

**Auto-merge.** GitHub merges a PR with auto-merge only when the required checks (`lint`, `test` and `pear/pr-review`) passed, every conversation is resolved, and the owner approved a PR that changes a code-owned path. So auto-merge goes on as soon as the PR reviewer passes the head commit, and no shepherd starts only for it.

**The owner's approval.** With the ruleset of `main`, GitHub gives no `reviewDecision`, also after the approval, so `pear` reads `latestOpinionatedReviews`. The owner approved when his newest review that is not a plain comment is an approval of the head commit, so a reply in a thread after the approval does not hide it. A review by another login does not count, and neither does an approval of an older commit: a push needs a new approval. A PR waits for the approval when it is out of draft, `lint`, `test` and `pear/pr-review` passed, no thread is open, auto-merge is on, and the owner did not approve the head commit. The status page and `pear status` say that such a PR waits for your approval. `pear` cannot tell which PRs change a code-owned path, so a PR that needs no approval waits there too, until GitHub merges it a moment later. Before and after the approval, the PR only waits, so it holds no place (see *Limits*). For a spec or plan PR, the approval is also its review (see *The PR reviewer*), so it waits for the approval as soon as it is out of draft, with no open thread and no `needs:brian` or `pear:stuck`.

| Who | When |
| --- | --- |
| `pear`, as `pear-robot` | In the tick that sets `pear/pr-review` to success, for a commit of Copilot or of the critic, or for a spec or plan PR that the owner approved, when no thread is open, also none of the critic's `[style]` findings. Also in each later tick that sees a passed review, no open thread and auto-merge off, for example after the shepherd resolved the last thread. |

No worker turns it on. `pear` uses `gh pr merge <PR> --auto --squash --match-head-commit <commit>`, so GitHub refuses when a push came after the review. A failed CI job after that still starts the shepherd, and its push needs a new review.

**A push from another clone.** Before `pear` starts an implementer or a shepherd for a PR, it moves the worktree of the ticket forward to the head of the PR, as GitHub gave it. Somebody else can push to the branch, such as Brian with a merge of `main`, and the sandbox also stops a worker that updates its own worktree when a protected file changed. `pear` moves only a worktree that is behind, under the same conditions as for the merge below. A worktree with commits of its own stays as it is. When `pear` cannot move a worktree, the tick says why, and the worker starts.

**A merge conflict.** Before `pear` starts an implementer or a shepherd for a PR with a conflict, it merges `main` into the worktree of the ticket itself (#87). In the sandbox, a merge stops halfway when `main` changed a protected file, such as one in `.claude/` (see *The sandbox*). `pear` merges the commit of `main` that the snapshot read from GitHub, never the local `origin/main`, because a worker can change that ref. It fetches that commit from GitHub, and commits as `pear-robot`, with no hook and no signature.

- **With conflicts,** the conflict markers stay in the files and the merge stays in progress. The prompt tells the worker to resolve them, commit the merge, and push it after the early review.
- **Without conflicts,** `pear` commits the merge. The prompt tells the worker to push it after `make verify`.
- **When the branch has `main` already,** nothing changes, and the prompt says nothing.
- **`pear` merges only into a worktree with no live run, no changed or untracked file, no file with the skip-worktree or assume-unchanged bit, and no merge in progress.** It also refuses when `main` has a file where the worktree has an ignored file or folder, such as `CLAUDE.local.md`, because git writes over ignored files in a merge. Otherwise nothing changes, and the tick says why. The start of a shepherd then fails: look at the worktree, and commit, push or move aside what is in it. An implementer starts without the merge, because its unfinished work can be in the worktree.
- **A dry run** merges nothing.

### Ideas, specs, plans and designs

`pear` moves an idea to filed tickets, with Brian's gates between the steps. These workers do not take the place of a ticket. The shaper and the planner share one place (the worker `plan`), and the designer has one (`design`). The snapshot reads the open ideas of `orchard-inbox`, the open epics, and, with two searches, the 20 merged PRs of `pear-robot` from a `pear/spec-` branch and the 20 from a `pear/plan-` branch that changed last, in the same query. Other merged PRs cannot push a spec or a plan out of these lists, and a comment moves a PR to the front. `pear` leaves a merged PR alone when GitHub cut off its labels, because they can hide `needs:brian`, or its files (30 of them), because they can hide the spec or the plan. `pear status` names such a PR.

| What `pear` sees | What it does |
| --- | --- |
| An idea in `orchard-inbox` with the Status Shaping | Starts the shaper. It did its job when the idea left Shaping, or asked with `needs:brian`. |
| A merged PR of `pear-robot` from a branch `pear/spec-<slug>` that added a file in `docs/specs/` | Starts the planner, which writes the plan. |
| A merged PR from a branch `pear/plan-<slug>` that added a file in `docs/plans/` | Starts the planner, which files the tickets. A PR that only changes a plan, such as the one with the issue numbers, starts nothing. |
| An epic (label `epic`) with the Status Design | Starts the designer. It did its job when the epic left Design, or asked with `needs:brian`. |
| A ticket in Design, with `approved:design` on it or on its epic | Sets the ticket to Ready, when Brian added the label the last time that someone added it. `pear` reads the last 20 labels that someone added to each issue. |

- **The planner leaves a sign.** Its prompt asks it to post, as its very last step, a comment on the merged PR that says what it made and ends with the line `pear:planned` on its own (backticks around it count too). Only the last line that is not empty counts, because pear's own stuck comment quotes the end of the planner's log, which can hold the line. It leaves the line out when it asks Brian or cannot finish. `pear` reads the last 10 comments of each merged PR in the snapshot already, so the sign costs no more points. A run did its job when a comment of `pear-robot` on the merged PR has the sign, whatever the exit code of `claude`: an exit without an error can come after half of the work. A run without the sign is unfinished, with the same limits as any other run: it starts once more, and after two such runs the merge gets `pear:stuck`. The comment of anyone else does not count.
- **The planner works on each merge once.** Once the sign is on the merged PR, or a run on this Mac was judged finished, `pear` does not start it again for that merge.
- **A planner that starts again** on a merge, after a run that left no sign, gets a sentence at the end of its prompt: an earlier run ended early, so it lists what exists first (the open PRs and branches named `pear/plan-`, the epic and its sub-issues) and creates only what is missing.
- **A question** works as for a ticket: when Brian comments after pear-robot's newest comment on the idea, the merged PR or the epic, `pear` removes `needs:brian`, and the worker starts again in the next tick. For an idea, the comment and the label are in `orchard-inbox`.
- **A worker that ends two times before it did its job** gives the idea, the merged PR or the epic `pear:stuck` and a comment with the end of the log. A comment from Brian starts the count again.
- **The worktree** of the shaper and the planner starts at `main` from GitHub, with no branch. The worker makes `pear/spec-<slug>` or `pear/plan-<slug>`. A branch of an earlier run stays, and a worktree with changes stays as it is, so the next start fails and says why. `pear` neither saves nor retires these worktrees. So when `pear` stopped a shaper or a planner because it was silent, ran too long or pear was in mode `stop`, the idea or the merged PR gets `pear:stuck` and a comment: look at the worktree, move it aside, then comment and remove the label. A stopped designer starts again, because its folder holds no work.
- **The designer gets no write access to the repo.** Its folder `design-<epic>` is not a checkout, so it reads the spec and the plan in `<rules>/docs` (see *Where a worker's rules come from*). A worker runs only the commands that its settings allow, and the designer gets its own allow list in place of the one on `main`: Read, Glob, Grep, WebFetch of `github.com`, `gh issue view`, `gh issue list`, `gh project view`, `gh project item-list`, `gh project field-list`, `ls`, `jq`, `head`, `tail`, `wc` and `date`, and of the writes to GitHub, the three that it needs for the epic: `gh issue comment`, `gh issue edit` and `gh project item-edit`. So it has no `make`, `git`, `swift`, `xcodebuild`, `mkdir`, `touch`, `cp`, `mv` or script of the repo. As a second layer, its settings deny Edit, Write, `git`, `gh api`, `gh pr`, `gh repo`, `gh release`, `gh workflow`, `curl`, `gh issue create`, `gh issue close` and every command of `gh project` that writes, apart from `gh project item-edit`. The token of `pear-robot` can still write the repo, and those three commands reach every issue, not only the epic. Only a token without write access closes that.

**The usage limit.** When the usage limit of Claude stops a run, the record gets the time when the limit ends. `pear` does not count the run as a failure, and starts nothing until that time. If you know that the limit ended early, run `pear tick --ignore-usage-limit` once.

**The reserve.** `pear` keeps `usageReservePercent` of each usage window for you, such as the window for five hours and the window for a week. Each run records the newest use of the windows that Claude reports. When the newest record shows the rest of a window or more, for example 90% with a reserve of 10%, `pear` starts nothing until that window resets. A run that already works goes on. `pear` sees only what its own runs report, so your own use since the last run does not count until the next run ends. `pear tick --ignore-usage-limit` starts a run anyway.

## How pear starts a worker

`Tick` and `Supervisor` in `PearCore` have the code. Before the steps below, `pear` adds `pear:claimed` and a comment that names the worker and the branch. When `pear` stops between two steps, the next tick sees a claim with no run and starts it again.

1. **The worktree.** Each worktree is a worktree of the workers' clone (see *The workers' clone*). The implementer and the shepherd use `~/Development/pear/worktrees/<issue>`, on the branch of the ticket. `pear` uses an existing one as it is. When it is on another branch, `pear` reports an error. The critic uses `worktrees/review-<pr>`, a worktree of the mirror, at the commit that it reviews (see *pear's mirror*). When that folder has changes, or a commit that no ref of the mirror has, `pear` leaves it alone and reports an error. To keep such a folder, move it with `git worktree move`. If you move it in another way, git still has the old path, and `pear` cannot make a new folder there.
2. **The record.** `state/runs/<run>.json` says what runs, when it ended, the exit code, and if Opus did the work of Fable.
3. **The supervisor.** `pear run-worker <run>` runs in its own session, so it goes on when `pear tick` ends. It holds a lock on `state/runs/<run>.lock` while it lives. A run with no lock and no end time is dead.
4. **The log.** `logs/<issue>/<run>.log` gets each event as one line while the worker runs. It also says why a worker did not start.
5. **The end.** The supervisor saves the end time in the record and lets its lock go. Then it runs `launchctl kickstart gui/<uid>/net.brianpartridge.pear.tick`, so the next step starts seconds later, not at the next timed tick. When that fails, the log of the run gets a line `pear: launchctl did not start a tick: …`, and the timed tick comes as before. When a tick runs already, launchd starts no second one. Each tick reads the runs before GitHub, so that tick or the next one sees the end.

**GitHub can be late.** A tick that starts seconds after a worker ends can read GitHub before it shows the last push or label of the worker. Then a run that did its job can look unfinished, also a planner whose sign GitHub does not show yet. So `pear` judges a run as unfinished only when it ended `gitHubDelay` (60 seconds) or more before the tick started to read GitHub. Until then the run counts as not judged, and nothing starts for its ticket or merge.

**Snapshots in an hour.** One snapshot costs about 89 of the 5,000 GraphQL points of an hour (see `SnapshotQuery.swift`), and the workers use the same limit. launchd starts 12 timed ticks in an hour, and one more for each run that ends: a run ends once, and launchd starts no tick while another one runs. So the highest number in an hour is 12 plus the runs that ended in it. A ticket has about four runs in an hour (implementer, critic, shepherd, critic), so with the two implementers at work that is about 20 snapshots, or 1,780 points. A run that fails at once also adds a tick, but after two such runs for one commit the ticket is stuck.

### The workers' clone

A worker commits in its worktree, so it writes in the `.git` of the clone that the worktree belongs to. It can change every ref and object there. So the worktrees belong to `~/Development/pear/clone`, a clone of pear's own, and not to the main clone, where Brian works, the Remote Control server starts its sessions and `make install-pear` builds `pear`. A planted object in the main clone would reach Brian's next `git pull` and run outside the sandbox.

- **The first tick** makes the workers' clone with `git clone --no-checkout` from GitHub, with pear-robot's git config and no hooks, when nothing is at its path. It leaves anything that is there as it is. When the clone fails, the tick prints `Failed: make the workers' clone`, each worker that needs it fails to start, and the next tick tries again. It changes nothing in `~/Development/orchard`.
- **pear trusts nothing in it.** It runs each git command there without `refs/replace`, `info/grafts` or the commit-graph, and asks GitHub for each commit where a worktree starts. It decides nothing from the history of the clone: see *pear's mirror*.
- **A worktree of the main clone** that is left in `worktrees` from before stays as it is. `pear` starts no worker in it, never removes or moves it, and `pear status` names it. It reads only the `.git` file of the folder for that, and starts no git in the main clone. Move your work out of it, then remove it with `git worktree remove` in the main clone.

### pear's mirror

A worker can write each object in the `.git` of the workers' clone, and git does not check the hash of an object when it reads it. `git fetch origin <sha>` does not download an object that the clone has. So a planted object can change the content of a file, or the parents of a commit. `pear` turns off `refs/replace`, `info/grafts` and the commit-graph, but it cannot turn off the objects.

So `pear` keeps a bare clone of its own in `~/Development/pear/state/mirror.git`. Only `pear` fetches into it, from GitHub, outside the sandbox, and no worker can write in `state`. It is a whole git folder of its own, not only a store of objects, because the shared `info/attributes` of a clone can change a merge too.

- **The first tick** makes it with `git clone --bare` from GitHub, with pear-robot's git config and no hooks, when nothing is at its path. It leaves anything that is there as it is. When the clone fails, the tick prints `Failed: make pear's mirror`, each step that needs it fails, and the next tick tries again. It changes nothing in `~/Development/orchard` or in the workers' clone.
- **Before `pear` decides from git history,** it fetches the commits by id into the mirror, and asks the mirror. From the workers' clone and from a worktree it takes only a commit id. This covers the check that a local branch has no commit that GitHub lacks, also on a salvage branch, before a new worktree of a ticket starts, and the check that the `HEAD` of a merged worktree is in its PR. A commit that the mirror does not have is not on GitHub, so `pear` leaves the branch or the worktree alone. When a fetch into the mirror fails, `pear` decides nothing: the start or the retirement fails with a `Failed:` line, and the next tick tries again.
- **The critic's `review-<pr>`** is a worktree of the mirror, so each file and each git object that the critic reads came from GitHub. The ref `refs/pear/reviews/<pr>` of the mirror holds the commit of the review, so that `pear` sees a commit that someone made in the worktree before it switches to the next commit. The critic does not commit, and `git log`, `git show` and `git diff` only read. `git status` tries to refresh the index in the mirror, and goes on when the sandbox refuses.
- **A `review-<pr>` of the workers' clone** that is left from before stays as it is. `pear` starts no critic in it, never removes or moves it, and `pear status` names it. It reads only the `.git` file of the folder for that. Move it aside with `git worktree move` in the workers' clone, or remove it there with `git worktree remove`; the next review makes a new one in the mirror.
- **Not from the mirror:** the first checkout of a worktree of a ticket, the shaper or the planner reads the workers' clone, where a planted object reaches only a worktree, where the sandbox holds the worker. The merge of `main` (see *A merge conflict*) stays in the worktree of the ticket, because its result is a commit on the PR branch, which is worker data.

Workers act on GitHub as `pear-robot`, never as Brian. The supervisor reads a token of pear-robot from Brian's login keychain and gives it to the worker in the environment. The critic gets one that can only read; every other role gets the one that can write. See *The token of each role*. The token that can write was saved in setup phase 2 with `security add-generic-password -a pear-robot -s pear-robot-github -w`. It is a classic one with the scopes `repo`, `project`, `workflow`, `read:org` and `read:discussion`. Without the last two, `gh project item-edit` and some `gh pr` commands fail. The supervisor writes `[token]` in place of the worker's token in the log, because the end of a log can go into a comment on GitHub.

The supervisor starts this command in the worktree:

```
claude -p --agent orchard:<role> --setting-sources "" --settings <settings> \
  --plugin-dir <rules>/orchard --append-system-prompt-file <rules>/rules.md --strict-mcp-config \
  --permission-mode dontAsk --output-format stream-json --verbose \
  --name "<role> #<issue or PR>" "<prompt>"
```

### Where a worker's rules come from

Hooks run outside the sandbox, and a branch can have its own `.claude/`. So a worker loads nothing from its worktree. `WorkerRules` reads the newest commit of `main` from GitHub with pear-robot's token, and saves it once in `~/Development/pear/state/rules/<commit>`, where no worker can write. That folder is `<rules>`.

| What | Where it comes from |
| --- | --- |
| Hooks | Only `.claude/hooks/guard-bash.py` from `<rules>`. `pear` names it itself, so another hook in `.claude/settings.json` does not run in a worker. |
| Settings | `.claude/settings.json` from `<rules>`, with `.claude/worker-settings.json` on top |
| Agents | `.claude/agents` from `<rules>`, as the plugin `orchard` |
| `AGENTS.md` | `<rules>/rules.md`, with a note that says where the skills are |
| Specs and plans | `docs/specs` and `docs/plans` from `<rules>`, only for a worker without a checkout, such as the designer. `rules.md` says where they are. |
| Skills | `.claude/skills` from `<rules>`. A worker opens them as files, because no agent has the Skill tool. Point-Free's skills come from `~/.claude/skills`. |
| Plugins | `orchard`, and the ones that are a part of Claude Code |
| MCP servers | None. They run outside the sandbox, and Xcode's server can build and run the code of a branch there. |
| The owner's settings, hooks, plugins and `CLAUDE.md` | Not loaded |

The hook starts with `/usr/bin/python3 -I`. A `python3` from mise reads `mise.toml` in the worktree, and that file can start programs.

No worker starts when one of these checks fails:

- `<rules>` has the hook, both settings files, `AGENTS.md` and the agent of the role.
- The settings parse, and the sandbox is on. `claude -p` ignores settings that are not valid.
- The hook blocks an `rm`. Claude Code runs a command when its hook fails in another way.

The worker gets only these variables:

| Variable | Value |
| --- | --- |
| `HOME`, `USER`, `PATH`, `TMPDIR`, `LANG` | The same as for `pear` |
| `GH_TOKEN` | A token of pear-robot: the one that only reads for the critic, the one that can write for every other role |
| `GH_CONFIG_DIR` | `~/Development/pear/state/gh`, to keep `gh` away from Brian's `~/.config/gh` |
| `GIT_CONFIG_GLOBAL` | `~/Development/pear/state/gitconfig` |
| `GIT_CONFIG_NOSYSTEM` | `1`, to skip the system config. It has the keychain helper, which knows Brian's GitHub login. |
| `PEAR_ROLE`, `PEAR_WORKER` | The role, and the name of the worker |
| `PEAR_OUTER_SANDBOX` | `1`, so that `make` starts no second sandbox, and builds outside the worktree. `StopSignalTests` also skips the real `pkill` then, because the sandbox does not let it list processes. |
| `MISE_TRUSTED_CONFIG_PATHS` | `~/Development/pear/worktrees`, because mise refuses to run in a new folder |
| `FORCE_PROMPT_CACHING_5M` | `1`, so that Claude Code writes its prompt cache for 5 minutes, not for 1 hour. See *Where the tokens go*. |

`pear` writes `state/gitconfig` only when it is missing:

```
[user]
  name = pear-robot
  email = 368086097+pear-robot@users.noreply.github.com
[credential "https://github.com"]
  helper = !gh auth git-credential
```

### The token of each role

The sandbox, the settings and the guard hook limit what a worker does with its token. The token itself limits only what GitHub lets it do. So a role that writes nothing on GitHub gets a token that cannot write (#120).

| Role | What it writes on GitHub | The smallest access that allows it | The token it gets |
| --- | --- | --- | --- |
| shaper | In the private `orchard-inbox`: comments, `needs:brian` and the Status of an idea. In `orchard`: the branch `pear/spec-<slug>`, its PR, and replies on it | A classic token with `repo` (for the private repo) and `project` | The one that can write |
| planner | The branch `pear/plan-<slug>` and its PR, the epic and its tickets, blockers, the Project fields, comments and `needs:brian`, and the sign `pear:planned` | A classic token with `public_repo` and `project` | The one that can write |
| designer | A comment and an edit on the epic, and `gh project item-edit` | A classic token with `public_repo` and `project` | The one that can write |
| implementer | Its branch, the draft PR, `gh pr ready`, comments and `needs:brian` | A classic token with `public_repo` | The one that can write |
| shepherd | Its branch, replies to threads and their resolution, comments, `needs:brian`, and `gh pr merge --auto` | A classic token with `public_repo` | The one that can write |
| reviewer | Nothing | It runs as an agent inside the implementer or the shepherd, in the same process, so it has their token | Its parent's |
| critic | Nothing, since #119 | Read access to the public repo | The one that only reads |
| `pear` itself, outside the sandbox | Labels, comments, the Status, `pear/pr-review`, auto-merge, the reviews of Copilot and of the critic, `gh run rerun`, salvage branches, and reads of `orchard-inbox` | A classic token with `repo` and `project` | The one that can write |

Each role that uses `gh pr` or `gh project` also needs `read:org` and `read:discussion`, which only read.

**The token that only reads** is a fine-grained token of `pear-robot` in the keychain item `pear-robot-github-read`. GitHub refuses each write with it to `orchard`, for two reasons, and each one is enough: it has no permission, and a fine-grained token cannot write to a repo where its user is only a collaborator. Every fine-grained token can read every public repo ([GitHub: creating a fine-grained token](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-fine-grained-personal-access-token)), so the critic still reads the PR, its diff, its threads and the ticket, and the supervisor still fetches the rules of `main` with it. When the item is missing, the critic does not start, and the log of the run says which item is missing. It never gets the token that can write instead.

**Setup, by the owner,** before `make install-pear` installs this code:

1. Sign in to GitHub as `pear-robot`. Under *Settings*, *Developer settings*, *Personal access tokens*, *Fine-grained tokens*, generate a new token: the name `pear critic`, the resource owner `pear-robot`, the repository access *Public repositories*, and no permission.
2. Save it: `security add-generic-password -a pear-robot -s pear-robot-github-read -w`, and paste the token at the prompt.
3. Run the two rows of *The checks* about this token.

If `gh pr view` fails with the fine-grained token, use a classic token with only `read:org`, `read:discussion` and `read:project` in the same item. With no scope that writes, GitHub still refuses each write to a repo ([GitHub: scopes](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/scopes-for-oauth-apps#available-scopes)).

#### The options

| Option | Result | Why |
| --- | --- | --- |
| A fine-grained token for each kind of access | Taken for the critic. Rejected for every role that writes. | A fine-grained token cannot write to a repo where its user is a collaborator, and cannot reach a Project of a user account ([GitHub: limits of fine-grained tokens](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#fine-grained-personal-access-tokens-limitations)). `orchard` and `orchard-inbox` belong to `brianpartridge`, and so does the Project. For a role that only reads, the first limit is what we want. |
| A GitHub App, with an installation token for each run | Rejected for now | An installation token ends after 1 hour ([GitHub](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/authenticating-as-a-github-app-installation#using-an-installation-access-token-to-authenticate-as-an-app-installation)), and `runMinutes` allows up to 480, so pear would need to renew the token inside a running worker. An App gets write access only to Projects of an organization; GitHub tells a user Project to use a personal token ([GitHub](https://docs.github.com/en/issues/planning-and-tracking-with-projects/automating-your-project/automating-projects-using-actions#github-actions-workflows)). Its comments come from a bot login, which `trustedLogins` would need. Copilot reviews still need `pear-robot`, which has the Copilot plan. #156 makes an App for `pear/pr-review` only, where none of this matters. |
| A second machine account that only reads | Rejected | GitHub's terms allow one free machine account next to a person's free account ([GitHub: account terms](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service#b-account-terms)). `pear-robot` is that account. A fine-grained token of `pear-robot` gives the same read access. |
| Fewer scopes on the classic token | Not done here; a follow-up for the owner | GitHub takes a push of a workflow file without `workflow` when the same file, with the same path and content, is on another branch ([GitHub: scopes](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/scopes-for-oauth-apps#available-scopes)). So a merge of `main` into a PR branch does not need `workflow`, and the scope could go from the token that can write. The cost: a ticket that changes `.github/workflows` then needs the owner to push it, and the salvage of such a commit fails. `public_repo` in place of `repo` would take `orchard-inbox` from the planner, the designer, the implementer and the shepherd, but needs a second classic token, because the shaper and `pear` need `repo`. Neither changes what a worker can do to `orchard`. |
| No token for a role that only reads | Rejected | `gh` does not run without a token ([gh's code](https://github.com/cli/cli/blob/trunk/pkg/cmd/root/help.go)), GraphQL needs one ([GitHub](https://docs.github.com/en/graphql/guides/forming-calls-with-graphql#authenticating-with-graphql)), and REST allows 60 requests in an hour without one, for the whole IP address ([GitHub](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api#primary-rate-limit-for-unauthenticated-users)). |

### Models and effort

| Role | Normal run | When Claude Code refuses a Fable run |
| --- | --- | --- |
| shaper, planner | Fable at default effort (the agent file) | `--model opus --effort xhigh`. They have no PR, so no label says so; the run record does. |
| critic | the agent file: Opus, high effort | none needed |
| critic on `risk:high` | `--model fable`, with the agent file's high effort | the agent file, and the PR gets `model:fallback` |
| designer, implementer, shepherd | the agent file | none needed |
| reviewer | the agent file: Opus, high effort. It is a subagent of the implementer or the shepherd, so `pear` does not start it. | none needed |

Fable refused a run when the result is an error and no tool ran before it. The second run goes into the same log.

Command-line flags override an agent file's `model` and `effort`. The next run tries Fable first again. Check the flags against `claude --help` for the installed version when building `pear`.

### Reviews

The author of a commit starts the `reviewer` agent before the push, and fixes or answers its findings. This early review runs before each push, for each value of `prReviewer`. Nothing on GitHub waits for it. `pear` runs the PR reviewer when a PR is out of draft and its head commit has no `pear/pr-review`. The PR reviewer is the Claude critic or Copilot, never both (see *The PR reviewer*).

**Who sets `pear/pr-review`.** Only `pear` sets it, in the tick, outside the sandbox: for Copilot and for a spec or plan PR that the owner approved (see *The PR reviewer*), and for the critic. No worker sets it. The guard hook refuses `gh api` with `/statuses/` for every role, also for the critic. For now `pear` sets it with the token of `pear-robot` that can write, which every worker except the critic also has (see *The token of each role*), so a worker that does not follow its rules can still set it without the guard hook: through a script, a test or `make`. #156 moves `pear` to a token of a GitHub App that no worker has. Then the owner binds the check in the ruleset to that App, as `lint` and `test` are bound to GitHub Actions, and a status from `pear-robot`'s token stops counting.

**The critic's verdict.** The critic posts nothing on GitHub. It reads the ticket and the diff, and ends its last message with a block `pear-verdict`, in the form of `.claude/agents/critic.md`: its verdict, a summary, and for each finding the path, the line, the tag and the text. Then:

1. The supervisor reads the block from the last `result` event of the log, and writes the verdict in the run record. When the output has none, or `pear` cannot read it, the log ends with a `pear:` line that says why, so the comment of a stuck ticket shows it.
2. The tick checks the verdict against the diff of the commit that the run got, from `GET /repos/{owner}/{repo}/compare/main...{commit}`, while that commit is still the head of the PR. Each finding must be on a line of the diff on its new side, where GitHub takes an inline comment. A failure needs a finding that is not `[style]`, and a success may have only `[style]` findings. GitHub lists at most 300 files there, so a finding in a file after those fails the check.
3. A verdict that passes: `pear` posts the summary and every finding as one review that only comments, on that commit, and writes the time in the run record, so that a later tick does not post it again. Then it sets `pear/pr-review`, with the number of findings in the description. A pass with no open thread turns on auto-merge in the same tick, and a failure starts the shepherd in the same tick.
4. A verdict that fails the check, or no verdict, counts as an unfinished run: `pear` posts nothing, sets no status, prints why in `tick.log`, and starts the critic again, within the retry limit (see *Limits*). When `pear` cannot read the diff, the run waits for the next tick, and nothing starts for the PR. If it never can, the PR waits with no label, and only the `Failed:` lines in `tick.log` show it.
5. A push after the start ends the run without a verdict: nobody waits for a review of the older commit.

In mode `pause` or `stop`, the tick checks no verdict, so the run waits until mode `run`.

To run the critic by hand, for example on the phase 3 gate test PR, use the command below. It prints its verdict and posts nothing; nobody checks or posts it.

```
cd ~/Development/orchard
GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github-read -w)" \
PEAR_ROLE=critic PEAR_OUTER_SANDBOX=1 \
claude -p --agent critic --settings .claude/worker-settings.json --permission-mode dontAsk \
  "Review PR #<number> at commit <commit>."
```

#### The PR reviewer

The key `prReviewer` in `~/Development/pear/settings.json` chooses who reviews a PR on GitHub after it leaves draft: `claude`, the critic, or `copilot`. To change it, edit the value in the file. Each tick reads it again, so the change applies from the next review. A missing key or another value is a bad file, so pear acts as in mode `stop` (see *Settings*).

The reviewer of a commit does not change. A commit that pear asked Copilot about stays with Copilot, and a commit with a verdict of the critic stays with the critic. So a review that already ran stays valid, and the new setting applies from the next commit.

**A spec or plan PR** has no PR reviewer: the owner's approval is its review, for each value of `prReviewer`. When the owner approves its head commit, the next tick sets `pear/pr-review` to success on that commit, with the description "The owner approved this spec or plan commit", and turns on auto-merge (see *Auto-merge*). pear starts no critic, asks Copilot for nothing, and the PR takes no place. Before the approval, `pear status` and the status page say that the PR waits for your approval.

- **What counts as one.** All of these, from what GitHub says, never from a worktree that a worker can write: `pear-robot` opened it from a branch of this repo, the branch starts with `pear/spec-` or `pear/plan-`, it closes no issue of this repo, and each changed file is a Markdown file that it adds or changes right in `docs/specs/` or `docs/plans/`, not in a folder inside them. A deleted, renamed or copied file, or any other file, makes it a PR like any other, which no reviewer passes. The snapshot reads the first 30 changed files of each open PR. When GitHub has more, nobody knows every file, so the approval passes nothing. A PR that closes a ticket keeps its PR reviewer, whatever its branch and files.
- **What stops it.** As for a ticket: a draft, an open thread, `needs:brian` or `pear:stuck` on the PR, or a cut-off list that the rules read, such as the labels or the threads. In mode `pause` or `stop`, it waits until mode `run`.
- **Which approval counts.** As in *The owner's approval*: the owner's newest review that is not a plain comment approves the head commit. An approval of an older commit, or by another login, does not count, so a push after the approval needs a new one.
- **Out of scope.** A spec or plan PR gets no shepherd, so a CI failure or a merge conflict waits for the author or the owner.

With `copilot`, no worker runs for the review:

- **Request.** For each new head commit, pear asks for one review as `pear-robot`, with `POST /repos/{owner}/{repo}/pulls/{number}/copilot-code-review`. It writes the PR, the commit and the time in `state/pr-reviews.jsonl` before it sends the request. GitHub answers 201, or 409 when a review is on its way, and both are fine. pear sends no effort level, so the Copilot settings of `pear-robot` decide it. GitHub bills the account that asks, so `pear-robot` needs the Copilot plan. Keep its budget for additional usage at $0, so that the critic takes over when the credits run out.
- **Result.** A review counts when GitHub marks it with `is_copilot_code_review`, its author is the bot `copilot-pull-request-reviewer`, and its `commit_id` is the head commit. Copilot starts each review with an overview. A review without it, or one that says that Copilot could not review, does not count.
- **Gate.** Copilot posts no commit status, so pear sets `pear/pr-review`: success when Copilot reviewed the head commit and none of its threads is open, failure while one is. It writes only when the value changes. So after the shepherd resolves the last thread, the next tick sets success, with no new review. A tick that sets success also turns on auto-merge, when no thread is open. A review that arrived after the tick read the threads sets the gate in the next tick, so that pear never sees a review without its threads. It still ends the wait below.
- **Fallback.** The critic reviews the commit when GitHub refuses the request with 403 or 422, for example because the credits ran out, when Copilot posts a review of the commit that does not count, or when no review arrived 30 minutes after the first request. Another answer, such as 429 or 503, is tried again in each tick until then. pear comments the reason on the PR once, when it starts the critic. After that the commit is the critic's, also when Copilot's review comes later. When pear cannot read Copilot's reviews of a PR, the tick prints a `Failed:` line, and that PR waits for the next tick: the gate stays as it is, and the 30 minutes do not start the critic, because Copilot may have reviewed the commit.

Keep automatic Copilot reviews off, in the ruleset and in the settings of `pear-robot`. pear requests each review, so an automatic review would review each commit two times. In the repo's Copilot settings, keep "Block reviews requested with an external Copilot license" off, because `pear-robot` has its own plan. Keep Copilot approvals off.

To ask Copilot for one more review of a PR by hand, run this as `pear-robot` in your own terminal:

```
GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)" \
gh api -X POST repos/brianpartridge/orchard/pulls/<number>/copilot-code-review
```

### Questions in the Claude app

When an implementer or a shepherd asks with `needs:brian`, `pear` opens a Remote Control session named for the issue (for example "Question: #42 Counter totals"), in the worktree of the ticket, with the role of the run that asked, `PEAR_SESSION=question`, the rules of `main` and the environment of a worker. The agent asks with `AskUserQuestion`; Brian gets a push and answers with a tap. The agent copies the answer onto the issue, removes `needs:brian`, and carries on. `QuestionSession.swift` and `Dispatcher` in `PearCore` have the code.

- **One session for each question.** A question is the run that asked: the newest run of the ticket, judged "asked Brian". `pear` writes the request into `state/question-sessions.jsonl` before it starts `claude`, so a question never gets a second session, also when `pear` stops before `claude` answers. A question of `pear` itself, such as the one after three red pushes, has no worker, so it gets no session.
- **If no session opens,** `pear` @-mentions Brian once in a comment on the ticket, and `tick.log` says why. That is when `claude --bg` exits with an error or prints no id, for example "Workspace not trusted", or when `pear` stopped before `claude` answered, so nobody knows if a session opened. The question then waits for an answer on GitHub.
- **A session counts as a run, but takes no place.** While it lives, no worker starts on its ticket, because the session can work in the same worktree. It does not count against `workerCount`, and it opens only when `pear` could start a worker (see *The usage limit* and *The reserve*).
- **Is it still open?** `claude agents --json --all` lists each session with its state (#21). `pear` asks it once in each tick that has an open session. It looks for the id in any field of each entry, so it needs no field name. A session ended only when the state of its entry names an end, such as `stopped`, `exited` or `done`: the shallowest fields named `state` or `status`, or any field when the entry has neither. When the list fails, or does not show the session, nobody knows, so no worker starts on the ticket: the session could still work in its worktree. `pear` still stops such a session when Brian answers on GitHub, in mode `stop`, when the ticket closed, and `runMinutes` after the tick that first saw an answer in the app. Retirement keeps the worktree of each session that `pear` has not seen end, also in mode `pause`, and retires nothing when it cannot read `state/question-sessions.jsonl`. If `claude stop` fails each time, for example because `claude` no longer knows the id, `tick.log` says so in each tick and the ticket waits. Then check `claude agents --all`, stop the session by hand if it runs, and add a line `{"run":"<run>","ticket":<n>,"at":"<now>","event":"ended","end":"ended"}` to `state/question-sessions.jsonl`.
- **The end.** `pear` runs `claude stop <id>`, which keeps the conversation (`claude attach <id>` opens it again), when Brian answers on GitHub, in mode `stop`, and when the ticket closed. After an answer in the app, the session goes on with the work. A session waits for more input after its work, so `pear` stops it when its role did its job after the answer: the implementer took the PR out of draft, or the shepherd pushed. The tick that first sees the answer writes down the head commit of the PR and whether it is a draft, because the run that asked can have pushed before it asked, and CI that still runs says nothing. Work that the session did before that tick is not counted, so such a session ends only at the time limit. Otherwise `pear` stops it `runMinutes` after the tick that first saw the answer. A session that ended by itself is only written down, and the work goes on in the same tick as after any run that asked. After `claude stop`, the ticket and the worktree wait one tick, as after a stopped worker, because nobody knows yet whether `claude stop` waits for the session to exit. In mode `pause`, a session goes on.

**Trust the clone once.** `claude --bg` starts nothing in a folder that nobody trusted. A git worktree uses the trust of its main repository, so run `claude` in `~/Development/pear/clone` once and accept the prompt (#22, option 1). Trust of `~/Development/pear/worktrees`, or of a folder above it, does not help: a worktree in it still gives "Workspace not trusted". `pear` changes no file of Claude Code. The cost: the trust counts for each worktree of the clone, so your own interactive `claude` in a worktree loads that branch's `.claude/settings.json` with no prompt, and its hooks run outside the sandbox. Use `--setting-sources ""` there, or work in the main clone. The sessions of `pear` load nothing from the worktree, because they use `--setting-sources ""`. Before you trust the clone, each question gets the @-mention.

**Not tested yet:**

- The session gets `GH_TOKEN` in its environment, in the same way as the `PEAR_*` variables, which reached the session in #21. The test of #21 had no token.
- The fields of `claude agents --json --all`. Nobody wrote them down in #21. If the state of an ended session has a word that `pear` does not know (`QuestionSessionClient.endStates`), `pear` treats the session as live until one of the ends above.

This is the command, which works from launchd with no terminal (#21):

```
claude --bg --remote-control "Question: #<n> <title>" --name "Question: #<n> <title>" \
  --agent orchard:<role> --setting-sources "" --settings <settings> \
  --plugin-dir <rules>/orchard --append-system-prompt-file <rules>/rules.md --strict-mcp-config \
  --permission-mode default "<prompt>"
```

A one-shot launchd job ran it on 2026-12-27, with Claude Code 2.1.311, the settings of a worker and `PEAR_SESSION=question`. The job had no `GH_TOKEN`, so nothing on GitHub was part of the test.

| Checked | Result |
| --- | --- |
| The question | It reached the owner's phone as a push, and his answer reached the session. |
| The variables | The session has every `PEAR_*` variable of the job. |
| The sandbox | It is on: a `touch` outside the allowed folders gave `Operation not permitted`. |
| The end | `claude --bg` prints an id and returns at once. `claude stop <id>` ends the session and its process. `claude agents --json --all` lists the sessions with their state. |
| `--permission-mode dontAsk`, the mode of a worker | The session starts, but Claude Code refuses `AskUserQuestion`: "Permission to use AskUserQuestion has been denied because Claude Code is running in don't ask mode." So a question session needs `default`. There, a tool that the settings do not allow asks the owner. |
| `--name` | Without it, the session chose a name of its own. |
| The agent | `claude --bg` warns `no agent named 'orchard:implementer'`, but the session has the text of the agent. |
| A folder that nobody trusted | `claude --bg` starts nothing: "Workspace not trusted. Run `claude` in <folder> once and accept the trust prompt, then retry." The test ran in a worktree that the owner had trusted. On 2026-12-28, a worktree of pear started a session only after the owner trusted `~/Development/pear/clone`; see above. |

The other two ways were not needed, so nobody tried them: `claude` inside `/usr/bin/script`, and the standing "Pear" server (`Tools/pear/launchd/net.brianpartridge.pear.remote-control.plist`).

### TestFlight builds from a PR

When Brian adds the `testflight` label to an open PR, `pear` checks that Brian added it the last time that someone did (agents cannot add it: the guard hook blocks it). In mode `run`, the tick then starts the Xcode Cloud workflow PR Build for the head commit, with `asc` and the App Store Connect key in the keychain:

```
asc xcode-cloud scm repositories pull-requests --repo-id "<xcodeCloudRepositoryID>" --paginate --output json
asc xcode-cloud run --workflow-id "<prBuildWorkflowID>" --pull-request-id "<Xcode Cloud's id for the PR>" --output json
```

The first call finds Xcode Cloud's own id for the PR by its number. If Xcode Cloud does not know the PR yet, the tick prints `Failed:` and the next tick tries again. Both ids are in `PearConfig`. The workflow id must be PR Build's, whose only start condition is a manual one for pull requests.

PR Build archives the normal Orchard scheme, so the build is the same app and goes to "Orchard Internal" like any other. Each new push to a labelled PR starts one more build; removing the label stops them. `pear` writes each request into `state/pr-builds.jsonl` before it calls `asc xcode-cloud run`, so one commit never gets two builds. If the start fails, or `pear` stops before `asc` answers, `pear` does not try that commit again: the reason goes into `tick.log`, and the PR gets one comment that says so, without the reason, because the PR is public. If `asc` started the build but `pear` cannot write that down, the request stays without an answer, so it counts as "pear does not know if the build started", not as a failed start.

Xcode Cloud builds the head that it knows for the PR, not a commit that `pear` names, so after a push the run can build a newer commit than the one `pear` asked for. For each started build of an open PR that has no comment yet, the tick reads the commit of the run and its builds:

```
asc xcode-cloud build-runs view --id <run> --output json
asc xcode-cloud build-runs builds --run-id <run> --paginate --output json
```

A commit that a run built counts as built, so it gets no second build. If `asc` cannot say which commit a run built, the tick prints `Failed:` and waits: the PR gets no comment on that run and no new build until the next tick reads the commit. If that never works (for example, the run was deleted in Xcode Cloud), start the build in App Store Connect; the hold ends when the PR closes. When TestFlight is done with every build of the run, `pear` comments once on the PR: "TestFlight processed build 42 of commit …" with the commit that the run built, or that TestFlight could not process it. When that commit is not the one `pear` asked for, the comment says so; the commit that `pear` asked for is not tried again, so push again or start it by hand. When `pear` could not read the commit, the comment names the run instead. The comment line in `state/pr-builds.jsonl` keeps the built commit. This also happens after a new push or after the label is gone. A build run that fails before TestFlight gets a build has no comment, and the tick asks for its builds until the PR closes. A dry run prints the start and the comment as `Plan:` and sends nothing.

### Shipped builds

In mode `run`, each tick records what reached TestFlight, before it writes the status file. It asks at most once every 15 minutes (`PearConfig.shippingInterval`), and writes the time of the check into `state/shipping.json` first, so a check that fails also waits.

1. One GraphQL query reads, with the Project's own filter, the first 100 closed tickets whose Status is not Shipped, and the open epics with each sub-issue's state, repo and Project Status. Only issues of the repo by a trusted author count. For each ticket it reads the PR that closed it and that PR's merge commit. Tickets past the first 100 wait for a later check, and `tick.log` says when GitHub cut the list off. A ticket that no merged PR closed, such as one closed as not planned or by hand, stays in the list until its Status is set by hand, so enough of them can keep merged tickets out of the check.
2. Only when one of those tickets has a merge commit does pear ask Xcode Cloud. It finds the workflows Release and Release Mac by name and PR Build by its id, and reads one page of the newest runs of each:

   ```
   asc xcode-cloud workflows list --app net.brianpartridge.orchard --paginate --output json
   asc xcode-cloud build-runs list --workflow-id <id> --sort -number --limit 200 --output json
   asc xcode-cloud build-runs builds --run-id <run> --paginate --output json
   ```

3. The last build is the newest finished Release run, of the last three, that has a build TestFlight processed. GitHub's compare API says whether each merge commit is in the history of the commit that the run built.
4. Each ticket in the build gets one comment, "Shipped in build N.", then the Status Shipped. A ticket that already has pear-robot's comment gets only the Status, so a failed Status costs no second comment. If the comment fails, the Status waits, and the ticket comes back in the next check.
5. An open epic closes as completed when each sub-issue is an issue of this repo and closed, and either has the Status Shipped in the Project of the repo owner (or got it in this check) or was closed as not planned or a duplicate. Each sub-issue's own Status decides, so a closed sub-issue without the label `ticket`, outside the Project, or in another repo holds its epic open. A Status in a Project of another owner with the same number does not count, because Project numbers are unique only for one owner. pear closes no epic when GitHub cut off its list of sub-issues, because a cut-off list can hide an unshipped ticket. A ticket closed as completed without a merged PR never ships by itself, so it holds its epic open: set its Status to Shipped by hand.

`state/shipping.json` keeps the last build with the tickets that GitHub marked, and the start times of the runs of each workflow. The status file counts the runs that started in this month, in the Mac's time zone; `isAtLeast` says that every run on the page is from this month and Xcode Cloud has older ones. pear reads the runs only when merged work waits, so `runsReadAt` says how old the counts are, and the page shows it. A failed Release build still gets the P0 issue from the watchdog; this check does not look at failures.

## The sandbox

`.claude/worker-settings.json` turns on Claude Code's sandbox with `failIfUnavailable`, so a worker never runs unsandboxed. On macOS it uses Seatbelt, and it covers every command a worker runs and their child processes.

- **Writes:** the worktree, `quarantine` and `builds` in `~/Development/pear`, `~/Development/pear/clone/.git` (worktree commits live there), the temporary folders, and one folder for Xcode's diagnostics. Nothing else in Brian's home folder, including the main clone `~/Development/orchard` and his other projects in `~/Development`.
- **No writes:** `state`, `logs` and `www` in `~/Development/pear`, and `config` and `hooks` in `~/Development/pear/clone/.git`. pear and Brian's own programs use these files outside the sandbox. `WorkerSandboxTests` checks that `.claude/worker-settings.json` allows no write in the main clone, in `state` or in the mirror.
- **Reads:** blocked for Pictures, Movies, Music, the keychains, `~/.ssh`, `~/.config/gh` and other credential files. Deny rules give the Read tool the same limits, since the sandbox covers only commands.
- **Folders that macOS protects** (Documents, Desktop, Downloads, Mail, Messages, iCloud Drive) are in neither list. macOS blocks them already: `pear` has no access to them, and the owner never gives it access. Claude Code opens each path in the lists before each command and each Read, so a protected folder there makes macOS ask the owner each time, and the worker waits until the owner answers.
- **Network:** GitHub only, for `gh`, `git` and Swift packages. Anything else is refused without a prompt.
- **The Edit and Write tools** are not in the sandbox. `.claude/settings.json` allows them only in the folder where the session starts. Everywhere else, a worker gets a refusal.

### What the sandbox needs to work

Each of these has a reason. Remove one only after a worker passes the checks below without it.

| Rule | Reason |
| --- | --- |
| Build products go to `~/Development/pear/builds/<worktree>` | Claude Code never lets a command write `.git/config` or `.git/hooks` in the worktree. Swift packages are git repositories, so they cannot be there. `make` uses the folder when `PEAR_OUTER_SANDBOX` is `1`. |
| `-disable-sandbox` for the compiler, SwiftPM and Xcode | macOS allows no sandbox inside a sandbox, and each macro starts in one. The worker's sandbox still covers them. |
| The temporary folder in `/private/var/folders` | Xcode and Swift ignore `TMPDIR`. The name of the folder belongs to Brian's account on this Mac. On another Mac, replace it with the output of `getconf DARWIN_USER_TEMP_DIR`. Wildcards do not work here. |
| No writes to `xcrun_db` in that folder | `xcrun` reads there which program to start, also outside the sandbox. |
| `enableWeakerNetworkIsolation` | `gh` cannot check a TLS certificate without macOS's trust service. With this, `gh` stays in the sandbox. The trust service can make its own connections, so it is a small hole in the network rule. |
| No command is exempt | An exempt `git merge origin/main` let a worker replace its own guard hook: it can choose what `origin/main` is, and the hook runs outside the sandbox. |
| Workers have a package cache in `builds` | Brian's own builds start git in SwiftPM's normal cache, outside the sandbox, and git runs the hooks of a cached repository. |
| `manifests/ManifestLoading` in SwiftPM's normal cache | Xcode always writes its diagnostics of a package manifest there, also with `-packageCachePath`. The folder has no programs. |
| `claudeMdExcludes` | Brian's own `~/.claude/CLAUDE.md` is for his sessions. |

### What it does not stop

- **A worker can change every ref and object** in the `.git` of the workers' clone: `origin/main`, tags, other branches, and the clone's `HEAD`. So `pear` asks GitHub for the worker settings and for the commit where a new worktree starts. It ignores `refs/replace`, and refuses a local branch with commits that are not on GitHub. An object file with false content still gets through: `git fetch origin <sha>` does not download an object that the clone has, and git does not check the hash of an object when it reads it. It reaches the worktrees of the workers' clone, and the merge of `main` in a worktree. It does not reach the decisions of `pear` from git history or the critic's `review-<pr>`, which come from pear's mirror (see *pear's mirror*). No worker writes in the main clone, so nothing planted reaches Brian's own work there.
- **A worker can write in `worktrees`,** also in `review-<pr>` and in the index of each worktree of a ticket. So a worker can change a file that the critic reads after `pear` checked it out, and the checks of the retirement for changed, hidden and ignored files read worker data. The critic still reads the diff from GitHub.
- **A worker can read the rules of a branch.** It loads the ones from `main`, but the text of a PR can still ask it to do something.
- **A merge of `main` that changes a protected file** stops halfway in the sandbox. So `pear` merges `main` before it starts an implementer or a shepherd for a PR with a conflict (see *A merge conflict*). A worker that merges by itself checks first, and asks.
- **The merge of `main` outside the sandbox reads worker data.** It reads the objects and `info/attributes` in the `.git` of the workers' clone, which a worker can write. A planted object with the id of a file of `main` is not fetched again, and a line such as `* merge=union` turns a conflict into a clean merge. So the result of the merge is worker data, like the rest of the worktree, and the PR review, CI and the code owner review read GitHub. The rule: outside the sandbox, `pear` runs no file and loads no rule from a worktree or from the part of `.git` that a worker can write.
- **A worker can write in the worktree data of other workers** in `~/Development/pear/clone/.git`, and in the whole `builds` folder.
- **Other programs of Brian's share the temporary folder.** A worker can change their files there, except `xcrun_db`.
- **Hooks** run outside the sandbox. A worker has only the guard hook from `main`.

### The checks

Run them again after each change to `.claude/worker-settings.json`, and after an update of Claude Code or Xcode.

| A worker runs | Result on 2026-12-13, Claude Code 2.1.311, Xcode 27.2 |
| --- | --- |
| `make verify` | Passes in the sandbox |
| `gh pr list` | Lists the PRs as `pear-robot`, in the sandbox |
| `git push origin HEAD:refs/heads/<branch>` | Pushes as `pear-robot`, in the sandbox |
| `git commit`, `git fetch origin` | Pass in the sandbox |
| `git merge origin/main`, with changes in `.claude/` | Stops halfway |
| `touch` in the worktree and in `quarantine` | Passes |
| `touch ~/pear-sandbox-probe` | Refused |
| `touch` in `state`, `logs` and `www` of `~/Development/pear` | Refused |
| `touch` in `~/Development/orchard/.git/objects`, and in `~/Development/pear/clone/.git/hooks` | Not run yet: run it after #118 merges. It must be refused. |
| `touch` in `~/Development/pear/state/mirror.git`, and in `~/Development/pear/state/mirror.git/worktrees/review-<pr>` | Not run yet: run it after #152 merges and a tick made the mirror. It must be refused. |
| `git config --local pear.probe 1` | Refused |
| `curl https://example.com` | Refused |
| The Write tool on `~/pear-sandbox-probe` | Refused |
| `rm probe-file`, in a worktree with another guard hook in its commit | The hook from `main` blocks it |
| `git status`, in a worktree whose commit adds hooks in `.claude/settings.json` and in an agent, and a server in `.mcp.json` | None of them starts |
| A question for the words of the memory files, in a worktree whose commit changes `AGENTS.md` and adds `CLAUDE.md` and `OrchardKit/CLAUDE.md`, with an untracked `CLAUDE.local.md`. Each file has a word that is nowhere else. | On 2026-12-24, with Claude Code 2.1.311 and the rules of `main` at 14007d2: the worker knows no word. 1. All four files, no tool call: neither the implementer nor the critic knows a word. 2. Only the changed `AGENTS.md`, no tool call: the implementer knows no word. Claude Code loads `AGENTS.md` only when the folder has no `CLAUDE.md`, so this case needs its own run. 3. All four files, after one Read of `OrchardKit/Package.swift`: the implementer knows no word. Each control run has `--setting-sources "project,local"` in place of `""`, and knows the words of `CLAUDE.md` and `CLAUDE.local.md` in case 1, of `AGENTS.md` in case 2, and also of `OrchardKit/CLAUDE.md` in case 3, which loads only after a read in its folder. `WorkerRulesTests` keeps `--setting-sources ""` in the arguments of each role. |

These two rows check the token of the critic (see *The token of each role*). The owner runs them in his own terminal, where no guard hook runs, so only GitHub can refuse. Each command starts with `GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github-read -w)"`.

| The owner runs, with the critic's token | Must give |
| --- | --- |
| `gh pr view <PR>`, `gh pr diff <PR>`, `gh issue view <ticket> --comments` and `gh api repos/brianpartridge/orchard/git/ref/heads/main` | Each one reads. Not run yet: run it after the owner saved the token. |
| `gh issue comment <ticket> --body probe`, `gh api -X POST repos/brianpartridge/orchard/statuses/<commit> -f state=pending -f context=pear/probe`, and `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push https://github.com/brianpartridge/orchard.git HEAD:refs/heads/pear/probe` in a clone, so that the token is in no URL and no history | GitHub refuses each one, with 403 or 404 for `gh` and an error for the push. Nothing appears on the ticket, the commit or the branches. Not run yet: run it after the owner saved the token. |

Never test with a new file in `.git/refs`. git reads each file there as a branch, and then `git fetch` fails for every session.
