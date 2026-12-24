---
name: applet-persistence
description: The principles each Orchard applet follows to look after its own data without ever losing it - the sandbox directory, scoped clients, its own SQLiteData database, CloudKit-ready schemas, additive migrations that run when the applet opens, backups, shipped schemas and soft delete. Load for any change to tables, migrations, sync, key-value settings, keychain items or files.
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
- **The id column** is `"id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid())`, the form in SQLiteData's own documentation. A plain `TEXT PRIMARY KEY` accepts NULL in SQLite unless the table is `STRICT` or `WITHOUT ROWID`. An insert of a draft with no id needs the default. A table that ships without this form needs a rebuild later.
- No `UNIQUE` constraints besides the primary key; CloudKit cannot enforce uniqueness across devices. Keep one row per thing in code (look up, then insert or update).
- **Every other `NOT NULL` column** is `NOT NULL ON CONFLICT REPLACE DEFAULT <value>`, except a foreign key. A plain default is not enough: a record from an older build has no field for a column that a later migration added, and the sync engine writes NULL there. `ON CONFLICT REPLACE` turns that NULL into the default. A plain `NOT NULL` column refuses it, and the change is lost. A column that a later migration adds is nullable, or has this form.
- Relationships are UUID foreign keys. A foreign key that a later migration adds is nullable.
- **No column has a reserved name:** not the name of a CloudKit system field (`recordName`, `recordID`, `recordType`, `creationDate`, `modificationDate`, `creatorUserRecordID`, `lastModifiedUserRecordID`, `recordChangeTag`, `etag`, `modifiedByDevice`), and no name that starts with `sqlitedata`. SQLiteData uses that prefix for its own tables and functions.
- Every user-owned row has `createdAt`, `updatedAt` and a nullable `deletedAt`. Deleting sets `deletedAt`; queries filter it out; a "Recently Deleted" screen restores it. Nothing purges rows automatically.

Each applet has a schema test that reads `sqlite_master` and checks these rules, so a violation fails CI long before sync is on. It checks at least the id form, the `ON CONFLICT REPLACE DEFAULT` form of every other `NOT NULL` column that is not a foreign key, the absence of `UNIQUE`, and the reserved names. The shared helper in `OrchardTestSupport` returns each rule that a schema breaks, and `SchemaRuleTests` has one failing table for each rule. Use SQLiteData's `@Table` types and the pfw SQLiteData skill for queries and observation.

## Migrations only add

- Allowed: new tables, new nullable columns or `NOT NULL ON CONFLICT REPLACE DEFAULT` columns, new indexes, data backfills that only write new columns.
- Not allowed: `DROP`, `ALTER TABLE ... DROP`, destructive renames, `DELETE`, `eraseDatabaseOnSchemaChange` (not even in DEBUG). Lint enforces this.
- Renaming or reshaping a table that does not sync: create the new table, copy rows into it, and keep the old table as `_legacy_<name>_v<N>`.
- **Never reshape a synced table.** Do not rename it, rebuild it, or rename or remove one of its columns. The new table is a new record type, so each copied row uploads as a new record. A device with an older build still reads and writes the old table, so the two copies drift apart. Add columns and add tables only. If a synced table must change shape, stop and ask Brian. The change then needs its own spec.
- Number each schema version, starting at 1, and register migrations in order. Never edit a migration that has merged.
- Keep an applet's migrations in a file named `<Name>Migrations.swift`. PR build tester notes look for that name to tell Brian a build adds migrations.

## Migrations run when the applet opens

The shell prepares an applet's scope the first time something opens it: the launcher, a deep link, a notification action or a background task. The applet opens its database and runs its pending migrations there, once per process. Never at app launch, and never for another applet.

## Shipped schemas prove every old database still opens

- When a PR adds schema version N, it also adds `OrchardKit/Tests/<Name>AppletTests/ShippedSchemas/<Name>VN.swift`: a `ShippedSchema` with the database of version N as fixed SQL text. It has the tables, representative rows and the `grdb_migrations` rows. Write dates and UUIDs as the stored text, such as `2026-12-01 08:00:00.000` and a lower-case UUID.
- You do not record or generate a file. Add the migration and run the tests. `everyMigrationMakesItsShippedSchema()` fails and prints the SQL of the new version. Copy it, then add the rows.
- **The schema test** calls `shippedSchemaProblems(_:migrator:configuration:)` with every shipped schema. It fails when a migration has no shipped schema, and when a merged migration changes.
- **The migration test** has one test for each version. It writes the shipped schema to a new file, opens that file with the applet's own code, and checks that the rows survived with the same values.
- The text never uses the applet's migrations or models, because those change. A merged file is never changed, renamed or deleted (`Scripts/check-fixtures.sh`).
- Counter is the example: `CounterV1.swift`, `CounterMigrationTests` and `CounterSchemaTests`.

## Protect existing data

- **Back up before a risky change.** Before a step that can lose or damage data, make a backup inside the applet's sandbox directory. For pending migrations on a database that holds data, copy it with SQLite's online backup to `Backups/before-migration/`. If the copy fails, do not migrate. Keep one backup for each kind of step, not a series: write the new one under a temporary name, and rename it over the old one only when it is complete. The ticket that adds schema version 2 adds this; version 1 has nothing to back up.
- **A failed migration changes nothing.** Each migration runs in a transaction. If one fails, the applet says that the data is safe, logs the error and leaves the file as it is.
- **Never write to a database you do not know.** If it holds migrations this build does not know (applied by a PR build that never merged, or changed before merging), leave it unchanged and say so. PR builds run on real data, so this check is what makes them safe; every applet has it from version 1.
- **Never replace a damaged database.** If the file will not open, leave it in place and say so. The user can export it or move the data aside in Settings, and the applet then starts empty.

## iCloud sync (opt-in per applet)

- No applet syncs in v1. An applet turns sync on only when its spec says so and names what syncs.
- The manifest declares `.cloudSync(container: "iCloud.net.brianpartridge.orchard.<id>")`. The applet creates its SQLiteData `SyncEngine` after its migrations, so it syncs only its own database. Each syncing applet has its own container.
- Settings that should follow the user go in `NSUbiquitousKeyValueStore` through the scoped `KeyValueStore`, with keys prefixed `<id>.`, within the applet's budget.

Rules for a running engine. They come from Glisten, which runs the same SQLiteData version as Orchard on real data. Each is checked against the source of the version in `Package.resolved` (1.13.0). Check them again when that version changes.

- **Give the engine a delegate, and implement its account change method.** On a sign out or an account switch, an engine with no delegate deletes every local row of the synced tables. A delegate that keeps the protocol's default method does the same. The applet's method first writes a backup, keeps every row, and asks the user what to do. Only the user's explicit choice deletes local rows, and only after a second backup that includes changes made while the question was open. If a backup fails, nothing is deleted.
- **A deleted iCloud zone deletes the local rows,** for real and not with `deletedAt`, and no hook can stop it. A zone that iCloud purges does the same. So an applet that syncs also writes backups on a schedule, for example once a day when it opens, in `Backups/automatic/`, and keeps the newest few. This is a series on purpose, unlike the single backup before a migration. A backup of a database with no rows never replaces a backup that has rows.
- **A backup holds only the app data.** The sync state is in a second file next to the database, named `.<database name>.metadata-<container>.sqlite`, and the engine attaches it. SQLite's online backup copies only the main database. Never open a backup copy with a `SyncEngine`. A restore writes into the live database, and the running engine sends the changes.
- **The CloudKit schema goes to Production before a build that needs it.** A TestFlight build uses the Production environment, and Production cannot create a record type or a field, so the save fails. SQLiteData sends a change time field for each column of a synced table, also for a NULL column. So a new column on a synced table counts even when no code writes it yet. The `release` skill says when Brian deploys. A deploy to Production is permanent.
- **Never reset the Development environment** while a device with real data uses it. The reset deletes the zone, and the rule above then deletes the local rows.
- **Moving the data aside, with sync on.** Moving the data aside closes the applet first, which stops its sync engine, and never sends deletions to iCloud. The sync state file is inside the sandbox directory, so it moves aside with the data. The fresh engine has no sync state, so it fetches every record of the zone again. The applet then fills up again with the cloud copy. This is what the spec asks for: moving aside resets the copy on this device only, and the cloud copy stays. This is from reading the code, not from a test on a device. Settings must say this to the user before the move.
- **Remote deletes are real deletes.** When a record is deleted in iCloud, the engine deletes the local row on every device. A record is deleted in iCloud only when some device deletes its row for real, or when someone deletes it in the CloudKit Console. A build with a bug that runs `DELETE` is enough, a PR build included. So a hard delete in an applet that syncs is a data-loss bug on every device, not only on one. The zone and account rules above are different: they delete rows only on this device and send no record deletes.

## Key-value, keychain and files

- Store `Codable` values under versioned keys (`settings.v1`). If a stored value no longer decodes, keep the raw value under `__quarantine.<key>.<timestamp>` and use the default.
- Never remove keychain items. Replacing one moves the old value aside first.
- Write files atomically: `\.appletFiles` writes a temporary file and renames it over the old one. It keeps no copy of the old file.
- **Quarantine what cannot be opened.** Before you replace or discard a file that does not open or decode, move it aside with `moveAside`, because it can still hold good data. Do not quarantine a file that opens normally. Quarantine is not a history of versions.

## Review checklist

- [ ] No API outside the scoped clients, and no database code outside the applet.
- [ ] Migration is additive, runs on first open after a backup of existing data, has a test and a new `ShippedSchemas` file, and has a stable identifier that never changes after merge.
- [ ] Schema follows CloudKit's rules and the schema test passes: the id form, `NOT NULL ON CONFLICT REPLACE DEFAULT` on every other `NOT NULL` column that is not a foreign key, no `UNIQUE`, and no reserved column name.
- [ ] A synced table only gains columns. It is never renamed, rebuilt or reshaped.
- [ ] An applet that syncs has its own account change method, backups on a schedule, and no `SyncEngine` on a backup copy. A new record type or field is in the PR's *CloudKit schema* list for Brian.
- [ ] Deletes are soft. Reset moves data to quarantine.
- [ ] Decoding failures keep the raw data.
- [ ] No deep link or background task can delete or overwrite data.
