# Plan 0001: iCloud sync for Counter and Quotes

- **Spec:** `docs/specs/0001-icloud-sync.md`
- **Design needed:** no. The spec's visual score is 1, and no flow has two screens. The iCloud rows in Settings, Data, the two alerts after an account change, and the list of favorite quotes are `ui:small`: each PR says what changes on screen.
- **New dependencies:** None. SQLiteData 1.13.0, which `Package.resolved` already has, brings the sync engine. CloudKit is a system framework.
- **CloudKit container:** `iCloud.net.brianpartridge.orchard.counter` and `iCloud.net.brianpartridge.orchard.quotes`, for Brian to create. See *Brian's prerequisites*.

This plan has 12 tickets. Counter goes first and is the example. Quotes copies it.

## Approach

### Shape

The shell gets only what is app-wide: the `.cloudSync` capability in the manifest, the iCloud rows in Settings, Data, and the registration for CloudKit's silent pushes. It still knows nothing about databases. Each applet that syncs creates its own SQLiteData `SyncEngine` in its own scope, after its migrations and its daily backup, for its synced table only.

Quotes copies Counter's sync code into its own module, as it copied Counter's database code in plan 0000. Decision 7 of that plan keeps databases and backups in each applet. So two copies of the same pattern are on purpose. A shared module is under *Later*.

The planner read the source of SQLiteData 1.13.0 for this plan. Each fact about the engine below comes from that source.

### The contract (#212)

| Addition | Shape |
| --- | --- |
| `AppletCapability.cloudSync(container: String)` | The applet syncs with this CloudKit container. `AppletManifest.violations(in:)` adds `badContainer(AppletID, String)` when the container is not `iCloud.net.brianpartridge.orchard.<id>`, and `repeatedCloudSync(AppletID)` for a second `.cloudSync` in one manifest. |
| `AppletManifest.cloudCopyNote: LocalizedStringResource?` | What comes back from iCloud after a move aside, for the confirmation in Settings, Data. `missingCloudCopyNote(AppletID)` when an applet syncs without one, and `cloudCopyNoteWithoutSync(AppletID)` for a note without `.cloudSync`. |
| `AppletSyncStatus` | `upToDate`, `syncing`, `waitingForICloud`, or `failed(SyncProblem)`. It is stored, so a case from a newer build must still read (`StoredEnum`). |
| `SyncProblem` | `iCloudFull`, `couldNotStart`, `dataUnavailable`, `couldNotSync` |
| `AppletContext.setSyncStatus(_:)` | The applet's newest status. The shell keeps it in memory. It saves every status except `syncing` in its own suite under `sync.v1`, by raw id. |
| `Applet.scopeWillEnd()` | Empty by default. `AppletHost.reset(_:)` calls it inside the applet's scope, after the busy check and before it drops the scope. An applet that syncs stops its engine here. |

The hook is needed because `reset` only drops references today. A sync engine has its own tasks, so a dropped engine could keep running, write into data that moved aside, and run beside the new engine of the next open. Settings calls `reset` before Move Data Aside and before Export.

### Status rules

The applet reports its status. The shell shows it, and decides alone when the account is not available.

**What the applet reports.** Its root reports `syncing` while the engine sends or fetches (`isSynchronizing`). Otherwise it reports the first row that matches:

| Status | When |
| --- | --- |
| `failed(.dataUnavailable)` | The database did not open, so nothing syncs |
| `failed(.couldNotStart)` | The engine's `init` threw |
| `failed(.iCloudFull)` | The delegate's `quotaExceeded` is true, or the last explicit sync failed with `quotaExceeded` |
| `waitingForICloud` | The last explicit sync failed with a network or account error: `networkUnavailable`, `networkFailure`, `notAuthenticated`, `serviceUnavailable`, `zoneBusy` or `requestRateLimited` |
| `failed(.couldNotSync)` | The last explicit sync failed with another error |
| `upToDate` | The last explicit sync ended with no error |

The explicit sync: the root calls `syncChanges()` once when it appears, and reports the result. SQLiteData does not say how many changes wait to be sent, so this is the best signal there is.

**What Settings, Data shows,** the first row that matches:

| Row | When |
| --- | --- |
| Waiting for iCloud | The account is not available, whatever the applet said last. With no account, nothing shows an error. |
| Syncing | The applet reported `syncing` in this process. The shell never saves it, so an applet that is not open never shows it. |
| Not synced yet | The applet never reported a status, for example because it has not opened since the update |
| The applet's last saved status | Up to date, Waiting for iCloud, iCloud is full, Sync could not start (the data on this device is safe), The data on this device could not open, or Could not sync (Orchard tries again the next time the applet opens) |

### The iCloud account and silent pushes (#214)

- `Platform` gets `CloudAccountClient`, the dependency `\.cloudAccount`: `isEnabledInThisBuild()`, `status(container:)` and `changes()`. The live value reads `OrchardCloudKit` in `Info.plist`, asks `CKContainer(identifier:).accountStatus()`, and turns `.CKAccountChanged` into an `AsyncStream`. When the build has no CloudKit, or the key is missing, it touches no CloudKit API and the status is Not known. The test value has no CloudKit.
- The account row shows Available, Signed out (`noAccount`), Restricted, or Not known (`couldNotDetermine`, `temporarilyUnavailable`).
- `Platform` gets `RemoteNotifications.register()`, inside `#if os(iOS)`, which calls `UIApplication.shared.registerForRemoteNotifications()`. The shell calls it once after launch, when an applet in the registry syncs and the build has CloudKit. It needs no permission, shows nothing, starts no engine and opens no applet.

### How an applet syncs (#216, #221)

In `prepareDependencies(_:)`, in this order:

1. Open and migrate the database, as today. Quotes backs up first when a migration is pending (#218).
2. Write the day's automatic backup (#215, #219).
3. When the database is open and `\.cloudAccount.isEnabledInThisBuild()` is true, create the `SyncEngine` for the synced table only, as a private table, because sharing is a non-goal. Pass the container from the manifest, the applet's delegate, and `\.appletLogger`.
4. Keep the engine in the applet's own dependency, `\.counterSync` or `\.quotesSync`. Never use `\.defaultSyncEngine`: it has no live value, and SQLiteData means it to be one engine for the whole app.
5. When `init` throws, the applet still opens. Its dependency keeps the failure, and the root reports `failed(.couldNotStart)`.

The applet's sync client is a `@DependencyClient` in `Applets/<Name>/Sync/`. It gives the root what it needs: a stream of `isSynchronizing` (with `Observations`), `syncChanges()`, a stream of account questions, `removeLocalData()`, `stop()`, and the start failure. The root reducer reads it in its `.task`, so `TestStore` tests use a fake client.

**The delegate.** `SyncEngineDelegate`'s default account change method deletes every local row of the synced tables, and so does an engine with no delegate. So each applet's delegate implements both methods:

- `accountChanged` with `.signOut` or `.switchAccounts`: write `Backups/account-change/when-asked.sqlite`, keep every row, save the open question as `accountQuestion.v1` in the applet's key-value suite, and send it on the stream. It never calls `deleteLocalData()`. A failed backup is logged, and the question is still saved. `.signIn` asks nothing.
- `quotaExceeded`: report `failed(.iCloudFull)` while it is true.

CloudKit's sync engine reports an account change that happened while the app was closed when it next starts. So an applet that was closed asks at its next open. Brian checks this on a device.

**The question (#217, #222).** The applet's root shows one alert when it appears with an open question, or at once when one arrives. Keep is the default and closes the question. Remove asks again. After the second Remove, `removeLocalData()` writes `Backups/account-change/before-removal.sqlite`, then calls `deleteLocalData()`. That stops the engine, removes the local rows of the synced table for real without sending deletes to iCloud, and starts again with the account the device has now. If the backup fails, nothing is removed and the question stays open.

### Backups (#215, #218, #219)

**Automatic.** At most one a day, in the device's calendar and time zone, when the applet opens, after the migrations and before the engine starts. The background refresh of Quotes opens it too.

- The file is `Backups/automatic/<day>.sqlite`, such as `2026-12-27.sqlite`, or `<day>-empty.sqlite` when the synced table has no rows. Deleted rows count as rows. So after iCloud deletes the zone, and with it every local row, the backup of that day is `-empty`.
- The copy uses SQLite's online backup (GRDB's `backup(to:)`) into `Backups/automatic/partial.sqlite`, then `AppletFiles.move(_:over:)` to its name. A failed copy leaves every older backup as it was.
- With fewer than 7 backups, the new one gets a new name. With 7, it moves over the oldest file, then to its own name. An `-empty` backup replaces only an `-empty` one. When none of the 7 is `-empty`, the applet skips that day's empty backup.
- Files with other names are never replaced and never counted. Names carry the day, so no code reads file dates.
- The online backup copies only the main database. The sync state is in a second file, `.<database name>.metadata-<container>.sqlite`, and stays out. Nothing opens a backup with a sync engine.
- A database that did not open gets no backup. It stays as it is.

**Before a migration.** `Backups/before-migration/quotes.sqlite`, through `partial` and `move(_:over:)`. Only for a database with data and a pending migration. If the copy fails, Quotes does not migrate, and shows that the data is safe.

**Account change.** `Backups/account-change/when-asked.sqlite` and `before-removal.sqlite`, through `partial` and `move(_:over:)`. Each replaces the one of the same kind.

**`AppletFiles.move(_ source: String, over destination: String)`** (#215) renames one file inside the sandbox in one step, with the `rename(2)` helper that `write` already uses. The file that was at `destination` is not kept, as with `write`. Both paths follow the sandbox rules.

Export in Settings, Data zips the whole sandbox, so it already includes every backup. That is how the spec restores one: no screen.

### Quotes favorites (#218, #220)

Version 2 adds this table. The migration is `v2: create favorites`.

```sql
CREATE TABLE "favorites" (
  "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
  "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
  "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
  "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "deletedAt" TEXT
) STRICT
```

- The same migration copies each favorite: one row for each day of `deliveries` with `isFavorite`, with that day's `quoteID` and `date`. `isFavorite` stays, and nothing reads or writes it after #218.
- A quote is a favorite when any of its rows has no `deletedAt`, on every day that shows it.
- **Add:** in one transaction, the quote's newest row by `createdAt` gets no `deletedAt`, the day shown as `date`, and a new `updatedAt`. A quote with no row gets a new one.
- **Remove:** every row of the quote that has no `deletedAt` gets `deletedAt` and `updatedAt`. Nothing deletes a row.
- **Favorites in History (#220):** one entry for each favorite quote, newest first by the newest `date` of its rows without `deletedAt`, then by quote id. A row whose quote is not in the bundled list is left out of the list and kept.

### What syncs

| Applet | Synced table | Stays on the device | Record type for Brian |
| --- | --- | --- | --- |
| Counter | `counters` | Nothing else exists | `counters`, with a field for each column and SQLiteData's change time fields |
| Quotes | `favorites` | `deliveries`, `settings.v1`, `shuffle.v1`, the notifications | `favorites`, the same way |

SQLiteData merges each field on its own: the newest edit of a field wins. So two offline changes to one count do not add up, as the spec says. At the first sync, the engine uploads every row of a new synced table and removes none. Two devices then have the counters of both. Two counters can have the same `position`. The list orders by position, then id, so the order is stable.

### The local Mac build (#213)

`make build-mac` signs the app ad hoc. macOS refuses to start such an app when it has the iCloud or push entitlement. So that build uses `App/OrchardLocal.entitlements`, which has neither, and sets `ORCHARD_CLOUDKIT=NO`. `Info.plist` gets `OrchardCloudKit` = `$(ORCHARD_CLOUDKIT)`, which is `YES` in `Shared.xcconfig`. CloudKit ends an app that uses a container that its entitlements do not list. So with `NO`, the applets create no engine, and the shell asks no account status.

### Privacy manifest

No change. The data goes only to the user's private CloudKit database, which the developer cannot read. So Apple does not count it as collected data, and Brian approved it in the spec, as rule 10 asks. No ticket uses a new required reason API: backups use SQLite and file names, not file dates, and the account status is not on Apple's list. `make lint` checks each ticket anyway.

## Assumptions

Brian can change any of these in review.

1. **Quotes copies Counter's sync code** into its own module, as above.
2. **An applet that never reported shows "Not synced yet".** The spec names four states. This fifth one is for an applet that has not opened since the update. "Waiting for iCloud" would point at a problem that does not exist.
3. **The status comes from an explicit sync** when the root appears, and from `isSynchronizing`. A sync that the engine starts later can end in an error that the applet never sees, until the next open.
4. **"Newest first" for favorites means by `date`,** the day the quote was delivered, as the All list orders by day.
5. **Adding a favorite again restores the quote's newest row** and gives it the day shown as `date`. The spec says that a new favorite clears `deletedAt`.
6. **A tap on any favorite opens Today on that quote,** with its date as the title, also when this device has a day with that quote. One rule for every row.
7. **The engine stops in `Applet.scopeWillEnd()`.** This is the one change to the applet contract that the spec does not name.
8. **The local Mac build has no iCloud.** Sync works only in builds that Xcode Cloud or Xcode signs with a profile.
9. **The app registers for silent pushes after launch** when an applet syncs. Spec 0000 gives the registration to the shell.
10. **Keep after a change of account keeps the rows on this device.** The planner did not prove from the source what SQLiteData does with them after the switch: they may upload to the new account. The alert promises only that they stay on this device. Brian checks it on a device.
11. **The tickets use American spelling.** #196 corrects the texts on screen that exist. #220 waits for it, because it changes the same texts.

## Open questions

None.

## Brian's prerequisites

**Before you approve #213:**

- [ ] In Certificates, Identifiers & Profiles, create the iCloud containers `iCloud.net.brianpartridge.orchard.counter` and `iCloud.net.brianpartridge.orchard.quotes`.
- [ ] Edit the App ID `net.brianpartridge.orchard`: turn on iCloud with CloudKit and assign both containers, and turn on Push Notifications. The Mac Catalyst build uses the same App ID. Without these, Xcode Cloud cannot sign the first build of `main` after #213 merges.

**Before #216 and #221 merge:**

- [ ] Deploy each applet's schema to Production when its PR asks, as the `release` skill says. The PR stays in draft until you answer.
- [ ] Never reset the Development environment of either container while a device with real data uses it. A reset deletes the zone, and then the local rows.

**After #222 ships, on an iPhone and the Mac:**

- [ ] After the update, each device has every counter and every favorite that it had.
- [ ] A counter that you add, change, move, delete or restore on the iPhone looks the same on the Mac after a sync.
- [ ] A favorite made on each device shows on both. A favorite removed on one goes from the other.
- [ ] The two devices can show different quotes on the same day, and a sync changes neither.
- [ ] In flight mode, both applets work, and the changes sync later.
- [ ] Sign out of iCloud on one device: no counter and no favorite goes. Each applet asks once when it opens. Keep keeps everything. Remove asks again, then removes. Check what Keep did after you sign in to another account (assumption 10).
- [ ] Sign out while Counter is closed, then open it: it asks.
- [ ] Move data aside: the applet starts empty, then its counters or favorites come back. The history of past days does not.
- [ ] Settings, Data shows the account and the status of both applets.

## Tickets

"Owned" marks a PR that changes a code-owned path and needs Brian's approval. Risk follows the `plan-tickets` skill. As in plan 0000, the planner reads "touches persistence" as "creates or changes a stored format, or syncs". #220 reads and writes favorites through the queries of #218 and changes no stored format, so it is `low`.

| Issue | Title | Size | Risk | Modules | Blocked by | Owned |
| --- | --- | --- | --- | --- | --- | --- |
| #212 | The sync contract and the host | M | high | AppletKit, Shell, AppletRegistry | none | no |
| #213 | iCloud and push in the app | M | high | App, CI, AppletRegistry | #212 | yes |
| #214 | Settings, Data: iCloud and sync status | M | high | Platform, Shell | #212 | no |
| #215 | Counter: daily backups | M | high | Platform, CounterApplet | none | no |
| #216 | Counter: sync the counters | M | high | CounterApplet | #212, #213, #214, #215 | no |
| #217 | Counter: ask after an iCloud account change | S | high | CounterApplet | #216 | no |
| #218 | Quotes: the favorites table | M | high | QuotesApplet | #215 | no |
| #219 | Quotes: daily backups | S | high | QuotesApplet | #218 | no |
| #220 | Quotes: History lists favorite quotes | M | low | QuotesApplet | #218, #196 | no |
| #221 | Quotes: sync the favorites | M | high | QuotesApplet | #216, #219 | no |
| #222 | Quotes: ask after an iCloud account change | S | high | QuotesApplet | #217, #221 | no |
| #223 | applet-persistence: Counter and Quotes sync | S | high | AgentRules | none | yes |

Priorities: #212 to #217 and #223 are P1. #218 to #222 are P2. The Applet field is `platform` for #212, `shell` for #213, #214 and #223, `counter` for #215 to #217, and `quotes` for #218 to #222. #214, #217, #220 and #222 get `ui:small`.

### #212. The sync contract and the host

- **Summary:** Add what an applet that syncs tells the shell: the `.cloudSync` capability, the note for the move-aside confirmation, its sync status, and the hook that stops its engine before the shell drops its scope.
- **Acceptance criteria:**
  - [ ] `AppletManifest.violations(in:)` finds a container that is not `iCloud.net.brianpartridge.orchard.<id>`, a second `.cloudSync`, an applet that syncs with no note, and a note with no `.cloudSync`. The real registry has no violation.
  - [ ] A status set through `AppletContext.setSyncStatus(_:)` is there after a relaunch. Syncing never is.
  - [ ] `AppletHost.reset(_:)` calls the applet's `scopeWillEnd()` once, inside its scope, before it drops the scope. When background work of the applet runs, `reset` throws as before and the hook does not run.
  - [ ] A launch still prepares no applet scope.
- **Test plan:** `RegistryTests`: `findsAContainerOfAnotherApplet()`, `findsASecondCloudSync()`, `findsASyncWithoutANote()`, `findsANoteWithoutSync()`. `SyncStatusesTests`: `savesASettledStatus()`, `keepsSyncingInMemoryOnly()`, `readsAStatusFromANewerBuild()`, `keepsTheStatusOfAnAppletNotInThisBuild()`, `listenersGetEachChange()`. `AppletHostTests`: `resetCallsTheHookInsideTheScope()`, `aBusyResetCallsNoHook()`, `theContextSavesTheAppletsStatus()`. `AnyAppletTests`: `forwardsScopeWillEnd()`.
- **Notes:**
  - The shapes are in *The contract*. Nothing here names a database or CloudKit.
  - `SyncStatuses` in `Shell` follows `BadgeCounts`: one lock, the shell's suite, a `changes()` stream. Statuses are by raw id, so an applet that this build does not have keeps its status.
  - `setSyncStatus` is a `@Sendable` closure, so the applet calls it from any isolation.
  - Use the words of the spec in names: `cloudSync`, `upToDate`, `waitingForICloud`.

### #213. iCloud and push in the app

- **Summary:** Give the app what CloudKit needs: the iCloud entitlement with both containers, push, and the background mode for silent pushes. Keep the local Mac build able to start without them.
- **Acceptance criteria:**
  - [ ] `App/Orchard.entitlements` has CloudKit with `iCloud.net.brianpartridge.orchard.counter` and `iCloud.net.brianpartridge.orchard.quotes`, and push. `App/Info.plist` has the background mode `remote-notification` beside `fetch`, and `OrchardCloudKit` set from `ORCHARD_CLOUDKIT`, which is `YES`.
  - [ ] `make build-mac` uses `App/OrchardLocal.entitlements`, which has neither, and `ORCHARD_CLOUDKIT=NO`.
  - [ ] CI fails when an applet's `.cloudSync` container is not in `App/Orchard.entitlements`, or when an applet syncs and push or the `remote-notification` mode is missing.
  - [ ] `make verify` passes in CI. Neither build needs a certificate.
  - [ ] The app from `make build-mac` starts on the Mac mini and shows the launcher. Brian checks this on the PR, because a worker cannot start an app.
- **Test plan:** `RegistryTests`: `entitlementsListEveryContainer()` on the real files, `findsAContainerThatTheEntitlementsLack()`, `findsMissingPush()`, `findsAMissingRemoteNotificationMode()`, `acceptsMatchingEntitlements()`. `Scripts/tests/test_makefile.py`: `local_mac_build_has_no_icloud`.
- **Notes:**
  - **Brian approves this PR only after the first part of *Brian's prerequisites*.** Xcode Cloud signs the next build of `main` with these entitlements.
  - Write the keys as Xcode's Signing & Capabilities editor writes them: `com.apple.developer.icloud-services` with `CloudKit`, `com.apple.developer.icloud-container-identifiers`, and `aps-environment` with `development`. The export for TestFlight sets production. If the Mac Catalyst build needs another key for push, add what the editor adds.
  - `OrchardLocal.entitlements` keeps the App Sandbox and user-selected files. Add `CODE_SIGN_ENTITLEMENTS=App/OrchardLocal.entitlements ORCHARD_CLOUDKIT=NO` to `MAC_SETTINGS`. The `Makefile` is code-owned.
  - The check follows `infoPlistListsEveryTask()`: a pure function of the manifests and the parsed files that returns the problems, and one test on the real files, found from `#filePath`.
  - No applet syncs yet, so the real files pass with any containers. The check starts to matter in #216.
  - If the iOS simulator build in CI asks for a profile because of these entitlements, stop and ask. Do not remove them.

### #214. Settings, Data: iCloud and sync status

- **Summary:** Show the iCloud account and the status of each applet that syncs in Settings, Data. Say on the move-aside confirmation what comes back from iCloud. Register for CloudKit's silent pushes after launch.
- **Acceptance criteria:**
  - [ ] When an applet syncs, Settings, Data has an iCloud section above the applets: a row with the account status, and a row for each applet that syncs, with its status from *Status rules*. With no applet that syncs, the section is not there.
  - [ ] The rows change while the screen is open, when the account changes and when an applet reports. Reading them prepares no applet and opens no file in a sandbox.
  - [ ] With no available account, each applet shows "Waiting for iCloud" and no error.
  - [ ] For an applet that syncs, the move-aside confirmation ends with "This resets only the copy on this device, and <name> starts empty." and then the applet's note, in place of "<name> then starts empty." The text for other applets does not change.
  - [ ] After launch, the app registers for remote notifications only when an applet syncs and the build has CloudKit. Launch reads no account status.
  - [ ] When `OrchardCloudKit` is `NO` or missing, no CloudKit API runs, and the account shows Not known.
- **Test plan:** `CloudAccountTests`: `aBuildWithoutCloudKitTouchesNothing()`, `aMissingKeyMeansNoCloudKit()`, `mapsEachAccountStatus()`. `DataScreenTests`: `showsTheAccountAndEachSyncingApplet()`, `hidesICloudWhenNoAppletSyncs()`, `noAccountShowsWaitingForICloud()`, `anAppletThatNeverReportedShowsNotSyncedYet()`, `aReportUpdatesTheRow()`, `anAccountChangeUpdatesTheRow()`, `readingStatusesPreparesNoApplet()`. `MoveAsideTests`: `aSyncingAppletSaysWhatComesBack()`, `anAppletThatDoesNotSyncKeepsItsText()`. `AppTests`: `launchRegistersForPushWhenAnAppletSyncs()`, `launchDoesNotRegisterWithoutCloudKit()`, `launchReadsNoAccountStatus()`.
- **Notes:**
  - The client is in *The iCloud account and silent pushes*. Ask with the container of the first applet that syncs: the account is the same for each.
  - Call `RemoteNotifications.register()` from the effect of `.launched`, not from `OrchardShell.init`.
  - Put the text of each status and problem in Shell's catalog, with the words in *Status rules*.
  - The section shows on the Data screen only, when `applet` is `nil`. The info sheet uses the same reducer, so it gets the new confirmation text but no iCloud section.
  - Use test applets with `.cloudSync` in `ShellTests`. No real applet syncs until #216.

### #215. Counter: daily backups

- **Summary:** Counter writes one backup of its database a day when it opens, and keeps the newest 7. `Platform` gets the rename that a backup needs.
- **Acceptance criteria:**
  - [ ] The first open of a day writes `Backups/automatic/<day>.sqlite` in Counter's sandbox, after the migrations. A second open on that day writes nothing.
  - [ ] With 7 backups, a new one replaces the oldest. The backup of a database with no counters is `<day>-empty.sqlite` and never replaces a backup with counters.
  - [ ] A backup opens as a database with the same rows. A failed copy leaves the older backups as they were, and Counter still opens.
  - [ ] `AppletFiles.move(_:over:)` replaces a file in one step, and refuses a path outside the sandbox.
- **Test plan:** `AppletFilesTests`: `movingOverReplacesInOneStep()`, `movingOverRefusesPathsOutsideTheSandbox()`, `movingAMissingFileChangesNothing()`. `CounterBackupTests`, with a fixed date, calendar and time zone: `theFirstOpenOfADayWritesABackup()`, `aSecondOpenThatDayWritesNone()`, `theEighthDayReplacesTheOldest()`, `anEmptyDatabaseNeverReplacesABackupWithRows()`, `anEmptyDatabaseReplacesAnEmptyBackup()`, `deletedCountersCountAsRows()`, `otherFilesAreNeverReplaced()`, `aBackupHasTheSameRows()`, `aFailedCopyKeepsTheOlderBackups()`, `aDatabaseThatDidNotOpenGetsNoBackup()`.
- **Notes:**
  - The rules are in *Backups*. Export already zips every file of the sandbox (`ExportTests.theZipHasEveryFile()`), so the zip has the backups with no change to `Shell`. The code goes in `Applets/Counter/Persistence/CounterBackups.swift`. Make the copy with GRDB's `backup(to:)` into a `DatabaseQueue` at the path of `partial.sqlite` from `\.appletFiles`.
  - The day is the text form of the device's day, from `\.date`, `\.calendar` and `\.timeZone`.
  - Write the code so that the account-change backups of #216 and #217 use it too.
  - Update the *Data kept* part of Counter's `README.md`.

### #216. Counter: sync the counters

- **Summary:** Counter syncs its `counters` table with `iCloud.net.brianpartridge.orchard.counter`. Its delegate keeps every row after an account change, and Counter reports its sync status to the shell.
- **Acceptance criteria:**
  - [ ] The manifest has `.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")` and the note "Your counters come back from iCloud."
  - [ ] Counter creates its engine when it opens, after the migrations and the daily backup, only when the database opened and the build has CloudKit. Only `counters` syncs.
  - [ ] Starting sync on a database with counters leaves every row as it was.
  - [ ] After a sign out or a change of account, the delegate writes `Backups/account-change/when-asked.sqlite`, keeps every row, and saves the open question. When that backup fails, the question is still saved, and no row goes.
  - [ ] Counter reports its status as *Status rules* says.
  - [ ] `scopeWillEnd()` stops the engine and the work that watches it.
  - [ ] With no iCloud account, or with no network, each screen works as before.
  - [ ] The PR has a *CloudKit schema* section, and stays in draft until Brian says that the deploy is done.
- **Test plan:** `CounterSyncTests`, in SQLiteData's test context, with no network: `onlyCountersSync()`, `startingSyncKeepsEveryCounter()` from `CounterV1`, `noEngineWithoutCloudKit()`, `noEngineWhenTheDatabaseDidNotOpen()`, `aFailedStartIsKept()`, `aSignOutKeepsEveryRow()`, `aSwitchOfAccountKeepsEveryRow()`, `anAccountChangeBacksUpAndSavesTheQuestion()`, `aFailedBackupStillDeletesNothing()`, `aSignInAsksNothing()`, `scopeWillEndStopsTheEngine()`. `CounterSyncStatusTests`, with `TestStore` and a fake client: `aSyncOnAppearReportsUpToDate()`, `aNetworkErrorReportsWaitingForICloud()`, `aFullICloudReportsTheProblem()`, `syncingIsReportedWhileTheEngineWorks()`, `aFailedStartReportsCouldNotStart()`, `anUnavailableDatabaseReportsIt()`.
- **Notes:**
  - Follow *How an applet syncs*. The code goes in `Applets/Counter/Sync/`.
  - The test value of `\.cloudAccount` has no CloudKit, so every other test makes no engine, also one that sets `\.context` to `.live`. A test that wants an engine turns it on and keeps the test context, where SQLiteData uses its own CloudKit in memory.
  - `onlyCountersSync()` reads SQLiteData's `SyncMetadata` after an insert: the triggers of the engine write a row there for each synced row.
  - The open question is `accountQuestion.v1` in Counter's suite. #217 asks it.
  - The edits of Counter already set `updatedAt`, so no reducer changes.
  - The *CloudKit schema* section lists the record type `counters` with its fields. Then follow the `release` skill: ask "Is this schema final, and is it in Production now?", and add `needs:brian`.
  - Update Counter's `README.md` (the iCloud sync row, and a part on what syncs, the newest edit of each field, and the backups) and its row in `docs/applets.md`.

### #217. Counter: ask after an iCloud account change

- **Summary:** After a change of the iCloud account, Counter asks once whether to keep its counters on this device or remove them. Keep is the default. Remove needs a second confirmation and a second backup.
- **Acceptance criteria:**
  - [ ] With an open question, Counter shows one alert when its list appears. "Keep on This Device" is the default, and "Remove from This Device…" is the other choice.
  - [ ] Keep closes the question for good and changes nothing.
  - [ ] Remove asks again. After the second Remove, Counter writes `Backups/account-change/before-removal.sqlite`, then removes its counters from this device. When the device has another account, its counters then come from iCloud.
  - [ ] When that backup fails, nothing is removed, Counter says so, and the question stays open.
  - [ ] A question that comes while Counter is open shows at once. A question from another process shows at the next open.
- **Test plan:** `AccountQuestionTests`, with `TestStore` and a fake client: `anOpenQuestionShowsOnAppear()`, `keepClosesTheQuestionAndChangesNothing()`, `removeAsksAgain()`, `cancelInTheSecondAlertKeeps()`, `removeBacksUpThenRemoves()`, `aFailedBackupRemovesNothing()`, `aQuestionWhileOpenShowsAtOnce()`, `aClosedQuestionDoesNotShowAgain()`. `CounterSyncTests`: `removalWritesTheSecondBackupFirst()`.
- **Notes:**
  - The alert is `@Presents var alert` in `Root/RootFeature`. With no engine, there is no question.
  - Use these words. Title: "You signed out of iCloud", or "The iCloud account changed" for a change of account. Message: "Your counters are still on this device. The copy in iCloud does not change." The second alert: "Remove all counters from this device?", with "Counter keeps a backup in its data, which you can export in Settings, Data." and the buttons Remove and Cancel. A failure: "Could not remove the counters", with "Nothing was removed. Your counters are still on this device."
  - The PR says what changes on screen.

### #218. Quotes: the favorites table

- **Summary:** Quotes schema version 2 adds the `favorites` table, with a backup first, and copies each favorite into it. Today and History read and write favorites there, so a favorite belongs to the quote, not to the day.
- **Acceptance criteria:**
  - [ ] Before the migration of a database with data, Quotes writes `Backups/before-migration/quotes.sqlite`. When the copy fails, Quotes does not migrate and says that the data is safe.
  - [ ] After the update, each day that was a favorite has its quote in `favorites`, with that day as `date`. `deliveries` is unchanged.
  - [ ] The heart on Today and in History shows whether the quote is a favorite. A favorite quote on a later day has its heart.
  - [ ] Adding and removing a favorite follow *Quotes favorites*. Nothing deletes a row.
  - [ ] Nothing reads or writes `isFavorite` any more.
  - [ ] The schema check passes, and `QuotesV2.swift` opens with its rows.
- **Test plan:** `QuotesMigrationTests`: `versionTwoCopiesEachFavorite()` from `QuotesV1`, `versionTwoKeepsItsRows()`, `theBackupHasTheOldRows()`, `aFailedBackupStopsTheMigration()`, `aNewDatabaseNeedsNoBackup()`. `QuotesSchemaTests`: the existing tests, now with version 2. `FavoriteTests`: `aQuoteIsAFavoriteWhenAnyRowIsLive()`, `addingRestoresTheNewestRow()`, `addingAQuoteWithNoRowInsertsOne()`, `removingDeletesEveryRowSoftly()`, `twoRowsForOneQuoteAreOneFavorite()`. `TodayTests`: `aFavoriteSavesToTheQuote()`, `aFavoriteQuoteHasItsHeartOnALaterDay()`. `HistoryTests`: `theFilterShowsDaysWithAFavoriteQuote()`.
- **Notes:**
  - The table, the migration and the rules are in *Quotes favorites*. Copy with `INSERT … SELECT … FROM "deliveries" WHERE "isFavorite"`, and let `uuid()` give the ids.
  - The backup follows *Backups*, with `move(_:over:)` from #215. Write it so that #219 uses the same code.
  - Compare the applied migrations from the read-only check with the migrator, as the code does now, to know that a migration is pending.
  - `ShippedSchemas/QuotesV2.swift` has a favorite whose quote this build does not have, a deleted favorite, and two rows for one quote.
  - History's filter still lists days: the days whose quote is a favorite. #220 changes it.
  - Update the *Data kept* part of Quotes' `README.md`.

### #219. Quotes: daily backups

- **Summary:** Quotes writes one backup of its database a day when it opens, and keeps the newest 7, as Counter does.
- **Acceptance criteria:**
  - [ ] The first open of a day, also by the background refresh, writes `Backups/automatic/<day>.sqlite`. A second open on that day writes nothing.
  - [ ] With 7 backups, a new one replaces the oldest. A backup with no rows in `favorites`, deleted ones included, is `-empty` and never replaces one with rows.
  - [ ] A failed copy leaves the older backups as they were, and Quotes still opens.
- **Test plan:** `QuotesBackupTests`, with a fixed date, calendar and time zone: `theFirstOpenOfADayWritesABackup()`, `aSecondOpenThatDayWritesNone()`, `theEighthDayReplacesTheOldest()`, `noFavoritesNeverReplacesABackupWithFavorites()`, `deletedFavoritesCountAsRows()`, `aFailedCopyKeepsTheOlderBackups()`, `theRefreshWritesTheDaysBackup()`.
- **Notes:** Follow Counter's `CounterBackups.swift` and the rules in *Backups*, with the backup code of #218. Only `favorites` counts, because only it syncs: `deliveries` has a row for every day.

### #220. Quotes: History lists favorite quotes

- **Summary:** History's Favorites lists each favorite quote once, the newest first, also a quote that this device never delivered. A tap shows that quote on Today, with its date.
- **Acceptance criteria:**
  - [ ] Favorites lists one row for each favorite quote, newest first. All still lists only the days of this device.
  - [ ] A tap on a favorite goes back to Today on that quote, with the favorite's date as the title, also when no day of this device has it. Today makes no row for it.
  - [ ] The heart there removes the favorite, and adds it again.
  - [ ] A favorite whose quote this build does not have is not listed, and its row stays.
  - [ ] The empty state of Favorites shows when no quote is a favorite.
- **Test plan:** `HistoryTests`: `favoritesListEachQuoteOnce()`, `favoritesAreNewestFirst()`, `aFavoriteWithNoDayHereIsListed()`, `anUnknownQuoteIsLeftOutAndKept()`, `aTapOnAFavoriteOpensItsQuote()`. `TodayTests`: `aFavoriteShowsItsQuoteAndDate()`, `aFavoriteMakesNoRow()`, `theHeartOfAFavoriteRemovesAndAddsIt()`, `midnightLeavesAFavoriteAlone()`. `QuotesRootTests`: `aFavoriteTapClosesHistory()`.
- **Notes:**
  - `TodayFeature.State.linkedDay` becomes what Today shows: today, a past day, or a favorite quote with its date. Midnight and the foreground do not change a favorite page. A link replaces it, as it replaces a past day.
  - The query and its order are in *Quotes favorites*.
  - It waits for #196, which changes the texts of History.
  - The PR says what changes on screen. Update the History part of Quotes' `README.md`.

### #221. Quotes: sync the favorites

- **Summary:** Quotes syncs only its `favorites` table with `iCloud.net.brianpartridge.orchard.quotes`, as Counter syncs its counters. Each device keeps its own days, shuffle, settings and notifications.
- **Acceptance criteria:**
  - [ ] The manifest has `.cloudSync(container: "iCloud.net.brianpartridge.orchard.quotes")` and the note "Your favorites come back from iCloud. The history of past days does not come back."
  - [ ] Only `favorites` syncs. A favorite from another device never changes the quote of a day.
  - [ ] Quotes creates its engine after the migrations and the daily backup, also when the background refresh opens it. Starting sync leaves every row as it was.
  - [ ] The delegate follows the same rules as Counter's: a backup, every row kept, the question saved, no row deleted.
  - [ ] Quotes reports its status as *Status rules* says, and `scopeWillEnd()` stops the engine.
  - [ ] The PR has a *CloudKit schema* section, and stays in draft until Brian says that the deploy is done.
- **Test plan:** `QuotesSyncTests`, in SQLiteData's test context: `onlyFavoritesSync()`, `aFavoriteFromAnotherDeviceLeavesTheDaysAlone()`, `startingSyncKeepsEveryRow()` from `QuotesV2`, `noEngineWithoutCloudKit()`, `theRefreshStartsTheEngineAfterTheBackup()`, `aSignOutKeepsEveryFavorite()`, `anAccountChangeBacksUpAndSavesTheQuestion()`, `aFailedBackupStillDeletesNothing()`, `scopeWillEndStopsTheEngine()`. `QuotesSyncStatusTests`, with `TestStore` and a fake client: `aSyncOnAppearReportsUpToDate()`, `aNetworkErrorReportsWaitingForICloud()`, `aFullICloudReportsTheProblem()`, `syncingIsReportedWhileTheEngineWorks()`, `aFailedStartReportsCouldNotStart()`, `anUnavailableDatabaseReportsIt()`.
- **Notes:**
  - Copy Counter's `Sync/` into `Applets/Quotes/Sync/`, with `\.quotesSync` and `accountQuestion.v1` in Quotes' suite.
  - `aFavoriteFromAnotherDeviceLeavesTheDaysAlone()` inserts a favorite row with a new id, as the engine would, and checks that `deliveries` and the quote of each day are as they were.
  - The background refresh prepares the scope with no session. The engine then syncs, and the status is reported when the root next appears.
  - The *CloudKit schema* section lists the record type `favorites` with its fields. Follow the `release` skill, as in #216.
  - Update Quotes' `README.md` and its row in `docs/applets.md`: favorites only.

### #222. Quotes: ask after an iCloud account change

- **Summary:** After a change of the iCloud account, Quotes asks once whether to keep its favorites on this device or remove them, as Counter does.
- **Acceptance criteria:**
  - [ ] The alerts, the default, the second confirmation and the second backup work as in #217.
  - [ ] Remove removes only the favorites. The days and their quotes stay.
  - [ ] When the backup fails, nothing is removed, and the question stays open.
- **Test plan:** `QuotesAccountQuestionTests`, with `TestStore` and a fake client: `anOpenQuestionShowsOnAppear()`, `keepClosesTheQuestionAndChangesNothing()`, `removeAsksAgain()`, `cancelInTheSecondAlertKeeps()`, `removeBacksUpThenRemoves()`, `aFailedBackupRemovesNothing()`, `aQuestionWhileOpenShowsAtOnce()`, `aClosedQuestionDoesNotShowAgain()`. `QuotesSyncTests`: `removalWritesTheSecondBackupFirst()`, `removalKeepsTheDays()`.
- **Notes:** Copy #217 into Quotes' root. The words are #217's, with favorites for counters and Quotes for Counter. The second alert says: "Your favorites go from this device. The quotes of past days stay. Quotes keeps a backup in its data, which you can export in Settings, Data." The PR says what changes on screen.

### #223. applet-persistence: Counter and Quotes sync

- **Summary:** The `applet-persistence` skill says that no applet syncs. Correct it, and add the decisions of this plan, so that the workers of the sync tickets follow them.
- **Acceptance criteria:**
  - [ ] The skill says that Counter syncs `counters` and Quotes syncs `favorites`, with a link to spec 0001.
  - [ ] It says where the engine lives (the applet's own dependency, never `\.defaultSyncEngine`), that `scopeWillEnd()` stops it, that the status goes through `AppletContext.setSyncStatus(_:)`, the rules of `Backups/automatic/` and `Backups/account-change/`, and that the local Mac build has no CloudKit.
  - [ ] Its review checklist has these points.
- **Test plan:** Brian reads the diff. `make lint` passes.
- **Notes:** **Brian starts this in a normal session,** because workers may not edit `.claude/`. Assign it to him. Take the words from *Approach*. Point to the code of Counter only after #216 merges. Until then, point to this plan.

## Coverage

| Spec | Requirement | Where |
| --- | --- | --- |
| Scope | iCloud and push entitlements, the remote-notification mode | #213, #214 |
| Scope | `.cloudSync(container:)` in the manifest | #212 |
| Scope | Counter syncs `counters` | #216 |
| Scope | Quotes syncs favorites in a new table, and each device keeps its own quote of the day | #218, #221 |
| Scope | Settings, Data shows the account and the sync status | #212, #214 |
| Scope | Data stays safe after an account change, and automatic backups | #215, #216, #217, #219, #221, #222 |
| Screens | Settings, Data rows. Orchard starts no applet to get a status | #214 |
| Screens | Move data aside says that only this device resets | #212, #214 |
| Screens | History, Favorites from every device, each quote once | #220 |
| Screens | The question after an account change: Keep by default, Remove confirmed twice | #217, #222 |
| Screens | No account: no error, no prompt | #214, #216, #221 |
| Data | `favorites` in version 2, the copy, the backup first, `isFavorite` kept | #218 |
| Data | `Backups/automatic/`, one a day, the newest 7 | #215, #219 |
| Data | Soft deletes: counters as today, favorites with `deletedAt` | #218 |
| Data | The first sync uploads and removes none | #216, #221 |
| Data | A delegate with its own account change method, a backup before a local delete, no engine on a backup | #215, #216, #217, #221, #222 |
| Data | One container for each applet | #212, #213, *Brian's prerequisites* |
| Data | A favorite belongs to the quote; two rows are one favorite; unknown quotes stay | #218, #220 |
| Data | The newest edit of each field wins | SQLiteData. #216 and #221 write it in the READMEs |
| Notifications | Silent pushes, with no permission | #213, #214 |
| Notifications | An applet syncs while it is open in the process | #216, #221 |
| Notifications | No new budget and no new task | Nothing to build |
| Assumptions | The privacy manifest | *Privacy manifest*: no change |
| Assumptions | The `applet-persistence` skill | #223 |

| Acceptance criterion of the spec | Tests | Device check |
| --- | --- | --- |
| Each device keeps every counter and favorite after the update | `startingSyncKeepsEveryCounter()`, `versionTwoCopiesEachFavorite()`, `startingSyncKeepsEveryRow()` | yes |
| A counter edit on the iPhone shows on the Mac | `onlyCountersSync()` | yes |
| Favorites from both devices show on both | `aFavoriteWithNoDayHereIsListed()`, `twoRowsForOneQuoteAreOneFavorite()` | yes |
| A removed favorite goes from the other device | `removingDeletesEveryRowSoftly()` | yes |
| Different quotes on one day, and sync never changes a day | `onlyFavoritesSync()`, `aFavoriteFromAnotherDeviceLeavesTheDaysAlone()` | yes |
| No account or no network: both work, and sync later | `aNetworkErrorReportsWaitingForICloud()`, `noAccountShowsWaitingForICloud()` | yes |
| A sign out removes nothing unless I choose | `aSignOutKeepsEveryRow()`, `keepClosesTheQuestionAndChangesNothing()` | yes |
| Move data aside, then the data comes back | `resetCallsTheHookInsideTheScope()`, `scopeWillEndStopsTheEngine()` | yes |
| Settings, Data shows both statuses | `showsTheAccountAndEachSyncingApplet()` | yes |
| Launch starts no sync engine | `launchPreparesNoApplet()` (kept), `launchReadsNoAccountStatus()` | no |
| Host tests use no network and no iCloud account | The test value of `\.cloudAccount`, and SQLiteData's CloudKit in memory | no |

## Filing

- Create one epic, "iCloud sync for Counter and Quotes", with links to the spec and this plan, and 12 sub-issues in the order of the table.
- Every ticket starts in Ready. No ticket needs design. pear waits for the blockers itself.
- #220 is also blocked by #196, which exists.
- Assign #223 to Brian. pear skips a ticket with an assignee.
- Use `--body-file` for every body.

## Risks

- **The default delegate deletes every local row.** An engine with no delegate, or one that keeps the default method, deletes the synced rows on a sign out. #216 and #221 implement the method, and a test signs out and counts the rows.
- **A deleted zone deletes local rows for real.** Nothing can stop it: a reset of the Development environment, a delete in the CloudKit Console, or iCloud's own purge. The daily backups keep up to 7 days, and an empty backup never replaces one with rows. Brian never resets Development while a device with real data uses it.
- **A hard delete in a synced table deletes the row on every device.** The lint already bans `.delete()` and `DELETE FROM` in applets. Only `deleteLocalData()` removes rows, after two confirmations and a backup, and it sends no deletes.
- **The schema in Production is permanent.** A wrong field stays for ever, and a missing one makes saves fail in TestFlight. The PRs of #216 and #221 stay in draft until Brian deploys, as the `release` skill says.
- **An engine that keeps running after a reset** could write into data that moved aside, or run beside a second engine. `scopeWillEnd()` stops it. A write that is already running lands in the file that moved, so nothing is lost.
- **The local Mac build.** Without #213's separate entitlements and flag, it would not start, or CloudKit would end it when Counter opens.
- **The simulator build in CI may want a profile** for the new entitlements. #213 stops and asks if it does.
- **The status can be stale.** SQLiteData does not say how many changes wait. A sync that the engine starts on its own can fail without the applet knowing, until the next open.
- **Keep after a change of account** may upload this device's rows to the new account (assumption 10). It loses nothing. Brian checks it.
- **An account change while the applet is closed** relies on CloudKit's sync engine to report it at the next start. Brian checks it on a device. If it does not, a later ticket can compare the account itself.
- **A silent push to an applet that is not open** does nothing, as the spec says. The engine fetches when the applet opens.
- **Quotes and Counter hold two copies of the sync code.** A fix in one must go to the other. The reviewers of #221 and #222 compare them with Counter's.

## Later

- **A shared module for the sync parts** that Counter and Quotes both copy: the backups, the delegate and the client. Comfort Zone would make a third copy. It needs Brian's decision, because decision 7 of plan 0000 keeps them in each applet.
- **A count of changes that wait, and the time of the last sync,** in Settings, Data. SQLiteData exposes neither today.
- **The sum of two offline changes to one counter.** It needs a new table and its own spec.
- **An applet's sync row on its info sheet.**
- **Starting an applet's engine on a silent push** while it is not open. The spec says the push waits.
- Non-goals of the spec: iCloud key-value storage, sharing, a switch for each applet, the same quote of the day on each device, sync of deliveries, shuffle, settings and notifications, and a screen that restores a backup.
