# Counter

A list of named counters, each with a decrement button, its value and an increment button. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#counter-counter).

## Screens

- **The list** (`Root/`). Each row has the title, a decrement button, the value and an increment button. A tap on a button saves the new count at once, in one transaction. The decrement button is off at `Int.min`, and the increment button at `Int.max`. When a row is too narrow for one line, for example with a long title, a large count or a large text size, the buttons move under the title. With no counters, the list shows "No counters yet" and an Add Counter button. The plus in the toolbar (⌘N on a keyboard) also adds one. VoiceOver reads each row as one element, the title and then the value. Swipe up or down to change the count, and use the Rename action to rename it.
- **Reorder.** A long press picks a row up, and a drag puts it in a new place. There is no Edit button. The move writes one row: its position becomes the middle of its new neighbours' positions, or 1 less than the first, or 1 more than the last. Only when the two neighbours are closer than 0.000001 does the move first give every row, deleted ones too, the positions 1, 2, 3 and so on in their old order.
- **Delete.** The Delete swipe action on a row sets the counter's `deletedAt`. The row stays in the table, and the counter moves to Recently Deleted. Nothing removes a counter for good.
- **Recently Deleted** (`RecentlyDeleted/`). The trash button in the toolbar of the list opens it. It lists the deleted counters, the newest deletion first, each with its count and Restore. Restore clears `deletedAt`, so the counter goes back to the list at its old position, with its count. When a move gave another counter the same position meanwhile, the id decides which comes first. With no deleted counters, it says "No deleted counters".
- **The add or rename sheet** (`Edit/`). Plus opens it with an empty title. A tap on a counter's title opens it with that title filled in. Save is off while the title has no character other than spaces. Save trims spaces at both ends. A new counter goes at the end of the list with a count of 0. A rename keeps the count. Cancel saves nothing.

| | |
| --- | --- |
| Id | `counter` |
| Tile | Counter, `plus.forwardslash.minus`, orange |
| Platforms | iPhone, iPad and Mac |
| Capabilities | `.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")` |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | Yes: the `counters` table ([spec 0001](../../../../docs/specs/0001-icloud-sync.md)) |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://counter` | `CounterRoute.root` | The list of counters |
| `orchard://counter/new?title=Coffee` | `CounterRoute.new(title:)` | Adds a counter with this title and a count of 0, at the end of the list. With no `title`, the sheet for a new counter. |
| `orchard://counter/<id>` | `CounterRoute.counter(_:)` | The list, scrolled to this counter |
| `orchard://counter/<id>/increment` | `CounterRoute.increment(_:)` | Adds 1 to this counter |
| `orchard://counter/<id>/decrement` | `CounterRoute.decrement(_:)` | Subtracts 1 from this counter |

`<id>` is the counter's UUID, in upper or lower case. Routes print it in upper case.

- Any other path, an `<id>` that is not a UUID, or a `title` with no character other than spaces is not recognized, so the shell shows the "Link not recognized" banner.
- An `<id>` of a counter that does not exist, or is deleted, opens the list with the same banner, and changes nothing.
- At `Int.max`, `increment` changes nothing, and at `Int.min`, `decrement` changes nothing. There is no banner, because the link is valid.
- Each link that writes does it in one transaction, and sets `updatedAt`. No link deletes, renames or resets a counter.
- When the data did not open, a link changes nothing, and Counter shows "Your counters are safe".

## Data kept

`counter.sqlite` in Counter's sandbox directory, a SQLiteData database in WAL mode. The code is in `Persistence/`, and the migrations are in `CounterMigrations.swift`.

| Version | Migration | Shipped schema |
| --- | --- | --- |
| 1 | `v1: create counters` | `OrchardKit/Tests/CounterAppletTests/ShippedSchemas/CounterV1.swift` |

The `counters` table follows CloudKit's rules (`applet-persistence` skill):

| Column | Type | Notes |
| --- | --- | --- |
| `id` | `TEXT` | A lower-case UUID. `uuid()` gives one to a row inserted with none. |
| `title` | `TEXT` | Default `''` |
| `count` | `INTEGER` | Default 0. It may be negative. |
| `position` | `REAL` | The order of the list. A new counter gets the last position plus 1, deleted counters included. A drag gives a counter a position between its neighbours. |
| `createdAt`, `updatedAt` | `TEXT` | UTC, `yyyy-MM-dd HH:mm:ss.SSS`, with `strftime` defaults |
| `deletedAt` | `TEXT` | `NULL` until the counter is deleted. Deleting only sets it, the list leaves those rows out, and Restore sets it back to `NULL`. |

### When the database opens

Counter opens the file in `prepareDependencies(_:)`, the first time something opens Counter in a process, and runs the migrations there. First it checks a file that exists with a read-only connection. It leaves the file as it is, and shows "Your counters are safe", when:

- the file is not a database, or SQLite's `quick_check` finds damage;
- the file has a migration that this build does not know, such as one from a PR build that never merged;
- a migration fails. Each migration runs in its own transaction.

The user can then export the data, or move it aside, in Settings, Data. Version 1 has nothing to back up before it migrates. The ticket that adds version 2 adds the backup.

### Daily backups

After the migrations, Counter writes one backup a day in `Backups/automatic/` in its sandbox directory. The code is in `Persistence/CounterBackups.swift`.

- The first open of a day writes `<day>.sqlite`, such as `2026-12-27.sqlite`, and a later open on that day writes nothing. The day is in the device's time zone, and the name is in ISO 8601 whatever the device's calendar, so names sort by day.
- A database with no counters, deleted ones included, gets `<day>-empty.sqlite`.
- Counter keeps 7. With fewer, the new backup gets a new name. With 7, it replaces the oldest. An `-empty` backup replaces only the oldest `-empty` one: when there is none, Counter writes no backup that day.
- Files with other names are never replaced and never counted. Names carry the day, so no code reads file dates.
- The copy is SQLite's online backup into `Backups/automatic/partial.sqlite`, then a rename to its name in one step (`AppletFiles.move(_:over:)`). A copy that fails leaves every older backup as it was. Counter logs it and still opens.
- A database that did not open gets no backup.

A backup opens as a database with the same rows. Export in Settings, Data zips the whole sandbox directory, backups included. That is how to restore one.

## iCloud sync

Counter syncs its `counters` table with the CloudKit container `iCloud.net.brianpartridge.orchard.counter`, in the user's private database. The code is in `Sync/`.

- **What syncs.** Every row of `counters`, deleted ones too, as the record type `counters`. Nothing else exists. The first sync uploads every row that this device has and removes none, so two devices then have the counters of both. Two counters can then have the same `position`: the list orders by position, then id, so the order is stable.
- **The newest edit of each field wins.** SQLiteData merges each field on its own. So two offline changes to one count do not add up: the later one wins. Each edit of Counter sets `updatedAt`.
- **When.** Counter creates its SQLiteData `SyncEngine` in `prepareDependencies(_:)`, after the migrations and the day's backup, only when the database opened and the build has CloudKit (`\.cloudAccount.isEnabledInThisBuild()`). The local Mac build from `make build-mac` has none. The engine lives in Counter's own dependency, `\.counterSync`, never in `\.defaultSyncEngine`. When its `init` throws, Counter still opens, and reports that sync could not start. `scopeWillEnd()` stops the engine before Settings moves the data aside or exports it.
- **The status.** The list syncs once when it appears, and Counter reports to Settings, Data through `AppletContext.setSyncStatus(_:)`: Syncing while the engine sends or fetches; otherwise The data on this device could not open, Sync could not start, iCloud is full, Waiting for iCloud (no network, no account, or iCloud asks to wait), Could not sync, or Up to date. With no account or no network, every screen works as before.
- **A change of the iCloud account.** SQLiteData's own method deletes every local row after a sign out or a switch of account. Counter's delegate (`CounterSyncDelegate`) deletes nothing: it writes `Backups/account-change/when-asked.sqlite` (a new one replaces it), keeps every row, and saves the open question as `accountQuestion.v1` in Counter's suite. When the backup fails, it logs it, and still saves the question. A sign in asks nothing.
- **The question.** With an open question, the list shows one alert when it appears, or at once when the question comes while Counter is open. A question from another process asks at the next open. The title is "You signed out of iCloud" or "The iCloud account changed", and the message is "Your counters are still on this device. The copy in iCloud does not change." Keep on This Device is the default: it closes the question for good and changes nothing. Remove from This Device… asks again, with "Remove all counters from this device?". Cancel there keeps, as Keep does. Remove writes `Backups/account-change/before-removal.sqlite` (a new one replaces it), then calls the engine's `deleteLocalData()`, which stops the engine, removes every local row of `counters` without sending deletes to iCloud, and starts it again with the account that the device has now. When the device has another account, its counters then come from iCloud. When the backup fails, nothing is removed, Counter says "Could not remove the counters", and the question stays open. When `deleteLocalData()` fails, Counter counts the counters, then starts the engine again if it stopped. The delete is one transaction, so either all went or none did, and the count comes first because the restarted engine could fetch the counters of another account. With counters left, it says "Could not remove the counters" too. When it cannot tell, it logs the error, says nothing, and the question asks again at the next open. With no engine, there is no question. An alert that already shows stays, and its answer also answers a question that came meanwhile.
- **Backups.** The daily backups above keep up to 7 days, because a zone that iCloud deletes or purges deletes the local rows for real. A backup holds only `counter.sqlite`: the engine's state is in a second file next to it, `.<database name>.metadata-<container>.sqlite`, and stays out. Nothing opens a backup with a sync engine.
- **Moving the data aside** moves the engine's state with it. Counter then starts empty, and the counters come back from iCloud.
