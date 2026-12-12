---
name: self-review
description: The rubric, severities and reporting format the reviewer uses on Orchard PRs before the PR reviewer sees them, and how to set the pear/self-review status. Load when reviewing a PR.
---

# Self-review

## Rubric

Check each area. Every finding names the file and line and proposes a concrete fix.

1. **Does it do the ticket?** Every acceptance criterion is met and shown. Nothing beyond the ticket was added.
2. **Data safety.** No delete, drop, overwrite, truncate or reset of user data. Migrations add only, run when the applet first opens (never at app launch), and come with a test and a `vN/` fixture. Schemas follow CloudKit's rules: UUID primary keys, no `UNIQUE`, defaults on `NOT NULL`, soft deletes. Decoding failures keep raw data. No link or background task can destroy data.
3. **Sandbox.** Storage only through scoped clients. Notification ids carry the applet prefix and stay in budget; nothing removes every notification; categories are `<id>.<name>`. No import of `Shell`, the registry or another applet.
4. **Platforms.** Applets and `AppletKit` are SwiftUI only, with no platform checks; views adapt to width, not device. The iOS and Mac Catalyst builds pass.
5. **Concurrency.** No Combine, `DispatchQueue`, `Task.detached`, `Timer`. Effects are cancellable where they can be restarted. Every `@unchecked Sendable` or `nonisolated(unsafe)` has a convincing comment. Build settings unchanged unless the ticket says so.
6. **Architecture.** The code is where `orchard-architecture` says it goes. TCA conventions hold: logic in reducers, view actions, delegate actions, dependencies for everything external.
7. **Tests.** New behaviour has `TestStore` tests; routes round-trip; no sleeps, timeouts or real clocks; no UI tests, snapshot tests or previews. Tests can fail: delete the implementation mentally and ask whether a test would notice.
8. **Slop.** Dead code; parameters nothing uses; abstractions with one implementation; comments narrating the code; duplicated helpers; swallowed errors and hiding `try?`; magic values; names that drift from the spec; a bigger diff than the ticket needs.
9. **Product quality.** Accessibility labels, Dynamic Type at the largest size, empty and error states, copy in Brian's vocabulary.

## Severities

| Severity | Meaning | Blocks? |
| --- | --- | --- |
| Blocker | Data loss risk, sandbox break, crash, wrong behaviour, failing `make verify` | Yes |
| Major | Missing tests, architecture rule broken, concurrency smell, slop that will spread | Yes |
| Minor | Clarity, naming, small duplication | No |
| Nit | Taste | No; say so |

## Reporting

- One review comment: a verdict line ("Pass" or "Fail: 1 blocker, 2 majors"), then findings grouped by severity, each linking to its inline comment.
- Inline comments for every blocker and major, with the fix.
- Status on the head commit:

```
gh api repos/brianpartridge/orchard/statuses/<head-sha> \
  -f state=success -f context=pear/self-review -f description="Pass: 0 blockers, 0 majors"
```

Use `state=failure` and the counts when failing. Only the reviewer role may post this status; the guard hook enforces it.

## Re-reviews

Review only the commits after your last review, plus any code they affect. Close your earlier threads that are fixed; reply to the ones that are not.
