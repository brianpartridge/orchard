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

## Feedback back into the inbox

```
asc testflight crashes list --app "$ASC_APP_ID" --sort -createdDate --limit 10
```

File each new crash or tester feedback item (see `asc testflight --help` for feedback commands) as an issue in `orchard-inbox`, labelled `from:testflight`, with the build number, the platform and the applet. Never paste tester personal data.

## Budget

The membership includes 25 Xcode Cloud compute hours a month: roughly 75 to 150 archives at 10 to 20 minutes each. Count Release, Release Mac and PR Build builds separately for the month; at 80% of the estimate, say so in the digest. Never start Xcode Cloud builds to "check".
