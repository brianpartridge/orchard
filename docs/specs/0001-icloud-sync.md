# Spec 0001: iCloud sync for Counter and Quotes

- **Idea:** none. Brian asked for this on 2026-12-27, as the first step before Comfort Zone.
- **Applet:** shell, `counter` and `quotes`
- **Visual score:** 1. New rows in Settings, Data, and one question after an iCloud account change.
- **Platforms:** iPhone, iPad, Mac
- **iCloud sync:** yes. Counter syncs its counters. Quotes syncs its deliveries.

## Problem

Brian uses Orchard on more than one device, and each device has its own data. He wants his counters and his favourite quotes on each of them. Comfort Zone needs the same sync for its presets, so the sync parts must exist and be proved first on two applets that already ship.

## Scope

- The app can use CloudKit: the iCloud and Push Notifications entitlements, and the remote-notification background mode.
- An applet can declare `.cloudSync(container:)` in its manifest, as section 2 of spec 0000 describes.
- Counter syncs the `counters` table.
- Quotes syncs the `deliveries` table.
- Settings, Data shows the iCloud account status and the sync status of each applet that syncs.
- Each applet that syncs keeps its data safe when the iCloud account changes, and writes automatic backups.

## Non-goals

- iCloud key-value storage. No setting needs it yet.
- Sharing data with another person.
- A switch that turns sync off for one applet.
- Sync of settings, the Quotes shuffle or the pending notifications. Each device keeps its own.
- A screen that restores a backup. The backups are part of the export in Settings, Data.

## Screens and flow

**Settings, Data.** One row shows the iCloud account status: available, signed out, restricted or not known. Each applet that syncs shows "Up to date", "Syncing", "Waiting for iCloud" or an error that the user can read. Orchard starts no applet to get a status. An applet that is not open shows its last known status.

**Move data aside.** For an applet that syncs, the confirmation also says that this resets only the copy on this device, and that the iCloud copy comes back.

**Account change.** When the user signs out or changes the iCloud account, the applet keeps every row. It asks once: keep the data on this device, or remove it from this device. "Keep" is the default. "Remove" needs a second confirmation.

With no iCloud account, each applet works as it does today, with no error and no prompt.

## Data and data safety

| Table or store | Fields | Notes |
| --- | --- | --- |
| `counters` (Counter) | As shipped in version 1 | Syncs. The schema already follows CloudKit's rules. |
| `deliveries` (Quotes) | As shipped in version 1 | Syncs. See *One quote for each day*. |
| `settings.v1`, `shuffle.v1` (Quotes) | As today | Stay on the device |
| `Backups/automatic/` (each applet that syncs) | A copy of the database | At most one a day, when the applet opens. The newest 7 stay. |

- What is soft-deleted, and how it is restored: counters, as today. A delete and a restore sync as edits.
- What must survive an app update: every row that exists before sync is on. The first sync uploads the rows and removes none.
- Anything sensitive or large: none.
- Tables follow CloudKit's rules: UUID primary keys, no `UNIQUE`, defaults on `NOT NULL`.
- The rules for a running engine in the `applet-persistence` skill apply: a delegate with its own account change method, a backup before any local row is deleted, and no engine on a backup copy.

**Containers.** Each applet has its own: `iCloud.net.brianpartridge.orchard.counter` and `iCloud.net.brianpartridge.orchard.quotes`. Brian creates them, and deploys each schema to Production before the PR that turns that applet's sync on merges.

### One quote for each day

Today each device picks its own quotes, so two devices can have different quotes for the same date. After sync, a date can have two rows, and CloudKit cannot stop that. The rule is:

- A date with a row from any device uses that row. A device picks a quote only for a date that has no row.
- When a date has more than one row, each device shows the same one. A favourite comes first, then an opened row, then the smallest `id`.
- The other rows stay in the table. No screen shows them, and nothing deletes them.
- When the quote of a future date changes in this way, the next top-up replaces that date's notification.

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
- [ ] A favourite on one device is a favourite on the other.
- [ ] Two devices that have synced show the same quote for a day.
- [ ] With no iCloud account, or with no network, both applets work as they do today. The changes sync later.
- [ ] When I sign out of iCloud, no counter and no quote disappears unless I choose that.
- [ ] After "Move data aside", the applet starts empty and then fills again from iCloud.
- [ ] Settings, Data shows the account status and the sync status of both applets.
- [ ] Launching Orchard starts no sync engine.
- [ ] Host tests use no network and no iCloud account.

## Assumptions

- Sync has no switch. It is on when the device has an iCloud account.
- Quotes syncs each delivered day, not only favourites. This gives one quote for each day on all devices.
- The morning quote and its time stay separate on each device. A Mac and an iPhone can have different settings.
- "The newest edit wins" is good enough for a counter. A total of both changes needs a new table and its own spec.
- Seven automatic backups are enough.
- The data goes only to the user's private iCloud database. This is the approval that rule 10 of `AGENTS.md` asks for. The plan checks whether the privacy manifest needs a change.
- The `applet-persistence` skill says that no applet syncs. A ticket corrects it.

## Open questions

None.
