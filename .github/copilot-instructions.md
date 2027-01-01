# Pull request review

This is the checklist for the line-by-line review of every Orchard PR. GitHub Copilot and the Claude critic (`.claude/agents/critic.md`) both use it. `AGENTS.md` has the rules of the repo.

When performing a code review, read every changed line and report concrete defects only. Comment on the line where the problem is. Give the problem in one sentence and a concrete fix.

Start every comment with one tag: `[bug]`, `[data-safety]`, `[security]`, `[concurrency]`, `[test]`, `[design]` or `[style]`.

Look for problems in this order of importance:

1. **Data loss.** Anything that deletes, overwrites, truncates or resets user data. Migrations that are not purely additive, lack a test and a new `ShippedSchemas` file, or run at app launch instead of when their applet first opens. Hard deletes where `deletedAt` is expected. Schemas that break CloudKit's rules: non-UUID primary keys, `UNIQUE`, `NOT NULL` without a default. A deep link or background task that can destroy data.
2. **Sandbox breaks.** Storage, notifications or background tasks reached without the injected client. An applet importing `Shell`, `AppletRegistry` or another applet. An import of HomeKit outside `HomeKitClient`. Notification ids outside the applet's prefix, or any app-wide notification removal. UIKit, AppKit or platform checks in an applet or `AppletKit`.
3. **Concurrency.** Data races, unexplained `@unchecked Sendable` or `nonisolated(unsafe)`, unstructured or uncancelled work.
4. **Correctness** against the acceptance criteria in the PR and its ticket, including edge cases the tests miss.
5. **Tests.** New behaviour without `TestStore` coverage; tests that sleep, wait or read the real clock, date, time zone, locale or randomness; any UI test, snapshot test or SwiftUI preview.
6. **Slop.** Dead code, one-implementation abstractions, duplicated helpers, narrating comments, swallowed errors, magic values, a diff larger than the ticket needs.

Do not comment on formatting, because `swift format` decides it. Do not suggest new dependencies. Do not repeat a comment from an earlier review of the same PR.
