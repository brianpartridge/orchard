---
name: release
description: How Orchard ships - the Xcode Cloud Release, Release Mac and PR Build workflows, tester notes, confirming TestFlight builds with the asc CLI, closing shipped tickets, importing TestFlight crashes and feedback, and watching the compute-hour budget. Load for release, TestFlight or Xcode Cloud work.
---

# Release

## The workflows

| Workflow | Starts | Builds | Goes to |
| --- | --- | --- | --- |
| Release | Every change to `main`; superseded builds auto-cancelled | The iOS archive | TestFlight group "Orchard Internal" |
| Release Mac | Nightly | The Mac Catalyst archive (same bundle ID, `net.brianpartridge.orchard`) | "Orchard Internal" |
| PR Build | Only manually, for one pull request, started by `pear` when Brian adds the `testflight` label | The same Orchard scheme and app, from the PR's head | "Orchard Internal" |

None of them run tests; GitHub already did. `ci_scripts/ci_post_xcodebuild.sh` writes the tester notes for each. The build number is Xcode Cloud's `CI_BUILD_NUMBER`. The marketing version changes only in a ticket that says so.

A PR build is the same app, so it installs over the current build and runs on Brian's real data. Its migrations run only for applets he opens, and each applet backs up first; if the PR later changes or never merges, the applet in the next build finds migrations it does not know and leaves the data unchanged (see `applet-persistence`).

## After a merge

```
asc builds list --app "$ASC_APP_ID" --output table        # is the new build processed?
asc testflight groups list --app "$ASC_APP_ID" --output table
```

When the build is processed and in the group:

1. Comment `Shipped in build <N>` on each ticket whose PR merged since the previous build, and close it.
2. Close the epic when all its tickets are shipped, with a one-line summary.

If the build failed, open a P0 issue with the failing step and the last 50 log lines, label it `needs:brian`, and link the merge that triggered it.

## PR builds

- Only Brian adds `testflight`, and only `pear` starts PR Build (`asc xcode-cloud run`). Agents never do either; the guard hook blocks both.
- Each push to a labelled PR starts one more build; removing the label stops them. `pear` comments the build number on the PR once TestFlight has processed it.
- The tester notes say whether the PR adds migrations, so Brian can decide before opening a changed applet.

## CloudKit schema

Only for an applet that syncs. Every TestFlight build uses CloudKit's Production environment, the builds of `main` and PR builds alike. Production cannot create a record type or a field, so a save that needs a new one fails. CloudKit adds them only to the Development environment, when a Debug build saves them.

- **When:** Brian deploys the new record types and fields to Production before he adds `testflight` to the PR, and before the PR merges. Each change to `main` becomes a TestFlight build at once, so a deploy after the merge is too late.
- **A push after the deploy:** each push to a PR with `testflight` starts a new PR build. So a push that adds a synced table or a column of one needs a new deploy first. Before such a push, ask Brian to remove `testflight`. He adds it again after the new deploy.
- **What counts:** a new synced table is a new record type once a row is saved. A new column on a synced table is a new field at the next save of any row of that table, also when no code writes the column, because SQLiteData sends a change time field for each column.
- **The PR:** a PR that adds a synced table or a column of one has a *CloudKit schema* section that lists each new record type and field. Its schema must be final first: a deploy to Production is permanent, and a record type or a field never leaves Production. Ask Brian on the PR with this question: "Is this schema final, and is it in Production now?" Then add `needs:brian`. Only Brian's answer that the deploy is done ends the wait. Until then the PR stays in draft. pear turns on auto-merge by itself when the review passes, and it does not read this skill, so the draft state is what holds the merge.
- **The steps, for Brian:** run a Debug build that is signed in to iCloud. Save a row of each changed table, with a value in each new column. Check the record types in the Development environment of the applet's container in the CloudKit Console. Deploy the schema changes, and check that the list holds only the expected types and fields.
- Agents never deploy a schema, never change the CloudKit Console, and never create a record type or a field by hand. A wrong name or type breaks sync.

## Feedback back into the inbox

```
asc testflight crashes list --app "$ASC_APP_ID" --sort -createdDate --limit 10
```

File each new crash or tester feedback item (see `asc testflight --help` for feedback commands) as an issue in `orchard-inbox`, labelled `from:testflight`, with the build number, the platform and the applet. Never paste tester personal data.

## Budget

The membership includes 25 Xcode Cloud compute hours a month: roughly 75 to 150 archives at 10 to 20 minutes each. Count Release, Release Mac and PR Build builds separately for the month; at 80% of the estimate, say so in the digest. Never start Xcode Cloud builds to "check".
