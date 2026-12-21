# Counter

A list of named counters, each with a decrement button, its value and an increment button. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#counter-counter).

So far it has the tile, an empty list that says "No counters yet", the root link and its database. The screens and the other links come in later tickets of epic #7.

| | |
| --- | --- |
| Id | `counter` |
| Tile | Counter, `plus.forwardslash.minus`, orange |
| Platforms | iPhone, iPad and Mac |
| Capabilities | None |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | No |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://counter` | `CounterRoute.root` | The list of counters |

Any other path is not recognised, so the shell shows the "Link not recognised" banner.

## Data kept

`counter.sqlite` in Counter's sandbox directory, a SQLiteData database in WAL mode. The code is in `Persistence/`, and the migrations are in `CounterMigrations.swift`.

| Version | Migration | Fixture |
| --- | --- | --- |
| 1 | `v1: create counters` | `OrchardKit/Tests/Fixtures/counter/v1/` |

The `counters` table follows CloudKit's rules (`applet-persistence` skill):

| Column | Type | Notes |
| --- | --- | --- |
| `id` | `TEXT` | A lower-case UUID. `uuid()` gives one to a row inserted with none. |
| `title` | `TEXT` | Default `''` |
| `count` | `INTEGER` | Default 0. It may be negative. |
| `position` | `REAL` | The order of the list. A new counter gets the last position plus 1, deleted counters included. |
| `createdAt`, `updatedAt` | `TEXT` | UTC, `yyyy-MM-dd HH:mm:ss.SSS`, with `strftime` defaults |
| `deletedAt` | `TEXT` | `NULL` until the counter is deleted. Deleting only sets it, and the list leaves those rows out. |

### When the database opens

Counter opens the file in `prepareDependencies(_:)`, the first time something opens Counter in a process, and runs the migrations there. First it checks a file that exists with a read-only connection. It leaves the file as it is, and shows "Your counters are safe", when:

- the file is not a database, or SQLite's `quick_check` finds damage;
- the file has a migration that this build does not know, such as one from a PR build that never merged;
- a migration fails. Each migration runs in its own transaction.

The user can then export the data, or move it aside, in Settings, Data. Version 1 has nothing to back up before it migrates. The ticket that adds version 2 adds the backup.
