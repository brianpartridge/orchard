---
name: testing
description: How Orchard tests are written and kept fast - Swift Testing, exhaustive TestStore, dependency overrides, test clocks, in-memory databases, snapshot rules and the speed budget. Load when writing, fixing or reviewing tests.
---

# Testing

## Rules

- **Swift Testing** for new tests: `@Suite`, `@Test`, `#expect`, `#require`. Use the pfw skills for TCA and Dependencies testing APIs.
- **Exhaustive `TestStore`** for reducers. Turning exhaustivity off needs a comment saying why.
- **Nothing real from outside:** override `date`, `uuid`, `calendar`, `timeZone`, `locale`, clocks, storage and notifications. Unimplemented test values fail loudly if a test touches something it did not declare.
- **No waiting:** no `sleep`, `Task.sleep`, expectations with timeouts, or polling. Advance a `TestClock`; use `ImmediateClock` where time does not matter; `await store.receive` and `await store.finish()` for effects.
- **Databases:** reducer tests use an in-memory database with the applet's migrations applied. Migration tests copy the `vN/` fixture snapshots to a temporary directory and migrate them (see `applet-persistence`). Every applet with a database has a schema test that checks CloudKit's rules against `sqlite_master`.
- **Flaky means broken.** A test that sometimes fails is fixed or removed in the same PR. Never retry until green.

## Where tests run

| Kind | Where | Command |
| --- | --- | --- |
| Reducers, clients, routes, migrations | Mac host | `make test-host` |
| Views, snapshots, anything needing UIKit | Pinned iOS 27 simulator | `make test-ios` |
| Mac Catalyst launch smoke test | This Mac | `make test-mac` |

Logic modules build for macOS so host tests need no simulator. Keep iOS-only APIs out of reducers.

## Tests the shell keeps

Never weaken or delete these; they guard data and isolation for every applet:

- Launching Orchard opens no applet database (migrations run per applet, on first open).
- Opening applet A runs only A's migrations, and a failing migration in A leaves B untouched.
- A database holding a migration the build does not know opens read-only and offers the pre-migration backup; nothing is changed or deleted.
- Notification isolation across two applets, and the budget refusal (see `notifications`).
- The registry: every manifest is valid, ids are unique, budgets total 64 or less.
- The Mac launch smoke test: the Catalyst app starts and shows the launcher.

## Speed budget

- The whole host suite runs in under 60 seconds.
- Any single test over 1 second is too slow; find the real clock, sleep, or oversized fixture.
- A whole PR CI run stays under 15 minutes.

## Snapshots

- swift-snapshot-testing, on the pinned simulator model and runtime in the `Makefile`.
- Each new screen gets light, dark and the largest accessibility text size.
- Record new references on purpose only. Every changed reference image is explained in the PR, with before and after for `ui:small` tickets.

## Shape of a good test

- One behaviour per test, named for the behaviour.
- Arrange with explicit state and dependencies, act with one action, assert every state change.
- No logic in tests (no loops building expectations). Repeat yourself if it keeps the test readable.
