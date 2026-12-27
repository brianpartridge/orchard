# Quotes

Quote of the Day: one quote each day, delivered as a local notification each morning, with a history of past quotes. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#quote-of-the-day-quotes).

It has the tile, the capabilities, the Today, History and Settings screens, its links, its database, its list of quotes, the choice of the quote for a date, the scheduler of the 14-day window, and what keeps the window full, also from the background refresh.

## Screens

Today is the first screen. History (`clock.arrow.circlepath`) and Settings (`gearshape`) are buttons in its toolbar, not tabs, as in the approved wireframes. `RootFeature.State.destination` is the screen over Today, or `nil` for Today.

### Today

`Today/TodayFeature.swift` and `TodayView.swift`. It shows the quote of today, or of a past day that a link opened:

- The quote, its author and its work, with Favourite and Share. Share sends the quote in quotation marks, a dash and the author. Favourite saves `isFavorite` on the day's row at once. If the save fails, the heart goes back.
- A past day has its date as the title. Today has the title "Today".
- When the morning quote is off, a note under the quote says so, with a link to Settings. The quote shows either way.
- When today has no row yet, such as when the morning quote is off, Today makes it, with the day's quote and its delivery time. A past day never gets a row here, because a link opens only a day that has one.
- Today loads again at each midnight in the time zone of the device, when the time zone changes, and when Orchard comes back to the foreground. Each wait for midnight starts from `\.date` and `\.timeZone` at that moment and sleeps on `\.continuousClock`. So a wait that ends late, after the device slept, does not move the next midnight, and a change of the time zone starts a new wait for the new zone's midnight. The wait ends when Today goes away. Tests move the day with a test clock.
- A link to today follows today, so Today moves on at midnight. A link to a past day stays on that day until another link, such as `orchard://quotes`, goes back to today.

### History

`History/HistoryFeature.swift` and `HistoryView.swift`. It lists the quotes of past days, newest first:

- Each row has the date, the first two lines of the quote, the author, and a heart when the day is a favourite.
- The list reads `Delivery.history(through:)` with today in the time zone of the device, so the rows of future days, which the window of notifications already made, never show. A segmented control at the top picks All or Favourites. Favourites adds `isFavorite` to the same query.
- Each filter has its own empty state: "No quotes yet" with All, and "No favourites yet" with Favourites.
- A tap on a row goes back to Today on that day, as a day link does, but with no look-up and no write: the list has only delivered days. A tap on today follows today.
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
| Capabilities | `.localNotifications(budget: 14)`, `.backgroundRefresh(task: "refresh")` |
| Notification budget | 14, the rolling window of the next 14 daily quotes |
| Background tasks | `refresh`, with the id `net.brianpartridge.orchard.quotes.refresh`. `App/Info.plist` lists it, with the background mode `fetch`. It fills the window. |
| iCloud sync | No |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://quotes` | `QuotesRoute.root` | Today, on today |
| `orchard://quotes/day/2026-12-11` | `QuotesRoute.day(QuoteDay)` | Today, on that day |
| `orchard://quotes/history` | `QuotesRoute.history` | History, over Today |
| `orchard://quotes/settings` | `QuotesRoute.settings` | Settings, over Today |

Any other path is not recognised, so the shell shows the "Link not recognised" banner. So is a day that does not exist, such as `day/2026-02-30`, or a day in another form, such as `day/2026-2-3`.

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
- **The scheduler.** `DeliveryScheduler.fillWindow()` brings the pending notifications in line with the settings, and is safe to run any number of times. Off cancels every pending `daily.` notification of Quotes, and nothing else. On cancels the days that left the window first, so the budget of 14 is never passed. Then, for each day, it saves the day's `deliveries` row, and then schedules its notification. A pending notification that is already right is left as it is. It schedules nothing when the database is not open, or for a day with no quote. A row whose day leaves the window stays. When a later time or a move west brings back a day whose notification the system still shows as delivered, that day keeps its row and gets no second notification. If the user cleared the delivered notification, the day can get a second one. A day whose notification was only cancelled, by Off or by an earlier time, is scheduled again.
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

In the root, a new top-up cancels the one before. `DeliveryScheduler.fillWindow()` also runs one call at a time in the process, through `TopUpTurn`, so a top-up of the screen and the background refresh at once give one window. A call that was cancelled while it waited does nothing. When a top-up fails, Quotes logs it, and the next moment tries again.

## Data kept

`quotes.sqlite` in Quotes' sandbox directory, a SQLiteData database in WAL mode. The code is in `Persistence/`, and the migrations are in `QuotesMigrations.swift`.

| Version | Migration | Shipped schema |
| --- | --- | --- |
| 1 | `v1: create deliveries` | `OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/QuotesV1.swift` |

The `deliveries` table has one row for each date, and follows CloudKit's rules (`applet-persistence` skill):

| Column | Type | Notes |
| --- | --- | --- |
| `id` | `TEXT` | A lower-case UUID. `uuid()` gives one to a row inserted with none. |
| `date` | `TEXT` | The day, such as `2026-12-11`. Default `''`. |
| `quoteID` | `TEXT` | The id of the quote in the bundled list. Default `''`. It never changes once the row exists. |
| `scheduledAt` | `TEXT` | When the notification is due. UTC, `yyyy-MM-dd HH:mm:ss.SSS`, with a `strftime` default. |
| `openedAt` | `TEXT` | `NULL` until the user first opens the quote |
| `isFavorite` | `INTEGER` | Default 0 |

CloudKit allows no `UNIQUE` constraint, so `Delivery.save(date:scheduledAt:in:quoteID:)` keeps one row for each date. In one transaction, it looks up the date. A date with a row keeps its quote, its favourite and its opened time, and gets the new `scheduledAt`. Only a new date asks for a quote.

`Delivery.history(through:)` is the list of History: every date up to today, newest first. The rows of future days exist, because the notifications are scheduled ahead, and it leaves them out.

There is no `deletedAt`, `createdAt` or `updatedAt`. The user never adds or deletes a delivery. The applet makes one for each date, and the user only changes its favourite.

### When the database opens

Quotes opens the file in `prepareDependencies(_:)`, the first time something opens Quotes in a process, and runs the migrations there. First it checks a file that exists with a read-only connection. It leaves the file as it is, and shows "Your quotes are safe" in place of the screens, when:

- the file is not a database, or SQLite's `quick_check` finds damage;
- the file has a migration that this build does not know, such as one from a PR build that never merged;
- a migration fails. Each migration runs in its own transaction.

The user can then export the data, or move it aside, in Settings, Data. Version 1 has nothing to back up before it migrates. The ticket that adds version 2 adds the backup.
