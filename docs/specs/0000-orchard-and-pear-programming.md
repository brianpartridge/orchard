# Software Factory and Everything App: Spec and Setup Plan

Dec 10, 2026 · @Brian Partridge

## Summary

Orchard is one SwiftUI app for iOS 27 that hosts small, sandboxed applets. Pear Programming is the agent workflow that takes an idea to a TestFlight build. Brian approves at four points: the spec, the ticket plan, wireframes for new applets, and any new dependency. Everything else runs unattended on the Mac mini.

### Decisions

| Area | Decision | Why |
| --- | --- | --- |
| Code hosting | Public GitHub repo `orchard`, CI on GitHub-hosted `xcode-27` runners | Standard runners are free for public repos |
| Idea inbox | Private repo `orchard-inbox` | Raw ideas may be personal; only approved specs become public |
| Agent identity | GitHub machine account `pear-robot` | Brian's approvals stay distinguishable from agent actions |
| Architecture | Composable Architecture (TCA) 1.x with build settings from Point-Free's TCA 1 guidance; an Xcode workspace with one SPM module per applet, laid out per the pfw-spm skill; move applets to TCA 2 one at a time once it ships | Stable today; a strict structure keeps agent code consistent |
| Persistence | The shell gives each applet a private directory, UserDefaults suite and keychain service. What an applet keeps there, its database included, is the applet's own concern | Applets cannot reach each other's data, and the shell stays simple |
| Tickets | GitHub Issues plus one GitHub Project | Free, scriptable with `gh`, usable from GitHub Mobile |
| Models | Fable shapes, plans, and reviews high-risk changes; Opus implements, reviews, and shepherds PRs | Matches the planning/implementation split; Fable runs when the plan allows, otherwise Opus. Every Claude review runs at high effort |
| Orchestration | A `pear` CLI run by launchd every 5 minutes starts Claude Code workers in git worktrees; Claude Desktop scheduled tasks run the watchdog and digest | Parallel and reliable; Desktop adds run history and phone alerts |
| Review | The author gets an early review from a fresh Claude agent before each push, then one independent PR reviewer checks the whole change and every line. The PR reviewer is the Claude critic or GitHub Copilot, set by the repo variable `PEAR_PR_REVIEWER` | Problems that are cheap to find go before the push, so a PR needs fewer rounds and less of the usage limit |
| Release | Merge to `main` → Xcode Cloud archive → TestFlight internal group | 25 compute hours a month come with the developer membership |
| Wireframes | Figma for new applets and large flows; none for small UI changes | Agents can write to Figma only on a paid plan |
| Tool versions | mise pins every command-line tool (asc, gh, jq, xcbeautify) in the repo's mise.toml; .xcode-version pins Xcode | The Mac mini, the agents and CI run identical versions |
| App Store Connect | Agents drive it with the asc CLI: builds, TestFlight groups and testers, feedback, crashes, Xcode Cloud status, signing | Scriptable, so nothing after setup needs the web UI |
| Run status | pear writes status.json every tick; a read-only page on the Mac mini, on the home network; a Pear applet later | Live and private, with no commit churn in the public repo |
| iCloud sync | Every schema follows CloudKit's rules from day one; each applet opts into SQLiteData sync with its own CloudKit container | Turning sync on later needs no data migration |
| Platforms | iPhone, iPad and a Mac Catalyst app from one target; applets platform-agnostic by default | One codebase on three platforms; Mac-specific code stays in three modules |
| PR builds | Brian's testflight label sends an open PR to TestFlight as a build of the same Orchard app | Test on device with real data before merging; each applet backs up before it migrates and refuses a database it does not know |
| Questions to Brian | Asked in the Claude app through Remote Control sessions on the Mac mini; always recorded on the GitHub issue | Answer with a tap wherever Brian is; GitHub stays the source of truth |

### Human gates

1. **Spec sign-off.** Brian approves the spec PR.
2. **Plan approval.** Brian approves the plan PR; only then do tickets become Ready.
3. **Wireframe approval.** New applets and large flows only; Brian adds the `approved:design` label.
4. **New dependency.** Any change to `Package.swift` or `Package.resolved` needs Brian's review (enforced with CODEOWNERS).

Sections 1 to 4 specify the product, 5 and 6 the factory, 7 what to buy, 8 the repo scaffold (delivered as `orchard-scaffold.zip`), 9 the setup checklist, and 10 the gaps, risks and settled choices.

## 1. Orchard: the app

Orchard launches applets in-process from a home-screen-style launcher, and any applet screen can be opened by an `orchard://` link. It ships only to TestFlight internal testers for now.

### Scope for version 1

- **Devices:** iPhone, iPad and Mac from one app target: iOS 27 on iPhone and iPad, and a Mac Catalyst build ("Optimize Interface for Mac") under the same bundle ID, so one App Store Connect record covers all three.
- **Users:** Brian and internal testers. No accounts, no server, no analytics.
- **Out of scope for v1:** widgets, App Intents and Shortcuts, universal links, Live Activities. Each is a later shell capability that applets opt into. iCloud sync is designed in from the start (section 2). [Spec 0001](0001-icloud-sync.md) turns it on for Counter and Quotes.

### Launcher

- A grid of applet tiles: SF Symbol, name, accent color, optional badge count.
- Ordering: pinned first, then the others. Each group is in the fixed order in which the applets were added to the app; a new applet goes at the end, and opening an applet never moves a tile. Search appears once there are more than 12 applets.
- Tapping a tile presents the applet full screen. One applet is open at a time. The shell owns how an applet closes, and draws nothing over the applet at rest: a swipe up from the bottom edge on iPhone and iPad, and the title bar button, the File menu and Esc on the Mac.
- Long press shows applet info: version, data size, and the data actions (export, move data aside).
- Hidden applets (behind a feature flag) do not appear but keep their data and deep links.

### The applet contract

Every applet is a Swift package target that exposes one `AppletManifest` and one entry point. The shell knows nothing else about it.

| Manifest field | Example | Rule |
| --- | --- | --- |
| `id` | `counter` | Lowercase, `[a-z][a-z0-9-]*`, permanent once shipped; it names the data sandbox and the URL host |
| `displayName` | Counter | Shown on the tile |
| `symbol`, `tint` | `plus.forwardslash.minus`, `.orange` | Tile appearance |
| `capabilities` | `[.localNotifications(budget: 14), .backgroundRefresh]` | Checked against Info.plist and entitlements in CI |
| platforms | \[.iPhone, .iPad, .mac\] | All three by default; the launcher hides an applet on a platform it leaves out |
| `routes` | typed `Route` enum | Every route has a parse/print round-trip test |

The entry point builds the applet's root view inside a dependency scope the shell prepares: storage clients, clocks, notification client and logger are all pre-scoped to that applet's `id`.

### Deep links

- Format: `orchard://<applet-id>/<path>?<query>`. `orchard://` alone opens the launcher.
- The shell parses the host into an applet id and hands the rest to the applet's router, built with Point-Free's swift-url-routing so routes both parse and print.
- Unknown applet or route: open the launcher (or the applet's root) and show a non-blocking "Link not recognized" banner. Never crash, never guess.
- Links may create, open, increment or navigate. Links never delete, reset or overwrite data; those actions always need an in-app confirmation.
- Notifications carry their deep link in `userInfo["orchard.link"]`, so tapping one uses the same router.

### Shell services

| Service | What the shell owns | What an applet sees |
| --- | --- | --- |
| Notifications | The single `UNUserNotificationCenter` delegate and the permission prompt | A client that can only schedule, list and cancel identifiers prefixed `<id>.` |
| Notification budget | iOS keeps at most 64 pending local notifications per app, shared by every applet | A fixed budget declared in the manifest; the shell rejects requests beyond it |
| Background refresh | BGTaskScheduler identifiers, which must be listed in Info.plist at build time | A registration hook for identifiers named `net.brianpartridge.orchard.<id>.<task>` |
| Data management | Export, move-aside, quarantine and the Data screen in Settings, always on an applet's whole directory | Nothing; applets never touch other applets' storage |
| Diagnostics | Build number, git SHA, quarantine contents | A scoped `os.Logger` (subsystem = bundle id, category = applet id) |

### Notification isolation

Each applet schedules its own local notifications through a scoped `NotificationClient`, and no applet can see, replace or remove another applet's requests.

- **Prefixed identifiers.** The client adds `<applet-id>.` to every request id it schedules and filters every list to that prefix, so an applet never sees another applet's ids.
- **No "remove all".** The client has no wrapper for `removeAllPendingNotificationRequests()` or `removeAllDeliveredNotifications()`. Its `cancelAll()` lists the applet's own pending and delivered requests and removes exactly those ids. Lint bans both system calls everywhere, `Platform` and `Shell` included.
- **Fair share of the 64.** iOS keeps only the 64 soonest-firing pending requests per app and silently drops the rest, so one applet scheduling too many could push out another's. The client refuses a request beyond the applet's manifest budget, and the registry test fails if budgets total more than 64.
- **Shared pieces stay with the shell.** Permission, the delegate, notification categories and the app icon badge are app-wide. Applets ask the shell for permission, name categories `<applet-id>.<name>`, and report their own badge count; the shell shows the sum.
- **Grouping.** Each request's `threadIdentifier` is its applet id, so Notification Center groups them per applet.
- **Tests.** A `Platform` test schedules requests for two applets and proves that list, replace, cancel and `cancelAll()` in one applet leave the other's requests untouched. Another proves the budget refusal.

### Applet lifecycle

An applet moves through **registered → visible → hidden → retired**. Retiring removes the code but never the data: the shell keeps the sandbox, lists it under Settings → Data, and lets Brian export it.

### Identity

- Home-screen name: **Orchard**. The App Store Connect app name must be unique across the whole store even for TestFlight-only apps, so it may need a suffix, for example "Orchard by Partridge".
- URL scheme: `orchard`. Another installed app could claim the same scheme; acceptable until universal links.

## 2. Persistence sandboxing and data safety

An applet can only reach its own storage, because the shell injects pre-scoped clients and CI bans the raw APIs everywhere else. Orchard never deletes or overwrites user data on its own. The shell treats an applet's directory as a closed box: it knows nothing about databases, schemas, migrations or backups. Each applet looks after its own data and follows the principles below.

### Sandbox layout

| Store | Scope for applet `<id>` | Access |
| --- | --- | --- |
| Sandbox directory | `Application Support/Applets/<id>/`, laid out however the applet likes; caches in `Caches/Applets/<id>/`; scratch in `tmp/Applets/<id>/` | `AppletFileSystem`, rooted at the sandbox directory; rejects absolute paths and `..` |
| Key-value | UserDefaults suite `net.brianpartridge.orchard.applet.<id>` | `KeyValueStore` dependency; the applet's `defaultAppStorage` is overridden so `@Shared(.appStorage)` lands in the suite |
| SQLite | Any file name the applet chooses, inside its sandbox directory (WAL mode) | The applet opens it, and sets SQLiteData's `defaultDatabase` in its own dependency scope |
| Keychain | `kSecAttrService` = `net.brianpartridge.orchard.applet.<id>`, `AfterFirstUnlockThisDeviceOnly` | `KeychainClient` that cannot query outside its service |
| Notifications | Identifiers prefixed `<id>.` | Scoped `NotificationClient` |

`Application Support/Applets/<id>/` is the applet's sandbox. The shell creates it, and the applet keeps its database and any other files anywhere inside it, under names it picks. Export and quarantine always act on the whole directory, and the shell never opens a file in it.

Only the `Platform` module may call `UserDefaults.standard`, `UserDefaults(suiteName:)`, `FileManager` directory lookups, `SecItem*` or `UNUserNotificationCenter`. An applet opens its database only inside its sandbox directory. A CI script (`Scripts/lint-sandbox.sh`) fails the build if those appear elsewhere.

### What the shell guarantees

1. **Isolation.** An applet reaches only its own directory, suite, keychain service and notifications.
2. **Nothing opens early.** Launching Orchard opens no applet. The shell prepares an applet's scope the first time something opens it: the launcher, a deep link, a notification action or a background task.
3. **Move aside, never delete.** "Move data aside" moves the whole directory (not copied and deleted) to `Application Support/Quarantine/<id>/<timestamp>/` with a `reason.json`. Quarantined data stays exportable.
4. **Undecodable values are kept.** If a stored value no longer decodes, the raw value moves to `__quarantine.<key>.<timestamp>` in the same suite and the default is used.
5. **Writes are atomic.** The scoped file client writes to a temporary name and renames it over the old file in one step. A file is never written in place, so a crash leaves the old file or the new one. The client keeps no copy of the old file.

### Principles for an applet's own data

Each applet applies these itself, in its own module. Reviewers check them. The shell does not enforce them and has no code for them. An applet adds each mechanism when it first needs it: one that has shipped a single schema version has nothing to back up before a migration.

1. **Migrations only add.** Migrations may add tables, columns and indexes. Renames copy into a new table and keep the old one as `_legacy_<name>_v<N>`. `DROP`, destructive `ALTER`, and `eraseDatabaseOnSchemaChange` are banned by lint, including in DEBUG builds.
2. **Migrate when the applet opens.** An applet opens its database and runs its pending migrations when the shell prepares its scope, never at Orchard launch. Its sync engine, if any, starts after that.
3. **Back up before a risky change.** Before a step that can lose or damage data, such as a migration of a database that holds data, the applet makes a backup inside its own sandbox directory. If the backup fails, the step does not run. The applet keeps one backup for each kind of step, not a series. A new backup replaces the old one only when it is complete.
4. **A failed migration changes nothing.** Each migration runs in a transaction. If one fails, the applet says that the data is safe, logs the error and leaves the file as it is.
5. **Never write to a database you do not know.** If the database holds migrations this build does not know, such as one applied by a PR build that never merged, the applet leaves it unchanged and says so.
6. **Quarantine what cannot be opened.** Before the applet replaces or discards a file or value that it cannot open or decode, it moves it to quarantine, because it can still hold good data. Quarantine is not a history: a file that opens normally is replaced without a copy.
7. **Never replace a damaged database.** If the file will not open, the applet leaves it in place and says so. It starts empty only after Brian moves the data aside.
8. **User deletes are soft.** Deleting an item sets `deletedAt`; a "Recently Deleted" list restores it.
9. **Everything that matters is in Application Support,** which iOS includes in device backups. Only regenerable data goes in Caches.
10. **Every build opens every earlier database.** Each shipped schema version stays in the applet's tests as fixed SQL text, in `Tests/<Name>AppletTests/ShippedSchemas/`, with its tables, some rows and its migration records. The tests make a database from each text, migrate it to the current schema and check that the rows survive. They also check that the migrations still make each shipped schema.

### CloudKit sync, ready from day one

Any applet can turn on iCloud sync later without migrating its data, because every applet's schema follows CloudKit's rules from its first migration. Each applet decides in its own spec. [Spec 0001](0001-icloud-sync.md) turns sync on for Counter and Quotes.

Rules for every table, synced or not:

- Every table has a primary key holding a UUID, join tables included. No auto-incrementing integer keys.
- No `UNIQUE` constraints besides the primary key, because CloudKit cannot enforce uniqueness across devices.
- Every `NOT NULL` column has a default, so rows written by an older build still sync.
- Relationships use UUID foreign keys.
- Deletes stay soft (`deletedAt`), so a delete syncs as an edit that can be undone instead of erasing the row on every device.
- A schema test in each applet checks these rules against `sqlite_master`, so a violation fails CI long before sync is turned on.

How an applet turns sync on:

1. Its spec says so and names what syncs. The plan lists the applet's CloudKit container, `iCloud.net.brianpartridge.orchard.<applet-id>`, which Brian creates in the developer portal.
2. The manifest declares `.cloudSync(container:)`. The applet creates its SQLiteData `SyncEngine` when it opens its database, so it syncs only that database.
3. Each syncing applet gets its own container, because Apple advises against running several sync engines against one CloudKit database in production. The cloud copy is sandboxed per applet, like the local one.
4. The shell owns what is app-wide: the iCloud account status, remote-notification registration (the app target carries the iCloud, Push Notifications and remote-notification background capabilities), and sync status in Settings → Data.
5. Settings that should follow the user go in `NSUbiquitousKeyValueStore` through the scoped `KeyValueStore`, with keys prefixed `<applet-id>.`. Its size limit is per app, so applets get budgets, as with notifications.

Sync and data safety:

- Moving an applet's data aside closes the applet first, which stops its sync engine, and never sends deletions to iCloud. The fresh sandbox downloads the cloud copy again.
- The principles above still apply. CloudKit's production schema can only grow, which matches Orchard's add-only migrations.

### Data-safety rules for agents on the Mac

The same rule holds on the Mac mini: move aside, never delete. Section 6 lists the guardrails that enforce it (the Claude Code sandbox, a command guard hook, `pear trash`, Time Machine).

## 3. Engineering standards

Orchard is an Xcode workspace holding a thin app project and one local Swift package in which every applet is its own module. It builds with Xcode 27 (Swift 6.4), and its concurrency settings follow Point-Free's TCA 1 guidance now and tighten as applets move to TCA 2. The pfw skills define how features are written; this section adds Orchard's own rules.

### Toolchain and settings

- **Xcode 27.x**, the same minor version on the Mac mini and on the GitHub `xcode-27` runner image. Deployment target iOS 27.0. The .xcode-version file pins Xcode and mise.toml pins every command-line tool, so the Mac mini and CI run identical versions.
- **Concurrency settings follow the pfw TCA 1 guidance.** Modules without TCA (`AppletKit`, `Platform`, `DesignSystem`) use the Swift 6 language mode with complete checking. TCA feature modules use the language mode and checking level the ComposableArchitecture skill recommends for 1.x, without main-actor default isolation. Each move toward TCA 2 tightens them; the goal is Swift 6 mode everywhere.
- **Warnings are errors** in CI. Formatting and linting use `swift format` from the toolchain with a checked-in `.swift-format`.
- **Layout follows the pfw-spm skill.** `Orchard.xcworkspace` contains `Orchard.xcodeproj` (a thin app target: `@main`, Info.plist, entitlements, assets) and the local package `OrchardKit`. Every applet is its own target and library product with its own test target, so agents rarely touch the `.xcodeproj`.

### Modules and dependency rules

- **Applets** depend on `AppletKit`, `Platform`, `DesignSystem` and Point-Free libraries. Never on `Shell`, never on another applet.
- **`AppletRegistry`** is the only target that lists every applet. Adding an applet touches `Package.swift`, one line in the registry, and the new folder.
- **`Shell`** depends on the registry, never on an applet directly.
- `Scripts/check-deps.sh` reads `swift package dump-package` and fails CI if any rule breaks.

&#91;embedded content: Orchard package modules · 5 layers\]

Arrows point from a module to what it may import; the Shell reaches applets only through the registry.

### Point-Free practices

- **TCA 1.x, latest release,** with the `ComposableArchitecture2Deprecations` package trait on, so new code avoids APIs that 2.0 removes. Features use `@Reducer`, `@ObservableState` and stores scoped per screen.
- **Effects** use `.run` with structured concurrency and explicit cancellation ids. No Combine, no `DispatchQueue`, no `Task.detached`, no `Timer`.
- **Every outside-world value is a dependency:** clocks, `date`, `uuid`, `calendar`, `timeZone`, `locale`, storage, notifications, network. Each client has a live value and an unimplemented test value.
- **Navigation** uses TCA's tree-based (`@Presents`) and stack-based (`StackState`) tools. **Persistence** uses SQLiteData (`@Table`, `@FetchAll`, migrations). **Routing** uses swift-url-routing.
- `@unchecked Sendable` and `nonisolated(unsafe)` need a comment explaining why they are safe, and the reviewer checks every one.

### Tests

- **Swift Testing** (`@Test`, `#expect`) for all new tests. Reducers are tested with an exhaustive `TestStore`.
- **No waiting.** No `sleep`, no `Task.sleep`, no expectation timeouts, no polling. Time moves only through `TestClock` or `ImmediateClock`; dates, ids and time zones come from dependency overrides.
- **Fast by construction.** Logic targets also build for macOS, so `swift test` runs on the Mac host with no simulator. CI compiles the iOS and Mac Catalyst apps, but no test starts the app or a simulator.
- **Budgets:** the host unit suite finishes in under 60 seconds; a slow test or a slow suite does not fail CI, and #168 decides the limits again; a whole PR CI run stays under 10 minutes.
- **Snapshot tests are on hold,** because they slow each iteration. **There are no SwiftUI previews,** because nobody opens them. Neither comes back unless Brian asks.
- **Required per change:** reducer tests for new behavior, a migration test for each schema change, and a round-trip test for each new route.

### Code rules

- No force unwraps or `try!` outside tests. Programmer errors go through `reportIssue`; user-facing errors become state.
- No singletons and no global mutable state. No `print`; use the scoped `os.Logger`.
- Strings live in String Catalogs. Every control has an accessibility label, and layouts hold up at the largest Dynamic Type size.
- Performance targets: cold launch to launcher under 500 ms, applet open under 150 ms, no database reads in a `body`.

### Platform-agnostic by default

Applets are written once for iPhone, iPad and Mac. Platform differences live in `DesignSystem`, `Platform` and `Shell`, never in an applet's reducers.

- **Reducers and clients never import UIKit or AppKit and never check the platform.** They already build for macOS so host tests run without a simulator; that same rule keeps them platform-neutral.
- **Views are SwiftUI only** and adapt to available width and size class, not to the device. Mac touches such as menu commands, keyboard shortcuts, extra windows and pointer hover come from `DesignSystem` modifiers.
- **`#if targetEnvironment(macCatalyst)`** is allowed only in `DesignSystem`, `Platform` and `Shell`; lint enforces it.
- **An applet that needs something the Mac lacks** leaves `.mac` out of its manifest's `platforms`, and the launcher hides it there. HomeKit, for example, reaches the Mac only through Catalyst, which keeps such applets possible.
- **CI builds the Mac Catalyst destination on every PR**, next to the iOS build.

### What "no slop" means in review

The reviewer agent rejects a PR for any of these, so they read as concrete rules rather than taste:

- Code nothing calls, parameters nothing uses, abstractions with one implementation "for later".
- Comments that narrate what the code does instead of why.
- A new helper that duplicates an existing one, or a second way of doing something `AppletKit` already does.
- `catch` blocks that swallow errors, or `try?` that hides a failure the user should see.
- Tests that only assert on mocks, or tests that cannot fail.
- Magic numbers and strings without a name, or names that drift from the spec's vocabulary.
- A diff larger than the ticket asks for.

## 4. First applets

The two first applets are small on purpose: together they exercise every shell service once (database, key-value settings, notifications, background refresh, deep links, soft delete), so they become the reference examples agents copy from.

### Counter (`counter`)

A list of named counters, each with a decrement button, its value and an increment button.

- **Data:** one table, `counters`: `id` (UUID), `title`, `count` (Int, default 0), `position` (Double, for reordering), `createdAt`, `updatedAt`, `deletedAt` (nullable).
- **Screens:** the list (empty state with an Add button); an add-or-rename sheet; Recently Deleted with Restore.
- **Behaviour:** add, rename, reorder by drag, increment, decrement, delete (soft), restore. Counts may go negative. The buttons disable at `Int.max` and `Int.min` rather than overflowing.
- **Deep links:** `orchard://counter`, `orchard://counter/new?title=Coffee`, `orchard://counter/<id>`, `orchard://counter/<id>/increment`, `orchard://counter/<id>/decrement`. An unknown id opens the list with the banner.
- **Done when:** reducer tests cover every action; the migration test opens the database of version 1; every route round-trips; data survives an app relaunch on device.

### Quote of the Day (`quotes`)

One inspirational quote per day, delivered as a local notification each morning, with a history of past quotes.

- **Source:** v1 bundles a curated JSON file of public-domain quotes behind a `QuoteProvider` dependency. It works offline, keeps tests deterministic and avoids licensing questions. A network source can replace it later without touching the feature.
- **Selection:** the quote for a date comes from a seeded shuffle stored at first launch. No quote repeats until the whole list has been used. The same date always maps to the same quote.
- **Scheduling:** notification content is fixed when scheduled, so the applet keeps a rolling window of the next 14 days (its notification budget). It tops up on launch, on foreground, from a daily background refresh, and when the time zone or the delivery time changes. Triggers use calendar components so the local time holds across daylight-saving changes.
- **Settings:** delivery time (default 08:00), on/off. If permission is denied, the screen explains why and links to iOS Settings.
- **Data:** `deliveries` table: `id` (UUID), `date`, `quoteID`, `scheduledAt`, `openedAt` (nullable), `isFavorite` (default false). There is one row per date, which the applet keeps by updating a date's row if it exists, because CloudKit's rules allow no `UNIQUE` constraint. Settings live in the applet's key-value suite.
- **Screens:** Today (quote card, favourite, share); History (newest first, favourites filter); Settings.
- **Deep links:** `orchard://quotes`, `orchard://quotes/day/2026-12-11`, `orchard://quotes/history`, `orchard://quotes/settings`. Each notification opens its day.
- **Done when:** tests with a fixed date, calendar and time zone prove the 14-day window, the daylight-saving case, the no-repeat rule and the budget limit; the notification client records identifiers prefixed `quotes.`; tapping a notification opens the right day.

## 5. Pear Programming: the workflow

Work moves through eleven stages, each owned by one agent role or by Brian. All state lives in GitHub, so any run can stop and the next one resumes where it left off.

&#91;embedded content: Pear Programming flow · 13 stages, 4 approvals, 2 review loops\]

The shepherd fixes PR review feedback on the same PR, and every push sends it back to the PR reviewer.

### Where state lives

- **Ideas:** issues in the private `orchard-inbox` repo.
- **Specs and plans:** `docs/specs/<slug>.md` and `docs/plans/<slug>.md` in `orchard`, merged through PRs.
- **Tickets:** issues in `orchard`, one epic per feature with sub-issues and "blocked by" links.
- **Status:** one GitHub Project with fields Status, Priority (P0–P3), Size (S, M), Risk (low, high) and Applet.
- **Labels:** `needs:brian`, `approved:design`, `pear:claimed`, `pear:stuck`, `risk:high`, `ui:small`.
- **Wireframes:** the Figma file "Orchard Wireframes", one page per feature, linked from the epic.
- **Run logs:** `~/Development/pear/logs/<issue>/` on the Mac mini.
- **On the Mac mini:** everything lives under `~/Development`: the repos at `~/Development/orchard` and `~/Development/orchard-inbox`, and the factory's worktrees, logs, quarantine, status page and state under `~/Development/pear/`.

### Stage contracts

| # | Stage | Owner | Done when | Project status |
| --- | --- | --- | --- | --- |
| 1 | Capture | Brian | An Idea issue exists in `orchard-inbox` | Inbox |
| 2 | Shape | Shaper (Fable) with Brian | Questions asked as issue comments are answered; a spec PR is open | Shaping |
| 3 | Spec gate | Brian | Brian approves the spec PR's head commit; his approval is its review, so `pear` sets `pear/pr-review`, turns on auto-merge, and it merges | Spec review |
| 4 | Plan | Planner (Fable) | A plan PR lists every ticket with acceptance criteria, test plan, modules, size, risk and blockers | Planning |
| 5 | Plan gate | Brian | Brian approves the plan PR's head commit; his approval is its review, as at the spec gate; on merge the planner files the issues | Plan review |
| 6 | Design | Designer (Opus + Figma) | New applets and large flows only: frames in Figma, links to them on the epic | Design |
| 7 | Design gate | Brian | Brian adds `approved:design` (feedback goes in Figma comments) | Design review |
| 8 | Implement | Implementer (Opus), own worktree | Draft PR open, `make verify` green | In progress |
| 9 | Early review | Reviewer (Opus), started by the implementer before the push, fresh context | Its blockers and majors are fixed, or answered in the PR; PR leaves draft | In progress |
| 10 | PR review loop | PR reviewer (the critic or Copilot) and shepherd (Opus) | The PR reviewer found nothing left to fix on the head commit, all threads resolved, CI green, auto-merge on | In review |
| 11 | Ship | Xcode Cloud, watchdog | Build is in the TestFlight internal group; tickets say "Shipped in build N" and close | Shipped |

Shaping is asynchronous: the shaper posts its questions as one comment, labels the issue `needs:brian`, and stops. Brian answers from the Claude app or GitHub; the next dispatcher pass sees his reply and resumes the shaper.

### Questions in the Claude app

Agents ask Brian their questions in a Claude app session, as tap-to-answer cards, while GitHub keeps the record.

1. A launchd agent keeps a Remote Control server running on the Mac mini: `claude remote-control --name "Pear" --spawn worktree` in `~/Development/orchard`. It shows in the Claude app under Code, so Brian can open a session at any time to shape an idea live, review a plan, or ask what is waiting on him.
2. When an agent needs Brian, it first posts the question on the GitHub issue with `needs:brian`. `pear` then opens a Remote Control session named for the issue (for example "Question: #42 Counter totals"), in which the same agent asks with `AskUserQuestion`.
3. With "Push when actions required" turned on, the Claude app pushes the question to Brian's phone. Remote Control keeps `AskUserQuestion` prompts open until he answers, so nothing times out.
4. Whichever channel Brian answers first wins. The agent copies a Claude-app answer onto the GitHub issue, removes `needs:brian` and carries on; an answer on GitHub closes the open session.
5. Milestone 0 confirms that `pear` can open such a session without a terminal attached. If it cannot, the standing Pear server is the Claude-app path, and the digest lists what is waiting there.

### When a ticket is Ready

A ticket becomes Ready only when all of these hold:

- Its spec and plan are merged, and `approved:design` is present if the plan says design is needed.
- Every "blocked by" issue is closed.
- It has acceptance criteria, a test plan, the modules it touches, and a size of S or M. Anything larger is split.

Design is needed for a new applet, a new flow of two or more screens, or a planner visual score of 3 or more out of 5. A small UI change gets the `ui:small` label instead: the PR says what changes on screen, and nobody waits on it.

### Review and merge

- **The early review** happens before each push, in an agent with a fresh context that the author starts. It sees the ticket, the spec and the commits, but not the author's reasons. It applies the rubric in section 3 plus data safety and concurrency. The author fixes its findings before the push, or answers them in the PR. It sets no status, because an agent that the author starts cannot be a gate.
- **The PR reviewer** is the one independent review. It checks the PR against the ticket and reads every line when the PR leaves draft, and reads the new commits after every push. The repo variable `PEAR_PR_REVIEWER` picks it: `claude` (also when it is not set) or `copilot`. Only Brian changes it, and the change applies from the next review. Both feed the same gate, `pear/pr-review`, so the rules on `main` never change.
- **With `claude`,** the critic reviews in a fresh session. It posts nothing: it ends with a verdict, with one finding per problem, each tagged bug, data-safety, security, concurrency, test, design or style. `pear` checks the verdict against the diff, posts it as one GitHub review with a line comment per finding, and sets `pear/pr-review` to success only when nothing but style is left. The critic never approves, so the gates below do the blocking.
- **With `copilot`,** `pear` requests the review as `pear-robot`, whose account needs a Copilot plan. Copilot posts no commit status, so `pear` sets `pear/pr-review`: success when Copilot reviewed the head commit and none of its threads is open, failure while one is. If Copilot cannot review, for example because its credits ran out, or posts nothing within 30 minutes, the critic reviews that commit and `pear` says so on the PR. Copilot's own approvals and automatic reviews stay off.
- **The shepherd triages every PR review thread:** fix and push, or reply with a reason and resolve. Bug, security and data-safety comments are fixed or escalated, never argued away. After three PR review rounds, remaining comments that are not bugs are answered and resolved; an open bug, security or data-safety thread gets `needs:brian`.
- **Rules on `main`:** PRs only; required checks `lint`, `test` and `pear/pr-review`; all conversations resolved; code-owner review for protected paths; squash merge, linear history; no force push or deletion. The shepherd turns on auto-merge, and GitHub merges once everything passes.

### Shipping

- An Xcode Cloud workflow named Release starts on every change to `main`, cancels superseded builds, archives (tests already ran on GitHub) and sends the build to the "Orchard Internal" TestFlight group.
- `ci_scripts/ci_post_xcodebuild.sh` writes `TestFlight/WhatToTest.en-US.txt` from the PR titles merged since the previous build.
- After processing, the watchdog uses the `asc` CLI to confirm the build reached the group, comments "Shipped in build N" on each ticket, and closes them.
- TestFlight crashes and tester feedback flow back into `orchard-inbox` as issues labelled `from:testflight`.
- 25 compute hours a month should cover roughly 75–150 archive builds (an estimate: 10–20 minutes each). The watchdog warns when the month's build count passes 80% of that.
- **Mac:** a second Xcode Cloud workflow, Release Mac, archives the Mac Catalyst build nightly and sends it to the same TestFlight group, so Mac testers update through TestFlight on the Mac. A nightly Mac build costs one extra archive a day instead of one per merge.

### TestFlight builds from a PR

Brian can put any open PR on his devices before it merges by adding the `testflight` label. The build is the same Orchard app as every other TestFlight build, so it installs over the current one and runs on his real data.

1. Brian adds `testflight` to a PR. Only his label counts: `pear` checks who added it, and the guard hook stops agents adding it, so agents cannot spend Xcode Cloud hours on their own.
2. On its next tick, `pear` starts the Xcode Cloud workflow **PR Build** for that PR with `asc`, using the API key in the Mac's keychain, so no App Store Connect key lives in GitHub. The workflow's only start condition is a manual one for pull requests, so nothing builds without the label.
3. PR Build archives the Orchard scheme, with the same bundle ID and app record, and sends the build to the "Orchard Internal" TestFlight group like any other.
4. Each new push to a labelled PR starts another build; removing the label stops them. When TestFlight has processed a build, `pear` comments its number on the PR. The tester notes name the PR and say whether it adds migrations.

A PR build runs that PR's migrations on Brian's real data, but only for the applets he opens in it, and each applet backs up first. If the PR then changes or never merges, the applet in the next build finds migrations it does not know and leaves the data unchanged (section 2). Before opening an applet in a PR build that adds migrations, Brian can decide whether he wants to.

Each labelled push costs one archive from the 25 monthly hours, and the digest counts PR builds separately. If Xcode Cloud's pull-request start ever misbehaves, `pear` can instead push the PR head to a `testflight/pr-<n>` branch that the workflow builds manually.

## 6. Agents, models and orchestration

A deterministic `pear` CLI decides what runs next, Claude Code does the judgement work in isolated git worktrees, and Claude Desktop is the cockpit for interactive sessions, alerts and run history.

### Roles

| Role | Model, effort | Started when | May | May not |
| --- | --- | --- | --- | --- |
| Shaper | Fable, default effort (fallback: Opus, xhigh) | An inbox issue is in Shaping and Brian has replied | Comment on the idea, open a spec PR | Write code |
| Planner | Fable, default effort (fallback: Opus, xhigh) | A spec PR merges | Open a plan PR; file issues once it merges | Write code |
| Designer | Opus, high | A ticket needs design | Write frames in the Orchard Figma file, post links to them | Touch the repo |
| Implementer | Opus, medium | The dispatcher claims a Ready ticket | Edit its worktree, build, test, start the reviewer, push its branch, open a PR | Merge; edit `.claude/`, `.github/` or packages outside the plan |
| Reviewer | Opus, high | The implementer or the shepherd starts it before a push | Read, answer with findings | Edit code, post on GitHub |
| Critic | Opus, high (Fable, high for `risk:high`) | A PR has left draft and its head commit has no review, and `PEAR_PR_REVIEWER` is not `copilot` or Copilot could not review | Read, end with a verdict that `pear` posts | Edit code, post on GitHub, approve |
| Shepherd | Opus, medium | The PR reviewer comments or CI fails on an open PR | Fix, reply, resolve, enable auto-merge | Widen scope; resolve a bug, security or data thread without a fix |
| Watchdog | Sonnet, Desktop scheduled task | Hourly | Read state, label `pear:stuck`, notify Brian | Change code |

Fable is preferred for shaping and planning, at its default effort, and for high-risk reviews, at high effort, but Brian's plan or current usage may not allow it. When Claude Code refuses a Fable run (plan, usage limit or the monthly usage-credit cap), pear reruns that role on Opus, at xhigh effort for shaping and planning and at high effort for reviews, and labels the PR `model:fallback`; the next run tries Fable first again. In non-interactive runs (`claude -p`), Claude Code bills Fable usage without asking, so the cap must be set on the Claude account.

### The dispatcher: `pear tick`

A launchd agent runs `pear tick` every 5 minutes in Brian's own macOS account. One pass:

1. Reads GitHub state in one GraphQL query: project items, labels, PRs, checks and reviews.
2. Reconciles leases. A worker that exited without finishing releases its claim; one that went silent is handed to the watchdog.
3. Chooses work within limits. It works on one ticket at a time and brings it to its merge before it goes on with the next one. A ticket that waits for Brian does not take the place, but with three open tickets `pear` takes no new one. Both numbers are in `PearConfig`. After the open tickets, it takes the highest-priority Ready ticket whose blockers are closed and whose modules do not overlap a running ticket.
4. Starts each worker in its own worktree (`~/Development/pear/worktrees/<issue>` on branch `pear/<issue>-<slug>`), as `claude -p --agent <role>` with the issue number, and labels the ticket `pear:claimed` with a lease comment.
5. Exits. `pear tick` never edits code and never calls a model.

Workers are not Desktop scheduled tasks because those run only while the app is open and the Mac is awake, and a run is skipped while another scheduled task is still running. That suits alerts, not a pool of parallel workers.

### Stuck detection

| Signal | Threshold | Action |
| --- | --- | --- |
| Worker silent (no log output, no commits) | 30 minutes | Stop it, salvage, retry once |
| Worker running | 2 hours | Stop it, salvage, retry once |
| CI red on one PR | 3 pushes in a row | `pear:stuck` and `needs:brian` |
| PR review rounds with an open bug thread | more than 3 | `needs:brian` |
| Ticket returned to Ready | twice | `pear:stuck`; planner splits or re-plans it |
| `needs:brian` unanswered | 24 hours | Reminder in the morning digest |
| Xcode Cloud build failed | any | P0 issue with the log excerpt |
| Nothing Ready and nothing running | any | Digest says the factory is idle |

Salvage never deletes: the worker's branch is pushed as `pear/salvage/<issue>-<timestamp>` and its worktree is moved to `~/Development/pear/quarantine/` before any retry starts.

### Notifications

- **The Claude app** is the main channel. Each question arrives as a push from its Remote Control session; see "Questions in the Claude app" in section 5.
- **A pinned "Factory status" issue** collects the hourly watchdog's alerts (with an @-mention only when Brian must act) and a daily digest at 08:10: waiting on Brian, shipped, merged, stuck, queue and spend. Both run as Claude Desktop scheduled tasks, so each run's history is also in the app.
- The Mac mini must never sleep, or Desktop skips scheduled runs.
- **GitHub Mobile** holds the record and is the fallback. `pear-robot` @-mentions Brian on a `needs:brian` comment only when no Remote Control session could open, which avoids a second push for the same question.

### Status dashboard

`pear` writes one status file every tick, and every view reads that file: a private web page on the Mac mini first, and a Pear applet in Orchard later.

| Option | Strength | Cost | Verdict |
| --- | --- | --- | --- |
| Status committed to git (a branch plus GitHub Pages) | No server; opens anywhere | A commit every 5 minutes, and the repo is public, so run logs would be too | Not used |
| Web page served by the Mac mini | Live on the home network, shows log tails. | Needs the Mac awake, which the factory already requires | Version 1 |
| Pear applet in Orchard | Native on the phone; dogfoods the factory | Reads the same file over the home network, with iOS Local Network permission and an ATS exception for local HTTP; needs a GitHub token in its keychain sandbox | Version 2, the first applet after the two examples |
| A Claude artifact republished by the watchdog | Private, opens in the Claude app, no server | Refreshes hourly at best; each refresh is a model run | Fallback for checking status away from home |

How it works:

1. Every `pear tick` writes `~/Development/pear/www/status.json` and copies the last 200 lines of each running worker's log to `~/Development/pear/www/runs/<run-id>.txt`. Both are rebuilt from GitHub and the logs on every tick, so replacing them loses nothing. Run history is also appended to `~/Development/pear/state/history/<date>.jsonl`, which is never rewritten.
2. A static `index.html` from the repo (`Tools/pear/www/`) renders the file and refreshes every 15 seconds. There is no server code to maintain.
3. A launchd agent serves `~/Development/pear/www` on the home network with Python's built-in `http.server`, at `http://<mac-mini>.local:8765`. The page is plain HTTP and readable by anyone on the Wi-Fi, so guests belong on a separate guest network.
4. The page is read-only. Controls such as pausing the dispatcher or retrying a ticket arrive with the applet, and work by adding GitHub labels so every action is recorded.

What it shows:

- **Now:** the dispatcher's last tick, and each running worker's role, ticket, model, elapsed time and last log line.
- **Waiting on Brian:** every `needs:brian` item, with its age and a link.
- **PR pipeline:** each open PR's stage: draft, PR review round, CI, auto-merge.
- **Queue:** Ready tickets in dispatch order, blocked tickets with their blockers, stuck tickets with the reason.
- **Shipping:** the last TestFlight build and its tickets, and Xcode Cloud builds this month.
- **History:** the last 7 days of runs, with outcome, duration and model.

`status.json` carries a `schemaVersion`, and the page and the applet decode the same schema. `pear status --json` and the page belong to Milestone 0's `pear` tickets.

### Guardrails on the Mac mini

1. **Brian's own macOS account runs everything for now:** Claude Desktop, the launchd agent and every worker, with Claude Desktop allowed into `~/Development` only. A separate `pear` user would be a stronger wall; moving to one later changes no paths.
2. **Workers run inside Claude Code's sandbox,** turned on in `.claude/worker-settings.json` with `failIfUnavailable` so it never quietly runs without it. macOS Seatbelt lets their commands write only to their worktree, the `quarantine` and `builds` folders of pear, the repo's `.git` without its `config` and `hooks`, and the temporary folders. It blocks reading personal folders such as Documents, Desktop, Mail, `~/.ssh` and `~/.config/gh`. Permission rules limit the Read, Edit and Write tools, which the sandbox does not cover. Builds run sandboxed, and no command is exempt.
3. **Workers act on GitHub only as `pear-robot`.** `pear` reads pear-robot's token from Brian's keychain and starts workers with `GH_TOKEN`, a pear-robot git config in `GIT_CONFIG_GLOBAL`, and `GIT_CONFIG_NOSYSTEM=1`. So `gh` and `git push` never pick up Brian's own login, which is an admin on the repo. The guard hook also blocks `security find-*` and `security dump-keychain`.
4. **Workers run in `dontAsk` permission mode** with an allowlist: unlisted tools are refused without a prompt. `.claude/worker-settings.json` also stops them editing their own rules, and turns off `bypassPermissions`.
5. **A PreToolUse hook** (`.claude/hooks/guard-bash.py`, with its own tests) blocks destructive commands whatever the permission mode: `rm`, `git reset --hard`, `git clean`, `git restore` and `git checkout --` of uncommitted work, every force push, branch and tag deletion, `git stash drop` and `clear`, forced worktree removal, `simctl erase` and `delete`, `defaults delete`, `security delete-*`, `tmutil delete`, `diskutil erase*`, SQL `DROP`, `TRUNCATE` and `DELETE FROM`, `mv` or `cp` without `-n`, and `>` redirects onto files git cannot restore. It also stops agents adding `approved:*` labels or approving PRs.
6. **`Scripts/pear-trash <path>`** is the only way to remove a file. It moves it to `~/Development/pear/quarantine/<timestamp>/` and records where it came from.
7. **Agents cannot loosen their own rules.** `.claude/`, `.github/`, `AGENTS.md` and `Scripts/` are code-owned by Brian.
8. **Simulators:** tests use none; agents never erase or delete one.
9. **Time Machine** backs up Brian's home folder, including `~/Development/pear/quarantine`, to the Synology NAS, with DerivedData and CoreSimulator excluded.
10. **`pear-robot` has Write access, not Admin,** so it cannot change rulesets, bypass checks or delete the repo.

## 7. Third-party components

New spending comes to one Figma seat and the $99 Apple Developer membership; code review runs on the same Claude plan as the other agents. Everything else is free or already owned. Prices were checked on 10 December 2026.

| Component | Role in Pear Programming | Cost | Notes |
| --- | --- | --- | --- |
| Apple Developer Program | TestFlight, Xcode Cloud, App Store Connect API | $99 a year | Required |
| Xcode Cloud | Archive and TestFlight upload on every merge | 25 compute hours a month included; 100 hours is $49.99 a month | Runs no tests, to save hours |
| TestFlight | Internal testing | Included | Internal testers must be App Store Connect users |
| GitHub Free | `orchard` (public), `orchard-inbox` (private), Issues, Projects | Free |  |
| GitHub Actions | CI on the standard `xcode-27` runner | Free for public repos | The `xcode-27-xlarge` runner is billed even on public repos |
| GitHub machine account `pear-robot` | Identity for every agent action | Free | GitHub's terms allow one free machine account per person; keeps Brian's approvals verifiable |
| Claude plan | Every agent run | Existing plan | Fable can bill usage credits; set a monthly cap |
| Figma Professional, one Full seat | Agent-written wireframes | Paid seat; see figma.com/pricing | Writing to the canvas is free in beta, usage-based later; Starter allows only 20 agent calls a month |
| Point-Free membership | The pfw skills | Existing membership | Licensed: installed per machine, never committed to the public repo |
| Point-Free libraries | TCA, Dependencies, Sharing, SQLiteData, URL Routing, Custom Dump, Clocks | Free (MIT) |  |
| `asc` (App Store Connect CLI) | Every App Store Connect task: builds, TestFlight groups and testers, feedback, crashes, Xcode Cloud status, signing | Free (MIT) | Pinned in `mise.toml`; `asc auth login` keeps the API key in the keychain |
| mise | Pins every command-line tool for the Mac mini and CI | Free (MIT) | mise.toml in the repo; jdx/mise-action installs the same versions in CI |
| CloudKit | Opt-in iCloud sync per applet, through SQLiteData | Included with the developer membership | Synced data counts against the user's own iCloud storage; one container per syncing applet |
| Xcode MCP bridge | Xcode's build and test tools for Claude | Included with Xcode | `xcrun mcpbridge` |
| Claude Code and Claude Desktop | Workers and cockpit | Included with the Claude plan |  |
| Homebrew | Installs mise and the pfw CLI | Free | `gh`, `jq` and `xcbeautify` come from mise |
| Synology NAS with Time Machine | Mac mini backups | Already owned |  |

**Deliberately left out:** fastlane (Xcode Cloud and `asc` cover it), SwiftLint (the toolchain's `swift format` plus grep lints are enough), Linear or Jira (GitHub Issues keeps everything where the agents already work), Tuist or XcodeGen (revisit only if project-file conflicts appear), and crash-reporting SDKs (TestFlight and the Xcode Organizer cover internal builds).

## 8. AGENTS.md and skills: the repo scaffold

`orchard-scaffold.zip` holds the files that make the factory run, ready to commit as the repo's first PR. The app code itself is the first plan the factory builds.

Instructions are split three ways. `AGENTS.md` holds what is always true. Agent files define who does what, with which model and tools. Skills hold procedures that load only when a task needs them.

| Path | Purpose |
| --- | --- |
| `AGENTS.md` | Repo map, commands, non-negotiables (data safety, sandbox, concurrency, tests), workflow and definition of done. Claude Code reads it automatically when no `CLAUDE.md` exists, so there is none. |
| `.claude/settings.json` | Permission allowlist and denylist and the hook wiring, for every session |
| `.claude/worker-settings.json` | Extra rules for headless workers: no edits to agent rules, no bypass mode; the sandbox and its path limits |
| `.claude/hooks/guard-bash.py` | Destructive-command guard, tested by `Scripts/tests/test_guard.py` |
| `.claude/agents/` | `shaper`, `planner`, `designer`, `implementer`, `reviewer`, `critic`, `shepherd` |
| `.claude/scheduled/` | Prompts for the watchdog and digest Desktop scheduled tasks |
| `.claude/skills/orchard-architecture` | Workspace and package layout, module rules, the applet contract, TCA 1 conventions |
| `.claude/skills/new-applet` | Every step to add an applet, from module to registry to tests |
| `.claude/skills/applet-persistence` | Sandbox clients, and the principles each applet follows for its own database, migrations, backups and shipped schemas |
| `.claude/skills/deep-links` | Route design, parse and print, the no-destructive-links rule |
| `.claude/skills/notifications` | Budgets, identifier prefixes, rolling windows, permission UX |
| `.claude/skills/testing` | Swift Testing and TestStore patterns, clocks, speed budget |
| `.claude/skills/write-spec` | Shaping questions and the spec template |
| `.claude/skills/plan-tickets` | Ticket format, sizing, blockers, design score |
| `.claude/skills/figma-wireframes` | Low-fidelity frames through Figma's MCP server |
| `.claude/skills/self-review` | The review rubric and how to report a verdict |
| `.claude/skills/review-loop` | How the PR reviewer and the shepherd triage threads, cap rounds and merge |
| `.claude/skills/pr-workflow` | Branches, commits, `make verify`, PR template, labels, gates |
| `.claude/skills/release` | Xcode Cloud, tester notes, `asc` checks |
| `.github/copilot-instructions.md` | The PR review checklist, shared by Copilot and the critic |
| `.github/CODEOWNERS` | Paths only Brian can approve: specs, plans, `Package.resolved`, agent rules, CI |
| `.github/workflows/ci.yml` | The `lint` and `test` jobs on the `xcode-27` runner |
| `.github/ISSUE_TEMPLATE/`, `pull_request_template.md` | Ticket and bug forms, PR checklist |
| `ci_scripts/ci_post_xcodebuild.sh` | Xcode Cloud: TestFlight tester notes from merged PR titles |
| `docs/specs/_template.md`, `docs/plans/_template.md` | Templates the shaper and planner fill |
| `docs/pear/README.md` | How `pear` starts workers and reviews, and the sandbox |
| `Scripts/` | `pear-trash`, `lint-sandbox.sh`, `check-deps.sh`, `check-fixtures.sh`, guard tests |
| `Makefile` | `make verify` (format check, lint, build, tests) and friends, against `Orchard.xcworkspace` |
| `inbox-repo/` | The Idea issue form for the private `orchard-inbox` repo |
| mise.toml, .xcode-version | Pinned versions of every command-line tool and of Xcode, shared by the Mac mini and CI |
| `Tools/pear/launchd/` | launchd agents for the Pear Remote Control server, the status page and pear tick |

Two skill sets live outside the repo, in Brian's `~/.claude/skills`, where workers load them too. The pfw skills are licensed to Brian's Point-Free membership, so they must never be committed to a public repo. Xcode 27 also ships Apple's own agent skills for modern Swift and SwiftUI, which can be exported to the same folder.

## 9. Manual setup plan

Setup runs in four phases, in order, because each phase needs the accounts and machines from the one before. After phase 4 the factory builds its own foundation.

### Phase 1: accounts

- [x] **Apple:** confirm the Developer Program membership and register the bundle ID `net.brianpartridge.orchard`.
- [x] **App Store Connect:** create the app record. Pick a store-unique name such as "Orchard by Partridge"; the home-screen name stays Orchard.
- [x] **App Store Connect:** create the internal TestFlight group "Orchard Internal" and add yourself.
- [x] **App Store Connect:** create a Team API key with the App Manager role for `asc`. The `.p8` downloads only once.
- [x] **GitHub:** create the public repo `orchard` and the private repo `orchard-inbox`.
- [x] **GitHub:** create the machine account `pear-robot` with its own email and two-factor auth. Invite it with Write access to both repos.
- [x] **GitHub:** create the Project "Pear Programming" with fields Status, Priority, Size, Risk and Applet, and give `pear-robot` write access to it.
- [x] **GitHub, as `pear-robot`:** create a classic token with `repo`, `project`, `workflow`, `read:org` and `read:discussion` scopes. The account can reach only these two repos, which limits what the token can do.
- [ ] **Figma:** move to the Professional plan with one Full seat. Create the team project "Orchard" and the file "Orchard Wireframes".
- [x] **Point-Free:** confirm the membership is active (the `pfw` CLI signs in with it).
- [x] **Claude:** set a monthly cap on usage credits, which Fable may draw on.

### Phase 2: the Mac mini

- [ ] Do everything below in your own account on the Mac mini. The launchd agents run only while you're logged in, so after a restart nothing runs until you log in.
- [x] Turn off sleep, turn on "Start up automatically after a power failure", and turn on Claude Desktop's "Keep computer awake". FileVault rules out automatic login, so after a power cut someone must sign in again; a missing morning digest is the signal.
- [x] Install the Xcode release named in the repo's `.xcode-version` (it matches GitHub's `xcode-27` runner image), plus the iOS 27 simulator runtime. Open it once, accept the licence, and in Settings → Intelligence allow external agents to use Xcode tools.
- [x] `brew install mise pointfreeco/tap/pfw`, then put mise's shims folder on your PATH and in the launchd agents' PATH so agents and scripts get the pinned tools.
- [x] Install Claude Desktop and the Claude Code CLI, signed in to Brian's Claude account.
- [x] Add the Xcode and Figma MCP servers for every folder, so workers in their own worktrees get them too:

  ```
  claude mcp add --scope user --transport stdio xcode -- xcrun mcpbridge
  claude mcp add --scope user --transport http figma https://mcp.figma.com/mcp
  claude mcp list
  ```

  Figma shows as needing authentication until you sign in: start `claude`, type `/mcp`, pick figma, choose Authenticate, and allow access in the browser. Without `--scope user`, a server is added only for the folder you ran the command in. Xcode's tools work only while Xcode is running with a project open, and Xcode shows an alert when an agent connects.
- [x] `pfw login`, then `pfw install --tool claude`.
- [x] Create the factory folders and clone both repos with your own GitHub login:

  ```
  mkdir -p ~/Development/pear/{worktrees,builds,logs,quarantine,www,state}
  cd ~/Development
  git clone https://github.com/brianpartridge/orchard.git
  git clone https://github.com/brianpartridge/orchard-inbox.git
  ```

  The pinned tools (`gh`, `jq`, `xcbeautify` and `asc`) arrive in phase 3, once the scaffold adds `mise.toml`.
- [x] Save the `pear-robot` token in your login keychain, where `pear` reads it:

  ```
  security add-generic-password -a pear-robot -s pear-robot-github -w
  ```

  Paste the token when it asks, twice. `security find-generic-password -a pear-robot -s pear-robot-github` confirms the item exists without printing the token; to replace it later, run the add command again with `-U`. Leave your own `gh` login and git identity as they are.
- [x] Back up your home folder to the Synology with Time Machine:
  1. On the NAS, share a folder over SMB and turn on Time Machine for it in DSM; Synology's Time Machine guide walks through it.
  2. On the Mac, open System Settings → General → Time Machine, click Add Backup Disk, pick the NAS share, and turn on encryption.
  3. Click Options and exclude `~/Library/Developer/Xcode/DerivedData` and `~/Library/Developer/CoreSimulator`. In the file picker, ⌘⇧G lets you type a path.
  4. Click Back Up Now and wait for the first backup to finish.

  `pear` excludes its `builds` folder itself, with `tmutil addexclusion`.
- [x] Start Remote Control once by hand, so it can ask its one-time questions:

  ```
  cd ~/Development/orchard
  claude remote-control
  ```

  Accept its confirmation and trust the folder, then stop it with Ctrl-C. In a normal `claude` session, run `/config` and turn on "Push when actions required". Remote Control needs a Pro or Max plan and a claude.ai sign-in. The launchd agent that keeps the Pear server running comes in phase 3.

### Phase 3: repo and pipelines

- [x] Add the scaffold as the first PR, from your own account:

  ```
  cd ~/Development/orchard
  git switch -c scaffold
  unzip ~/Downloads/orchard-scaffold.zip -d .
  mise trust
  mise install
  mise lock
  ```

  `mise install` brings the pinned `gh`, `jq`, `xcbeautify` and `asc`, and `mise lock` writes `mise.lock`. Move `inbox-repo/.github/` into `~/Development/orchard-inbox`, then commit and push it there so the idea form appears. Commit everything else, push the branch, and merge its PR.
- [x] Sign `asc` in to App Store Connect with the API key from phase 1:

  ```
  asc auth login --name Orchard --key-id <key ID> --issuer-id <issuer ID> --private-key ~/Downloads/AuthKey_<key ID>.p8
  asc auth status --validate
  ```

  `asc` keeps the key in your keychain. Store the `.p8` in your password manager and take it out of Downloads; it never goes in a repo.
- [x] Load the launchd agent that keeps the Pear Remote Control server running:

  ```
  mkdir -p ~/Library/LaunchAgents
  cp Tools/pear/launchd/net.brianpartridge.pear.remote-control.plist ~/Library/LaunchAgents/
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/net.brianpartridge.pear.remote-control.plist
  ```

  The server then appears in the Claude app under Code as the "orchard" environment, with a green dot while it is online; its session names start with pear-. If it does not, read `~/Development/pear/logs/remote-control.log`.
- [x] Export this doc as Markdown to `docs/specs/0000-orchard-and-pear-programming.md`, so agents can read the founding spec.
- [x] In `orchard`, open Settings and change three pages. `orchard-inbox` needs none of this.
  1. **General**, under Pull Requests: turn off "Allow merge commits" and "Allow rebase merging", keep "Allow squash merging", and turn on "Allow auto-merge" and "Automatically delete head branches".
  2. **Actions → General:**
     - Actions permissions: choose "Allow brianpartridge, and select non-brianpartridge, actions and reusable workflows", tick "Allow actions created by GitHub", and add `jdx/mise-action@*` to the allowed list. That covers everything `ci.yml` uses.
     - Approval for running fork pull request workflows from contributors: pick the strictest option, approval for all external contributors.
     - Workflow permissions: choose "Read repository contents and packages permissions", and leave "Allow GitHub Actions to create and approve pull requests" off, so no workflow can approve a PR.
     - Click Save in each section you changed.
  3. **Advanced Security**, in the Security part of the sidebar: if Secret Protection is off, click Enable next to it, then click Enable next to Push protection. Both are free for public repos.
- [x] Create the `main` ruleset from section 5, with required checks `lint`, `test` and `pear/pr-review`. Leave Copilot code review off.
- [ ] Prove the gates with a throwaway PR opened as `pear-robot`, after the scaffold has merged and the ruleset exists. On the Mac mini, this opens it with the token in your keychain, the same way `pear` will:

  ```
  cd ~/Development/orchard
  git switch main && git pull
  git switch -c pear/gate-test
  mkdir -p OrchardKit
  printf '{\n  "pins" : [ ],\n  "version" : 3\n}\n' > OrchardKit/Package.resolved
  git add OrchardKit/Package.resolved
  git -c user.name=pear-robot -c user.email=368086097+pear-robot@users.noreply.github.com commit -m "Gate test: do not merge"
  export GH_TOKEN="$(security find-generic-password -a pear-robot -s pear-robot-github -w)"
  git -c credential.helper= -c credential.helper='!gh auth git-credential' push -u origin pear/gate-test
  gh pr create --head pear/gate-test --title "Gate test: do not merge" --body "Throwaway PR from pear-robot to prove the gates. Close without merging."
  unset GH_TOKEN
  git switch main
  ```

  Then check the PR on GitHub:
  1. **The critic reviews it.** `pear` does not exist yet, so run the critic by hand with the command in `docs/pear/README.md` under Reviews. It posts a review with line comments as `pear-robot` and sets `pear/pr-review`.
  2. **`pear/pr-review` shows under Checks** as required, and the merge box stays blocked until it is success.
  3. **The merge box asks for your review** as code owner, because the PR changes a `Package.resolved`. Do not approve it. `pear/pr-review` also stays pending, which is expected until the critic exists.
  4. **Close the PR without merging**, and delete its branch from the PR page.
- [x] Create and pin an issue titled "Factory status" in `orchard`.
- [x] In Claude Desktop, create two local scheduled tasks in the `orchard` folder from the prompts in `.claude/scheduled/`: `pear-watchdog` (hourly) and `pear-digest` (daily at 08:10).

### Phase 4: bootstrap

1. In Claude Desktop, shape and plan "Milestone 0: Orchard foundation" with the planner: app target, `AppletKit`, `Platform` (sandbox, quarantine), `Shell`, `DesignSystem`, CI, the `pear` CLI, Counter and Quote of the Day.
2. Approve the plan, then run the implementer by hand for the first tickets (`claude --agent implementer` in a worktree). They go through the same PR gates.
3. Once the app target exists, create the Xcode Cloud workflow Release: start on changes to `main`, auto-cancel superseded builds, latest Xcode 27 release, archive for TestFlight (internal testing only), and a TestFlight post-action for "Orchard Internal". Turn on Mac Catalyst first ("Optimize Interface for Mac", same bundle ID) and add the macOS platform to the app record, then add a second workflow, Release Mac, that archives the Catalyst build nightly to the same group. Last, add PR Build: the Orchard scheme, a manual start condition for pull requests, and a TestFlight post-action for "Orchard Internal".
4. Once `pear tick` merges, load its launchd agent (every 300 seconds) and let the dispatcher take over.
5. Once `pear` writes the status page, load `Tools/pear/launchd/net.brianpartridge.pear.status.plist` the same way and open `http://<mac-mini>.local:8765` on your iPhone. Allow incoming connections for Python when macOS asks, and keep guests on a separate Wi-Fi network.
6. Smoke test: file the idea "Counter: show the total of all counters" and watch it pass every gate to TestFlight.

## 10. Gaps, risks and settled choices

The original brief left 15 gaps that would have caused data loss, surprise cost or a stalled factory. Each is closed by a rule above.

| Gap | What would go wrong | How the design closes it |
| --- | --- | --- |
| A public repo exposes raw ideas | Personal ideas become public | Private `orchard-inbox`; only approved specs go public |
| Agents and Brian share one GitHub identity | An agent's approval is indistinguishable from Brian's | `pear-robot` machine account; gates check Brian's login |
| With `PEAR_PR_REVIEWER` set to `claude`, every reviewer is a Claude model, like the author | A blind spot they share slips through both reviews | Fresh contexts that never see the implementer's reasoning; an early review and an independent one; Fable for a `risk:high` PR review; the required `pear/pr-review` check; a 3-round cap; `copilot` as the PR reviewer adds a reviewer that is not the critic |
| The pfw skills are licensed | Paid content redistributed in a public repo | Installed per machine, never committed |
| iOS allows 64 pending local notifications per app | Applets starve each other | Per-applet budgets in manifests |
| Background task identifiers are fixed at build time | Registration fails at runtime | Capabilities in the manifest, checked in CI |
| Deep links can change data | A crafted link wipes data | Links never delete, reset or overwrite |
| TestFlight updates run migrations on real data | Data lost on update | Each applet keeps every shipped schema as SQL text in its tests, and backs up before migrating |
| Desktop scheduled tasks skip overlapping runs | The worker pool stalls | launchd plus CLI workers; Desktop only for alerts |
| Headless Fable runs bill without a prompt | Surprise spend | Usage-credit cap; Opus fallback |
| Parallel tickets edit `Package.swift` and the registry | Merge conflicts | Dispatcher avoids module overlap; one ticket at a time |
| "Orchard" is probably taken on the App Store | The app record cannot be created | Store-unique name; home-screen name stays Orchard |
| A power cut stops the Mac mini | The factory stops silently | Missing digest is the alarm; consider a UPS |
| Public repos accept fork PRs | Untrusted code runs in CI | Approval for outside contributors; never a self-hosted runner on a public repo |

### Risks to watch

- **TCA 2.0:** when it ships, migrate one applet at a time. The deprecation trait keeps the gap small, and each migrated applet moves to stricter concurrency settings.
- **Review cost:** the PR reviewer runs on every push, so the early review and one push for each round keep the number of runs low; after round 3 only serious problems cause more pushes. The critic uses the same Claude plan as the other agents. Copilot uses the AI credits of `pear-robot`'s Copilot plan, and GitHub estimates $0.25 for an average Lite review and $1.50 for a Balanced one.
- **Figma pricing:** writing to the canvas becomes usage-based after the beta.
- **Xcode Cloud hours:** a burst of merges can use the month's 25 hours. Auto-cancel limits the waste, and the nightly Mac archive adds one build a day.

### Settled choices

Brian accepted the proposed default for each of these.

- **Quote source:** a bundled list of public-domain quotes.
- **Bundle ID prefix:** `net.brianpartridge`, so the app is `net.brianpartridge.orchard`.
- **Idea capture beyond GitHub Mobile:** the issue form plus a Share Sheet shortcut that files an issue.
- **iPad from day one:** yes, universal.
- **Tickets at the same time:** 1, with 3 open.
- **Code review:** the Claude critic or GitHub Copilot, set by the repo variable `PEAR_PR_REVIEWER`. Copilot is a trial.
- **Which applet syncs first:** none in v1. Counter is the simplest first candidate.

### Sources

- [The Point-Free Way](https://www.pointfree.co/the-way) and the [pfw CLI](https://github.com/pointfreeco/pfw/blob/main/README.md)
- [Beta preview: ComposableArchitecture 2.0](https://www.pointfree.co/blog/posts/206-beta-preview-composablearchitecture-2-0)
- [Xcode 27.1 with Swift 6.4](https://www.macobserver.com/news/xcode-27-1-swift-6-4-release/)
- [Xcode 27 runner image generally available](https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/)
- [How GitHub Actions use is measured](https://docs.github.com/en/billing/concepts/product-billing/github-actions)
- [Xcode Cloud: get started and pricing](https://developer.apple.com/xcode-cloud/get-started)
- [Figma MCP: write to canvas](https://developers.figma.com/docs/figma-mcp-server/write-to-canvas) and [plans and seats](https://help.figma.com/hc/en-us/articles/32132100833559)
- [Giving external agents access to Xcode](https://developer.apple.com/documentation/xcode/giving-external-agents-access-to-xcode)
- Claude Code docs: [subagents](https://code.claude.com/docs/en/sub-agents.md), [Desktop scheduled tasks](https://code.claude.com/docs/en/desktop-scheduled-tasks.md), [model configuration](https://code.claude.com/docs/en/model-config.md), [AGENTS.md and memory](https://code.claude.com/docs/en/memory.md)
- [App Store Connect CLI (`asc`)](https://github.com/rorkai/App-Store-Connect-CLI)

* [GitHub Terms of Service: machine accounts](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service)
