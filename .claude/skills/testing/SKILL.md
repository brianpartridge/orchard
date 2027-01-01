---
name: testing
description: How Orchard tests are written and kept fast - Swift Testing, exhaustive TestStore, dependency overrides, test clocks, in-memory databases and the speed budget. Load when writing, fixing or reviewing tests.
---

# Testing

## Rules

- **Swift Testing** for new tests: `@Suite`, `@Test`, `#expect`, `#require`. Use the pfw skills for TCA and Dependencies testing APIs.
- **Exhaustive `TestStore`** for reducers. Turning exhaustivity off needs a comment saying why.
- **Nothing real from outside:** override `date`, `uuid`, `calendar`, `timeZone`, `locale`, clocks, storage and notifications. Unimplemented test values fail loudly if a test touches something it did not declare.
- **No waiting:** no `sleep`, `Task.sleep`, expectations with timeouts, or polling. Advance a `TestClock`; use `ImmediateClock` where time does not matter; `await store.receive` and `await store.finish()` for effects.
- **Databases:** reducer tests use an in-memory database with the applet's migrations applied. Migration tests make each shipped version from its SQL text in `ShippedSchemas`, in a temporary folder, and migrate it (see `applet-persistence`). Every applet with a database has a schema test that checks CloudKit's rules against `sqlite_master`, and one that checks that each migration still makes its shipped schema.
- **Flaky means broken.** A test that sometimes fails is fixed or removed in the same PR. Never retry until green.

## Where tests run

Every test is in an `OrchardKit` test target and runs on the Mac host with `make test-host`. There are no UI tests, and no test starts the app or a simulator. On GitHub's runner, the simulator took 5 to 12 minutes for seconds of tests.

Logic modules build for macOS, so this needs no simulator. Code inside `#if os(iOS)` is compiled by `make build` and `make build-mac` but not tested, so keep it thin. Keep iOS-only APIs out of reducers.

## Tests the shell keeps

Never weaken or delete these; they guard data and isolation for every applet:

- Launching Orchard prepares no applet scope, so no applet opens its storage.
- Opening applet A prepares only A's scope, and leaves B's directory and settings untouched.
- Notification isolation across two applets, and the budget refusal (see `notifications`).
- The registry: every manifest is valid, ids are unique, budgets total 64 or less.

## Speed budget

- The whole host suite runs in under 60 seconds. Over that, CI only warns.
- One slow test does not fail CI. Do not reject a PR only because a test takes over 1 second. #168 decides the limits again.
- A CI run stays under 10 minutes; the job stops at 15. A normal run takes about 7. A run with empty caches takes almost 10: after a package or Xcode change, and on the first `main` run after that. Find the cause when a run gets slower; do not raise the limit.

## On hold

Do not add snapshot tests, UI tests or SwiftUI previews, or a package for them. They slow each iteration. Only Brian brings them back.

## Shape of a good test

- One behaviour per test, named for the behaviour.
- Arrange with explicit state and dependencies, act with one action, assert every state change.
- No logic in tests (no loops building expectations). Repeat yourself if it keeps the test readable.
