# Comfort Zone

A dashboard of the zones of a home, with their climate, lights, valves and locks. The climate or the lights of a whole zone change in one step, and settings can be saved as presets. The spec is [`0003-comfort-zone.md`](../../../../docs/specs/0003-comfort-zone.md), and the plan is [`0003-comfort-zone.md`](../../../../docs/plans/0003-comfort-zone.md).

No link changes the home.

## Screens

- **The root** (`Root/`). It shows Loading, a `ProgressView` with "Loading…". Nothing asks HomeKit yet: later tickets of epic #251 follow the homes and add the dashboard, the sheets, the configurations and the presets.

| | |
| --- | --- |
| Id | `comfortzone` |
| Tile | Comfort Zone, `sofa.fill`, green |
| Platforms | iPhone, iPad and Mac |
| Capabilities | None |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | Not yet |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://comfortzone` | `ComfortZoneRoute.root` | The root. In an open applet it changes nothing, so what is open stays. |

Any other path is not recognized, so the shell shows the "Link not recognized" banner.

## Data kept

Comfort Zone's database is `comfortzone.sqlite` in its sandbox directory (`Persistence/`). It opens in `prepareDependencies(_:)`, the first time something opens the applet, never at app launch, and sets `\.comfortZoneDatabaseStatus`. It first checks an existing file with a read-only connection. A file that is damaged, or has a migration that this build does not know, stays unchanged, and the status is `unavailable`. Each migration runs in its own transaction. Nothing on screen uses the data yet.

| Version | Migration | What it adds |
| --- | --- | --- |
| 1 | `v1: create presets and favoriteZones` | The tables below. Version 1 has nothing to back up before it migrates. |

**`presets`**: one row for each saved preset.

| Column | What |
| --- | --- |
| `id`, `createdAt`, `updatedAt`, `deletedAt` | A lower-case UUID, and the dates. Delete sets `deletedAt`, and Recently Deleted can restore it. |
| `name` | The name that the user gave it |
| `climateMode` | The text of a `ClimateConfiguration`: `allOff`, `fansOnly`, `cool`, `heatOil`, `heatElectric` or `heatBoth` |
| `primaryTemperature`, `secondaryTemperature` | In °C. For Heat (Both), the heat pump target and the radiator target. Otherwise the one target is in `primaryTemperature`. |
| `fanSpeed` | The text of a `FanSpeed`: `auto`, `low`, `medium` or `high` |
| `oscillates` | 0 or 1 |
| `lightsMode` | The text of a `LightsMode`: `off`, `on` or `dim` |
| `brightness` | A percent, for Dim |

A climate preset keeps only the fields that its configuration uses, and a lights preset only its mode and, for Dim, the brightness. `Preset.content` says what a row holds: a climate setting, a lights setting, or "needs a newer version" for a value that this build does not know, an empty field that the mode needs, no mode, or both modes. A row keeps a value that this build does not know, and a rename changes only `name` and `updatedAt`.

**`favoriteZones`**: one row for each starred zone, by `homeName` and `zoneName`, because HomeKit ids differ on each device. A zone is a favorite when a row with the home's name and the zone's name, exactly, has no `deletedAt`. Star restores the newest row, or adds one when the zone has none. Removing the star sets `deletedAt` on every live row of the zone.

Nothing deletes a row. The applet keeps no settings yet, and nothing syncs yet.

**Backups** (`Persistence/ComfortZoneBackups.swift`, a copy of Counter's). The first open of a day, after the migrations, writes `Backups/automatic/<day>.sqlite` in the sandbox directory, such as `2026-12-27.sqlite`, with the day in the device's time zone. Later opens that day write nothing. The copy is SQLite's online backup into `Backups/automatic/partial.sqlite`, then a rename to its name, so a failed copy leaves every older backup as it was, and Comfort Zone still opens. Comfort Zone keeps the newest 7: with 7, the new backup replaces the oldest. When neither table has a row, deleted rows included, the backup is `<day>-empty.sqlite`, which replaces only an `-empty` one; when none of the 7 is `-empty`, Comfort Zone skips that day. Files with other names in the folder are never replaced or counted. The names carry the day, so no code reads file dates. A database that did not open gets no backup. Export in Settings, Data includes the backups.
