---
name: plan-tickets
description: How the planner breaks an approved Orchard spec into sized, ordered, independently mergeable tickets, decides whether design is needed, and files them as GitHub issues in the Pear Programming project. Load when writing a plan or filing tickets.
---

# Planning tickets

## A good ticket

- **Independently mergeable:** `main` builds, tests pass and the app works after it merges, even if later tickets never land.
- **Testable:** its acceptance criteria are observable and the test plan names the tests to write.
- **Sized S or M.** S touches one module and roughly 200 changed lines, excluding tests and fixtures. M touches at most three modules and roughly 500 lines. Anything larger is split.
- **Scoped by module:** it lists the modules it touches, which the dispatcher uses to avoid running two conflicting tickets at once.

## Numbers

A ticket has one number: its GitHub issue number, such as `#12`. Before the issues exist, the plan calls the tickets T1, T2 and so on. Never use a T number in an issue, a commit or a message to Brian.

## Order

1. Skeleton (new applets only; see `new-applet`)
2. Persistence: tables, migrations, fixtures
3. Core behaviour on the main screen
4. Secondary screens and navigation
5. Notifications, background work, deep links beyond the root
6. Accessibility and polish

Each ticket's blockers are only the tickets it truly depends on, so independent work can run in parallel.

## Labels and fields

- `risk:high` for anything touching persistence, migrations, sync, `Platform`, `AppletKit`, `Shell`, notifications or background tasks. The reviewer runs on Fable for these.
- `ui:small` for a UI change that does not need wireframes; the PR says what changes on screen. Never plan UI tests, snapshot tests or previews.
- Project fields: Status, Priority (P0 to P3), Size (S, M), Risk, Applet.

## Design needed?

Design is needed for a new applet, a new flow of two or more screens, or a spec visual score of 3 or more. The plan then names each screen and state the designer must draw, and the tickets for those screens start in Design instead of Ready.

## Dependencies

List every new third-party package under "New dependencies" with its licence and why the existing ones are not enough, or write "None". The implementer may not add anything that is not listed.

If the spec turns on iCloud sync, the plan names the applet's CloudKit container, `iCloud.net.brianpartridge.orchard.<applet-id>`, which Brian creates in the developer portal before the sync ticket is Ready.

## Filing (after the plan PR merges)

1. Create the epic: `gh issue create -R brianpartridge/orchard --title "<Feature>" --label epic --body-file <file>` with links to the spec and plan.
2. Create each ticket with the fields from `.github/ISSUE_TEMPLATE/ticket.yml` in its body, then attach it to the epic as a sub-issue (GraphQL `addSubIssue`).
3. Record blockers with GitHub's "blocked by" issue relationships, and also list them in the ticket's "Blocked by" section, which `pear` reads.
4. Add each issue to the Project (`gh project item-add`) and set its fields (`gh project item-edit`).
5. Comment the list of created issues on the plan PR.
6. Open one PR that changes every T number in the plan to its issue number, also in the headings and the "Blocked by" column. Change nothing else in it. Write the links from the issues to the plan's headings with the issue numbers.
