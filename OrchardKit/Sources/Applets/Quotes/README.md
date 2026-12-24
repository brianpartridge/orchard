# Quotes

Quote of the Day: one quote each day, delivered as a local notification each morning, with a history of past quotes. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#quote-of-the-day-quotes).

So far it has the tile, the capabilities, a root with three empty tabs (Today, History and Settings), its links, its database and its list of quotes. The choice of the quote for a date, the notifications, the background refresh and the screens come in later tickets of epic #7.

| | |
| --- | --- |
| Id | `quotes` |
| Tile | Quotes, `quote.opening`, indigo |
| Platforms | iPhone, iPad and Mac |
| Capabilities | `.localNotifications(budget: 14)`, `.backgroundRefresh(task: "refresh")` |
| Notification budget | 14, the rolling window of the next 14 daily quotes |
| Background tasks | `refresh`, with the id `net.brianpartridge.orchard.quotes.refresh`. `App/Info.plist` lists it, with the background mode `fetch`. It does nothing yet. |
| iCloud sync | No |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://quotes` | `QuotesRoute.root` | The Today tab, on today |
| `orchard://quotes/day/2026-12-11` | `QuotesRoute.day(QuoteDay)` | The Today tab, on that day |
| `orchard://quotes/history` | `QuotesRoute.history` | The History tab |
| `orchard://quotes/settings` | `QuotesRoute.settings` | The Settings tab |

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

A new quote needs a new id and a check against its source page. A quote site is not a source.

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

Quotes opens the file in `prepareDependencies(_:)`, the first time something opens Quotes in a process, and runs the migrations there. First it checks a file that exists with a read-only connection. It leaves the file as it is, and shows "Your quotes are safe" in place of the tabs, when:

- the file is not a database, or SQLite's `quick_check` finds damage;
- the file has a migration that this build does not know, such as one from a PR build that never merged;
- a migration fails. Each migration runs in its own transaction.

The user can then export the data, or move it aside, in Settings, Data. Version 1 has nothing to back up before it migrates. The ticket that adds version 2 adds the backup.
