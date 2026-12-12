Closes #

## What changed

<!-- One short paragraph. -->

## Why

<!-- Link the spec and plan section. -->

## Acceptance criteria

<!-- Each criterion from the ticket, with the test or screenshot that shows it. -->

- [ ] 

## How it was tested

- [ ] `make verify` is green
- [ ] New behaviour has `TestStore` tests
- [ ] New routes have round-trip tests
- [ ] Schema changes have a migration test, a new fixture and a passing CloudKit schema test
- [ ] Builds and launches on Mac Catalyst (`make build-mac test-mac`)
- [ ] Snapshot changes are explained below (before and after images for `ui:small`)

## Data safety

- [ ] Nothing deletes, overwrites, truncates or resets user data
- [ ] Migrations only add, and run when the applet first opens
- [ ] Notifications stay within this applet's ids; nothing removes every notification
- [ ] No deep link or background task can destroy data

## Screenshots

## Follow-ups

<!-- Things noticed but out of scope. -->
