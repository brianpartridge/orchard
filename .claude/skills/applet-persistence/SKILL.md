---
name: applet-persistence
description: The principles each Orchard applet follows to look after its own data without ever losing it - the sandbox directory, scoped clients, its own SQLiteData database, CloudKit-ready schemas, additive migrations that run when the applet opens, backups, fixtures and soft delete. Load for any change to tables, migrations, sync, key-value settings, keychain items or files.
---

# Applet persistence

Data loss is never acceptable. Every rule here exists so that a bug, a failed migration or a bad build leaves the user's data recoverable.

**The applet owns its data.** The shell gives it a private directory and scoped clients, then stays out of the way. It has no code for databases, schemas, migrations or backups, and no ticket should add any. Apply the principles here inside the applet's module, and add each mechanism when the applet first needs it.

## Where an applet's data lives

`Application Support/Applets/<id>/` is the applet's **sandbox directory**. The shell creates it; the applet keeps its database and any other files anywhere inside it, under names it picks. Export and quarantine always act on the whole directory.

| Store | Location for applet `<id>` | Use |
| --- | --- | --- |
| Files | The sandbox directory; caches in `Caches/Applets/<id>/`; scratch in `tmp/Applets/<id>/` | `AppletFileSystem`, rooted at the sandbox directory. It rejects absolute paths and `..`. Only regenerable data goes in caches. |
| Database | Any file name the applet chooses, inside the sandbox directory (WAL mode) | The applet opens it with SQLiteData, at a path from `AppletFileSystem`, and sets `defaultDatabase` in its own scope. Always pass the path: without one, SQLiteData picks a file outside the sandbox. |
| Key-value | UserDefaults suite `net.brianpartridge.orchard.applet.<id>` | `@Shared(.appStorage(...))` or the `KeyValueStore` client. Both resolve to the applet's suite. |
| Keychain | Service `net.brianpartridge.orchard.applet.<id>`, `AfterFirstUnlockThisDeviceOnly` | `KeychainClient`, which cannot query outside its service |

Only `Platform` touches the system APIs for directories, defaults and the keychain; `Scripts/lint-sandbox.sh` fails the build otherwise.

## Tables follow CloudKit's rules

Every table, synced or not, so any applet can turn on iCloud sync later without migrating its data:

- The primary key is a UUID, join tables included. No auto-incrementing integer keys.
- No `UNIQUE` constraints besides the primary key; CloudKit cannot enforce uniqueness across devices. Keep one row per thing in code (look up, then insert or update).
- Every `NOT NULL` column has a default, so rows written by an older build still sync.
- Relationships are UUID foreign keys.
- Every user-owned row has `createdAt`, `updatedAt` and a nullable `deletedAt`. Deleting sets `deletedAt`; queries filter it out; a "Recently Deleted" screen restores it. Nothing purges rows automatically.

Each applet has a schema test that reads `sqlite_master` and checks these rules, so a violation fails CI long before sync is on. Use SQLiteData's `@Table` types and the pfw SQLiteData skill for queries and observation.

## Migrations only add

- Allowed: new tables, new nullable columns or columns with defaults, new indexes, data backfills that only write new columns.
- Not allowed: `DROP`, `ALTER TABLE ... DROP`, destructive renames, `DELETE`, `eraseDatabaseOnSchemaChange` (not even in DEBUG). Lint enforces this.
- Renaming or reshaping a table: create the new table, copy rows into it, and keep the old table as `_legacy_<name>_v<N>`.
- Number each schema version, starting at 1, and register migrations in order. Never edit a migration that has merged.
- Keep an applet's migrations in a file named `<Name>Migrations.swift`. PR build tester notes look for that name to tell Brian a build adds migrations.

## Migrations run when the applet opens

The shell prepares an applet's scope the first time something opens it: the launcher, a deep link, a notification action or a background task. The applet opens its database and runs its pending migrations there, once per process. Never at app launch, and never for another applet.

## Fixtures prove every old database still opens

- When a PR adds schema version N, it also records `OrchardKit/Tests/Fixtures/<id>/vN/`: a snapshot of the sandbox directory at version N with representative rows, made by the test helper in record mode.
- The migration test copies every fixture to a temporary directory, migrates it to the current version, and checks the rows survived with the same values.
- Merged fixtures are never changed or deleted (`Scripts/check-fixtures.sh`).

## Protect existing data

- **Back up before a risky change.** Before a step that can lose or damage data, make a backup inside the applet's sandbox directory. For pending migrations on a database that holds data, copy it with SQLite's online backup to `Backups/before-migration/`. If the copy fails, do not migrate. Keep one backup for each kind of step, not a series: write the new one under a temporary name, and rename it over the old one only when it is complete. The ticket that adds schema version 2 adds this; version 1 has nothing to back up.
- **A failed migration changes nothing.** Each migration runs in a transaction. If one fails, the applet says that the data is safe, logs the error and leaves the file as it is.
- **Never write to a database you do not know.** If it holds migrations this build does not know (applied by a PR build that never merged, or changed before merging), leave it unchanged and say so. PR builds run on real data, so this check is what makes them safe; every applet has it from version 1.
- **Never replace a damaged database.** If the file will not open, leave it in place and say so. The user can export it or move the data aside in Settings, and the applet then starts empty.

## iCloud sync (opt-in per applet)

- No applet syncs in v1. An applet turns sync on only when its spec says so and names what syncs.
- The manifest declares `.cloudSync(container: "iCloud.net.brianpartridge.orchard.<id>")`. The applet creates its SQLiteData `SyncEngine` after its migrations, so it syncs only its own database. Each syncing applet has its own container.
- Moving the data aside closes the applet first, which stops its sync engine, and never sends deletions to iCloud.
- Settings that should follow the user go in `NSUbiquitousKeyValueStore` through the scoped `KeyValueStore`, with keys prefixed `<id>.`, within the applet's budget.

## Key-value, keychain and files

- Store `Codable` values under versioned keys (`settings.v1`). If a stored value no longer decodes, keep the raw value under `__quarantine.<key>.<timestamp>` and use the default.
- Never remove keychain items. Replacing one moves the old value aside first.
- Write files atomically: `\.appletFiles` writes a temporary file and renames it over the old one. It keeps no copy of the old file.
- **Quarantine what cannot be opened.** Before you replace or discard a file that does not open or decode, move it aside with `moveAside`, because it can still hold good data. Do not quarantine a file that opens normally. Quarantine is not a history of versions.

## Review checklist

- [ ] No API outside the scoped clients, and no database code outside the applet.
- [ ] Migration is additive, runs on first open after a backup of existing data, has a test and a new `vN/` fixture, and has a stable identifier that never changes after merge.
- [ ] Schema follows CloudKit's rules and the schema test passes.
- [ ] Deletes are soft. Reset moves data to quarantine.
- [ ] Decoding failures keep the raw data.
- [ ] No deep link or background task can delete or overwrite data.
