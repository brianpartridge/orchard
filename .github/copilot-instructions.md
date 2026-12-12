# Copilot review instructions for Orchard

Orchard is a SwiftUI app for iOS 27 and Mac Catalyst that hosts sandboxed applets. It uses Point-Free's Composable Architecture 1.x, Dependencies and SQLiteData, with structured concurrency. Agents write the code and a local reviewer has already passed it; you are the second, independent reviewer. `AGENTS.md` has the full rules.

Review in this order of importance:

1. **Data loss.** Anything that deletes, overwrites, truncates or resets user data. Migrations that are not purely additive (`DROP`, destructive `ALTER`, `eraseDatabaseOnSchemaChange`). `removeItem`. A migration without a test and a new fixture, or one that runs at app launch instead of when its applet first opens. A deep link or background task that can delete or overwrite data. Hard deletes where a soft delete (`deletedAt`) is expected. Schemas that break CloudKit's rules: integer or auto-increment primary keys, `UNIQUE` constraints, `NOT NULL` columns without defaults.
2. **Sandbox breaks.** An applet touching `UserDefaults`, `FileManager` directories, the keychain, `UNUserNotificationCenter`, `BGTaskScheduler` or a database directly instead of its injected client. An applet importing `Shell`, `AppletRegistry` or another applet. Notification identifiers without the `<applet-id>.` prefix, or any call to `removeAllPendingNotificationRequests()` or `removeAllDeliveredNotifications()`. UIKit, AppKit or platform checks inside an applet or `AppletKit`.
3. **Concurrency.** Data races. `@unchecked Sendable` or `nonisolated(unsafe)` without a convincing safety comment. Unstructured tasks, `Task.detached`, Combine, `DispatchQueue`, `Timer`. Long-running effects without cancellation.
4. **Correctness** against the linked issue's acceptance criteria.
5. **Tests.** New behaviour without `TestStore` coverage. Tests that sleep, wait on timeouts, or read the real clock, date, time zone, locale or random values. Snapshot reference changes the PR does not explain.
6. **Slop.** Dead code, unused parameters, abstractions with one implementation, duplicated helpers, comments that narrate the code, swallowed errors, magic values, a diff larger than the issue needs.

Do not comment on formatting; `swift format` enforces it. Do not suggest new third-party dependencies. One comment per real problem, each with a concrete fix.
