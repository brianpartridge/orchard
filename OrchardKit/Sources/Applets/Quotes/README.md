# Quotes

Quote of the Day: one quote each day, delivered as a local notification each morning, with a history of past quotes. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#quote-of-the-day-quotes).

It has the tile, the capabilities, the Today, History and Settings screens, its links, its database, its list of quotes, the choice of the quote for a date, the scheduler of the 14-day window, and what keeps the window full, also from the background refresh.

## Screens

Today is the first screen. History (`clock.arrow.circlepath`) and Settings (`gearshape`) are buttons in its toolbar, not tabs, as in the approved wireframes. `RootFeature.State.destination` is the screen over Today, or `nil` for Today.

### Today

`Today/TodayFeature.swift` and `TodayView.swift`. It shows the quote of today, of a past day that a link opened, or of a favorite that History opened. `TodayFeature.State.linkedDay` says which: `nil` for today, `.day` or `.favorite`.

- The quote, its author and its work, with Favorite and Share. Share sends the quote in quotation marks, a dash and the author. The heart shows whether the quote is a favorite, so a favorite quote has its heart on every day that shows it. Favorite saves to `favorites` at once (see *Data kept*). If the save fails, the heart goes back.
- A past day and a favorite have their date as the title, also a favorite of today. Today has the title "Today".
- A favorite shows its quote whether a day of this device has it or not, and Today makes no row for it. Its heart removes the favorite, and a second tap adds it again with the favorite's date. Midnight, a new time zone and the foreground leave a favorite as it is. A link replaces it, as it replaces a past day.
- When the morning quote is off, a note under the quote says so, with a link to Settings. The quote shows either way.
- When today has no row yet, such as when the morning quote is off, Today makes it, with the day's quote and its delivery time. A past day never gets a row here, because a link opens only a day that has one.
- Today loads again at each midnight in the time zone of the device, when the time zone changes, and when Orchard comes back to the foreground. Each wait for midnight starts from `\.date` and `\.timeZone` at that moment and sleeps on `\.continuousClock`. So a wait that ends late, after the device slept, does not move the next midnight, and a change of the time zone starts a new wait for the new zone's midnight. The wait ends when Today goes away. Tests move the day with a test clock.
- A link to today follows today, so Today moves on at midnight. A link to a past day stays on that day until another link, such as `orchard://quotes`, goes back to today.

### History

`History/HistoryFeature.swift` and `HistoryView.swift`. A segmented control at the top picks All or Favorites:

- Each row has a date, the first two lines of the quote, the author, and a heart when the quote is a favorite.
- **All** lists the days of this device, newest first. It reads `Delivery.history(through:)` with today in the time zone of the device, so the rows of future days, which the window of notifications already made, never show. A tap goes back to Today on that day, as a day link does, but with no look-up and no write: the list has only delivered days. A tap on today follows today.
- **Favorites** lists each favorite quote once, also one that this device never delivered, from `Favorite.newestFirst(in:)`: by the newest `date` of the quote's rows without `deletedAt`, newest first, then by quote id. The row shows that date. A favorite whose quote this build does not have, such as one from a newer build on another device, is left out, and its rows stay. A tap goes back to Today on that quote, with the favorite's date as the title.
- Each filter has its own empty state: "No quotes yet" with All, and "No favorites yet" with Favorites when no quote is a favorite.
- History loads when it appears, when the filter changes, at each midnight, when the time zone changes, and when Orchard comes back to the foreground. The wait for midnight works as on Today, with `QuoteDay.nextStart(after:in:)`. If a load fails, the list on screen stays, and the filter goes back to the one of that list. If the first load fails, History shows the empty state of its filter, as Today shows "No quote for this day".
- The filter is kept in `RootFeature.State.history` while History is closed, until Quotes closes.

### Settings

`Settings/SettingsFeature.swift` and `SettingsView.swift`. It turns the morning quote on or off and sets its time, in `settings.v1`:

- The switch "Morning quote", with one sentence under it that says why Orchard asks for permission. The time picker shows only while the morning quote is on.
- The first "on" asks the shell with `AppletContext.requestNotificationPermission()`. The switch shows on while the user answers, and turning it off stops the question. A yes saves `isOn`. A no puts the switch back to off, saves nothing, and shows a note with "Open iOS Settings", which calls `openSystemSettings()`. The system asks only once, so a later "on" gets the earlier answer at once.
- While the note shows, Settings asks again, with no prompt, when Orchard comes back to the foreground and when Settings appears. When the answer is now yes, the note goes and the morning quote turns on, because that is what the user asked for.
- A new time is saved, and the window moves, once the picker stays still for half a second on `\.continuousClock`. So a spinning wheel makes one save and one top-up. The picker shows the time in UTC on 1 January 2001, so the hour and the minute are the same in every time zone.
- Each save sends `.delegate(.deliverySettingsChanged)`, and the root tops up the window: on fills it at the new time, and off cancels it. The root also reloads Today, so its "Morning quote is off" note is right when Settings closes. If a save fails, Settings logs it and reads `settings.v1` again.
- Settings reads `settings.v1` the first time it appears, and keeps it, with the denied note, in `RootFeature.State.settings` until Quotes closes. Only Settings changes `settings.v1`.

| | |
| --- | --- |
| Id | `quotes` |
| Tile | Quotes, `quote.opening`, indigo |
| Platforms | iPhone, iPad and Mac |
| Capabilities | `.localNotifications(budget: 14)`, `.backgroundRefresh(task: "refresh")`, `.cloudSync(container: "iCloud.net.brianpartridge.orchard.quotes")` |
| Notification budget | 14, the rolling window of the next 14 daily quotes |
| Background tasks | `refresh`, with the id `net.brianpartridge.orchard.quotes.refresh`. `App/Info.plist` lists it, with the background mode `fetch`. It fills the window. |
| iCloud sync | Yes: only the `favorites` table ([spec 0001](../../../../docs/specs/0001-icloud-sync.md)) |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://quotes` | `QuotesRoute.root` | Today, on today |
| `orchard://quotes/day/2026-12-11` | `QuotesRoute.day(QuoteDay)` | Today, on that day |
| `orchard://quotes/history` | `QuotesRoute.history` | History, over Today |
| `orchard://quotes/settings` | `QuotesRoute.settings` | Settings, over Today |

Any other path is not recognized, so the shell shows the "Link not recognized" banner. So is a day that does not exist, such as `day/2026-02-30`, or a day in another form, such as `day/2026-2-3`.

`QuoteDay` is a day of the Gregorian calendar, in the user's time zone. Its text form, such as `2026-12-11`, is the same in links and in the `date` column.

A day link selects its day only when the day was delivered: it is today or earlier, and it has a row in `deliveries`. A later day has no quote yet, even when the 14-day window already has its row. A day with no quote opens Today on today, with the banner. A delivered day gets its `openedAt` the first time a link opens it. No link changes anything else.

## The quotes

`Resources/quotes.json` is the bundled list. Each entry has these fields:

| Field | Notes |
| --- | --- |
| `id` | Author, work and number, such as `austen-persuasion-01`. It never changes, because `deliveries` keeps it. |
| `text` | A copy of the words and punctuation on the source page. At most 240 characters. |
| `author`, `work` | |
| `year` | When the work, or its first part, was first published, always before 1931. For a translation, the year of the translation. |
| `source` | The full text on Project Gutenberg |

A new quote needs a new id and a check against its source page. A quote site is not a source. Never remove a quote or change its id: a stored round or a row of `deliveries` can name it.

`QuoteProvider` (`Clients/QuoteProvider.swift`) gives the list. Its live value reads the bundled file, so it needs no network. A network source can replace it later. `QuoteFileTests` check that every entry is complete and that the ids are unique.

## The quote of a date

`QuoteSelection.quoteID(for:)` gives a day its quote. The code is in `Selection/`.

- A **round** is one pass through every quote in a shuffled order, one quote a day, from its first day. The next round starts the day after.
- At **first use**, Quotes picks a seed with `\.withRandomNumberGenerator`, starts the first round on today, and saves `shuffle.v1` in its key-value suite: the seed and the list of rounds, each with its first day and its ids. A day before the first round has no quote.
- A day after the last round makes the **new rounds** up to it, from the current list. Only a day at most 366 days after today gets a new quote, so a request for a far day cannot save thousands of rounds. A clock set years ahead still can, because today moves with it. Round `n` is shuffled with the seed plus `n`, by `SeededGenerator` (SplitMix64) and a Fisher–Yates shuffle of the sorted ids. Never change either method. When a round would start with the quote that ended the round before, that quote moves to the end of the round.
- Every round is saved once it is made. So a day keeps its quote after a relaunch and after a later build adds quotes. New quotes join the next round.

A day with a row in `deliveries` keeps that row's quote. Ask for a quote only for a new day.

## The morning notifications

The code is in `Scheduling/`.

- **Settings.** `DeliverySettings` is `settings.v1` in Quotes' key-value suite: `isOn` (default off) and `time`, an hour and a minute (default 08:00). A stored time outside the day does not decode, so the store keeps it aside and Quotes uses the default.
- **The window.** `DeliveryPlanner.window(at:time:calendar:timeZone:)` is pure. It gives the next 14 deliveries: from today when today's time is still ahead, otherwise from tomorrow. Each has its day, the moment it is due (`scheduledAt`), and the trigger's date components: year, month, day, hour and minute, with no time zone, so the trigger follows the device. The local time stays the same across a daylight-saving change. A time that the change skips moves forward by the gap, such as 02:30 to 03:30. A time that happens twice fires the first time.
- **The scheduler.** `DeliveryScheduler.fillWindow()` brings the pending notifications in line with the settings, and is safe to run any number of times. Off cancels every pending `daily.` notification of Quotes, and nothing else. On cancels the days that left the window first, so the budget of 14 is never passed. Then, for each day, it saves the day's `deliveries` row, and then schedules its notification. A pending notification that is already right is left as it is. It schedules nothing when the database is not open, or for a day with no quote. A row whose day leaves the window stays. When a later time or a move west brings back a day whose notification the system still shows as delivered, that day keeps its row and gets no second notification. If the user cleared the delivered notification, the day can get a second one. A day whose notification was only canceled, by Off or by an earlier time, is scheduled again.
- **Each notification** has the id `daily.<date>`, which the client turns into `quotes.daily.2026-12-11`. Its title is "Quote of the day", its text is the quote and its author, and its link is `orchard://quotes/day/<date>`, printed from `QuotesRoute`, so a tap opens its day.

### When the window fills

Notifications keep the text they had when they were scheduled, so Quotes tops up the window at each of these moments:

| Moment | What sends it |
| --- | --- |
| Quotes opens | The root view's `task`, which `RootFeature` gets as `.view(.task)` |
| Orchard comes back to the foreground with Quotes open | The root view sends each `scenePhase` change. Only `.active` tops up. |
| The time zone changes | `TimeZoneChangesClient` (`Clients/`) gives the system's notices as an `AsyncStream` while the root is on screen. `\.timeZone` updates by itself, so the top-up plans in the new zone. |
| The delivery settings change | Settings sends `.delegate(.deliverySettingsChanged)` after it saves `settings.v1`. A new time waits until the picker stays still for half a second. |
| The background refresh | `QuotesApplet.refresh(task: "refresh")`. The shell runs it in Quotes' scope with no session, so it works while Orchard is not open. It changes only Quotes' notifications, rows and shuffle. |

In the root, a new top-up cancels the one before. `DeliveryScheduler.fillWindow()` also runs one call at a time in the process, through `TopUpTurn`, so a top-up of the screen and the background refresh at once give one window. A call that was canceled while it waited does nothing. When a top-up fails, Quotes logs it, and the next moment tries again.

## Data kept

`quotes.sqlite` in Quotes' sandbox directory, a SQLiteData database in WAL mode. The code is in `Persistence/`, and the migrations are in `QuotesMigrations.swift`.

| Version | Migration | Shipped schema |
| --- | --- | --- |
| 1 | `v1: create deliveries` | `OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/QuotesV1.swift` |
| 2 | `v2: create favorites` | `OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/QuotesV2.swift` |

Both tables follow CloudKit's rules (`applet-persistence` skill).

### `deliveries`

The table has one row for each date:

| Column | Type | Notes |
| --- | --- | --- |
| `id` | `TEXT` | A lower-case UUID. `uuid()` gives one to a row inserted with none. |
| `date` | `TEXT` | The day, such as `2026-12-11`. Default `''`. |
| `quoteID` | `TEXT` | The id of the quote in the bundled list. Default `''`. It never changes once the row exists. |
| `scheduledAt` | `TEXT` | When the notification is due. UTC, `yyyy-MM-dd HH:mm:ss.SSS`, with a `strftime` default. |
| `openedAt` | `TEXT` | `NULL` until the user first opens the quote |
| `isFavorite` | `INTEGER` | Default 0. The favorite of the day in version 1. Version 2 copied it to `favorites`, and nothing reads or writes it since. |

CloudKit allows no `UNIQUE` constraint, so `Delivery.save(date:scheduledAt:in:quoteID:)` keeps one row for each date. In one transaction, it looks up the date. A date with a row keeps its quote and its opened time, and gets the new `scheduledAt`. Only a new date asks for a quote.

`Delivery.history(through:)` is the list of History: every date up to today, newest first. The rows of future days exist, because the notifications are scheduled ahead, and it leaves them out.

There is no `deletedAt`, `createdAt` or `updatedAt`. The user never adds, changes or deletes a delivery. The applet makes one for each date.

### `favorites`

A favorite belongs to the quote, not to the day. The code is in `Persistence/Favorite.swift`.

| Column | Type | Notes |
| --- | --- | --- |
| `id` | `TEXT` | A lower-case UUID. `uuid()` gives one to a row inserted with none. |
| `quoteID` | `TEXT` | The id of the quote in the bundled list. Default `''`. It can name a quote that this build does not have. |
| `date` | `TEXT` | The day on which the quote last became a favorite, such as `2026-12-11`. Default `''`. |
| `createdAt`, `updatedAt` | `TEXT` | UTC, `yyyy-MM-dd HH:mm:ss.SSS`, with a `strftime` default |
| `deletedAt` | `TEXT` | `NULL` while the row is live |

- A quote is a favorite when any of its rows has no `deletedAt`, on every day that shows it. One quote can have more than one row, such as after a sync of two devices, and it is still one favorite.
- **Add** (`Favorite.add`): in one transaction, the quote's newest row by `createdAt` gets no `deletedAt`, the day shown as `date`, and a new `updatedAt`. The id decides between two rows made at the same time. A quote with no row gets a new one.
- **Remove** (`Favorite.remove`): every row of the quote that has no `deletedAt` gets `deletedAt` and `updatedAt`. Nothing deletes a row.
- The migration to version 2 copied each favorite day of version 1: one row for each row of `deliveries` with `isFavorite`, with that day's `quoteID` and `date`.

### When the database opens

Quotes opens the file in `prepareDependencies(_:)`, the first time something opens Quotes in a process, and runs the migrations there. First it checks a file that exists with a read-only connection. It leaves the file as it is, and shows "Your quotes are safe" in place of the screens, when:

- the file is not a database, or SQLite's `quick_check` finds damage;
- the file has a migration that this build does not know, such as one from a PR build that never merged;
- the backup before a migration fails (see below);
- a migration fails. Each migration runs in its own transaction.

The user can then export the data, or move it aside, in Settings, Data.

**The backup before a migration.** When the read-only check finds a file with a row in any table, and a migration of the migrator that the file does not have, Quotes copies the file to `Backups/before-migration/quotes.sqlite` before it migrates. The copy is SQLite's online backup into `Backups/before-migration/partial.sqlite`, then `AppletFiles.move(_:over:)` to its name, so it replaces the backup of the migration before only when it is complete. When the copy fails, Quotes does not migrate. A new database, or one with no rows, gets no backup. The code is `QuotesBackups.copy(_:to:files:)` in `Persistence/QuotesBackups.swift`. Export in Settings, Data includes every file in `Backups/`.

### Daily backups

After the migrations, Quotes writes one backup a day in `Backups/automatic/` in its sandbox directory. The code is `QuotesBackups.writeAutomatic(of:day:files:)` in `Persistence/QuotesBackups.swift`.

- The first open of a day writes `<day>.sqlite`, such as `2026-12-27.sqlite`, and a later open on that day writes nothing. Quotes opens once for each process. The background refresh opens it too, so when the refresh is the first to open Quotes in a process, it writes the day's backup. The day is in the device's time zone, and the name is in ISO 8601 whatever the device's calendar, so names sort by day.
- A database with no row in `favorites`, deleted ones included, gets `<day>-empty.sqlite`. Only `favorites` counts, because only it syncs: `deliveries` has a row for every day.
- Quotes keeps 7. With fewer, the new backup gets a new name. With 7, it replaces the oldest. An `-empty` backup replaces only the oldest `-empty` one: when there is none, Quotes writes no backup that day.
- Files with other names are never replaced and never counted. Names carry the day, so no code reads file dates.
- The copy is SQLite's online backup into `Backups/automatic/partial.sqlite`, then a rename to its name in one step (`AppletFiles.move(_:over:)`). A copy that fails leaves every older backup as it was. Quotes logs it and still opens.
- A database that did not open gets no backup.

A backup opens as a database with the same rows, `deliveries` included. Export in Settings, Data zips the whole sandbox directory, backups included. That is how to restore one.

## iCloud sync

Quotes syncs only its `favorites` table with the CloudKit container `iCloud.net.brianpartridge.orchard.quotes`, in the user's private database. The code is in `Sync/`, a copy of Counter's: a fix in one goes to the other.

- **What syncs.** Every row of `favorites`, deleted ones too, as the record type `favorites`. `deliveries`, `settings.v1`, `shuffle.v1` and the notifications stay on the device. So two devices can show different quotes on the same day, and a favorite from another device never changes the quote of a day: it only gives that quote its heart. The first sync uploads every favorite that this device has and removes none. Two devices can then have a row each for one quote, which is still one favorite.
- **The newest edit of each field wins.** SQLiteData merges each field on its own. Add and remove set `updatedAt`, so the later of two edits of one row wins.
- **When.** Quotes creates its SQLiteData `SyncEngine` in `prepareDependencies(_:)`, after the migrations and the day's backup, only when the database opened and the build has CloudKit (`\.cloudAccount.isEnabledInThisBuild()`). The local Mac build from `make build-mac` has none. The background refresh prepares Quotes' scope too, with no session, so it starts the engine as well; the status is reported when the root next appears. The engine lives in Quotes' own dependency, `\.quotesSync`, never in `\.defaultSyncEngine`. When its `init` throws, Quotes still opens, and reports that sync could not start. `scopeWillEnd()` stops the engine before Settings moves the data aside or exports it.
- **The status.** The root syncs once when it appears, and Quotes reports to Settings, Data through `AppletContext.setSyncStatus(_:)`: Syncing while the engine sends or fetches; otherwise The data on this device could not open, Sync could not start, iCloud is full, Waiting for iCloud (no network, no account, or iCloud asks to wait), Could not sync, or Up to date. With no account or no network, every screen works as before.
- **A change of the iCloud account.** SQLiteData's own method deletes every local row of `favorites` after a sign out or a switch of account. Quotes' delegate (`QuotesSyncDelegate`) deletes nothing: it writes `Backups/account-change/when-asked.sqlite` (a new one replaces it), keeps every row, and saves the open question as `accountQuestion.v1` in Quotes' suite. When the backup fails, it logs it, and still saves the question. A sign in asks nothing.
- **The question.** With an open question, the root shows one alert when it appears, or at once when the question comes while Quotes is open, over Today, History or Settings. A question from another process, such as the background refresh, asks at the next open. The title is "You signed out of iCloud" or "The iCloud account changed", and the message is "Your favorites are still on this device. The copy in iCloud does not change." Keep on This Device is the default: it closes the question for good and changes nothing. Remove from This Device… asks again, with "Remove all favorites from this device?" and "Your favorites go from this device. The quotes of past days stay. Quotes keeps a backup in its data, which you can export in Settings, Data." Cancel there keeps, as Keep does. Remove writes `Backups/account-change/before-removal.sqlite` (a new one replaces it), then calls the engine's `deleteLocalData()`, which stops the engine, removes every local row of `favorites` without sending deletes to iCloud, and starts it again with the account that the device has now. `deliveries` does not sync, so every day keeps its quote. The heart on Today and the hearts and the Favorites list in History follow at once. When the device has another account, its favorites then come from iCloud. When the backup fails, nothing is removed, Quotes says "Could not remove the favorites", and the question stays open. When `deleteLocalData()` fails, Quotes counts the favorites, then starts the engine again if it stopped. The delete is one transaction, so either all went or none did, and the count comes first because the restarted engine could fetch the favorites of another account. With favorites left, it says "Could not remove the favorites" too. When it cannot tell, it logs the error, says nothing, and the question asks again at the next open. With no engine, there is no question. An alert that already shows stays, and its answer also answers a question that came meanwhile.
- **Backups.** The daily backups above keep up to 7 days, because a zone that iCloud deletes or purges deletes the local favorites for real. A backup holds only `quotes.sqlite`: the engine's state is in a second file next to it, `.<database name>.metadata-<container>.sqlite`, and stays out. Nothing opens a backup with a sync engine.
- **Moving the data aside** moves the engine's state with it. Quotes then starts empty, and the favorites come back from iCloud. The history of past days does not.
