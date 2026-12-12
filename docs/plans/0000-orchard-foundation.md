# Plan 0000: Orchard foundation (Milestone 0)

- **Spec:** `docs/specs/0000-orchard-and-pear-programming.md`. This milestone has no spec of its own.
- **Design needed:** yes, visual score 4. Counter and Quotes screens only. See *Design*.
- **New dependencies:** seven packages that we add directly. See *New dependencies*.
- **CloudKit container:** None. No applet syncs in version 1.

This plan has 49 tickets. Brian starts tickets 1 to 8 by hand. After tickets 7 and 8, `pear tick` starts the rest, except tickets 14 and 39, which Brian also starts.

## Decisions

Brian made these decisions on 2026-12-12.

1. **The design gate stays.** Wireframes are required for the Counter and Quotes screens. Only tickets 37, 38, 46, 47 and 48 start in Design. The launcher, Settings and Data screens are not drawn.
2. **Pear comes first.** The order is the app skeleton, then the dispatcher, then everything else.
3. **Xcode is 27.2.** Ticket 1 carries the `.xcode-version` change.
4. **The code-owner gate is on.** A PR that changes a code-owned path needs Brian's approval.
5. **pear may remove a merged ticket's worktree.** It uses plain `git worktree remove`, only when the PR merged and the worktree is clean and pushed. Git itself refuses when a file is changed or untracked. pear must check the merge and the push itself.
6. **A push removes earlier approvals.** "Dismiss stale pull request approvals when new commits are pushed" is on in the `main` ruleset. So Brian approves a code-owned PR after its last push.
7. **An applet owns its database.** Database lifecycle, migrations, backup and recovery are the applet's concern. The shell has no code for them. They are principles that each applet follows, in the `applet-persistence` skill and section 2 of the spec. This PR changes both.
8. **One `Package.swift` and one `Package.resolved`.** Both are in `OrchardKit`. `pear` is a target in that package, not a package of its own.
9. **The PR reviewer is a setting.** Copilot is a trial, so that a different agent reviews Claude's work. The repo variable `PEAR_PR_REVIEWER` is `claude` or `copilot`. Ticket 49 builds it. Until then pear uses the critic. When Copilot's credits run out, the critic takes over.
10. **Every Claude review runs at high effort.** This is true for the reviewer and the critic, on Opus and on Fable.

## Approach

### Shape

The app is one thin target and one local package, `OrchardKit`. The dispatcher `pear` is a Mac command-line tool in the same package. It shares no module with the app, so work on the two can run at the same time.

Tickets 1 to 3 make CI, the app and the package real. Then the bootstrap has two branches. Ticket 8 proves the worker sandbox. Tickets 4 to 7 make `pear tick` real. The handover needs both branches.

Module names in the ticket table are fixed words. `pear` compares them to find overlap: `App`, `AppletKit`, `Platform`, `DesignSystem`, `Shell`, `AppletRegistry`, `TestSupport`, `CounterApplet`, `QuotesApplet`, `pear`, `CI`, `AgentRules`. `CI` means `Makefile`, `Scripts/`, `.github/` and `ci_scripts/`.

### Build rules

- **Tools version 6.4.** Platforms are `.iOS(.v27)` and `.macOS(.v27)`. The GitHub runner is macOS 27, so host tests can run there.
- **Language mode.** Every module uses Swift 6 mode with complete checking and the `ExistentialAny` feature. No module uses main-actor default isolation. The installed pfw ComposableArchitecture skill has no 1.x build settings, so this plan sets them. TCA 1.26 itself builds in Swift 6 mode.
- **Warnings are errors** through `.treatAllWarnings(as: .error)` on each OrchardKit target and `SWIFT_TREAT_WARNINGS_AS_ERRORS` in the app's xcconfig. Do not pass `-warnings-as-errors` to `swift build`, because it also reaches the third-party packages.
- **Every OrchardKit module must compile for macOS,** because `swift test` builds the whole package on the host. `fullScreenCover`, `navigationBarTitleDisplayMode`, `.topBarTrailing`, `EditButton` and `.insetGrouped` do not exist there. Applets may not use platform checks. So an applet uses API that both platforms have, or a `DesignSystem` modifier from ticket 24.
- **Platform checks** in `Platform`, `DesignSystem` and `Shell` use `#if os(iOS)`. It is true for Mac Catalyst too. `BGTaskScheduler` does not exist on macOS, so it needs this check.
- **One test target per module.** Logic tests and snapshot tests share it. Snapshot files go in `Snapshots/` and start with `#if os(iOS)`. The `Orchard` test plan lists every package test target except `PearCoreTests`, which runs on the Mac host only. A ticket that adds a test target also adds it to `Orchard.xctestplan`.
- **Tests run one at a time.** `swift test` uses `--no-parallel`, and the test plans turn parallel runs off. `TestStore` changes one process-wide executor hook, and all package tests run in one process. Parallel suites would make random failures.
- **One lockfile.** The only real file is `OrchardKit/Package.resolved`. `swift test` reads it there. Xcode looks for its own copy in the workspace, so `Orchard.xcworkspace/xcshareddata/swiftpm/Package.resolved` is a relative link to the real file. This was tested with Xcode 27.2: Xcode reads and writes the real file, and keeps the link. `make lint` fails if a second `Package.swift` or a second real `Package.resolved` appears. Builds use only the resolved versions.
- **Strings** live in one `Localizable.xcstrings` per module with views. The package sets `defaultLocalization: "en"`.

### Macro trust

`swift build` and `swift test` do not ask for macro trust. `xcodebuild` does.

- **On the Mac mini,** Brian trusts the macros once in Xcode. Xcode saves one fingerprint per package version in `~/Library/org.swift.swiftpm/security/macros.json`. Every worktree uses that file. A package update changes the fingerprint, so Brian trusts it again. This matches the dependency gate, so the plan does not turn the check off on his Mac.
- **In CI,** `ci.yml` sets `XCODE_FLAGS="-skipMacroValidation -skipPackagePluginValidation"`. This is safe because Brian approves every `Package.resolved` change.
- **In Xcode Cloud,** `ci_scripts/ci_post_clone.sh` turns the check off for that machine.

### The AppletKit contract

Ticket 20 adds these types. Later tickets add a field only when they use it.

| Type | Shape |
| --- | --- |
| `AppletID` | A `String` wrapper. `init?(rawValue:)` accepts `[a-z][a-z0-9-]*` only. A string literal that breaks the rule calls `reportIssue`. |
| `AppletManifest` | `id`, `displayName: LocalizedStringResource`, `symbol: String`, `tint: Color`, `capabilities: [AppletCapability]`, `platforms: Set<AppletPlatform>` (default all three), `visibility: .visible` or `.hidden` |
| `AppletCapability` | `.localNotifications(budget: Int)`, `.backgroundRefresh(task: String)`. `.cloudSync` waits for the first applet that syncs. |
| `AppletSession<Root: View>` | `rootView: Root` and `open: (URLRequestData) -> Bool`. `false` means "link not recognised". |
| `Applet` | `@MainActor` protocol: `static var manifest`, `static func prepareDependencies(_:)` with an empty default, `static func makeSession() -> AppletSession<Root>` |
| `AnyApplet` | The same members, with the root view erased to `AnyView` once. `AppletRegistry.all` is `[AnyApplet]`. |
| `DeepLink` | `.launcher` or `.applet(AppletID, URLRequestData)`, with `init?(url:)` and `url`. The host is the applet id. The applet sees only path and query. |
| `AppletContext` | A `@DependencyClient` that an applet uses to talk to the shell. It starts with `id` and `reportUnrecognizedLink()`. Ticket 28 adds `requestNotificationPermission()`, `openSystemSettings()` and `setBadgeCount(_:)`. |

`AppletKit` cannot import `Platform`. So an applet gets its storage clients as dependencies, never through `AppletContext`.

### The Platform clients

Every client is a dependency with a live, a test and a preview value. The test value fails when a test uses it without an override.

| Dependency | Ticket | Contract |
| --- | --- | --- |
| `\.storageRoots` | 3 | `applicationSupport`, `caches`, `temporary`. Only the live value asks `FileManager`. Tests use a new temporary directory. |
| `\.appletFiles` | 21 | `read`, `write`, `list`, `moveAside`, and `url(for:)` for a library that needs a file path, such as SQLite. Paths are relative. An absolute path or `..` throws. A write goes to a temporary name, then a rename. The old file moves to quarantine first. |
| `Quarantine` | 21 | Moves `Applets/<id>/` to `Quarantine/<id>/<timestamp>/data/` and writes `reason.json` beside `data/` |
| `\.keyValueStore` | 22 | Codable values in the suite `net.brianpartridge.orchard.applet.<id>`. An undecodable value moves to `__quarantine.<key>.<timestamp>`. |
| `\.defaultAppStorage` | 22 | Sharing's own dependency, set to the same suite. Its keys may not contain a full stop, so `settings.v1` keys use `keyValueStore`. |
| `\.keychain` | 22 | Service `net.brianpartridge.orchard.applet.<id>`, after first unlock, this device only |
| `\.notifications` | 23 | `schedule`, `pending`, `delivered`, `cancel(ids:)`, `cancelAll()`. Ids get the prefix `<id>.`. No other call exists. |
| `\.appletLogger` | 22 | `os.Logger` with the bundle id as subsystem and the applet id as category |

`UNUserNotificationCenter.current()` crashes in a host test process. So each system service sits behind a small struct of closures, and host tests use an in-memory version.

### How an applet opens

`Shell`'s `AppletHost` opens an applet the first time something asks for it in a process: the launcher, a link, a notification or a background task. App launch never does this. The steps are:

1. Create the sandbox directory.
2. Make the applet's dependency scope with the clients in the table above.
3. Call the applet's `prepareDependencies(_:)` once, inside that scope. The applet adds its own dependencies here. The host keeps the result for this process.
4. Call `makeSession()` inside the scope.

An applet with a database opens it in step 3 and sets `\.defaultDatabase`. So a screen and a background refresh share one connection. The shell does not know that a database exists. `prepareDependencies(_:)` cannot throw. An applet that cannot open its database keeps that fact in a dependency of its own, and its root shows its own message.

TCA stores keep the dependencies from their creation. So `@FetchAll` and `@Shared` state is created in reducers or in `makeSession()`, never in a view.

### How Counter and Quotes keep data

Both applets follow the `applet-persistence` skill in their own modules. Both ship schema version 1 only. So this milestone has no pending migration on existing data, and no backup code. The ticket that adds version 2 to an applet adds that applet's backup.

From version 1, each applet leaves its file unchanged and shows its own message when the file does not open, a migration fails, or the file has a migration that this build does not know. PR builds run on real data, so the last case can happen at once.

Tests of the schema rules use `PRAGMA index_list` and `PRAGMA table_info`. The lint bans the words `UNIQUE` and `AUTOINCREMENT` in `Sources`. The shared test helpers live in `OrchardKit/Tests/OrchardTestSupport`, where the storage lint does not apply.

### pear: structure

`OrchardKit` has the targets `PearCore`, `pear` (an executable) and `PearCoreTests`. The app does not depend on them, so they are never in an iOS build. `Tools/pear` keeps only the status page and the launchd files. The commands are `pear tick [--dry-run]`, `pear status [--json]` and the internal `pear run-worker <run-id>`.

One pass of `pear tick` has four parts: read one snapshot, reconcile the runs, plan, then act. The plan step is a pure function: `Dispatcher.plan(snapshot:runs:now:) -> [Action]`. It does no input or output, so tests give it values and compare the actions.

Constants live in `PearConfig`: owner `brianpartridge`, repos `orchard` and `orchard-inbox`, Project number 3, gate login `brianpartridge`, robot login `pear-robot`, and the folder `~/Development/pear`.

### pear: GitHub state

One GraphQL query reads the open issues and open PRs of the repo. The planner ran this shape against the live repo. It costs 8 of the 5,000 points in an hour.

- **Issues:** number, title, body, labels, assignees, `parent` with labels, `blockedBy` with state, `projectItems` with the Status, Priority, Size and Risk values, and the last 10 comments.
- **Pull requests:** number, draft state, head branch and SHA, `mergeable`, `reviewDecision`, `autoMergeRequest`, labels, `closingIssuesReferences`, `reviewThreads`, label events with their actor, and `statusCheckRollup` for the last commit.

The body parser reads the ticket form's headings, such as `### Modules touched`. It also accepts the same headings written by the planner.

### pear: what runs next

A ticket is ready when its label is `ticket`, its Status is Ready and every blocker is closed. Its size is S or M. Its acceptance criteria, test plan and modules are filled in. It also has no assignee and none of `pear:claimed`, `pear:stuck` or `needs:brian`. A ticket with an assignee belongs to that person, and pear never starts it. pear takes the highest priority, then the lowest number.

A ticket is *running* from its claim until its PR merges. A ready ticket waits if it shares a module with a running ticket. The limits count live processes: 2 implementers, 1 reviewer, 1 critic, 1 shepherd, 1 designer, and 1 shaper or planner.

For a ticket with an open PR, the first row that matches decides:

| State of the PR's head commit | Action |
| --- | --- |
| A run for this ticket is live | Wait |
| `needs:brian` or `pear:stuck` on the ticket or the PR | Wait |
| `pear:needs-self-review` | Remove a leftover `pear:changes-requested`, then start the reviewer |
| `pear:changes-requested` | Start the implementer |
| `pear/self-review` is not success | Wait |
| `pear/pr-review` is missing | Run the PR reviewer |
| A thread is open, `lint` or `test` failed, or there is a merge conflict | Start the shepherd |
| `pear/pr-review` failed and no thread is open | Run the PR reviewer again, because the shepherd answered without a push |
| `lint` or `test` is still running | Wait |
| All green and auto-merge is off | Start the shepherd |
| Anything else, such as a wait for Brian's approval | Wait |

Commit statuses belong to one SHA, so a push clears both reviews with no extra code.

A claimed ticket with no PR, no live run and no `needs:brian` starts the implementer again in the same worktree. If Brian's newest comment is later than pear-robot's newest comment, pear removes `needs:brian` and the work resumes.

**Retry limit.** A run key is role, ticket or PR, and head SHA. Two unfinished runs with the same key add `pear:stuck` with the end of the log. This stops endless restarts every 5 minutes.

### pear: the PR reviewer

Tickets 5 to 8 know only the critic. Ticket 49 adds the choice. The rest of the loop does not change, because both reviewers feed `pear/pr-review`.

pear reads the repo variable `PEAR_PR_REVIEWER` on each tick. `claude` and no value mean the critic. `copilot` means Copilot. Any other value means the critic, and `pear status` shows the bad value. A change applies from the next review. A finished review of a commit stays valid.

With `copilot`, no worker runs:

- **Request.** pear calls `POST /repos/{owner}/{repo}/pulls/{number}/copilot-code-review` as `pear-robot`. GitHub bills the account that asks, so `pear-robot` needs the Copilot plan. Codes 201 and 409 both mean that a review is on its way. pear sends no effort level, so the settings on GitHub decide it.
- **Record.** pear saves the PR, the SHA and the time in `state/pr-reviews.jsonl`, before it sends the request.
- **Result.** A review counts when `is_copilot_code_review` is true and its `commit_id` is the head SHA. A review that says that Copilot could not review does not count.
- **Status.** pear sets `pear/pr-review` to success when that review exists and no Copilot thread is open. It sets failure while one is open. It writes only when the value changes. So after the shepherd resolves the last thread, the next tick sets success, with no new review.
- **Fallback.** The critic reviews that SHA when GitHub refuses the request with 403 or 422, which includes used-up credits, or when no review arrives in 30 minutes. A 429 or 503 is tried again until then. pear comments the reason once on the PR.

A round is one finished review by either reviewer.

### pear: leases

- **On GitHub:** pear adds `pear:claimed` and one comment. The comment has a readable sentence and a hidden JSON line that starts with `<!-- pear:lease`. The JSON holds run id, worker, role, branch and start time.
- **On the Mac:** each run has `state/runs/<run-id>.json` and `state/runs/<run-id>.lock`. The supervisor holds a lock on the second file while it lives. If `pear tick` can take the lock, the run is dead. This survives a restart of the Mac and the reuse of a process id.
- **`state/tick.lock`** stops two ticks at the same time.
- **Order of a start:** claim on GitHub, make the worktree, write the run record, start the supervisor. If pear stops between two steps, the next tick sees a claim with no run and starts it again.

### pear: how a worker starts

`pear tick` starts `pear run-worker <run-id>` in its own session (`POSIX_SPAWN_SETSID`). launchd kills every process in the job's process group when `pear tick` exits, so a normal child would die. `run-worker` starts `claude`, waits for it, and writes the exit code and the end time.

```
claude -p --agent <role> --settings <settings> --permission-mode dontAsk \
  --output-format stream-json --verbose --name "<role> #<n>" "<prompt>"
```

- **Stream output.** With the default output, `claude -p` writes nothing until the end. The log would look silent, and the 30-minute rule would stop good workers.
- **Settings** come from `origin/main`, not from the PR's branch. pear writes them to `state/worker-settings.json`. `claude -p` ignores an invalid settings file without an error, so pear first checks that the file parses and that `sandbox.enabled` and `sandbox.failIfUnavailable` are true. If not, nothing starts.
- **Environment.** pear builds a new environment: `HOME`, `USER`, `PATH`, `TMPDIR`, `LANG`, `GH_TOKEN`, `GH_CONFIG_DIR`, `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_NOSYSTEM=1`, `PEAR_ROLE`, `PEAR_WORKER`, `PEAR_OUTER_SANDBOX=1` and `MISE_TRUSTED_CONFIG_PATHS=~/Development/pear/worktrees`. Without the last one, every mise tool refuses to run in a new worktree.
- **Token.** `run-worker` reads pear-robot's token from the keychain. The token never goes into a file or a log.
- **Git identity.** The commit email is `368086097+pear-robot@users.noreply.github.com`. The gate-test commit had quote marks in its email, so GitHub did not link it to pear-robot.
- **Worktrees.** The implementer and the shepherd use `worktrees/<issue>` on `pear/<issue>-<slug>`. The reviewer and the critic use `worktrees/review-<pr>`, detached at the head SHA.
- **Models** follow the table in `docs/pear/README.md`. If Fable refuses the run, `run-worker` starts it again on Opus in the same lease, with the effort in that table, and pear adds `model:fallback` to the PR. Most tickets here are `risk:high`, and Fable is out of credits today. So this must exist before the handover.
- **CI logs.** GitHub serves them from `productionresultssa*.blob.core.windows.net`, which the worker sandbox blocks. pear saves the failed log to `logs/<issue>/ci-<sha>.log` before it starts the shepherd, and names the file in the prompt.

### pear: tests

No test uses the network or the real `claude`.

- `Dispatcher.plan` gets values and returns values.
- The snapshot decoder reads recorded JSON files in `PearCoreTests/Fixtures/`.
- Every command goes through `CommandRunner`, a struct of closures. Tests use a recorder with fixed replies.
- Worktree tests use real `git` with a local bare repo as the remote, in a temporary directory.
- Supervisor tests run `fake-claude.sh`, which prints recorded stream lines and exits with a given code.
- Dates come in as values.

### Why the handover is safe without the later pear tickets

A dead worker is found by its lock. A failing worker stops after two tries. A silent worker keeps one slot, and the hourly watchdog marks it `pear:stuck`. Nothing deletes a worktree. pear starts nothing when the disk has less than 20 GB free.

## Assumptions

Brian can change any of these in review.

1. **Quarantine and export stay in the shell,** because they act on a whole directory and need no knowledge of what is in it.
2. **Counter and Quotes ship no backup code in this milestone.** They have one schema version, so there is nothing to back up before. The principle applies from version 2.
3. **An applet that cannot open its data shows a message only.** Brian exports the data or moves it aside in Settings.
4. **"Reset applet data" also moves the key-value suite.** The values go to `preferences.plist` in the same quarantine folder before the suite is cleared.
5. **"On launch" for Quotes means when the applet opens.** Orchard's launch opens no database, so it cannot top up the window. Background refresh covers the days when Brian opens only other applets.
6. **Quotes notifications start off.** The permission prompt appears when Brian turns them on.
7. **`counter/new?title=Coffee` creates the counter at once.** Without a title it opens the add sheet.
8. **`counter/<id>` opens the list at that counter.** The spec has no detail screen.
9. **`scheduledAt` is the day's delivery time,** also when notifications are off. So the column needs no null value.
10. **Each round of the shuffle is stored.** A round is one shuffled pass through the list, with its first day. Quotes that a later build adds join the next round. So a date never changes its quote.
11. **Tickets close when their PR merges,** because the PR template says `Closes #`. Shipping adds a comment and sets Status to Shipped. The spec says that the watchdog closes tickets, but its prompt says never to close an issue.
12. **One critic and one designer at a time.** The spec gives no limit for them.
13. **The Mac smoke test is a UI test, and it is the only test that waits.** It runs under the bundle id `net.brianpartridge.orchard.smoke-<worker>`, so it never opens Brian's real data.
14. **Brian updates the installed `pear` himself** with `make install-pear`. pear shows when it is out of date. It never updates itself.
15. **`--dry-run` is not in the spec.** It lets Brian check the first tick before anything starts.
16. **The development team id may be public.** It is in every shipped app. Brian types it in during ticket 2.
17. **Six applet tickets that write rows are `risk:low`.** They are 36, 37, 38, 43, 46 and 47. A strict reading of the `plan-tickets` skill makes them `high`. The reason is under *Tickets*.

## Open questions

None.

## Brian's prerequisites

**Before ticket 1:**

- [ ] Free disk space. The Mac mini has 14 GB free. Four worktrees with build products need about 40 GB, so aim for 60 GB.
- [ ] Make `~/Development/pear/state/gh/` and `~/Development/pear/state/gitconfig`. The content is in `docs/pear/README.md`. Use the email from *How a worker starts*.
- [ ] Create the label `approved:design`. It does not exist.
- [ ] Add `platform` and `pear` to the Project's Applet field. Today it has `counter`, `quotes` and `shell`.
- [ ] Run `pfw install --tool claude`. The installed skills are from May 2026 and have no TCA 1.x build settings. If the new ones do, ticket 3 follows them.
- [ ] Run `automationmodetool enable-automationmode-without-authentication` once. This Mac asks for a password when a UI test starts. GitHub's runner already has this setting.

**Before the designer runs:**

- [ ] Move Figma to the Professional plan with one Full seat. Create the team project "Orchard" and the file "Orchard Wireframes". This is still open in Phase 1.

**During ticket 3:**

- [ ] Open the worktree's `Orchard.xcworkspace` in Xcode, build once, and choose "Trust & Enable" for each macro.

**After ticket 18 (Phase 4 of the spec):**

- [ ] Turn on the macOS platform in the App Store Connect app record.
- [ ] Create the Xcode Cloud workflow **Release**: start on changes to `main`, auto-cancel, Xcode 27.2, archive for internal TestFlight, post-action "Orchard Internal".
- [ ] Create **Release Mac**: the Mac Catalyst archive, nightly, to the same group.
- [ ] Create **PR Build**: the Orchard scheme, one manual start condition for pull requests, post-action "Orchard Internal".
- [ ] Put the PR Build workflow id in ticket 16. Workers cannot reach App Store Connect, and the guard blocks `asc xcode-cloud run`, also with `--help`.

**For the Copilot trial, at any time:**

- [ ] Sign in to GitHub as `pear-robot` and buy the Copilot plan there. GitHub bills the account that requests the review, and that account is `pear-robot`.
- [ ] In the Copilot settings of `pear-robot`, choose the review effort. Keep automatic review off, and keep the budget for additional usage at $0. With a higher budget, GitHub charges for more reviews and the critic does not take over.
- [ ] In the repo, change nothing. Leave automatic Copilot review out of the ruleset. Leave Copilot approvals and the block on external Copilot licences off.
- [ ] Set the variable: `gh variable set PEAR_PR_REVIEWER --body copilot -R brianpartridge/orchard`. Use `--body claude` to go back.

Until ticket 49 merges, use the commands in `docs/pear/README.md` under *Copilot by hand*.

## Start by hand, then hand over

Open every bootstrap PR as `pear-robot`. GitHub does not let an author approve their own PR, so a PR from Brian's account would need his admin bypass. For each of tickets 1 to 8:

```
cd ~/Development/orchard && git fetch origin
git worktree add -b pear/<issue>-<slug> ~/Development/pear/worktrees/<issue> origin/main
cd ~/Development/pear/worktrees/<issue> && mise trust
export GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)"
export GH_CONFIG_DIR=~/Development/pear/state/gh GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=~/Development/pear/state/gitconfig PEAR_WORKER=1
gh issue edit <issue> -R brianpartridge/orchard --add-label pear:claimed
claude --agent implementer "Work on issue #<issue>. Follow AGENTS.md."
```

Then run the reviewer and the critic by hand, as `docs/pear/README.md` shows under *Reviews*. Use `PEAR_ROLE=reviewer` for the first and `PEAR_ROLE=critic` for the second. Copilot can replace the critic here. Both agent files use Opus at high effort, so add no model or effort. Before ticket 8 merges, run the reviewer in a normal session, because `make verify` may fail in the sandbox.

**Handover point: tickets 7 and 8 are merged.** Brian then does this:

1. `cd ~/Development/orchard && git pull && make install-pear`.
2. `pear tick --dry-run`. Read the list. It must name only tickets that he expects.
3. Copy `Tools/pear/launchd/net.brianpartridge.pear.tick.plist` to `~/Library/LaunchAgents/` and load it with the command in the file.
4. After 10 minutes, check that a worker is still alive after its tick ended, and that its log grows.

Two later tickets also need Brian: ticket 14, because the question goes to his phone, and ticket 39, because the sandbox blocks the quote sources.

## Design

One designer run draws both applets on the Figma page "0000 Orchard foundation". Brian can start it by hand when Figma is ready: `claude --agent designer "Draw the wireframes for epic #<epic>"`. After ticket 11, pear starts it.

`approved:design` on the epic approves every screen. On one ticket it approves only that ticket, so Counter need not wait for Quotes.

| Screen | Ticket | States to draw |
| --- | --- | --- |
| Counter: list | 37 | Empty with Add. Three counters. Long titles with large and negative counts. A button that is off at the largest number. The "Link not recognised" banner. The largest text size. A Mac window. |
| Counter: add or rename sheet | 37 | Add with an empty title, so Save is off. Rename with the old title filled in. |
| Counter: reorder and delete | 38 | One row in the middle of a drag. The delete action on a row. |
| Counter: Recently Deleted | 38 | Empty. Two counters with Restore. |
| Quotes: Today | 46 | A normal quote. A long quote. A favourite. A past day, opened from a notification. Notifications off. The largest text size. A Mac window. |
| Quotes: History | 47 | One day only. Many days. The favourites filter. The filter with no favourites. |
| Quotes: Settings | 48 | Off. On with the time. Permission denied, with the link to iOS Settings. |

## New dependencies

Versions are the latest releases on 2026-12-12.

| Package | Version | Licence | Used by | Why |
| --- | --- | --- | --- | --- |
| `swift-composable-architecture` | 1.26.2 | MIT | Shell, applets | The spec's architecture. Trait `ComposableArchitecture2Deprecations` is on. |
| `sqlite-data` | 1.13.0 | MIT | applets, TestSupport | The spec's database layer. It brings GRDB. |
| `swift-dependencies` | 1.17.2 | MIT | AppletKit, Platform, tests | Platform has no TCA, but needs the dependency system. |
| `swift-sharing` | 2.10.1 | MIT | Platform | Platform must set `defaultAppStorage` for each applet. |
| `swift-url-routing` | 0.7.0 | MIT | AppletKit, applets | The spec's router. The same definition parses and prints. |
| `swift-snapshot-testing` | 1.19.7 | MIT | TestSupport only | The spec's snapshot tests. It never ships in the app. |
| `swift-argument-parser` | 1.8.2 | Apache-2.0 | `pear` only | Subcommands, flags and help for `pear`. |

These bring more packages, all MIT or Apache-2.0: GRDB, StructuredQueries, CasePaths, Clocks, CustomDump, IdentifiedCollections, IssueReporting, Navigation, Perception, ConcurrencyExtras, Parsing, CombineSchedulers, Tagged, swift-collections and swift-syntax. Ticket 3 lists the final set in its PR.

## Scaffold defects

The planner read each file. "Tested" means that a small test on this Mac showed the problem.

| # | Where | Problem | Fixed in |
| --- | --- | --- | --- |
| 1 | `Makefile:4` | macOS has GNU make 3.81, which ignores `.SHELLFLAGS`. `false \| cat` returns success in a recipe (tested). So a failed `xcodebuild` piped to `xcbeautify` passes `make verify` and CI. | 1 |
| 2 | `Makefile:21`, `:54`, `Scripts/check-deps.sh:17` | SwiftPM and `xcodebuild` start their own sandbox. Inside the worker sandbox this fails with `sandbox_apply: Operation not permitted` (tested). No worker could build. | 1, 8 |
| 3 | `Makefile:70` | The simulator pins the model but not the runtime. The runner has three iOS runtimes. | 1 |
| 4 | `Makefile:47`, `:65` | The Mac Catalyst build has no signing override. The runner has no certificate. | 1 |
| 5 | `Scripts/lint-sandbox.sh:8`, `:83` | The lint checks every module in `OrchardKit`. `pear` is a Mac tool. It must print, and it must use `FileManager` and real folders. | 4 |
| 6 | `Makefile:54` | `--parallel` conflicts with `TestStore`'s process-wide hook. `--no-parallel` makes Swift Testing serial (tested). | 1 |
| 7 | `Makefile:21`, `ci.yml` | No macro trust flag, so the first package with a macro fails in CI. | 1, 3 |
| 8 | `docs/pear/README.md`, worker command | No stream output, so the log stays empty until the worker ends. | 6 |
| 9 | `docs/pear/README.md`, worker environment | No mise trust. A mise tool fails in an untrusted folder (tested). | 6 |
| 10 | `net.brianpartridge.pear.tick.plist` | launchd kills the job's process group when `pear tick` ends, and the workers with it. | 6 |
| 11 | `.claude/worker-settings.json:74-80` | CI logs come from a host that the list blocks (tested). | 6 |
| 12 | `.claude/worker-settings.json` | Workers also load Brian's user-level `CLAUDE.md`, which has rules for his own sessions. `claudeMdExcludes` removes it. | 8 |
| 13 | `.claude/agents/implementer.md`, `reviewer.md` | Nobody removes `pear:changes-requested` after a fix, so the implementer would start again without end. | 5 |
| 14 | `Scripts/lint-sandbox.sh` | Nothing stops `defaultDatabase()` with no path. SQLiteData then picks a file outside the applet's sandbox. | 19 |
| 15 | `Scripts/lint-sandbox.sh:45`, `:8` | `App/` is not checked, so the app target could use raw storage. | 19 |
| 16 | `Scripts/check-deps.sh:28` | It allows `AppletKit` to import `Platform` or `DesignSystem`. The architecture table forbids it. | 19 |
| 17 | `Scripts/lint-sandbox.sh:52` | `Shell` may not name `UNUserNotificationCenter`, but `AGENTS.md` puts the delegate in `Shell`. The delegate class goes in `Platform`, and `Shell` listens to it. No rule changes. | 28 |
| 18 | `Scripts/lint-sandbox.sh:77-78`, `:83` | The words `UNIQUE` and `AUTOINCREMENT`, and a custom `func print(`, fail in `Sources`. The schema checks live under `Tests`, and routers use conversions. No rule changes. | 35, 36 |
| 19 | `ci_scripts/` | No `ci_post_clone.sh`. Xcode Cloud would stop at the first macro. | 18 |
| 20 | `.gitignore` | `xcuserdata/` and `.swiftpm/` are missing. | 2 |
| 21 | `ci.yml` | A failed snapshot uploads no image, so nobody can see the difference. | 19 |
| 22 | `.claude/hooks/guard-bash.py:282`, `:243` | Any command with the text `PEAR_ROLE` is blocked, and so is any `gh` command with `approved:`. Use the Grep tool and `--body-file`. No change. | none |

## Tickets

"Owned" marks a PR that changes a code-owned path and needs Brian's approval. `pear-robot` opens every PR in this plan, so Brian can approve in the normal way. Size S means one module. So tickets 8, 18, 34, 35 and 40 are M because of their modules, not because of their length. `Package.swift` and the docs belong to no module.

Risk follows the `plan-tickets` skill. The planner reads "touches persistence" as "creates or changes a stored format". Tickets 36, 37, 38, 43, 46 and 47 write rows through a schema that is already tested, so they are `low`.

| # | Title | Size | Risk | Modules | Blocked by | Owned |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Pin Xcode 27.2 and make failed builds fail | S | low | CI | none | yes |
| 2 | App skeleton for iPhone, iPad and Mac | M | high | App, AppletKit, Shell | 1 | no |
| 3 | Point-Free packages and the module graph | M | high | Platform, Shell, TestSupport | 2 | yes |
| 4 | pear: read the GitHub state | M | low | pear, CI | 3 | yes |
| 5 | pear: decide what runs next | M | high | pear | 4 | no |
| 6 | pear: start and supervise one worker | M | high | pear | 4 | no |
| 7 | pear tick | M | high | pear | 5, 6 | no |
| 8 | Prove the worker sandbox | M | high | AgentRules, CI | 3 | yes |
| | **Handover: Brian loads the launchd agent** | | | | 7, 8 | |
| 9 | pear: retire merged worktrees | S | high | pear | 7 | no |
| 10 | pear: stuck detection and salvage | M | high | pear | 7 | no |
| 11 | pear: start the shaper, planner and designer | M | low | pear | 7 | no |
| 12 | pear: status file and run history | M | low | pear | 7 | no |
| 13 | pear: status page | S | low | pear | 12 | no |
| 14 | Check a Remote Control session with no terminal | S | low | pear | none | no |
| 15 | pear: question sessions | M | low | pear | 7, 14 | no |
| 16 | pear: TestFlight builds from a PR | M | high | pear | 7, 18 | no |
| 17 | pear: record shipped builds | S | low | pear | 12, 18 | no |
| 18 | Archive Orchard in Xcode Cloud | M | low | App, CI | 3 | yes |
| 19 | Tighten the lints and the speed budget | M | low | CI | 3 | yes |
| 20 | The applet contract | M | high | AppletKit, AppletRegistry | 3 | no |
| 21 | Sandbox directory, files and quarantine | M | high | Platform | 3 | no |
| 22 | Key-value store, keychain and logger | M | high | Platform | 21 | no |
| 23 | Scoped notifications with a budget | M | high | Platform | 20 | no |
| 24 | Design system components | M | low | DesignSystem | 3 | no |
| 25 | Applet host: one scope per applet | M | high | Shell, Platform | 20, 22 | no |
| 26 | Launcher | M | high | Shell | 24, 25 | no |
| 27 | Deep links and the banner | S | high | Shell | 26 | no |
| 28 | Notification permission, taps and badge | M | high | Platform, Shell, AppletKit | 23, 27 | no |
| 29 | Background refresh | M | high | Platform, Shell, AppletKit | 25 | no |
| 30 | Settings: the Data screen and export | M | high | Shell, Platform | 26 | no |
| 31 | Settings: quarantine and reset | M | high | Shell, Platform | 30 | no |
| 32 | Settings: About | S | high | Shell | 18, 30 | no |
| 33 | Applet info, hidden applets and search | S | high | Shell | 31 | no |
| 34 | Counter skeleton | M | low | CounterApplet, AppletRegistry | 27 | no |
| 35 | Counter data | M | high | CounterApplet, TestSupport | 34 | no |
| 36 | Counter links | S | low | CounterApplet | 35 | no |
| 37 | Counter list and edit sheet (Design) | M | low | CounterApplet | 36 | no |
| 38 | Counter reorder, delete and restore (Design) | M | low | CounterApplet | 37 | no |
| 39 | Curate the quotes | S | low | QuotesApplet | none | no |
| 40 | Quotes skeleton | M | high | QuotesApplet, AppletRegistry, App | 27, 29 | no |
| 41 | Choose the quote for a date | S | high | QuotesApplet | 39, 40 | no |
| 42 | Quotes data | S | high | QuotesApplet | 35, 40 | no |
| 43 | Quotes links | S | low | QuotesApplet | 42 | no |
| 44 | Schedule the 14-day window | M | high | QuotesApplet | 28, 41, 43 | no |
| 45 | Keep the window full | S | high | QuotesApplet | 44 | no |
| 46 | Quotes Today screen (Design) | M | low | QuotesApplet | 41, 43 | no |
| 47 | Quotes History screen (Design) | S | low | QuotesApplet | 46 | no |
| 48 | Quotes Settings screen (Design) | M | high | QuotesApplet | 45 | no |
| 49 | pear: choose Claude or Copilot as the PR reviewer | M | high | pear | 7 | no |

Priorities: tickets 1 to 8 are P0. Tickets 9, 10, 11, 18 to 38 and 49 are P1. Tickets 12 and 39 to 48 are P2. Tickets 13 to 17 are P3. The Applet field is `pear` for tickets 4 to 17 and 49, `platform` for 20 to 23, `counter` for 34 to 38, `quotes` for 39 to 48, and `shell` for the rest.

### 1. Pin Xcode 27.2 and make failed builds fail

- **Summary:** Pin Xcode 27.2. Repair the Makefile so that a failed command fails `make`, and so that every later ticket can build in CI and in the worker sandbox.
- **Acceptance criteria:**
  - [ ] `.xcode-version` is `27.2`, and the CI log shows Xcode 27.2.
  - [ ] `make build` fails when `xcodebuild` fails, with and without `xcbeautify`.
  - [ ] `make simulator` creates an iPhone 17 Pro on iOS 27.2, and a second call changes nothing.
  - [ ] `make lint` fails when the repo has a second `Package.swift`, or a second `Package.resolved` that is not a link to the first.
- **Test plan:** Add `Scripts/tests/test_makefile.py` and run it from `make lint`. It puts stub `xcodebuild`, `xcbeautify`, `xcrun` and `swift` programs first on `PATH`. Tests: `failed_build_fails_make`, `failed_test_behind_xcbeautify_fails_make`, `simulator_uses_the_pinned_runtime`, `existing_simulator_is_kept`, `outer_sandbox_adds_the_flags`, `a_second_manifest_fails`, `a_second_lockfile_fails`, `a_link_to_the_lockfile_passes`.
- **Notes:**
  - Begin the `XCODEBUILD` variable with `set -o pipefail;`. Remove `.SHELLFLAGS`, because make 3.81 ignores it. Do not set pipefail for the simulator recipe. There, `grep -q` ends early and would look like a failure.
  - Add `XCODE_FLAGS ?=` to `XCODEBUILD`. `ci.yml` sets it to `-skipMacroValidation -skipPackagePluginValidation`. Add `-onlyUsePackageVersionsFromResolvedFile`, and `--only-use-versions-from-resolved-file` for `swift test`, only when the `Package.resolved` file exists.
  - `Scripts/check-package.sh` finds the files with `git ls-files`, and passes when none exist.
  - When `PEAR_OUTER_SANDBOX=1`, add `--disable-sandbox` to each SwiftPM command, also in `check-deps.sh`. Add `-IDEPackageSupportDisableManifestSandbox=1 -IDEPackageSupportDisablePluginExecutionSandbox=1` to `XCODEBUILD`. The worker sandbox then does this job.
  - Add `SIM_RUNTIME ?= com.apple.CoreSimulator.SimRuntime.iOS-27-2`, and put `OS=27.2` in the test destination.
  - For the Mac targets, pass `CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= ORCHARD_BUNDLE_ID=net.brianpartridge.orchard.smoke-$(PEAR_WORKER)`. Ticket 2 reads the last one.
  - `test-host` uses `--no-parallel`. It also runs pear's tests, so pear needs no test command of its own. Add `install-pear` (`swift build -c release --package-path OrchardKit --product pear`). Add `AppUITests` to `FORMAT_DIRS`. Build for arm64 only.
  - Remove the rows for `SIM_DEVICE` and `27.1` from the placeholder table in `docs/pear/README.md`.

### 2. App skeleton for iPhone, iPad and Mac

- **Summary:** Add the workspace, the app project and the `OrchardKit` package, so that CI builds and launches a real app. The launcher shows its empty state.
- **Acceptance criteria:**
  - [ ] The app launches on an iPhone, an iPad and the Mac, and shows "Orchard" with "No applets yet".
  - [ ] CI runs at least one host test, one iOS test and the Mac launch test. Each fails when the code is wrong.
  - [ ] The Mac test runs under the smoke bundle id, not under `net.brianpartridge.orchard`.
  - [ ] In a nested sandbox, `sandbox-exec -p '(version 1)(allow default)' make lint test-host PEAR_OUTER_SANDBOX=1` passes.
- **Test plan:** `AppletKitTests`: `acceptsLowercaseIDs()`, `rejectsIDsThatCannotBeHosts()`, with arguments for an empty string, an upper-case letter, a first digit and a dot. `AppUITests`: `launcherAppears()`, which launches the app and waits for the accessibility id `launcher`.
- **Notes:**
  - Files: `Orchard.xcworkspace`, `Orchard.xcodeproj` with the shared scheme `Orchard`, `Orchard.xctestplan`, `MacSmoke.xctestplan`, `App/`, `AppUITests/`, `OrchardKit/`. Use file-system synchronised groups, so that new files never change the project file.
  - `App/OrchardApp.swift` is only the `@main` type. It holds `let shell = OrchardShell()` and shows `shell.rootView`. Later tickets extend `OrchardShell` in `Shell`, so the app target does not change again. Its `init` runs before launch finishes, which tickets 28 and 29 need.
  - Settings go in `App/Config/Shared.xcconfig`: `ORCHARD_BUNDLE_ID = net.brianpartridge.orchard`, `PRODUCT_BUNDLE_IDENTIFIER = $(ORCHARD_BUNDLE_ID)`, iOS 27.0, device families iPhone and iPad, Mac Catalyst on with "Optimize Interface for Mac". Brian types `DEVELOPMENT_TEAM`.
  - `App/Info.plist` has the URL scheme `orchard` and the display name Orchard. `App/Orchard.entitlements` has the App Sandbox and user-selected files. It has no iCloud or push entitlement. Those need a profile, so the unsigned Mac test build would not launch with them.
  - `AppletID` is the only type in `AppletKit` for now.
  - Keep the generated project files out of the size count.
  - Add `xcuserdata/`, `.swiftpm/` and `App/Config/Generated.xcconfig` to `.gitignore`.

### 3. Point-Free packages and the module graph

- **Summary:** Add the six Point-Free packages, the `Platform` module and the shared test helpers. Move the launcher to TCA, with the first reducer test and the first snapshot.
- **Acceptance criteria:**
  - [ ] `OrchardKit/Package.resolved` is committed, and the workspace has a link to it. `swift test` and `xcodebuild` use the same versions.
  - [ ] The launcher runs on a TCA store, and its three snapshots pass on the Mac mini and in CI.
  - [ ] CI is green with macros from a clean cache. The PR states the time of each CI step.
  - [ ] The PR lists every resolved package with its licence.
- **Test plan:** `ShellTests`: `startsWithNoApplets()` with an exhaustive `TestStore`. `LauncherSnapshots`: `emptyLauncher()` in light, dark and the largest text size. `PlatformTests`: `liveRootsAreInsideApplicationSupport()`, `testRootsAreTemporary()`.
- **Notes:**
  - Use the versions in *New dependencies* and the settings in *Build rules*. Turn on the trait `ComposableArchitecture2Deprecations` only.
  - Add these targets now: `Platform` (`StorageRoots.swift`) and `OrchardTestSupport` at `Tests/OrchardTestSupport`. `DesignSystem` and `AppletRegistry` come with their first real code.
  - Links: TCA in `Shell`; Dependencies and Sharing in `Platform`; URLRouting in `AppletKit`; SnapshotTesting and SQLiteData in `OrchardTestSupport`. Applet targets add TCA from ticket 34, and SQLiteData from ticket 35. SQLiteData comes now, so that Brian approves the packages and trusts the macros only once. Test targets do not link what their module already links.
  - `OrchardTestSupport` has `assertScreenSnapshots(of:named:)`. It makes the three images at the iPhone 17 Pro size with a perceptual precision of 0.98. Record on the Mac mini. If CI differs, stop and ask. Do not lower the precision.
  - `AppFeature` is the root reducer. `AppView` is the root view. `OrchardShell` makes the store once.
  - Build once on the Mac mini with network access. SwiftPM then keeps its prebuilt swift-syntax in the shared cache. The worker sandbox may block that download, and a build from source is slow.

### 4. pear: read the GitHub state

- **Summary:** Add the `pear` tool to `OrchardKit`. It reads tickets, PRs, checks and labels from GitHub into one `Snapshot` value.
- **Acceptance criteria:**
  - [ ] `pear status` prints the number of ready tickets, running tickets and open PRs from the live repo.
  - [ ] One GraphQL query reads everything.
  - [ ] A ticket with a missing section gives a value that says what is missing. It does not stop the run.
- **Test plan:** `SnapshotDecodingTests` with recorded JSON: `decodesTicketFieldsFromTheProject()`, `decodesChecksAndStatusesOnTheHeadCommit()`, `ignoresIssuesWithoutTheTicketLabel()`, `reportsAnEmptyProjectStatus()`. `TicketBodyTests`: `readsFormSections()`, `reportsAMissingTestPlan()`, `splitsModules()`. `CommandRunnerTests`: `returnsOutputAndExitCode()`, `readsLargeOutput()`.
- **Notes:**
  - Types: `PearConfig`, `Snapshot`, `Ticket`, `PullRequest`, `CheckState`, `CommandRunner`, `GitHubClient`.
  - The query shape is in *pear: GitHub state*. Run it with `gh api graphql`. Read a file for the query, not a long argument.
  - Output from a command goes to a temporary file, so a full pipe cannot stop it.
  - Add the targets `PearCore`, `pear` and `PearCoreTests` to `OrchardKit/Package.swift`. Only `swift-argument-parser` is new. Run only these tests with `swift test --filter PearCoreTests`.
  - In `lint-sandbox.sh`, leave `PearCore` and `pear` out of the storage and `print(` rules. Keep the other rules.
  - In `check-deps.sh`, add a rule: pear and the app's modules never depend on each other.

### 5. pear: decide what runs next

- **Summary:** Add `Dispatcher.plan`, the pure function that turns a snapshot and the local runs into actions.
- **Acceptance criteria:**
  - [ ] Every row of the table in *pear: what runs next* has a test.
  - [ ] Two tickets that share a module never run at the same time.
  - [ ] Two unfinished runs with the same key give `pear:stuck`, not a third start.
- **Test plan:** `ReadyTicketTests`: `picksTheHighestPriorityThenTheOldest()`, `waitsForAnOpenBlocker()`, `waitsForAModuleInUseUntilItsPRMerges()`, `startsTwoImplementersAtMost()`, `skipsATicketWithoutATestPlan()`, `skipsATicketWithAnAssignee()`. `PullRequestStateTests`: one test for each table row. `RetryTests`: `restartsADeadImplementerOnce()`, `marksStuckAfterTwoUnfinishedRuns()`, `aNewCommitStartsTheCountAgain()`. `QuestionTests`: `anAnswerFromBrianResumesTheWork()`, `anAnswerFromAnotherAccountDoesNot()`.
- **Notes:**
  - `Action` cases: `start(WorkerRequest)`, `addLabel`, `removeLabel`, `comment`, `setStatus`, `finishRun`.
  - A run is finished when its role did its job. The implementer has a PR with `pear:needs-self-review`. The reviewer set `pear/self-review`, and the critic set `pear/pr-review`, on the SHA that it got. The shepherd pushed, or turned on auto-merge. Any role is also finished when it added `needs:brian`.
  - Status changes: In progress on claim, In review when the PR leaves draft.
  - This ticket does no input or output.

### 6. pear: start and supervise one worker

- **Summary:** Add the parts that make a worktree, build the environment, start `claude` in its own session, and record how the run ended.
- **Acceptance criteria:**
  - [ ] A worker stays alive after the process that started it ends.
  - [ ] The log gets a line for each stream event while the worker runs.
  - [ ] A refused Fable run starts again on Opus, with the effort in the table in `docs/pear/README.md`, and the run record says so.
  - [ ] No file and no log has the token.
  - [ ] A worker does not start when the settings file is invalid or has the sandbox off.
- **Test plan:** `WorktreeTests` with a local bare repo: `createsABranchFromOriginMain()`, `reusesAnExistingWorktree()`, `reviewWorktreeIsDetachedAtTheHead()`, `leavesADirtyReviewWorktreeAlone()`. `WorkerEnvironmentTests`: `hasOnlyTheListedVariables()`. `SupervisorTests` with `fake-claude.sh`: `recordsTheExitCode()`, `runsInItsOwnSession()`, `fallsBackWhenFableIsRefused()`, `releasesItsLockOnExit()`, `refusesSettingsWithoutASandbox()`.
- **Notes:**
  - Types: `WorktreeManager`, `WorkerRequest`, `WorkerEnvironment`, `RunRecord`, `RunStore`, `Supervisor`, `ModelPolicy`. The contract is in *pear: how a worker starts* and *pear: leases*.
  - Write a run record to a temporary name, then rename it.
  - Worker names are `1` and `2` for the implementers, then `review`, `critic`, `shepherd`, `plan` and `design`. Each name has its own simulator.
  - Record one real refusal for the fixture: run `claude -p --model fable --output-format stream-json --verbose "hi"` while Fable has no credits. A refusal is an error result before any tool use.
  - `mkdir -p` the folders `.build` and `OrchardKit/.build` in each worktree, then run `tmutil addexclusion` on them. The command needs an existing folder.
  - Write `state/gitconfig` and `state/gh/` only if they are missing.
  - Update the worker command in `docs/pear/README.md`.

### 7. pear tick

- **Summary:** Join the parts into `pear tick`. After this ticket, pear takes a ticket from Ready to merged.
- **Acceptance criteria:**
  - [ ] `pear tick` claims the right ticket, starts a worker and exits in under 30 seconds.
  - [ ] `pear tick --dry-run` prints the same actions and changes nothing.
  - [ ] A second tick at the same time exits at once.
  - [ ] With less than 20 GB free, pear starts nothing and says why.
  - [ ] pear says when the installed build is older than the newest commit that changed `OrchardKit/Sources/PearCore` or `OrchardKit/Sources/pear`.
- **Test plan:** `TickTests` with a recorder: `claimsBeforeItStartsAWorker()`, `aClaimWithNoRunStartsAgain()`, `dryRunSendsNoCommand()`, `secondTickStopsAtTheLock()`, `lowDiskStartsNothing()`, `savesTheFailedCILogForTheShepherd()`, `addsTheFallbackLabel()`, `oneFailedActionDoesNotStopTheOthers()`.
- **Notes:**
  - Order of a start: label and lease comment, worktree, run record, spawn.
  - The tick runs `git fetch origin` in the main clone. It never changes that clone's branch or files.
  - Each tick prints one summary line and one line for each action. The watchdog reads the age of `tick.log`.
  - Do not add `pear pause`. `launchctl bootout` stops the dispatcher.

### 8. Prove the worker sandbox

- **Summary:** Run the three checks of Milestone 0 in a real sandboxed worker: `make verify`, `gh pr list` and `git push`. Exempt only what fails.
- **Acceptance criteria:**
  - [ ] A worker that starts with the command in *pear: how a worker starts* runs `make verify` with no failure.
  - [ ] The same worker lists PRs and pushes a throwaway branch as `pear-robot`.
  - [ ] The same worker cannot write `~/pear-sandbox-probe`, and cannot open a site that is not GitHub.
  - [ ] `docs/pear/README.md` says what each check did and what is exempt, with the reason.
- **Test plan:** The checks are the test. Paste the commands and the end of each log into the PR. `make lint` keeps the guard tests green.
- **Notes:**
  - **Brian starts this in a normal session,** because workers may not edit `.claude/`. Open the PR with pear-robot's token.
  - Add `claudeMdExcludes` for `~/.claude/CLAUDE.md` to `.claude/worker-settings.json`. Brian's own rules there are for his sessions.
  - Expect trouble in this order: macro plugins (try `OTHER_SWIFT_FLAGS="$(inherited) -disable-sandbox"`), the simulator service, the Mac UI test, and TLS in `gh`. If `xcodebuild test` fails, add only `make test-ios` and `make test-mac` to `excludedCommands`. If `gh` fails, add `gh`.
  - Put the final paths in the repo map of `AGENTS.md`: `AppUITests/`, `OrchardKit/Tests/OrchardTestSupport` and the new make targets. If something is exempt, update section 6 of the spec too.
  - Close the throwaway branch's PR without a merge. Brian deletes the branch on GitHub.

### 9. pear: retire merged worktrees

- **Summary:** Give back the disk space of tickets that are merged.
- **Acceptance criteria:**
  - [ ] After a PR merges, the next tick removes its clean worktree and its review worktree.
  - [ ] A worktree with a changed, untracked or unpushed file stays, and `pear status` names it.
- **Test plan:** `RetirementTests` with real `git`: `removesACleanMergedWorktree()`, `keepsAWorktreeWithUntrackedFiles()`, `keepsAWorktreeWithUnpushedCommits()`, `keepsAnOpenTicketsWorktree()`.
- **Notes:** Brian approved this. See decision 5. Use `git worktree remove` with no force flag. Never remove the branch. Logs and run records stay.

### 10. pear: stuck detection and salvage

- **Summary:** Act on the limits in section 6 of the spec, and save all work before a retry.
- **Acceptance criteria:**
  - [ ] A worker with no log output and no commit for 30 minutes stops, and so does one that runs for 2 hours.
  - [ ] Before the retry, the branch is pushed as `pear/salvage/<issue>-<timestamp>` and the worktree is in `~/Development/pear/quarantine/`.
  - [ ] Three red pushes in a row, or more than 3 PR review rounds with an open bug thread, add the labels in the spec.
  - [ ] A ticket that returned to Ready twice gets `pear:stuck`.
- **Test plan:** `StuckTests`: one test for each limit, just below and just above it. `SalvageTests` with real `git`: `pushesUncommittedWorkToTheSalvageBranch()`, `movesTheWorktreeAside()`, `stopsIfThePushFails()`.
- **Notes:** Stop the whole session with SIGTERM, then SIGKILL on the next tick. Commit uncommitted work on the salvage branch only. Move the worktree with `git worktree move`, so that git still knows it. If the push fails, do not retry. Add `pear:stuck`.

### 11. pear: start the shaper, planner and designer

- **Summary:** Let pear move an idea to filed tickets, with Brian's gates between the steps.
- **Acceptance criteria:**
  - [ ] An inbox issue in Shaping starts the shaper. It starts again after Brian replies.
  - [ ] A merged spec PR starts the planner for the plan. A merged plan PR starts it to file the tickets.
  - [ ] An epic in Design starts the designer.
  - [ ] `approved:design` on a ticket or on its epic moves that ticket from Design to Ready, only when Brian added the label.
- **Test plan:** `ShapingTests`: `startsTheShaperAfterBriansReply()`, `waitsWhileAQuestionIsOpen()`. `PlanningTests`: `aMergedSpecStartsThePlan()`, `aMergedPlanStartsTheFiling()`, `thePlannerRunsOncePerMerge()`. `DesignTests`: `anApprovedEpicFreesItsTickets()`, `anApprovedTicketIsFreedAlone()`, `aLabelFromAnotherAccountIsIgnored()`.
- **Notes:** Add the inbox repo and the merged PRs that changed `docs/specs/` or `docs/plans/` to the same query. The branch names are `pear/spec-<slug>` and `pear/plan-<slug>`. One shaper or planner runs at a time. The designer gets no write access to the repo.

### 12. pear: status file and run history

- **Summary:** Write `status.json`, the log tails and the run history on every tick. `pear status --json` prints the same data.
- **Acceptance criteria:**
  - [ ] `~/Development/pear/www/status.json` has `schemaVersion` 1 and the parts now, waiting on Brian, PR pipeline, queue and history.
  - [ ] `www/runs/<run-id>.txt` has the last 200 readable lines of each running log.
  - [ ] `state/history/<date>.jsonl` gets one line for each finished run. No line ever changes.
  - [ ] No token, email or home path is in any of these files.
- **Test plan:** `StatusTests`: `encodesEveryPart()` against one recorded JSON file, `queueIsInDispatchOrder()`, `blockedTicketsNameTheirBlockers()`. `LogTailTests`: `turnsStreamEventsIntoLines()`, `keepsTheLast200Lines()`. `HistoryTests`: `appendsOnly()`, `readsTheLastSevenDays()`.
- **Notes:** The page and the later Pear applet decode the same `StatusFile` type. Write to a temporary name, then rename. The shipping part stays empty until ticket 17. Add the new files to the watchdog's words only if Brian asks, because `.claude/` is protected.

### 13. pear: status page

- **Summary:** Add the static page that shows `status.json` on the home network.
- **Acceptance criteria:**
  - [ ] The page shows the six parts in the spec and refreshes every 15 seconds.
  - [ ] It is readable on an iPhone, in light and dark.
  - [ ] It says clearly when `status.json` is older than 15 minutes or is missing.
  - [ ] Text from GitHub cannot run as HTML.
- **Test plan:** `StatusPageTests`: `installsThePageBesideTheStatusFile()`, `thePageUsesNoInnerHTML()`. The PR has screenshots with the recorded `status.json` from ticket 12.
- **Notes:** One file, `Tools/pear/www/index.html`, with no library and no build step. `pear tick` copies it to `~/Development/pear/www/` when it changed. Brian then loads `net.brianpartridge.pear.status.plist`.

### 14. Check a Remote Control session with no terminal

- **Summary:** Find out if `pear` can open a question session from launchd, as Milestone 0 asks. Record the answer.
- **Acceptance criteria:**
  - [ ] `docs/pear/README.md` says which command works, or that none does.
  - [ ] The test question reached Brian's phone, and his answer reached the session.
- **Test plan:** Run each command from a one-shot launchd job. Put the command, the log and the result in the PR.
- **Notes:**
  - **Brian starts this,** because the question goes to his phone.
  - Try in this order, with `--agent implementer`, the worker settings and `PEAR_SESSION=question`. First: `claude --bg --remote-control "Question: #<n> <title>" "<prompt>"`. Second: the same without `--bg`, inside `/usr/bin/script -q /dev/null`. Third: the standing Pear server.
  - Check three things: the session has the `PEAR_*` variables, the sandbox is on, and `claude stop` ends it.

### 15. pear: question sessions

- **Summary:** Open a Claude app session for each `needs:brian` question, with the command from ticket 14.
- **Acceptance criteria:**
  - [ ] A question on an issue gives one session with that issue's name.
  - [ ] An answer on GitHub closes the open session.
  - [ ] If no session can open, pear @-mentions Brian once on the issue.
- **Test plan:** `QuestionSessionTests`: `opensOneSessionPerQuestion()`, `closesTheSessionAfterAGitHubAnswer()`, `mentionsBrianOnceWhenNoSessionOpens()`, `doesNotOpenASecondSessionOnTheNextTick()`.
- **Notes:** The role comes from the lease. A session counts as a run, but not against the limits. If ticket 14 found that only the standing server works, this ticket becomes the @-mention and the digest list, and its size is S.

### 16. pear: TestFlight builds from a PR

- **Summary:** Start the Xcode Cloud workflow PR Build when Brian adds `testflight` to a PR.
- **Acceptance criteria:**
  - [ ] A label from Brian starts one build for the head commit. A label from any other account starts nothing.
  - [ ] A new push to a labelled PR starts one more build. After the label is gone, nothing starts.
  - [ ] When TestFlight has processed the build, pear comments its number on the PR once.
- **Test plan:** `PRBuildTests`: `onlyBriansLabelCounts()`, `oneBuildPerCommit()`, `removingTheLabelStopsBuilds()`, `commentsTheBuildNumberOnce()`.
- **Notes:** Brian puts the workflow id in the ticket. Run `asc xcode-cloud run --workflow-id <id> --pull-request-id <id>`. The second id is Xcode Cloud's own id for the PR, from `asc xcode-cloud scm`. The guard blocks `run` for agents, so test with a recorder only. Save started builds in `state/pr-builds.jsonl`. Brian does the first real build.

### 17. pear: record shipped builds

- **Summary:** Mark tickets as shipped when their build reaches TestFlight, and fill the shipping part of the status file.
- **Acceptance criteria:**
  - [ ] Each ticket in a new Release build gets one comment, "Shipped in build N", and Status Shipped.
  - [ ] An epic closes when all its tickets are shipped.
  - [ ] `status.json` has the last build, its tickets, and this month's builds for Release, Release Mac and PR Build.
- **Test plan:** `ShippingTests`: `marksTicketsMergedSinceTheLastBuild()`, `commentsOnlyOnce()`, `countsTheMonthsBuildsByWorkflow()`, `closesAFinishedEpic()`.
- **Notes:** Use `asc builds list --app net.brianpartridge.orchard` and `asc xcode-cloud build-runs`. Ask at most once every 15 minutes, and only when something merged that is not shipped. The watchdog still files the P0 issue for a failed build.

### 18. Archive Orchard in Xcode Cloud

- **Summary:** Add what Xcode Cloud and TestFlight need for a first build.
- **Acceptance criteria:**
  - [ ] `xcodebuild archive` with no signing works for iOS and for Mac Catalyst.
  - [ ] The built app has the git SHA and the build number in its Info.plist. A local build shows `local`.
  - [ ] A missing icon, category or export answer fails a test, not an upload.
- **Test plan:** `Scripts/tests/test_ci_scripts.py`: `post_clone_writes_the_sha`, `post_clone_turns_off_macro_checks`, with a stub `defaults`. `info_plist_is_ready_for_testflight` reads `App/Info.plist` and the icon set.
- **Notes:**
  - Add `ci_scripts/ci_post_clone.sh`. It sets `IDESkipMacroFingerprintValidation` for Xcode. It writes `ORCHARD_GIT_SHA` to `App/Config/Generated.xcconfig`, which git ignores. `Shared.xcconfig` has the default `local` and an optional include of that file.
  - Info.plist: `ITSAppUsesNonExemptEncryption` false, `LSApplicationCategoryType` productivity, `OrchardGitSHA`.
  - The icon is a simple drawn tree on one colour. It is not an SF Symbol, because Apple does not allow those in icons. Brian can replace it.
  - After the merge, Brian does the Xcode Cloud steps in *Brian's prerequisites*.

### 19. Tighten the lints and the speed budget

- **Summary:** Close the gaps in the lint scripts, and make the test budgets fail CI.
- **Acceptance criteria:**
  - [ ] `defaultDatabase(` with no `path:` fails the lint in an applet.
  - [ ] Raw storage in `App/` fails the lint, and `AppletKit` with an import of `Platform` fails `check-deps`.
  - [ ] A host test over 1 second, or a host suite over 60 seconds, fails CI and names the test.
  - [ ] A failed CI run uploads the result bundle and the snapshot differences.
  - [ ] A cold CI run stays under 15 minutes.
- **Test plan:** `Scripts/tests/test_lints.py` makes small source trees in a temporary folder: `a_database_with_no_path_fails`, `raw_defaults_in_app_fail`, `appletkit_may_not_import_platform`, `a_slow_test_fails_the_budget`, `a_fast_suite_passes`.
- **Notes:** `swift test --xunit-output` also writes a `-swift-testing.xml` file with the time of each test. Give the lint scripts an optional root path, so tests can use them. If the cold run is over 15 minutes, split the `test` job into parallel jobs, and keep a last job with the name `test` that needs all of them. The ruleset requires that name.

### 20. The applet contract

- **Summary:** Add the types in *The AppletKit contract*, and the registry that lists every applet.
- **Acceptance criteria:**
  - [ ] An applet in a test can give its manifest, its own dependencies and its root view through `AnyApplet`.
  - [ ] `orchard://`, `orchard://counter` and `orchard://counter/new?title=Coffee` parse, and print the same URL again.
  - [ ] The registry test fails for a repeated id, a bad id, or budgets over 64.
- **Test plan:** `DeepLinkTests`: `parsesTheLauncher()`, `splitsTheAppletFromItsPath()`, `printsWhatItParsed()`, `rejectsAnotherScheme()`, `rejectsABadAppletID()`. `RegistryTests`: `everyManifestIsValid()` on the real registry, `findsRepeatedIDs()`, `findsBudgetsOver64()`.
- **Notes:** `AppletManifest.violations(in:)` returns all problems as values. The contract says nothing about databases. `AppletRegistry.all` is empty until ticket 34. Add the `AppletRegistry` target here.

### 21. Sandbox directory, files and quarantine

- **Summary:** Give each applet its own directory, safe file access, and a way to move data aside.
- **Acceptance criteria:**
  - [ ] No path from an applet can leave its sandbox directory. This includes `..`, absolute paths and symbolic links.
  - [ ] A write that replaces a file keeps the old file in quarantine.
  - [ ] Quarantine moves the whole directory and writes a `reason.json`. Nothing is deleted.
- **Test plan:** `AppletFilesTests`: `rejectsPathsOutsideTheSandbox()` with arguments, `writesAreAtomic()`, `replacingAFileKeepsTheOldOne()`, `twoAppletsNeverShareAPath()`, `givesAFileURLInsideTheSandbox()`. `QuarantineTests`: `movesTheWholeDirectory()`, `recordsTheReason()`, `twoMovesInOneSecondDoNotMeet()`.
- **Notes:** Types: `AppletPaths(id:roots:)`, `AppletFiles`, `Quarantine`, `QuarantineRecord`. Timestamps come from `\.date` and look like `20261212T081000Z`. Add a short UUID to the folder name if it exists. Caches and scratch use the folders in section 2 of the spec.

### 22. Key-value store, keychain and logger

- **Summary:** Add the other scoped storage clients.
- **Acceptance criteria:**
  - [ ] Two applets with the same key never see each other's value.
  - [ ] A value that does not decode stays under `__quarantine.<key>.<timestamp>`, and the caller gets the default.
  - [ ] A new keychain value moves the old one aside first.
- **Test plan:** `KeyValueStoreTests`: `keepsAppletsApart()`, `keepsTheRawValueWhenDecodingFails()`, `roundTripsACodableValue()`. `SharedAppStorageTests`: `sharedValuesLandInTheAppletsSuite()`. `KeychainTests` with an in-memory backend: `onlyUsesItsOwnService()`, `replacingMovesTheOldValueAside()`, `usesThisDeviceOnlyAccess()`.
- **Notes:** The `SecItem*` functions sit behind a struct of closures. Host tests must never touch the real login keychain. The bundle id is the constant `net.brianpartridge.orchard`, so the Mac smoke build uses the same names in its own container. iCloud key-value storage is not here. See *Later*. The keychain has no user in this milestone. It is here because section 2 of the spec lists it in the sandbox.

### 23. Scoped notifications with a budget

- **Summary:** Add the `NotificationClient` that keeps each applet to its own notifications.
- **Acceptance criteria:**
  - [ ] List, replace, cancel and `cancelAll()` in one applet leave the other applet's requests as they were.
  - [ ] A request over the budget throws and changes nothing. The same id again is a replacement, not a new request.
  - [ ] Each request has the prefix, the applet's thread id, and its link in `userInfo["orchard.link"]`.
- **Test plan:** `NotificationIsolationTests`: `listShowsOnlyOwnRequests()`, `replacingKeepsTheOtherAppletsRequest()`, `cancelRemovesOneOwnRequest()`, `cancelAllLeavesTheOtherApplet()`. `NotificationBudgetTests`: `refusesARequestOverTheBudget()`, `replacingAtTheBudgetIsAllowed()`, `twoRequestsAtOnceCannotPassTheBudget()`. `NotificationRequestTests`: `carriesTheLinkAndTheThread()`.
- **Notes:** `AppletNotification` has `id`, `title`, `body`, `dateComponents`, `link: URL` and an optional category. One actor per applet makes "count, then add" one step. Use the in-memory system center in tests. An applet with no notification capability has a budget of 0. Permission is in ticket 28. These tests are part of "tests the shell keeps".

### 24. Design system components

- **Summary:** Add the shared look: colours, type, the applet tile, the empty state, the banner, and the modifiers that hide platform differences.
- **Acceptance criteria:**
  - [ ] Each component has snapshots in light, dark and the largest text size.
  - [ ] Every component compiles on macOS, and no applet needs a platform check to use it.
  - [ ] Every control has an accessibility label, and pointer hover works on the Mac.
- **Test plan:** `DesignSystemSnapshots`: `appletTile()`, `appletTileWithABadge()`, `emptyState()`, `banner()`. `BadgeTextTests`: `showsNothingForZero()`, `showsLargeCountsAs99Plus()`.
- **Notes:** Components: `AppletTile`, `EmptyState`, `Banner`, `Spacing`, and the modifiers `fullScreen(item:)`, `inlineTitle()`, `primaryToolbarItem`, `groupedListStyle()`, `reorderable(_:)`. Build only what tickets 26 to 48 use. `Platform` is not a dependency. Add the target here.

### 25. Applet host: one scope per applet

- **Summary:** Open an applet inside its own dependency scope, and never at app launch.
- **Acceptance criteria:**
  - [ ] After a launch of Orchard, no applet scope is prepared and no applet directory exists.
  - [ ] Opening applet A prepares only A, and leaves B's directory and settings untouched.
  - [ ] Inside an applet, every storage client and the logger belong to that applet.
  - [ ] A dependency that an applet adds is there for its screens and for its background work.
- **Test plan:** `AppletHostTests` with two test applets and temporary roots: `launchPreparesNoApplet()`, `openingAPreparesOnlyA()`, `clientsAreScopedToTheApplet()`, `theAppletsOwnDependenciesReachItsStore()`, `stateMadeLaterUsesTheAppletsDependencies()`, `preparesOncePerProcess()`, `openingTwiceReusesTheSession()`, `resetPreparesAgain()`.
- **Notes:** The steps are in *How an applet opens*. `Platform` adds `DependencyValues.scope(to: AppletID)`. `Shell` adds `AppletHost`, a `@MainActor` class behind the dependency `\.appletHost`. It keeps the sessions, because a view and a closure cannot live in TCA state. Calls: `open(id)`, `view(for:)`, `send(link, to:)`, `close(id)`, `reset(id)`. `close` ends the session and keeps the scope. `reset` drops both, so that Settings can move the data aside. Nothing here may name a database. The first two tests are part of "tests the shell keeps".

### 26. Launcher

- **Summary:** Show the applet tiles, open an applet full screen, and close it again.
- **Acceptance criteria:**
  - [ ] Pinned applets come first, then the most recently opened. The order survives a relaunch.
  - [ ] A tap opens the applet full screen, with the shell's close button. One applet is open at a time.
  - [ ] An applet that leaves out the current platform does not appear.
  - [ ] The Mac build has a keyboard shortcut that closes the applet.
- **Test plan:** `LauncherTests`: `pinnedAppletsComeFirst()`, `openingMovesAnAppletForward()`, `pinningSavesTheOrder()`, `hidesAppletsForAnotherPlatform()`. `AppTests`: `openingShowsTheApplet()`, `closingReturnsToTheLauncher()`. `LauncherSnapshots`: `threeApplets()`, `manyAppletsOnIPad()`.
- **Notes:** The shell has its own suite, `net.brianpartridge.orchard.shell`, through `\.keyValueStore`, with the key `launcher.v1`. A long press on a tile opens a menu. It has Pin now, and ticket 33 adds Info. The badge number comes in ticket 28. The current platform is a dependency, so that tests can set it. Use fake applets in tests until ticket 34.

### 27. Deep links and the banner

- **Summary:** Route every `orchard://` link to the right applet. Show "Link not recognised" for the others.
- **Acceptance criteria:**
  - [ ] `orchard://` closes the open applet and shows the launcher.
  - [ ] A link to an applet opens it, then gives it the rest of the link. This works from a cold start.
  - [ ] An unknown applet, an unknown route and an unknown id show the banner and change no data.
  - [ ] A hidden applet still opens from its link.
- **Test plan:** `DeepLinkRoutingTests`: `theLauncherLinkClosesTheApplet()`, `opensTheAppletThenSendsTheRoute()`, `anUnknownAppletShowsTheBanner()`, `anUnknownRouteShowsTheBannerInTheApplet()`, `aLinkDuringOpeningWaits()`, `aHiddenAppletOpens()`.
- **Notes:** `AppView` sends `onOpenURL` to the store. `AppletContext.reportUnrecognizedLink()` is how an applet reports an id that it cannot find. The banner goes away after 4 seconds on the test clock, and it never blocks a tap.

### 28. Notification permission, taps and badge

- **Summary:** Join the notification client to the shell: one delegate, one permission prompt, taps through the router, and one badge.
- **Acceptance criteria:**
  - [ ] A tap on a notification opens its link, also when Orchard was not running.
  - [ ] Orchard asks for permission only when an applet asks for it. It never asks at launch.
  - [ ] The app badge is the sum of the applets' counts. The tile shows its own count.
  - [ ] A notification shows while Orchard is open.
- **Test plan:** `NotificationShellTests`: `aTapGoesThroughTheRouter()`, `launchDoesNotAskForPermission()`, `theBadgeIsTheSum()`, `aTileShowsItsOwnCount()`, `aNotificationWithNoLinkOpensTheLauncher()`.
- **Notes:** The delegate class is in `Platform`, because the lint keeps `UNUserNotificationCenter` there. It gives an `AsyncStream` of responses, and `Shell` reads it. Set the delegate in `OrchardShell.init`, or a cold-start tap is lost. Add the three new calls to `AppletContext`. Save the counts in the shell's suite, so the sum is right at launch. `NotificationClient` joins the scope in `AppletHost`.

### 29. Background refresh

- **Summary:** Let an applet register one named background task, and run it inside the applet's scope.
- **Acceptance criteria:**
  - [ ] Each task in a manifest has the id `net.brianpartridge.orchard.<id>.<task>`.
  - [ ] CI fails if `App/Info.plist` and the manifests name different tasks, or if a capability needs an entitlement that is missing.
  - [ ] A run uses the applet's scope, and prepares it first if necessary. It plans the next run first.
  - [ ] If the system ends the run, the work is cancelled, and no data is lost.
- **Test plan:** `BackgroundRefreshTests`: `plansTheNextRunBeforeTheWork()`, `runsInsideTheAppletsScope()`, `aFailedRunEndsTheTask()`, `expiryCancelsTheWork()`. `RegistryTests`: `infoPlistListsEveryTask()`.
- **Notes:** Use `#if os(iOS)`, because `BGTaskScheduler` does not exist on macOS. `Applet` gets `static func refresh(task: String) async throws` with an empty default. Register every task in `OrchardShell.init`. The `Info.plist` list stays empty until ticket 40. The test finds the file from `#filePath`.

### 30. Settings: the Data screen and export

- **Summary:** Add Settings with a Data screen that lists every sandbox with its size, and exports one.
- **Acceptance criteria:**
  - [ ] The screen lists each applet, also a hidden one, with the size of its data.
  - [ ] A sandbox with no applet in this build shows as retired, and it can still be exported.
  - [ ] Export gives one zip with every file in the sandbox, and changes nothing.
  - [ ] The screen opens no file inside a sandbox, and prepares no applet.
- **Test plan:** `DataScreenTests`: `listsHiddenAndRetiredApplets()`, `showsTheSizes()`. `ExportTests`: `theZipHasEveryFile()`, `exportLeavesTheSandboxAsItWas()`, `exportResetsTheOpenAppletFirst()`, `exportWorksForARetiredApplet()`. `SettingsSnapshots`: `dataScreen()`.
- **Notes:** `Platform` adds `DataInventory` and `SandboxExporter`. Call the host's `reset` first, so that nothing writes. Then copy the whole directory to the temporary folder, with every file as it is. Make the zip with `NSFileCoordinator` and `.forUploading`. Share it with `ShareLink`. Not drawn in Figma.

### 31. Settings: quarantine and reset

- **Summary:** Let Brian move an applet's data aside, and see and export quarantined data.
- **Acceptance criteria:**
  - [ ] "Move data aside" needs a confirmation. It moves the directory and the key-value suite to quarantine, and the applet starts empty.
  - [ ] Each quarantine entry shows its date, size and reason, and can be exported. It has no remove button.
- **Test plan:** `MoveAsideTests`: `needsAConfirmation()`, `movesTheDirectoryAndTheSettings()`, `resetsTheOpenAppletFirst()`, `theAppletStartsEmpty()`. `QuarantineListTests`: `showsTheReason()`, `exportsAnEntry()`. `DataSnapshots`: `quarantine()`.
- **Notes:** Use `Quarantine` from ticket 21 and the exporter from ticket 30. Pending notifications of the applet are cancelled on a move aside.

### 32. Settings: About

- **Summary:** Show the version, the build and the git SHA.
- **Acceptance criteria:**
  - [ ] About shows the version, the build number and the short SHA, and one tap copies them.
- **Test plan:** `AboutTests`: `formatsTheBuildAndTheSHA()`, `copiesTheText()`. `AboutSnapshots`: `about()`.
- **Notes:** The bug form asks for "Settings, About". Read the values through an `AppInfo` dependency.

### 33. Applet info, hidden applets and search

- **Summary:** Add the long-press info sheet, hide applets behind their flag, and show search with many applets.
- **Acceptance criteria:**
  - [ ] A long press, then Info, shows the version, the data size, Export and Move data aside.
  - [ ] A hidden applet has no tile, but its data and its links work.
  - [ ] Search appears with more than 12 applets. It ignores case and accents.
- **Test plan:** `AppletInfoTests`: `showsTheVersionAndTheSize()`, `usesTheSameActionsAsSettings()`. `LauncherTests`: `hiddenAppletsHaveNoTile()`, `searchAppearsAfterTwelveApplets()`, `searchIgnoresCaseAndAccents()`. `LauncherSnapshots`: `searchWithThirteenApplets()`, `appletInfo()`.
- **Notes:** The menu from ticket 26 gets an Info item that opens the sheet. "Version" is Orchard's version. Use the reducers from tickets 30 and 31. Do not copy them.

### 34. Counter skeleton

- **Summary:** Add the `counter` applet: a tile, an empty root screen and a root link.
- **Acceptance criteria:**
  - [ ] The Counter tile shows with `plus.forwardslash.minus` in orange, on iPhone, iPad and Mac.
  - [ ] `orchard://counter` opens it.
- **Test plan:** `CounterRouteTests`: `theRootRoundTrips()`. `CounterRootTests`: `opensEmpty()`. `RegistryTests`: `counterIsRegistered()`. `CounterSnapshots`: `emptyRoot()`.
- **Notes:** Follow the `new-applet` skill. The database comes in ticket 35. The root shows `EmptyState` with the text "No counters yet". Write the applet's `README.md` and its row in `docs/applets.md`.

### 35. Counter data

- **Summary:** Add Counter's own database: the `counters` table, its first migration and its fixture. Add the shared test helpers for schemas and fixtures.
- **Acceptance criteria:**
  - [ ] The database file is inside Counter's sandbox directory, and opens when Counter opens.
  - [ ] The schema check passes, and the version 1 fixture opens with its rows unchanged.
  - [ ] Deleted counters stay in the table with `deletedAt` set.
  - [ ] A damaged file, or one with a migration that this build does not know, stays unchanged. Counter says that the data is safe.
- **Test plan:** `CounterSchemaTests`: `followsCloudKitsRules()`. `CounterMigrationTests`: `versionOneFixtureKeepsItsRows()`. `CounterQueryTests`: `theListHidesDeletedCounters()`, `theListIsInPositionOrder()`. `CounterOpeningTests`: `anUnknownMigrationLeavesTheFileUnchanged()`, `aDamagedFileStaysInPlace()`. `SchemaRuleTests`: one failing table for each rule and one good table. `FixtureTests`: `refusesToOverwriteAFixture()`, `migratesACopyNotTheOriginal()`.
- **Notes:**
  - All database code is in `Applets/Counter/Persistence/`. Open the file in `prepareDependencies(_:)` with `defaultDatabase(path:)` and the URL from `\.appletFiles`. Compare GRDB's `appliedIdentifiers` with the migrator's `migrations` before you migrate.
  - The table is in section 4 of the spec. The file is `counter.sqlite`. `id` is `TEXT PRIMARY KEY`, dates are text with a `strftime` default, `position` is `REAL`. Migrations are in `CounterMigrations.swift`. A new counter gets the last position plus 1.
  - The fixture has 4 counters: one normal, one negative, one at the largest number and one deleted. Record it only with `ORCHARD_RECORD_FIXTURES=1`, and checkpoint the database before the copy. Find the folder from `#filePath`.
  - `OrchardTestSupport` gets two helpers that Quotes also uses: one returns the CloudKit rules that a schema breaks, and one records or copies a fixture. They return values and do not import `Testing`.
  - UUIDs are lower-case text, so use lower case in raw SQL.

### 36. Counter links

- **Summary:** Add the five Counter routes and what they do.
- **Acceptance criteria:**
  - [ ] Every route in section 4 of the spec round-trips.
  - [ ] `new?title=Coffee` adds a counter. `increment` and `decrement` change one counter by 1.
  - [ ] An unknown or deleted id opens the list with the banner.
  - [ ] At the largest or smallest number, the link changes nothing.
- **Test plan:** `CounterRouteTests`: `everyRouteRoundTrips()`, `rejectsABadID()`, `rejectsAnEmptyTitle()`. `CounterLinkTests`: `newAddsACounter()`, `incrementAddsOne()`, `decrementSubtractsOne()`, `anUnknownIDShowsTheBanner()`, `aDeletedIDShowsTheBanner()`, `incrementStopsAtTheLargestNumber()`.
- **Notes:** Use URL conversions, not a custom `func print(`. The lint reads that as a log call. No route deletes, renames or resets. Write in one database transaction. Until ticket 37, the root shows the number of counters in place of the empty state, so that a link has a visible effect.

### 37. Counter list and edit sheet

- **Summary:** Show the counters with their buttons, and add or rename one. **Starts in Design.**
- **Acceptance criteria:**
  - [ ] Each row has a decrement button, the value and an increment button. The value saves at once and survives a relaunch.
  - [ ] The buttons turn off at the largest and the smallest number.
  - [ ] Add and rename use one sheet. Save is off for an empty title.
  - [ ] `counter/<id>` scrolls to that counter, and `counter/new` opens the sheet.
  - [ ] The screens match the approved wireframes.
- **Test plan:** `CounterListTests`: `incrementRaisesTheCount()`, `decrementGoesBelowZero()`, `buttonsTurnOffAtTheLimits()`. `CounterEditTests`: `addsACounterAtTheEnd()`, `renameKeepsTheCount()`, `anEmptyTitleCannotBeSaved()`. `CounterSnapshots`: `noCounters()`, `threeCounters()`, `longTitles()`, each in the three styles.
- **Notes:** `Root/RootFeature`, `Edit/EditFeature`. Read rows with `@FetchAll` in the state, never in a `body`. VoiceOver reads the title and the value together.

### 38. Counter reorder, delete and restore

- **Summary:** Reorder by drag, delete softly, and restore from Recently Deleted. **Starts in Design.**
- **Acceptance criteria:**
  - [ ] A dragged counter keeps its place after a relaunch.
  - [ ] A deleted counter leaves the list and appears in Recently Deleted. Restore puts it back with its count.
  - [ ] Nothing removes a counter for good, and no text promises it.
- **Test plan:** `CounterReorderTests`: `movingSetsAPositionBetweenNeighbours()`, `movingToTheTopAndTheBottom()`, `renumbersWhenTheGapIsTooSmall()`. `RecentlyDeletedTests`: `deleteSetsDeletedAt()`, `restoreKeepsTheCount()`, `newestDeletionIsFirst()`. `CounterSnapshots`: `recentlyDeletedEmpty()`, `recentlyDeletedWithTwo()`.
- **Notes:** Use `DesignSystem`'s `reorderable(_:)`. A move writes one row. Renumber only when two neighbours are closer than 0.000001.

### 39. Curate the quotes

- **Summary:** Make the bundled list of at least 100 public-domain quotes, each with a source that Brian can check.
- **Acceptance criteria:**
  - [ ] Each entry has a permanent id, the text, the author, the work, the year and a source URL.
  - [ ] Each work was published before 1931, and the text matches the source page.
  - [ ] No quote is there twice, and none is longer than 240 characters.
- **Test plan:** The PR has a table of every quote with its source link. Ticket 41 adds the tests that read the file.
- **Notes:**
  - **Brian starts this in a normal session.** The worker sandbox reaches GitHub only, so a worker could not check a source and might invent one.
  - The file is `OrchardKit/Sources/Applets/Quotes/Resources/quotes.json`, an array of `{"id","text","author","work","year","source"}`. Ids look like `austen-persuasion-01` and never change.
  - Use Project Gutenberg or Wikisource. A quote site is not a source.

### 40. Quotes skeleton

- **Summary:** Add the `quotes` applet with its capabilities: a tile, an empty root screen and a root link.
- **Acceptance criteria:**
  - [ ] The Quotes tile shows on iPhone, iPad and Mac, and `orchard://quotes` opens it.
  - [ ] The manifest has `.localNotifications(budget: 14)` and `.backgroundRefresh(task: "refresh")`. `App/Info.plist` lists the same task.
- **Test plan:** `QuotesRouteTests`: `theRootRoundTrips()`. `QuotesRootTests`: `opensOnToday()`. `RegistryTests`: `quotesIsRegistered()`. The test `infoPlistListsEveryTask()` now has a real task.
- **Notes:** Follow the `new-applet` skill. The symbol is `quote.opening`, and the tint is indigo. Add `net.brianpartridge.orchard.quotes.refresh` and the background mode `fetch` to `App/Info.plist`. The root is a `TabView` with plain titles for Today, History and Settings.

### 41. Choose the quote for a date

- **Summary:** Add the `QuoteProvider` and the rule that gives each date its quote.
- **Acceptance criteria:**
  - [ ] The same date always gives the same quote, also after a relaunch and after the bundled list grows.
  - [ ] No quote repeats until every quote was used.
  - [ ] The choice works with no network.
- **Test plan:** `QuoteFileTests`: `everyQuoteIsComplete()`, `idsAreUnique()`. `QuoteSelectionTests`: `theSameDateGivesTheSameQuote()`, `noRepeatInOneFullRound()`, `aNewRoundDoesNotStartWithTheLastQuote()`, `newQuotesJoinTheNextRound()`, `aDateBeforeTheFirstDayHasNoQuote()`.
- **Notes:**
  - `QuoteDay` is a year, month and day with the text form `2026-12-11`. It is used in routes, rows and ids.
  - At first use, save `shuffle.v1` through `\.keyValueStore`: a seed and a list of rounds. A round has its first day and its shuffled ids. Make a new round when a date is after the last one, and shuffle it with the seed plus the round number.
  - The seed comes from `\.withRandomNumberGenerator`. Write a small seeded generator, because Swift's own one takes no seed. Never change its algorithm.

### 42. Quotes data

- **Summary:** Add the `deliveries` table, its first migration and its fixture.
- **Acceptance criteria:**
  - [ ] The schema check passes, and the version 1 fixture opens with its rows unchanged.
  - [ ] Saving a date twice keeps one row, with its favourite and its opened time.
  - [ ] A damaged file, or one with a migration that this build does not know, stays unchanged. Quotes says that the data is safe.
- **Test plan:** `QuotesSchemaTests`: `followsCloudKitsRules()`. `QuotesMigrationTests`: `versionOneFixtureKeepsItsRows()`. `DeliveryTests`: `savingADateTwiceKeepsOneRow()`, `updatingKeepsTheFavourite()`, `historyHidesFutureDays()`. `QuotesOpeningTests`: `anUnknownMigrationLeavesTheFileUnchanged()`, `aDamagedFileStaysInPlace()`.
- **Notes:** All database code is in `Applets/Quotes/Persistence/`. Follow Counter's pattern and use its test helpers from ticket 35. The columns are in section 4 of the spec. The file is `quotes.sqlite`. `date` is text, such as `2026-12-11`. Look up the date and then insert or update, in one transaction. A date with a row always uses that row's quote. Ticket 41 gives the quote only for a new date. Migrations are in `QuotesMigrations.swift`.

### 43. Quotes links

- **Summary:** Add the four Quotes routes.
- **Acceptance criteria:**
  - [ ] Every route in section 4 of the spec round-trips.
  - [ ] `day/2026-12-11` selects that day. A day with no quote shows the banner.
  - [ ] No route changes data, except that a delivered day gets its opened time.
- **Test plan:** `QuotesRouteTests`: `everyRouteRoundTrips()`, `rejectsAnImpossibleDate()`. `QuotesLinkTests`: `aDayLinkSelectsTheDay()`, `aFutureDayShowsTheBanner()`, `aDayLinkSetsOpenedAtOnce()`, `historyAndSettingsSelectTheirTab()`.
- **Notes:** Convert `QuoteDay` with a URL conversion. Ticket 44 prints its notification links from these routes.

### 44. Schedule the 14-day window

- **Summary:** Plan the next 14 daily notifications, and schedule them through the scoped client.
- **Acceptance criteria:**
  - [ ] The window has the next 14 delivery times, with ids `quotes.daily.<date>`.
  - [ ] The local delivery time stays the same across a daylight-saving change.
  - [ ] A new delivery time moves all 14. Off cancels them, and leaves other applets alone.
  - [ ] Each notification opens its own day.
- **Test plan:** `DeliveryPlannerTests` with a fixed date, calendar and time zone: `startsTodayBeforeTheDeliveryTime()`, `startsTomorrowAfterIt()`, `keepsTheLocalTimeInTheSpringChange()`, `keepsTheLocalTimeInTheAutumnChange()`, `aMissingLocalTimeMovesForward()`. `SchedulerTests`: `fillsFourteenDays()`, `aSecondRunAddsNothing()`, `aNewTimeReplacesAll()`, `offCancelsOnlyQuotes()`, `staysInsideTheBudget()`, `eachNotificationLinksToItsDay()`.
- **Notes:** `DeliverySettings` is `settings.v1`: `isOn` (false) and the time (08:00). `DeliveryPlanner` is pure. The trigger uses date components with no time zone, so it follows the device. Write the `deliveries` row before the request. Cancel ids that left the window first, then add, so the budget is never passed.

### 45. Keep the window full

- **Summary:** Run the scheduler at each moment that the spec names.
- **Acceptance criteria:**
  - [ ] The window fills when the applet opens, and when Orchard returns to the foreground with Quotes open.
  - [ ] It also fills in the background refresh, and after a change of the time zone or the delivery time.
  - [ ] The background refresh works when Orchard is not open. It changes only Quotes' data.
- **Test plan:** `TopUpTests`: `openingFillsTheWindow()`, `theForegroundFillsTheWindow()`, `aTimeZoneChangeFillsTheWindow()`, `theRefreshTaskFillsTheWindow()`, `offSchedulesNothing()`, `twoTopUpsAtOnceGiveOneWindow()`.
- **Notes:** The root view sends `scenePhase` changes as actions. `TimeZoneChangesClient` in `Quotes/Clients/` gives the system notices as an `AsyncStream`. Make the top-up effect cancellable, so that a new one replaces the old one.

### 46. Quotes Today screen

- **Summary:** Show the quote of the day, with favourite and share. **Starts in Design.**
- **Acceptance criteria:**
  - [ ] Today shows the quote, the author and the work, also with notifications off.
  - [ ] Favourite survives a relaunch. Share sends the quote and its author.
  - [ ] At midnight, and after a return to the foreground, the screen shows the new day.
  - [ ] The screen matches the approved wireframes.
- **Test plan:** `TodayTests`: `showsTheQuoteForToday()`, `favouriteSaves()`, `theNextDayShowsTheNextQuote()`, `aLinkedPastDayShowsItsDate()`. `TodaySnapshots`: `shortQuote()`, `longQuote()`, `pastDay()`, each in the three styles.
- **Notes:** Move the day with the test clock. Today makes the day's row if it is missing. Use `ShareLink`. Link to Settings when notifications are off, if the approved wireframe has that link.

### 47. Quotes History screen

- **Summary:** Show past quotes, newest first, with a favourites filter. **Starts in Design.**
- **Acceptance criteria:**
  - [ ] Future days never show. The filter shows favourites only, and has its own empty state.
  - [ ] A tap opens that day. The screen matches the approved wireframes.
- **Test plan:** `HistoryTests`: `newestIsFirst()`, `hidesFutureDays()`, `theFilterShowsFavourites()`, `aTapOpensTheDay()`. `HistorySnapshots`: `manyDays()`, `noFavourites()`.
- **Notes:** A change of the date must refresh the list. Use the query from ticket 42.

### 48. Quotes Settings screen

- **Summary:** Turn the morning quote on or off and set its time. Explain a denied permission. **Starts in Design.**
- **Acceptance criteria:**
  - [ ] The first "on" asks for permission with one sentence that says why.
  - [ ] If permission is denied, the switch goes back to off, and the screen explains it and links to iOS Settings.
  - [ ] A new time moves the whole window. After permission is given in iOS Settings, the screen updates on return.
  - [ ] The screen matches the approved wireframes.
- **Test plan:** `QuotesSettingsTests`: `turningOnAsksForPermission()`, `aDenialTurnsItOff()`, `aNewTimeFillsTheWindow()`, `turningOffCancels()`, `returningFromSettingsChecksAgain()`. `QuotesSettingsSnapshots`: `off()`, `onWithATime()`, `permissionDenied()`.
- **Notes:** Use `AppletContext.requestNotificationPermission()` and `openSystemSettings()`. Wait half a second on the clock after the last time change before the window moves, so a spinning wheel makes one update.

### 49. pear: choose Claude or Copilot as the PR reviewer

- **Summary:** Let the repo variable `PEAR_PR_REVIEWER` decide whether the Claude critic or GitHub Copilot reviews a PR after self-review.
- **Acceptance criteria:**
  - [ ] With `copilot`, pear requests one Copilot review for each head commit that passed self-review, and starts no critic.
  - [ ] With `claude`, or with no variable, pear starts the critic as before.
  - [ ] With `copilot`, `pear/pr-review` is success only when Copilot reviewed the head commit and none of its threads is open.
  - [ ] When Copilot cannot review, the critic reviews that commit, and the PR gets one comment with the reason.
  - [ ] `pear status` names the PR reviewer in use, and shows a value that it does not know.
- **Test plan:** `PRReviewerSettingTests`: `noVariableMeansClaude()`, `anUnknownValueMeansClaudeAndIsShown()`, `aChangeAppliesToTheNextReview()`. `CopilotReviewTests`: `requestsOneReviewPerCommit()`, `aPendingRequestIsNotAnError()`, `waitsForTheReview()`, `anOpenThreadFails()`, `resolvingTheLastThreadPasses()`, `aReviewOfAnOlderCommitDoesNotCount()`, `aReviewThatCouldNotRunDoesNotCount()`. `CopilotFallbackTests`: `aRefusedRequestStartsTheCritic()`, `noReviewIn30MinutesStartsTheCritic()`, `commentsTheReasonOnce()`.
- **Notes:**
  - The contract is in *pear: the PR reviewer*. Keep `Dispatcher.plan` pure. The setting is a value in the snapshot.
  - Read the variable with `GET /repos/{owner}/{repo}/actions/variables/PEAR_PR_REVIEWER`. A 404 means no value.
  - New `Action` cases: `requestCopilotReview`, `setPRReviewStatus`.
  - Record one real Copilot review with comments and one without as fixtures. The fields are in GitHub's REST pages for pull request reviews and for Copilot code review.
  - Tests never ask for a real review. Brian checks the first real one.

## Coverage

"Done" means that the scaffold already has it on `main`. "Later" has its reason in the *Later* section.

| Spec | Requirement | Where |
| --- | --- | --- |
| 1 | One app for iPhone, iPad and Mac, one bundle id, the name Orchard, the scheme `orchard` | 2 |
| 1 | Tiles with symbol, name, tint and badge | 24, 26, 28 |
| 1 | Pinned first, then recent. Search with more than 12 applets | 26, 33 |
| 1 | Full screen with the shell's close button, one applet at a time | 26 |
| 1 | Applet info on a long press | 33 |
| 1 | Hidden applets keep their data and links | 27, 30, 33 |
| 1 | Manifest, entry point and scoped dependencies | 20, 25 |
| 1 | Capabilities checked against Info.plist and entitlements in CI | 29 |
| 1 | Applets hidden on a platform that they leave out | 26 |
| 1 | Deep links, the banner, and no link that destroys data | 20, 27, 36, 43 |
| 1 | Links inside notifications | 23, 28, 44 |
| 1 | Notification isolation, prefix, grouping and budget, with tests | 20, 23 |
| 1 | No "remove all" call anywhere | Done, `lint-sandbox.sh:65` |
| 1 | Permission, delegate and badge in the shell. Categories named `<id>.<name>` | 23, 28 |
| 1 | Background refresh | 29, 45 |
| 1 | Data screen, export, move aside, quarantine | 30, 31 |
| 1 | Diagnostics and the scoped logger | 22, 31, 32 |
| 1 | Retired applets keep their data | 30 |
| 2 | Sandbox directory, caches and scratch | 21 |
| 2 | Key-value suite and keychain service | 22 |
| 2 | One database per applet, opened by the applet | 35, 42 |
| 2 | Raw storage only in `Platform` | Done in the lint, and 19 for `App/` |
| 2 | Shell: isolation, and nothing opens early | 21, 22, 25 |
| 2 | Shell: move aside, quarantine and export | 21, 30, 31 |
| 2 | Shell: values that do not decode are kept, and atomic writes | 21, 22 |
| 2 | Applet: migrations only add, and run when the applet opens | Done in the lint, and 35, 42 |
| 2 | Applet: back up before migrating | The principle is in the skill. No ticket, because no applet has a version 2 |
| 2 | Applet: failed, unknown and damaged databases stay unchanged | 35, 42 |
| 2 | Applet: soft deletes and Recently Deleted | 35, 38 |
| 2 | Applet: user data in Application Support | 21, 35, 42 |
| 2 | Applet: a fixture for each schema version | 35, 42 |
| 2 | CloudKit's schema rules, with a test in each applet | 35, 42 |
| 2 | On the Mac: move aside, never delete | Done in the guard and `pear-trash`, and 9, 10 |
| 2 | Sync engine, containers, account status, iCloud key-value storage | Later |
| 3 | Xcode pin, deployment target, language mode, warnings as errors | 1, 2, 3 |
| 3 | Workspace and package layout, module rules | 2, 3, 19, 20 |
| 3 | TCA trait, dependencies, routing, persistence | 3, 20, 35 |
| 3 | Host tests, simulator tests, pinned snapshots | 1, 2, 3 |
| 3 | Under 60 seconds, under 1 second for each test, under 15 minutes for CI | 19 |
| 3 | String Catalogs, labels, the largest text size | 3, 24 and each screen ticket |
| 3 | Mac touches from `DesignSystem` | 24, 26. Extra windows: Later |
| 3 | Mac build and launch test on every PR | 2 |
| 3 | Launch under 500 ms, applet open under 150 ms | *Milestone exit*, by hand. A test: Later |
| 4 | Counter: data, behaviour, screens, links | 34 to 38 |
| 4 | Quotes: source and selection | 39, 41 |
| 4 | Quotes: 14-day window, daylight saving, top-ups | 44, 45 |
| 4 | Quotes: data, screens, links | 40, 42, 43, 46, 47, 48 |
| 5 | Ready rules, review loop, push clears the reviews, auto-merge | 5, 7 |
| 5 | Shaping, spec gate, plan gate and design gate | 11 |
| 5 | Questions in the Claude app, and the check without a terminal | 14, 15 |
| 5 | Release and Release Mac workflows | 18, and Brian's prerequisites |
| 5 | Tester notes | Done, `ci_post_xcodebuild.sh` |
| 5 | "Shipped in build N", and the count of builds in the month | 17 |
| 5 | TestFlight builds from a PR | 16 |
| 5 | Crashes and feedback go to the inbox | Later |
| 6 | One query, leases, limits, worktrees, `claude -p` | 4, 5, 6, 7 |
| 6 | Fable first, Opus as the fallback, `model:fallback` | 6, 7 |
| 6 | Stuck detection and salvage | 10 |
| 6 | Watchdog and digest | Done, as Desktop scheduled tasks |
| 6 | `status.json`, `pear status --json`, log tails, history | 12 |
| 6 | The status page | 13, and 17 for its shipping part |
| 6 | The Pear applet | Later |
| 6 | The worker sandbox and the three checks | 8 |
| 6 | pear-robot's token, its git identity and a clean environment | 6 |
| 6 | Guard hook, deny rules, `pear-trash` | Done |
| 6 | Simulators named `pear-<worker>`. Build folders left out of Time Machine | 1, 6 |
| 8 | The scaffold | Done, repaired by 1, 8, 18 and 19 |
| 9 | Phase 4 steps | *Brian's prerequisites*, *Start by hand, then hand over*, *Milestone exit* |
| 10 | The table of gaps | Each gap is in a row above |

**Tests the shell keeps** (`testing` skill):

| Test | Ticket |
| --- | --- |
| A launch prepares no applet scope | 25 |
| Opening A prepares only A, and leaves B untouched | 25 |
| Notification isolation and the budget refusal | 23 |
| The registry: valid manifests, one id each, budgets of 64 or less | 20 |
| The Mac app starts and shows the launcher | 2 |

## Filing

- Create one epic, "Milestone 0: Orchard foundation", and 49 sub-issues in this order. Add the blockers after all issues exist, because tickets 16 and 17 wait for 18.
- Tickets 37, 38, 46, 47 and 48 start in Design. The others start in Ready. pear waits for the blockers itself.
- Assign tickets 1 to 8, 14 and 39 to Brian. pear skips a ticket with an assignee.
- Use `--body-file` for every body. The guard hook blocks a `gh` command that has the text `approved:` in it.
- Link each ticket to its section of this plan and to the parts of *Approach* that it names.

## Milestone exit

Brian does these checks when ticket 48 ships.

- [ ] On the iPhone: three counters keep their values after a relaunch and after an update from TestFlight.
- [ ] On the iPhone: a morning notification arrives, and a tap opens its day.
- [ ] With Instruments on the iPhone: a cold launch takes less than 500 ms, and an applet opens in less than 150 ms.
- [ ] On the Mac: the TestFlight build starts, and both applets work.
- [ ] The smoke test: file the idea "Counter: show the total of all counters", and watch it pass every gate to TestFlight.

## Risks

- **Data loss in a migration.** Each applet must protect its own data, and the shell does not check it. The skill, the reviewer and the critic carry this rule. No ticket ships a second schema version. The first one that does needs a backup, a fixture and a careful review.
- **A dev build touches Brian's real data on the Mac mini.** The test build has its own bundle id, so it has its own container. Brian's TestFlight app is never opened by a test.
- **The worker sandbox stops the simulator.** This is the largest unknown. Ticket 8 finds out before the handover. If `make test-ios` and `make test-mac` must run outside it, the guard hook and the tool rules still apply.
- **Two workers run the Mac UI test at once.** Each has its own bundle id. If the two windows still fight for focus, add a file lock to `make test-mac`.
- **Snapshots differ between this Mac and CI.** Model, runtime and Xcode build are the same on both. Ticket 3 proves it with the first images. If they differ, stop there.
- **CI is too slow.** Cold builds of swift-syntax, TCA and GRDB run for three destinations. Ticket 3 measures the time, and ticket 19 splits the job if necessary.
- **pear starts workers again and again.** The retry limit stops after two tries for the same commit. Brian can stop everything with `launchctl bootout`.
- **Copilot uses up its credits.** The critic then takes over, and pear says so on the PR. GitHub gives estimates only, so Brian watches the usage of `pear-robot` in the trial.
- **No one checks the shepherd's answer to Copilot.** Copilot does not read replies. The shepherd must prove that a serious comment is wrong before it resolves the thread.
- **The disk fills up.** pear starts nothing below 20 GB free. Ticket 9 gives space back. Until then Brian removes merged worktrees himself.
- **All reviews run on one model.** With no Fable credits and no Copilot, every `risk:high` review runs on Opus. Brian should read tickets 6, 10, 25, 35 and 42 himself.
- **Many tickets touch `Shell` or `Platform`.** The overlap rule runs them one after the other. This is slower, but it prevents conflicts.

## Later

- **iCloud sync:** `.cloudSync`, the sync engine, account status, iCloud and push entitlements, and iCloud key-value storage. No applet syncs in version 1. Code without a user would be untested.
- **The Pear applet,** with controls to pause and retry. The spec makes it the first applet after these two.
- **Crashes and feedback from TestFlight into the inbox.** No build exists yet. The `release` skill has the manual steps until a ticket automates them.
- **Automatic speed tests** for launch and applet open. CI machines vary too much for a 150 ms limit.
- **Extra windows on the Mac and the iPad.** The launcher opens one applet at a time in version 1.
- **Widgets, App Intents, universal links and Live Activities.** The spec leaves them out of version 1.
- **A separate macOS account for pear.** The spec calls it a stronger wall for a later time.
- **Quotes from the network.** `QuoteProvider` leaves room for it.
