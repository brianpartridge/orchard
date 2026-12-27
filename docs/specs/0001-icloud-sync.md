# Spec 0001: iCloud sync for Counter and Quotes

- **Idea:** none. Brian asked for this on 2026-12-27, as the first step before Comfort Zone.
- **Applet:** shell, `counter` and `quotes`
- **Visual score:** 1. New rows in Settings, Data, and one question after an iCloud account change.
- **Platforms:** iPhone, iPad, Mac
- **iCloud sync:** yes. Counter syncs its counters. Quotes syncs its favourites, and nothing else.

## Problem

Brian uses Orchard on more than one device, and each device has its own data. He wants his counters and his favourite quotes on each of them. Comfort Zone needs the same sync for its presets, so the sync parts must exist and be proved first on two applets that already ship.

## Scope

- The app can use CloudKit: the iCloud and Push Notifications entitlements, and the remote-notification background mode.
- An applet can declare `.cloudSync(container:)` in its manifest, as section 2 of spec 0000 describes.
- Counter syncs the `counters` table.
- Quotes syncs its favourites, in a new `favorites` table. Each device still has its own quote for each day.
- Settings, Data shows the iCloud account status and the sync status of each applet that syncs.
- Each applet that syncs keeps its data safe when the iCloud account changes, and writes automatic backups.

## Non-goals

- iCloud key-value storage. No setting needs it yet.
- Sharing data with another person.
- A switch that turns sync off for one applet.
- The same daily quote on each device. Two devices can show different quotes on the same day, every day.
- Sync of the Quotes deliveries, shuffle, settings or notifications. Each device keeps its own.
- A screen that restores a backup. The backups are part of the export in Settings, Data.

## Screens and flow

**Settings, Data.** One row shows the iCloud account status: available, signed out, restricted or not known. Each applet that syncs shows "Up to date", "Syncing", "Waiting for iCloud" or an error that the user can read. Orchard starts no applet to get a status. An applet that is not open shows its last known status.

**Move data aside.** For an applet that syncs, the confirmation also says that this resets only the copy on this device, and that the data in iCloud comes back. For Quotes, that is only the favourites. The history of past days does not come back.

**Quotes, History.** Favourites lists the favourite quotes from every device, the newest first, each quote once. A tap shows that quote, also when this device never delivered it. All still lists only the days of this device.

**Account change.** When the user signs out or changes the iCloud account, the applet keeps every row. It asks once: keep the data on this device, or remove it from this device. "Keep" is the default. "Remove" needs a second confirmation.

With no iCloud account, each applet works as it does today, with no error and no prompt.

## Data and data safety

| Table or store | Fields | Notes |
| --- | --- | --- |
| `counters` (Counter) | As shipped in version 1 | Syncs. The schema already follows CloudKit's rules. |
| `favorites` (Quotes), new in version 2 | `id`, `quoteID`, `date`, `createdAt`, `updatedAt`, `deletedAt` | Syncs. See *Favourite quotes*. `date` is the day the quote was delivered. |
| `deliveries` (Quotes) | As shipped in version 1 | Stays on the device |
| `settings.v1`, `shuffle.v1` (Quotes) | As today | Stay on the device |
| `Backups/automatic/` (each applet that syncs) | A copy of the database | At most one a day, when the applet opens. The newest 7 stay. |

- What is soft-deleted, and how it is restored: counters, as today. A delete and a restore sync as edits. Removing a favourite sets `deletedAt`, and a new favourite clears it.
- What must survive an app update: every row that exists before sync is on. The first sync uploads the rows of the synced tables and removes none.
- Anything sensitive or large: none.
- Tables follow CloudKit's rules: UUID primary keys, no `UNIQUE`, defaults on `NOT NULL`.
- The rules for a running engine in the `applet-persistence` skill apply: a delegate with its own account change method, a backup before any local row is deleted, and no engine on a backup copy.

**Containers.** Each applet has its own: `iCloud.net.brianpartridge.orchard.counter` and `iCloud.net.brianpartridge.orchard.quotes`. Brian creates them, and deploys each schema to Production before the PR that turns that applet's sync on merges.

### Favourite quotes

Today a favourite is a mark on a day (`deliveries.isFavorite`). Days do not sync, so a favourite becomes a row of its own that names the quote.

- The migration to version 2 adds the `favorites` table and copies each favourite of today into it. It makes a backup first. The `isFavorite` column stays, and nothing reads or writes it after that.
- A quote is a favourite on every device, on each day that shows it.
- Two devices can add the same quote. A quote is a favourite when any of its rows is not deleted. Removing the favourite deletes all of its rows, softly, so it goes from every device.
- A row can name a quote that an older build does not have. The row stays, and the quote shows after an update.

### Edits on two devices at once

The newest edit of each field wins. So when two devices change the same counter while they are offline, one count wins. The two changes do not add up.

## Deep links

None. The links of Counter and Quotes work as they do today.

## Notifications and background work

- Silent pushes from CloudKit start a sync. They show nothing and need no permission from the user.
- An applet syncs while it is open in the process. Launching Orchard still opens no applet, so a push for an applet that is not open waits until it opens.
- No new notification budget and no new background refresh task.

## Acceptance criteria

- [ ] After the update, each device keeps every counter and every favourite that it had.
- [ ] A counter that I add, change, move, delete or restore on my iPhone looks the same on my Mac after a sync.
- [ ] When I make one quote a favourite on my iPhone and another on my Mac, both devices show both favourites.
- [ ] When I remove a favourite on one device, it goes from the other.
- [ ] Two devices can have different quotes on the same day, and a sync never changes the quote of a day.
- [ ] With no iCloud account, or with no network, both applets work as they do today. The changes sync later.
- [ ] When I sign out of iCloud, no counter and no favourite disappears unless I choose that.
- [ ] After "Move data aside", the applet starts empty, and then its counters or favourites come back from iCloud.
- [ ] Settings, Data shows the account status and the sync status of both applets.
- [ ] Launching Orchard starts no sync engine.
- [ ] Host tests use no network and no iCloud account.

## Assumptions

- Sync has no switch. It is on when the device has an iCloud account.
- A favourite belongs to the quote, not to the day. So a favourite quote that comes back on a later day already has its heart.
- The morning quote and its time stay separate on each device. A Mac and an iPhone can have different settings.
- "The newest edit wins" is good enough for a counter. A total of both changes needs a new table and its own spec.
- Seven automatic backups are enough.
- The data goes only to the user's private iCloud database. This is the approval that rule 10 of `AGENTS.md` asks for. The plan checks whether the privacy manifest needs a change.
- The `applet-persistence` skill says that no applet syncs. A ticket corrects it.

## Open questions

None.
