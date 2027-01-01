# Comfort Zone

A dashboard of the zones of a home, with their climate, lights, valves and locks. The climate or the lights of a whole zone change in one step, and settings can be saved as presets. The spec is [`0003-comfort-zone.md`](../../../../docs/specs/0003-comfort-zone.md), and the plan is [`0003-comfort-zone.md`](../../../../docs/plans/0003-comfort-zone.md).

No link changes the home.

## Screens

- **The root** (`Root/`), titled "Comfort Zone". When it appears, its `.task` reads HomeKit's homes through `\.homeKit` until it goes, with a cancel id. Nothing reads them earlier, so launching Orchard never asks for the Home permission: the question shows the first time a HomeKit applet opens. It also syncs once and reports the sync status (*iCloud sync*). The first state that matches shows:

  | State | When | On screen |
  | --- | --- | --- |
  | Loading | No update from HomeKit yet | A `ProgressView` with "Loading…" |
  | No access | Access is `denied` or `restricted` | "No Access to Home Data", "Comfort Zone needs access to your Home data to show your zones. You can allow it in Settings.", and Open Settings, which calls `AppletContext.openAppSettings()` |
  | No homes | Access is `authorized`, with no home | "No Homes", "Homes that you add in the Home app show here." |
  | The dashboard | A home is chosen | For now, the chosen home's name and its number of zones. #258 adds the zones. |

  **The chosen home** is the home in `selection.v1` when HomeKit has it, then the primary home, then the first home. An update keeps the home on screen while it exists; when it goes, the root chooses again by the same rule. **The home menu**, at the leading end of the toolbar, is a `Picker` of the homes in HomeKit's order, labeled with the chosen home's name and `house`. Each change of home saves `selection.v1`, so it opens again after a relaunch. The rules are a copy of HomeKit Browser's root, as plan 0003 says.

| | |
| --- | --- |
| Id | `comfortzone` |
| Tile | Comfort Zone, `sofa.fill`, green |
| Platforms | iPhone, iPad and Mac |
| Capabilities | `.cloudSync(container: "iCloud.net.brianpartridge.orchard.comfortzone")` |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | Yes: the `presets` and `favoriteZones` tables ([spec 0003](../../../../docs/specs/0003-comfort-zone.md)) |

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

Nothing deletes a row. Both tables sync (*iCloud sync*).

**Key-value** (Comfort Zone's own suite, through `\.keyValueStore`; none of it syncs, because HomeKit ids differ on each device):

| Key | Value | What |
| --- | --- | --- |
| `selection.v1` | `{"homeID": "<UUID>"}` | The home that the user last chose. A value that does not decode moves aside to `__quarantine.selection.v1.<time>`, and the primary home opens. |
| `accountQuestion.v1` | See *iCloud sync* | The open question after a change of the iCloud account |

**Backups** (`Persistence/ComfortZoneBackups.swift`, a copy of Counter's). The first open of a day, after the migrations, writes `Backups/automatic/<day>.sqlite` in the sandbox directory, such as `2026-12-27.sqlite`, with the day in the device's time zone. Later opens that day write nothing. The copy is SQLite's online backup into `Backups/automatic/partial.sqlite`, then a rename to its name, so a failed copy leaves every older backup as it was, and Comfort Zone still opens. Comfort Zone keeps the newest 7: with 7, the new backup replaces the oldest. When neither table has a row, deleted rows included, the backup is `<day>-empty.sqlite`, which replaces only an `-empty` one; when none of the 7 is `-empty`, Comfort Zone skips that day. Files with other names in the folder are never replaced or counted. The names carry the day, so no code reads file dates. A database that did not open gets no backup. Export in Settings, Data includes the backups.

## iCloud sync

Comfort Zone syncs its `presets` and `favoriteZones` tables with the CloudKit container `iCloud.net.brianpartridge.orchard.comfortzone`, in the user's private database. The code is in `Sync/`, a copy of Counter's, as plan 0003 says. A fix in one goes to the other.

- **What syncs.** Every row of `presets` and `favoriteZones`, deleted ones too, as the record types `presets` and `favoriteZones`. Nothing else: `selection.v1` and `expandedZones.v1` stay on the device, because HomeKit ids differ on each device. The first sync uploads every row that this device has and removes none, so two devices then have the rows of both. The newest edit of each field wins. Two devices that star the same zone make two rows, and they are one favorite, because a zone is a favorite when any of its rows is live. Two presets with the same name stay two presets. A preset names no device and no HomeKit id, so a preset from another device fits and applies here. The names of homes and zones go only to the user's private iCloud database, and no log has a name.
- **When.** Comfort Zone creates its SQLiteData `SyncEngine` in `prepareDependencies(_:)`, after the migrations and the day's backup, only when the database opened and the build has CloudKit (`\.cloudAccount.isEnabledInThisBuild()`). The local Mac build from `make build-mac` has none. The engine lives in Comfort Zone's own dependency, `\.comfortZoneSync`, never in `\.defaultSyncEngine`. When its `init` throws, Comfort Zone still opens, and reports that sync could not start. `scopeWillEnd()` stops the engine before Settings moves the data aside or exports it.
- **The status.** The root syncs once when it appears, and Comfort Zone reports to Settings, Data through `AppletContext.setSyncStatus(_:)`: Syncing while the engine sends or fetches; otherwise The data on this device could not open, Sync could not start, iCloud is full, Waiting for iCloud (no network, no account, or iCloud asks to wait), Could not sync, or Up to date. With no account or no network, every screen works as before.
- **A change of the iCloud account.** SQLiteData's own method deletes every local row after a sign out or a switch of account. Comfort Zone's delegate (`ComfortZoneSyncDelegate`) deletes nothing: it writes `Backups/account-change/when-asked.sqlite` (a new one replaces it), keeps every row, and saves the open question as `accountQuestion.v1` in Comfort Zone's suite. When the backup fails, it logs it, and still saves the question. A sign in asks nothing. #268 asks the question.
- **Backups.** The daily backups above keep up to 7 days, because a CloudKit record zone that iCloud deletes or purges deletes the local rows for real. A backup holds only `comfortzone.sqlite`: the engine's state is in a second file next to it, `.<database name>.metadata-<container>.sqlite`, and stays out. Nothing opens a backup with a sync engine.
- **Moving the data aside** moves the engine's state with it. Comfort Zone then starts empty, and the presets and favorite zones come back from iCloud.
