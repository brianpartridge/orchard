# Quotes

Quote of the Day: one quote each day, delivered as a local notification each morning, with a history of past quotes. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#quote-of-the-day-quotes).

This is the skeleton: the tile, the capabilities, a root with three empty tabs (Today, History and Settings), and the root link. The quotes, the database, the notifications, the background refresh, the screens and the other links come in later tickets of epic #7.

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
| `orchard://quotes` | `QuotesRoute.root` | The Today tab |

Any other path is not recognised, so the shell shows the "Link not recognised" banner.

## Data kept

None yet. Ticket #49 adds `quotes.sqlite` in Quotes' sandbox directory.
